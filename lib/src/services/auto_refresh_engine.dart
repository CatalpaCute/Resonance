import '../models/feed_refresh.dart';
import '../models/feed_source.dart';
import '../models/reader_settings.dart';
import 'json_store.dart';
import 'rss_service.dart';
import 'subscription_service.dart';

class AutoRefreshRunResult {
  const AutoRefreshRunResult({
    required this.attemptedCount,
    required this.refreshedCount,
    required this.sourceUpdates,
  });

  final int attemptedCount;
  final int refreshedCount;
  final List<AutoRefreshSourceUpdate> sourceUpdates;
}

class AutoRefreshSourceUpdate {
  const AutoRefreshSourceUpdate({
    required this.sourceId,
    required this.sourceTitle,
    required this.notificationEnabled,
    required this.newArticles,
  });

  final String sourceId;
  final String sourceTitle;
  final bool notificationEnabled;
  final List<AutoRefreshNewArticle> newArticles;
}

class AutoRefreshNewArticle {
  const AutoRefreshNewArticle({
    required this.articleId,
    required this.sourceId,
    required this.sourceTitle,
    required this.title,
    required this.publishedAt,
  });

  final String articleId;
  final String sourceId;
  final String sourceTitle;
  final String title;
  final DateTime publishedAt;
}

/// 设计意图：
/// 把“自动刷新订阅”的到期判断、后台执行和落盘逻辑抽离出 UI 控制器。
/// 这样 Windows 托盘调度与 Android WorkManager 可以共享同一套核心，
/// 避免两端对刷新时机、失败节流和文章合并策略出现漂移。
class AutoRefreshEngine {
  AutoRefreshEngine({required JsonStore store, required RssService rssService})
    : _store = store,
      _subscriptions = SubscriptionService(store, rssService);

  final JsonStore _store;
  final SubscriptionService _subscriptions;

  Future<void> close() => _store.close();

  factory AutoRefreshEngine.defaultInstance() {
    return AutoRefreshEngine(store: JsonStore(), rssService: RssService());
  }

  Future<({List<FeedSource> feeds, ReaderSettings settings})>
  loadRefreshSchedule() async {
    if (await _store.recoveryRequired) {
      throw StateError('Library recovery is required.');
    }
    return _store.loadRefreshSchedule();
  }

  DateTime? nextRefreshAt({
    required ReaderSettings settings,
    required List<FeedSource> feeds,
    DateTime? now,
  }) {
    if (!settings.autoRefreshEnabled) {
      return null;
    }

    final DateTime cursor = now ?? DateTime.now();
    DateTime? earliest;
    for (final FeedSource source in feeds) {
      final DateTime? nextAt = nextRefreshTimeForSource(
        settings: settings,
        source: source,
        now: cursor,
      );
      if (nextAt == null) {
        continue;
      }
      if (earliest == null || nextAt.isBefore(earliest)) {
        earliest = nextAt;
      }
    }
    return earliest;
  }

  List<FeedSource> dueFeeds({
    required ReaderSettings settings,
    required List<FeedSource> feeds,
    DateTime? now,
  }) {
    if (!settings.autoRefreshEnabled) {
      return const <FeedSource>[];
    }

    final DateTime cursor = now ?? DateTime.now();
    return feeds.where((FeedSource source) {
      final DateTime? nextAt = nextRefreshTimeForSource(
        settings: settings,
        source: source,
        now: cursor,
      );
      return nextAt != null && !nextAt.isAfter(cursor);
    }).toList();
  }

  DateTime? nextRefreshTimeForSource({
    required ReaderSettings settings,
    required FeedSource source,
    DateTime? now,
  }) {
    if (!source.enabled) {
      return null;
    }

    switch (settings.autoRefreshMode) {
      case AutoRefreshMode.allOff:
        return null;
      case AutoRefreshMode.partial:
        if (!source.autoRefreshEnabled) {
          return null;
        }
        break;
      case AutoRefreshMode.allOn:
        break;
    }

    final DateTime cursor = now ?? DateTime.now();
    final retryAt = source.sync.nextRetryAt;
    if (retryAt != null) return retryAt;
    final int intervalMinutes =
        settings.autoRefreshMode == AutoRefreshMode.allOn
        ? settings.globalAutoRefreshIntervalMinutes
        : source.autoRefreshIntervalMinutes;
    final DateTime currentBoundary = alignedRefreshBoundaryAtOrBefore(
      cursor,
      intervalMinutes,
    );
    final DateTime? baseTime = latestAutoRefreshBaseTime(source);
    if (baseTime == null || baseTime.isBefore(currentBoundary)) {
      return currentBoundary;
    }

    return nextAlignedRefreshBoundaryAfter(cursor, intervalMinutes);
  }

