import '../../models/app_route.dart';
import '../../models/archived_source.dart';
import '../../models/auto_refresh.dart';
import '../../models/feed_source.dart';
import '../../models/recommended_feed.dart';
import '../../services/json_store.dart';
import '../../services/opml_service.dart';
import '../../services/rss_service.dart';
import '../../services/subscription_service.dart';

import '../library/library_state.dart';
import '../reader_activity.dart';
import '../reader/reader_workspace.dart';

class SubscriptionCoordinator {
  SubscriptionCoordinator({
    required this.activity,
    required JsonStore store,
    required SubscriptionService subscriptions,
    required LibraryState library,
    required ReaderWorkspace workspace,
    required RssService rssService,
    required this.reload,
    required this.contentChanged,
  }) : _store = store,
       _subscriptions = subscriptions,
       _library = library,
       _workspace = workspace,
       _rssService = rssService;
  final ReaderWorkspace _workspace;
  final RssService _rssService;
  final ReaderActivity activity;
  final JsonStore _store;
  final SubscriptionService _subscriptions;
  final LibraryState _library;
  final Future<void> Function() reload;
  final void Function() contentChanged;
  List<FeedSource> get feeds => _library.feeds;
  Future<List<FeedDiscoveryCandidate>> discoverFeeds(String url) =>
      _rssService.discoverFeeds(url);

  bool get isFirstLaunchEmptyLibrary =>
      activity.ready && feeds.isEmpty && _library.articles.isEmpty;

  bool isFeedUrlSubscribed(String url) {
    try {
      final key = SubscriptionService.normalizeInput(url);
      return feeds.any((feed) => OpmlService.existingUrlKey(feed.url) == key);
    } on FormatException {
      return false;
    }
  }

  Future<int> importOpmlEntries(List<OpmlEntry> entries) async {
    if (activity.busy || !activity.ready || entries.isEmpty) return 0;
    int imported = 0;
    await activity.run(activity.strings.opmlImport, () async {
      final result = await _subscriptions.addSubscriptions([
        for (final entry in entries)
          SubscriptionCandidate(
            url: entry.url,
            title: entry.title,
            siteUrl: entry.siteUrl,
            folderId: entry.folderId,
          ),
      ], fetchPolicy: InitialFetchPolicy.deferred);
      imported = result.added.length;
      if (imported > 0) {
        _library.setFeeds((await _store.loadRefreshSchedule()).feeds);
        contentChanged();
      }
      activity.status = activity.strings.opmlImported(imported);
    });
    return imported;
  }

  Future<String> exportOpml() async =>
      OpmlService().encode((await _store.loadRefreshSchedule()).feeds);

  Future<void> addFeed({
    required String url,
    String? title,
    bool autoRefreshEnabled = false,
    bool notificationEnabled = false,
    int autoRefreshIntervalMinutes = kDefaultAutoRefreshIntervalMinutes,
  }) async {
    await _addOne(
      SubscriptionCandidate(
        url: url,
        title: title,
        autoRefreshEnabled: autoRefreshEnabled,
        notificationEnabled: notificationEnabled,
        intervalMinutes: autoRefreshIntervalMinutes,
      ),
      openReader: false,
    );
  }

  Future<bool> quickAddFeedFromOnboarding({
    required String url,
    String? title,
  }) =>
      _addOne(SubscriptionCandidate(url: url, title: title), openReader: true);

  Future<bool> _addOne(
    SubscriptionCandidate candidate, {
    required bool openReader,
  }) async {
    if (!activity.ready || activity.busy) return false;
    bool added = false;
    await activity.run(activity.strings.addingSubscription, () async {
      if (candidate.url.trim().isEmpty) {
        throw FormatException(activity.strings.enterFeedAddress);
      }
      final result = await _subscriptions.addSubscriptions([
        candidate,
      ], fetchPolicy: InitialFetchPolicy.immediate);
      if (result.failures.isNotEmpty) throw result.failures.values.first;
      if (result.added.isEmpty) {
        activity.error = activity.strings.duplicateFeedAddress;
        return;
      }
      final source = result.added.single;
      await reload();
      _workspace.afterSubscriptionAdded(
        sourceId: openReader ? null : source.id,
        route: openReader
            ? AppRouteId.allArticles
            : AppRouteId.discoverAddSource,
      );
      contentChanged();
      activity.status = activity.strings.addedFeed(source.title);
      added = true;
    });
    return added;
  }

