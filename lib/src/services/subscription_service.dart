import 'dart:developer' as developer;

import '../models/article.dart';
import '../models/auto_refresh.dart';
import '../models/feed_refresh.dart';
import '../models/feed_source.dart';
import '../models/reader_settings.dart';
import 'json_store.dart';
import 'opml_service.dart';
import 'rss_service.dart';

enum InitialFetchPolicy { immediate, deferred }

class SubscriptionCandidate {
  const SubscriptionCandidate({
    required this.url,
    this.title,
    this.siteUrl,
    this.folderId,
    this.autoRefreshEnabled = false,
    this.notificationEnabled = false,
    this.intervalMinutes = kDefaultAutoRefreshIntervalMinutes,
  });

  final String url;
  final String? title;
  final String? siteUrl;
  final String? folderId;
  final bool autoRefreshEnabled;
  final bool notificationEnabled;
  final int intervalMinutes;
}

typedef SubscriptionImportResult = ({
  List<FeedSource> added,
  Map<String, Object> failures,
});

class SubscriptionService {
  SubscriptionService(this._store, this._rss);
  final JsonStore _store;
  final RssService _rss;

  static String normalizeInput(String value) =>
      OpmlService.normalizeUrl(value, allowBareHost: true);

  Future<SubscriptionImportResult> addSubscriptions(
    Iterable<SubscriptionCandidate> candidates, {
    required InitialFetchPolicy fetchPolicy,
  }) async {
    final existing = (await _store.loadRefreshSchedule()).feeds;
    final seen = existing
        .map((feed) => OpmlService.existingUrlKey(feed.url))
        .toSet();
    final sources = <FeedSource>[];
    final failures = <String, Object>{};
    final batchId = DateTime.now().microsecondsSinceEpoch;
    for (final item in candidates) {
      final String url;
      try {
        url = normalizeInput(item.url);
      } on FormatException catch (error) {
        failures[item.url] = error;
        continue;
      }
      if (!seen.add(url)) continue;
      sources.add(
        FeedSource(
          id: 'feed_${batchId}_${sources.length}',
          url: url,
          title: item.title?.trim() ?? '',
          siteUrl: item.siteUrl,
          folderId: item.folderId,
          enabled: true,
          autoRefreshEnabled: item.autoRefreshEnabled,
          notificationEnabled: item.notificationEnabled,
          autoRefreshIntervalMinutes: normalizeAutoRefreshInterval(
            item.intervalMinutes,
          ),
        ),
      );
    }
    final initial = <String, FeedRefresh>{};
    final immediate = fetchPolicy == InitialFetchPolicy.immediate;
    if (immediate) {
      await RssService.mapBounded(sources, (source) async {
        try {
          initial[source.id] = await _fetch(source);
        } catch (error) {
          failures[source.url] = error;
        }
      });
      sources.removeWhere((source) => !initial.containsKey(source.id));
    }
    final added = sources.isEmpty
        ? <FeedSource>[]
        : await _store.addSubscriptions(sources, initial, prepend: immediate);
    return (added: added, failures: failures);
  }

  Future<void> editSubscription(
    FeedSource original,
    FeedSource edited, {
    required bool useFetchedTitle,
  }) async {
    FeedRefresh? initial;
    if (original.url != edited.url) {
      initial = await _fetch(edited);
      if (useFetchedTitle) {
        edited = edited.copyWith(title: initial.input.fetchedTitle);
      }
    }
    await _store.editSubscription(original, edited, initial);
  }

  Future<FeedRefresh> _fetch(FeedSource source) async {
    final parsed = await _rss.fetchSubscription(source);
    return FeedRefresh(
      (
        source: source,
        fetchedTitle: parsed.title,
        fetchedSiteUrl: parsed.siteUrl,
        fetchedIconUrl: parsed.iconUrl,
        articles: [
          for (final draft in parsed.articles)
            Article(
              id: _rss.stableArticleId(source.id, draft),
              sourceId: source.id,
              title: draft.title,
              author: draft.author,
              publishedAt: draft.publishedAt,
              entryIdentity: draft.entryIdentity,
              publishedAtEstimated: draft.publishedAtEstimated,
              summary: draft.summary,
              summaryHtml: draft.summaryHtml,
              content: draft.content,
              contentHtml: draft.contentHtml,
              url: draft.url,
              readState: ArticleReadState.unread,
              starred: false,
              savedForLater: false,
            ),
        ],
      ),
      validators: parsed.validators,
      notModified: parsed.notModified,
    );
  }

  /// Each fetch owns one commit. A slow peer cannot delay a completed feed.
  Future<RefreshCommit?> refresh(
    FeedSource source, {
    ReaderSettings? expectedSettings,
    RssCancellationToken? token,
  }) async {
    if (token?.isCancelled ?? false) return null;
    final FeedRefresh fetched;
    try {
      fetched = token == null
          ? await _fetch(source)
          : await RssService.withCancellation(token, () => _fetch(source));
    } catch (error, stackTrace) {
      if (token?.isCancelled ?? false) return null;
      await _store.recordRefreshFailure(
        source,
        expectedSettings: expectedSettings,
        retryAfter: error is FeedRetryException ? error.retryAt : null,
      );
      if (expectedSettings == null) rethrow;
      developer.log(
        'Automatic refresh failed for ${source.id}',
        name: 'SubscriptionService',
        error: error,
        stackTrace: stackTrace,
      );
      return null;
    }
    if (token?.isCancelled ?? false) return null;
    return _store.commitRefreshes(
      [fetched],
      fetchedAt: DateTime.now(),
      expectedSettings: expectedSettings,
    );
  }
}
