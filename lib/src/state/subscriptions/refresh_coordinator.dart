import 'dart:async';
import '../../models/article.dart';
import '../../models/feed_refresh.dart';
import '../../models/feed_source.dart';
import '../../models/reader_settings.dart';
import '../../services/auto_refresh_engine.dart';
import '../../services/json_store.dart';
import '../../services/rss_service.dart';
import '../../services/subscription_service.dart';

import '../library/library_state.dart';
import '../reader_activity.dart';
import '../settings/settings_coordinator.dart';

class RefreshCoordinator {
  RefreshCoordinator({
    required this.activity,
    required JsonStore store,
    required SubscriptionService subscriptions,
    required LibraryState library,
    required SettingsCoordinator preferences,
    required AutoRefreshEngine engine,
    required this.reload,
    required this.contentChanged,
    required this.invalidateFullText,
  }) : _store = store,
       _subscriptions = subscriptions,
       _library = library,
       _preferences = preferences,
       _autoRefreshEngine = engine;
  final AutoRefreshEngine _autoRefreshEngine;
  final SettingsCoordinator _preferences;
  ReaderSettings get settings => _preferences.value;
  final void Function(String) invalidateFullText;
  final _refreshingFeedIds = <String>{};
  final ReaderActivity activity;
  final JsonStore _store;
  final SubscriptionService _subscriptions;
  final LibraryState _library;
  final Future<void> Function() reload;
  final void Function() contentChanged;
  List<FeedSource> get feeds => _library.feeds;
  RssCancellationToken? _manualRefreshToken;
  bool get canCancelManualRefresh =>
      _manualRefreshToken != null && !_manualRefreshToken!.isCancelled;

  void cancelManualRefresh() {
    _manualRefreshToken?.cancel();
    activity.status = activity.strings.refreshCancelled;
    activity.changed();
  }

  Future<void> refreshAllFeeds() async {
    if (activity.busy || !activity.ready) return;
    final candidates = feeds.where((source) => source.enabled).toList();
    if (candidates.isEmpty) {
      activity.error = activity.strings.noRefreshableFeeds;
      activity.changed();
      return;
    }
    await _refreshManual(candidates, all: true);
  }

  Future<void> refreshSource(String sourceId) async {
    final source = _library.feedForId(sourceId);
    if (activity.busy || !activity.ready || source == null) return;
    await _refreshManual([source], all: false);
  }

  Future<void> _refreshManual(
    List<FeedSource> candidates, {
    required bool all,
  }) async {
    final status = all
        ? activity.strings.refreshingAllFeeds
        : activity.strings.refreshingFeed(candidates.single.title);
    await activity.run(status, () async {
      final token = RssCancellationToken();
      _manualRefreshToken = token;
      _refreshingFeedIds.addAll(candidates.map((source) => source.id));
      activity.changed();
      final failures = <String>[];
      var refreshedCount = 0;
      var skipped = false;
      try {
        await RssService.mapBounded(candidates, (source) async {
          if (token.isCancelled) return;
          try {
            final commit = await _subscriptions.refresh(source, token: token);
            if (commit == null) return;
            if (commit.updatedSources.isEmpty) {
              skipped = true;
            } else {
              refreshedCount++;
              _queueRefresh(commit);
            }
          } catch (error) {
            failures.add('${source.title}: $error');
          } finally {
            _refreshingFeedIds.remove(source.id);
          }
        });
        flush();
        if (skipped) {
          await reload();
        } else if (failures.isNotEmpty) {
          await _reloadSchedule();
        }
        if (token.isCancelled) {
          activity.status = activity.strings.refreshCancelled;
        } else if (all) {
          activity.status = activity.strings.refreshedAllFeeds(refreshedCount);
        } else {
          activity.status = refreshedCount > 0
              ? activity.strings.refreshedFeed(candidates.single.title)
              : activity.strings.refreshSkipped;
        }
        if (failures.isNotEmpty) activity.error = failures.take(5).join('\n');
      } finally {
        _manualRefreshToken = null;
        _refreshingFeedIds.clear();
        flush();
      }
    });
  }

  // Coalesce nearby commits while still surfacing fast feeds during a slow run.
  final Map<String, FeedSource> _pendingFeeds = {};
  final Map<String, Article> _pendingArticles = {};
  Timer? _refreshTimer;