  Future<int> addRecommendedFeeds(
    List<RecommendedFeed> picks, {
    bool navigateToReading = true,
  }) async {
    if (!activity.ready || activity.busy || picks.isEmpty) return 0;
    var added = 0;
    await activity.run(
      activity.strings.addingRecommendedFeeds(picks.length),
      () async {
        final result = await _subscriptions.addSubscriptions([
          for (final pick in picks)
            SubscriptionCandidate(
              url: pick.url,
              title: pick.title,
              siteUrl: pick.siteUrl,
            ),
        ], fetchPolicy: InitialFetchPolicy.immediate);
        added = result.added.length;
        if (added == 0) {
          if (result.failures.isNotEmpty) {
            activity.error = activity.strings.addedRecommendedFeedsFailed;
          } else {
            activity.status =
                activity.strings.recommendedFeedsAlreadySubscribed;
          }
          return;
        }
        await reload();
        _workspace.afterSubscriptionAdded(
          sourceId: null,
          route: navigateToReading ? AppRouteId.allArticles : null,
        );
        contentChanged();
        activity.status = result.failures.isEmpty
            ? activity.strings.addedRecommendedFeeds(added)
            : activity.strings.addedRecommendedFeedsPartial(
                added,
                result.failures.length,
              );
      },
    );
    return added;
  }

  Future<void> updateFeed({
    required FeedSource original,
    required String url,
    required String title,
    required bool autoRefreshEnabled,
    required bool notificationEnabled,
    required int autoRefreshIntervalMinutes,
  }) async {
    if (!activity.ready || activity.busy) return;
    await activity.run(activity.strings.updatingSubscription, () async {
      final normalized = SubscriptionService.normalizeInput(url);
      if (feeds.any(
        (other) =>
            other.id != original.id &&
            OpmlService.existingUrlKey(other.url) == normalized,
      )) {
        activity.error = activity.strings.updatingFeedAddressInUse;
        return;
      }
      final edited = original.copyWith(
        title: title.trim().isEmpty ? original.title : title.trim(),
        url: normalized,
        autoRefreshEnabled: autoRefreshEnabled,
        notificationEnabled: notificationEnabled,
        autoRefreshIntervalMinutes: autoRefreshIntervalMinutes,
      );
      await _subscriptions.editSubscription(
        original,
        edited,
        useFetchedTitle: title.trim().isEmpty,
      );
      await reload();
      contentChanged();
      activity.status = activity.strings.updatedFeed(
        _library.feedForId(original.id)?.title ?? edited.title,
      );
    });
  }

  Future<void> removeFeed(
    String sourceId, {
    FeedRemovalPolicy policy = FeedRemovalPolicy.keepBookmarked,
  }) async {
    final FeedSource? source = _library.feedForId(sourceId);
    if (source == null) {
      return;
    }
    if (!activity.ready) return;
    final wasActive = _workspace.activeSourceId == sourceId;
    final retainedFromSource = await _store.deleteFeed(
      sourceId,
      policy: policy,
    );
    await reload();
    if (wasActive) _workspace.selectFirstSource();
    contentChanged();
    activity.status = switch (policy) {
      FeedRemovalPolicy.keepBookmarked =>
        retainedFromSource > 0
            ? activity.strings.removedFeedKeepingBookmarked(
                source.title,
                retainedFromSource,
              )
            : activity.strings.removedFeed(source.title),
      FeedRemovalPolicy.keepAllArticles =>
        retainedFromSource > 0
            ? activity.strings.removedFeedKeepingHistory(
                source.title,
                retainedFromSource,
              )
            : activity.strings.removedFeed(source.title),
      FeedRemovalPolicy.deleteAll => activity.strings.removedFeedCompletely(
        source.title,
      ),
    };
    activity.changed();
  }

  Future<void> moveFeed(int oldIndex, int newIndex) async {
    if (!activity.ready ||
        oldIndex < 0 ||
        oldIndex >= feeds.length ||
        newIndex < 0 ||
        newIndex > feeds.length) {
      return;
    }

    if (oldIndex < newIndex) {
      newIndex -= 1;
    }
    if (oldIndex == newIndex) {
      return;
    }

    final remaining = List<FeedSource>.of(feeds);
    final source = remaining.removeAt(oldIndex);
    await _store.moveFeed(
      source.id,
      beforeId: newIndex < remaining.length ? remaining[newIndex].id : null,
    );
    await reload();
    activity.changed();
    contentChanged();
  }
}