  DateTime? latestAutoRefreshBaseTime(FeedSource source) {
    final DateTime? fetchedAt = source.lastFetchedAt;
    final DateTime? attemptedAt = source.lastAutoRefreshAttemptAt;
    if (fetchedAt == null) {
      return attemptedAt;
    }
    if (attemptedAt == null) {
      return fetchedAt;
    }
    return fetchedAt.isAfter(attemptedAt) ? fetchedAt : attemptedAt;
  }

  /// 设计意图：
  /// 统一把自动更新对齐到“现实时间边界”，而不是从上次刷新时间往后漂移。
  /// 例如 15 分钟永远落在 :00 / :15 / :30 / :45，1 小时永远落在整点。
  /// 这样 Windows 前台、Windows 托盘和 Android 的后台调度都共享同一节奏。
  DateTime alignedRefreshBoundaryAtOrBefore(
    DateTime time,
    int intervalMinutes,
  ) {
    final int normalizedInterval = intervalMinutes <= 0 ? 1 : intervalMinutes;

    if (normalizedInterval < 1440) {
      final DateTime dayStart = _dayStart(time);
      final int minutesSinceDayStart = time.difference(dayStart).inMinutes;
      final int alignedMinutes =
          (minutesSinceDayStart ~/ normalizedInterval) * normalizedInterval;
      return dayStart.add(Duration(minutes: alignedMinutes));
    }

    final DateTime dayStart = _dayStart(time);
    final int intervalDays = normalizedInterval ~/ 1440;
    final DateTime epochDayStart = _zonedDateTime(
      year: 1970,
      month: 1,
      day: 1,
      sample: time,
    );
    final int daysSinceEpoch = dayStart.difference(epochDayStart).inDays;
    final int alignedDays = (daysSinceEpoch ~/ intervalDays) * intervalDays;
    return epochDayStart.add(Duration(days: alignedDays));
  }

  DateTime nextAlignedRefreshBoundaryAfter(
    DateTime time,
    int intervalMinutes,
  ) {
    final DateTime currentBoundary = alignedRefreshBoundaryAtOrBefore(
      time,
      intervalMinutes,
    );
    return currentBoundary.add(Duration(minutes: intervalMinutes));
  }

  DateTime _dayStart(DateTime time) => _zonedDateTime(
        year: time.year,
        month: time.month,
        day: time.day,
        sample: time,
      );

  DateTime _zonedDateTime({
    required int year,
    required int month,
    required int day,
    required DateTime sample,
  }) {
    if (sample.isUtc) {
      return DateTime.utc(year, month, day);
    }
    return DateTime(year, month, day);
  }

  Future<AutoRefreshRunResult> refreshPersistedDueFeeds({
    DateTime? now,
    void Function(RefreshCommit commit)? onCommitted,
  }) async {
    final state = await loadRefreshSchedule();
    final due = dueFeeds(
      settings: state.settings,
      feeds: state.feeds,
      now: now,
    );
    var attemptedCount = 0;
    var refreshedCount = 0;
    Future<AutoRefreshSourceUpdate?> refresh(FeedSource candidate) async {
      // Queued feeds cannot time out while waiting for an earlier slow feed.
      final attempts = await _store.markAutoRefreshAttempts(
        candidates: [candidate],
        expectedSettings: state.settings,
        attemptedAt: DateTime.now(),
      );
      if (attempts.isEmpty) return null;
      attemptedCount++;
      final RefreshCommit? commit;
      try {
        commit = await _subscriptions.refresh(
          attempts.single,
          expectedSettings: state.settings,
        );
      } catch (_) {
        // Network failures consume the token when recording backoff. A failed
        // database transaction rolls that deletion back and needs cleanup.
        await _store.releaseAutoRefreshAttempts(candidates: attempts);
        rethrow;
      }
      if (commit == null || commit.updatedSources.isEmpty) return null;
      refreshedCount++;
      onCommitted?.call(commit);
      if (commit.newArticles.isEmpty) return null;
      final source = commit.updatedSources.single;
      return AutoRefreshSourceUpdate(
        sourceId: source.id,
        sourceTitle: source.title,
        notificationEnabled: source.notificationEnabled,
        newArticles: [
          for (final article in commit.newArticles)
            AutoRefreshNewArticle(
              articleId: article.id,
              sourceId: source.id,
              sourceTitle: source.title,
              title: article.title,
              publishedAt: article.publishedAt,
            ),
        ],
      );
    }

    final updates = await RssService.mapBounded(due, refresh);
    return AutoRefreshRunResult(
      attemptedCount: attemptedCount,
      refreshedCount: refreshedCount,
      sourceUpdates: List.unmodifiable(
        updates.whereType<AutoRefreshSourceUpdate>(),
      ),
    );
  }
}