  void _queueRefresh(RefreshCommit commit) {
    if (!activity.ready) return;
    for (final feed in commit.updatedSources) {
      _pendingFeeds[feed.id] = feed;
    }
    for (final article in commit.changedArticles) {
      final previous =
          _pendingArticles[article.id] ?? _library.articleForId(article.id);
      if (previous != null && previous.url != article.url) {
        invalidateFullText(article.id);
      }
      _pendingArticles[article.id] = article;
    }
    _refreshTimer ??= Timer(const Duration(milliseconds: 100), flush);
  }

  void flush() {
    _refreshTimer?.cancel();
    _refreshTimer = null;
    if (_pendingFeeds.isEmpty) return;
    final metadataChanged = _pendingFeeds.values.any((feed) {
      final previous = _library.feedForId(feed.id);
      return previous?.title != feed.title ||
          previous?.siteUrl != feed.siteUrl ||
          previous?.iconUrl != feed.iconUrl;
    });

    _library.applyRefresh(_pendingFeeds, _pendingArticles);
    if (_pendingArticles.isNotEmpty || metadataChanged) {
      contentChanged();
    }
    _pendingFeeds.clear();
    _pendingArticles.clear();
    activity.changed();
  }

  Future<void> _reloadSchedule() async {
    final state = await _store.loadRefreshSchedule();
    _library.setFeeds(state.feeds);
  }

  DateTime? nextAutoRefreshAt({DateTime? now}) {
    return _autoRefreshEngine.nextRefreshAt(
      settings: settings,
      feeds: feeds,
      now: now,
    );
  }

  List<FeedSource> dueAutoRefreshFeeds({DateTime? now}) {
    return _autoRefreshEngine.dueFeeds(
      settings: settings,
      feeds: feeds,
      now: now,
    );
  }

  Future<AutoRefreshRunResult> refreshDueAutoRefreshFeeds({
    DateTime? now,
  }) async {
    if (!activity.ready || activity.busy) {
      return const AutoRefreshRunResult(
        attemptedCount: 0,
        refreshedCount: 0,
        sourceUpdates: <AutoRefreshSourceUpdate>[],
      );
    }

    final result = await _autoRefreshEngine.refreshPersistedDueFeeds(
      now: now,
      onCommitted: _queueRefresh,
    );
    flush();
    if (result.refreshedCount < result.attemptedCount ||
        dueAutoRefreshFeeds(now: now).isNotEmpty) {
      // Another engine may have claimed or completed some of our due feeds.
      final state = await _store.loadRefreshSchedule();
      if (state.feeds.any(
            (feed) =>
                _library.feedForId(feed.id)?.refreshRevision !=
                feed.refreshRevision,
          ) ||
          state.feeds.length != feeds.length) {
        await reload();
      } else {
        _library.setFeeds(state.feeds);
        _preferences.value = state.settings;
      }
      activity.changed();
    }
    return result;
  }

  bool isFeedRefreshing(String sourceId) =>
      _refreshingFeedIds.contains(sourceId);

  bool isFeedEffectivelyAutoRefreshEnabled(FeedSource source) {
    switch (settings.autoRefreshMode) {
      case AutoRefreshMode.allOff:
        return false;
      case AutoRefreshMode.partial:
        return source.enabled && source.autoRefreshEnabled;
      case AutoRefreshMode.allOn:
        return source.enabled;
    }
  }

  bool isFeedNotificationConfigurable(FeedSource source) {
    if (settings.autoRefreshMode == AutoRefreshMode.allOn) {
      return source.enabled;
    }
    return source.enabled && source.autoRefreshEnabled;
  }

  bool isFeedEffectivelyNotificationEnabled(FeedSource source) {
    return isFeedNotificationConfigurable(source) && source.notificationEnabled;
  }

  int effectiveAutoRefreshIntervalMinutesForFeed(FeedSource source) {
    if (settings.autoRefreshMode == AutoRefreshMode.allOn) {
      return settings.globalAutoRefreshIntervalMinutes;
    }
    return source.autoRefreshIntervalMinutes;
  }

  void discardPendingArticle(String id) {
    _pendingArticles.remove(id);
  }

  void dispose() {
    _manualRefreshToken?.cancel();
    _refreshTimer?.cancel();
    _pendingFeeds.clear();
    _pendingArticles.clear();
  }
}
