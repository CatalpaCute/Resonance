import '../../models/app_route.dart';
import '../../models/archived_source.dart';
import '../../models/article.dart';
import '../../models/feed_source.dart';

class _SourceStats {
  const _SourceStats({required this.articleCount, required this.unreadCount});

  final int articleCount;
  final int unreadCount;
}

typedef ArticleFilter = ({
  AppRouteId route,
  BookmarkFilter bookmark,
  String? source,
  String? selection,
  bool unread,
});

/// The single in-memory projection of the persisted library.
class LibraryState {
  List<FeedSource> _feeds = <FeedSource>[];
  List<Article> _articles = <Article>[];
  List<FeedSource> _readonlyFeeds = const <FeedSource>[];
  List<Article> _readonlyArticles = const <Article>[];
  Map<String, FeedSource> _feedsById = <String, FeedSource>{};
  Map<String, Article> _articlesById = <String, Article>{};
  Map<String, _SourceStats> _sourceStatsById = <String, _SourceStats>{};
  int _totalUnreadCount = 0;
  int _feedsVersion = 0;
  int _articlesVersion = 0;
  String? _visibleArticlesCacheKey;
  List<Article> _visibleArticlesCache = const <Article>[];
  Map<String, ArchivedSourceMeta> _archivedSources =
      <String, ArchivedSourceMeta>{};
  List<FeedSource> get feeds => _readonlyFeeds;
  List<Article> get articles => _readonlyArticles;
  int get totalUnreadCount => _totalUnreadCount;

  void setArchivedSources(Map<String, ArchivedSourceMeta> sources) {
    _archivedSources = sources;
  }

  void applyRefresh(
    Map<String, FeedSource> sources,
    Map<String, Article> changes,
  ) {
    _feeds = [for (final feed in _feeds) sources[feed.id] ?? feed];
    if (changes.isEmpty) {
      _rebuildFeedIndex();
      return;
    }
    final byId = {..._articlesById, ...changes};
    setArticles(
      byId.values.toList()
        ..sort((a, b) => b.publishedAt.compareTo(a.publishedAt)),
    );
  }

  void applyArticle(Article updated) {
    setArticles([
      for (final item in _articles) item.id == updated.id ? updated : item,
    ]);
  }

  List<Article> visibleArticles(ArticleFilter filter) {
    final String cacheKey = _visibleArticlesCacheSignature(filter);
    if (_visibleArticlesCacheKey == cacheKey) {
      return _visibleArticlesCache;
    }

    final List<Article> sorted = articlesForRoute(filter);
    _visibleArticlesCacheKey = cacheKey;
    _visibleArticlesCache = List<Article>.unmodifiable(sorted);
    return _visibleArticlesCache;
  }

  List<Article> articlesForRoute(ArticleFilter filter) {
    Iterable<Article> items = _articles;

    switch (filter.route) {
      case AppRouteId.allArticles:
      case AppRouteId.sources:
      case AppRouteId.sourceDetail:
        items = items.where((Article article) {
          final FeedSource? feed = _feedsById[article.sourceId];
          if (feed != null && !feed.enabled) {
            return false;
          }
          if (filter.source == null) {
            return true;
          }
          return article.sourceId == filter.source;
        });
        break;
      case AppRouteId.bookmarks:
        items = items.where((Article article) {
          if (filter.bookmark == BookmarkFilter.starred) {
            return article.starred;
          }
          return article.savedForLater;
        });
        if (filter.source != null) {
          items = items.where(
            (Article article) => article.sourceId == filter.source,
          );
        }
        break;
      case AppRouteId.readerDetail:
        items = filter.selection == null
            ? const <Article>[]
            : items.where((Article article) => article.id == filter.selection);
        break;
      case AppRouteId.discoverAddSource:
      case AppRouteId.settings:
        items = const <Article>[];
        break;
    }

    if (filter.unread) {
      items = items.where((Article article) => !article.isRead);
    }

    return items.toList()
      ..sort((Article a, Article b) => b.publishedAt.compareTo(a.publishedAt));
  }

  bool bookmarkFilterHasSource(BookmarkFilter filter, String sourceId) {
    return _articles.any((Article article) {
      if (article.sourceId != sourceId) {
        return false;
      }
      switch (filter) {
        case BookmarkFilter.starred:
          return article.starred;
        case BookmarkFilter.savedForLater:
          return article.savedForLater;
      }
    });
  }

  ({int totalCount, int bookmarkedCount}) articleRemovalStatsForSource(
    String sourceId,
  ) {
    int totalCount = 0;
    int bookmarkedCount = 0;
    for (final Article article in _articles) {
      if (article.sourceId != sourceId) {
        continue;
      }
      totalCount += 1;
      if (article.starred || article.savedForLater) {
        bookmarkedCount += 1;
      }
    }
    return (totalCount: totalCount, bookmarkedCount: bookmarkedCount);
  }

  int unreadCountForSource(String? sourceId) {
    if (sourceId == null) {
      return _totalUnreadCount;
    }
    return _sourceStatsById[sourceId]?.unreadCount ?? 0;
  }

  int articleCountForSource(String? sourceId) {
    if (sourceId == null) {
      return _articles.length;
    }
    return _sourceStatsById[sourceId]?.articleCount ?? 0;
  }

  String? sourceTitleForArticle(Article article) {
    return feedForId(article.sourceId)?.title ??
        _archivedSources[article.sourceId]?.title;
  }

  String? sourceIconForArticle(Article article) {
    return feedForId(article.sourceId)?.iconUrl ??
        _archivedSources[article.sourceId]?.iconUrl;
  }

  DateTime? lastSyncedAtForSource(String? sourceId) {
    if (sourceId == null) {
      final Iterable<DateTime> values = _feeds
          .map((FeedSource source) => source.lastFetchedAt)
          .whereType<DateTime>();
      if (values.isEmpty) {
        return null;
      }
      return values.reduce((DateTime a, DateTime b) => a.isAfter(b) ? a : b);
    }
    return feedForId(sourceId)?.lastFetchedAt;
  }

  // Keep read-heavy indexes in sync at mutation boundaries so UI getters stay cheap.
  void setFeeds(List<FeedSource> feeds) {
    _feeds = feeds;
    _feedsVersion += 1;
    _rebuildDerivedState();
  }

  void setArticles(List<Article> articles) {
    _articles = articles;
    _articlesVersion += 1;
    _rebuildDerivedState();
  }

  void _rebuildFeedIndex() {
    _readonlyFeeds = List<FeedSource>.unmodifiable(_feeds);
    _feedsById = Map<String, FeedSource>.unmodifiable(<String, FeedSource>{
      for (final FeedSource source in _feeds) source.id: source,
    });
  }

  void _rebuildDerivedState() {
    _rebuildFeedIndex();
    _readonlyArticles = List<Article>.unmodifiable(_articles);
    _articlesById = Map<String, Article>.unmodifiable(<String, Article>{
      for (final Article article in _articles) article.id: article,
    });

    final Map<String, _SourceStats> stats = <String, _SourceStats>{
      for (final FeedSource source in _feeds)
        source.id: const _SourceStats(articleCount: 0, unreadCount: 0),
    };
    int totalUnreadCount = 0;
    for (final Article article in _articles) {
      final _SourceStats previous =
          stats[article.sourceId] ??
          const _SourceStats(articleCount: 0, unreadCount: 0);
      final int nextUnreadCount =
          previous.unreadCount + (article.isRead ? 0 : 1);
      stats[article.sourceId] = _SourceStats(
        articleCount: previous.articleCount + 1,
        unreadCount: nextUnreadCount,
      );
      if (!article.isRead) {
        totalUnreadCount += 1;
      }
    }
    _sourceStatsById = Map<String, _SourceStats>.unmodifiable(stats);
    _totalUnreadCount = totalUnreadCount;
    _visibleArticlesCacheKey = null;
    _visibleArticlesCache = const <Article>[];
  }

  String _visibleArticlesCacheSignature(ArticleFilter filter) {
    return '${filter.route.name}|${filter.bookmark.name}|'
        '${filter.source ?? ''}|${filter.selection ?? ''}|'
        '${filter.unread}|$_feedsVersion|$_articlesVersion';
  }

  FeedSource? feedForId(String? id) {
    if (id == null) {
      return null;
    }
    return _feedsById[id];
  }

  Article? articleForId(String? id) {
    if (id == null) {
      return null;
    }
    return _articlesById[id];
  }
}
