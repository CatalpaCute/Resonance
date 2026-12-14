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
  List<FeedSource> _feeds = const [];
  List<Article> _articles = [];
  List<Article>? _articleSnapshot;
  final _feedsById = <String, FeedSource>{};
  final _positions = <String, int>{};
  final _sourceStatsById = <String, _SourceStats>{};
  final _queries = <AppRouteId, _RouteArticles>{};
  int _totalUnreadCount = 0;
  Map<String, ArchivedSourceMeta> _archivedSources =
      <String, ArchivedSourceMeta>{};
  List<FeedSource> get feeds => _feeds;
  List<Article> get articles =>
      _articleSnapshot ??= List.unmodifiable(_articles);
  int get totalUnreadCount => _totalUnreadCount;

  void setArchivedSources(Map<String, ArchivedSourceMeta> sources) {
    _archivedSources = sources;
  }

  void applyRefresh(
    Map<String, FeedSource> sources,
    Map<String, Article> changes,
  ) {
    setFeeds([for (final feed in _feeds) sources[feed.id] ?? feed]);
    if (changes.isEmpty) return;
    final byId = {
      for (final article in _articles) article.id: article,
      ...changes,
    };
    _indexArticles(
      byId.values.toList()
        ..sort((a, b) => b.publishedAt.compareTo(a.publishedAt)),
    );
  }

  /// A flag transaction returns the entire latest row. A background refresh
  /// may have changed the source, timestamp or content at the same time.
  void applyArticle(Article updated) {
    final index = _positions[updated.id];
    if (index == null) return;
    final previous = _articles[index];
    _articles[index] = updated;
    _articleSnapshot = null;
    if (previous.sourceId != updated.sourceId ||
        previous.isRead != updated.isRead) {
      _count(previous, -1);
      _count(updated, 1);
    }
    _queries.removeWhere((_, query) {
      final included = _matches(updated, query.filter);
      if (included != _matches(previous, query.filter)) return true;
      if (!included) return false;
      if (previous.publishedAt != updated.publishedAt) return true;
      query.snapshot = null;
      return false;
    });
  }

  // Bound memory to the last filter of each route. Preserve the order across
  // flag edits and materialize an immutable snapshot only when requested.
  List<Article> visibleArticles(ArticleFilter filter) {
    var query = _queries[filter.route];
    if (query == null || query.filter != filter) {
      final indices = [
        for (var i = 0; i < _articles.length; i++)
          if (_matches(_articles[i], filter)) i,
      ];
      indices.sort(
        (a, b) => _articles[b].publishedAt.compareTo(_articles[a].publishedAt),
      );
      query = _RouteArticles(filter, indices);
      _queries[filter.route] = query;
    }
    return query.snapshot ??= List<Article>.unmodifiable(
      query.indices.map((i) => _articles[i]),
    );
  }

  bool _matches(Article article, ArticleFilter filter) {
    if (filter.unread && article.isRead) return false;
    if (filter.route == AppRouteId.readerDetail) {
      return article.id == filter.selection;
    }
    if (filter.source != null && article.sourceId != filter.source) {
      return false;
    }
    return switch (filter.route) {
      AppRouteId.allArticles ||
      AppRouteId.sources ||
      AppRouteId.sourceDetail => _feedsById[article.sourceId]?.enabled ?? true,
      AppRouteId.bookmarks =>
        filter.bookmark == BookmarkFilter.starred
            ? article.starred
            : article.savedForLater,
      _ => false,
    };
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

  void load(List<FeedSource> feeds, List<Article> articles) {
    setFeeds(feeds);
    _indexArticles(List.of(articles, growable: false));
  }

  void setFeeds(List<FeedSource> feeds) {
    if (feeds.length != _feeds.length ||
        feeds.any((feed) => _feedsById[feed.id]?.enabled != feed.enabled)) {
      _queries.clear();
    }
    _feeds = List.unmodifiable(feeds);
    _feedsById.clear();
    for (final feed in feeds) {
      _feedsById[feed.id] = feed;
    }
  }

  void _indexArticles(List<Article> articles) {
    _articles = articles;
    _articleSnapshot = null;
    _queries.clear();
    _positions.clear();
    _sourceStatsById.clear();
    _totalUnreadCount = 0;
    for (var index = 0; index < articles.length; index++) {
      final article = articles[index];
      _positions[article.id] = index;
      _count(article, 1);
    }
  }

  void _count(Article article, int delta) {
    final stats =
        _sourceStatsById[article.sourceId] ??
        const _SourceStats(articleCount: 0, unreadCount: 0);
    final unread = article.isRead ? 0 : delta;
    _totalUnreadCount += unread;
    _sourceStatsById[article.sourceId] = _SourceStats(
      articleCount: stats.articleCount + delta,
      unreadCount: stats.unreadCount + unread,
    );
  }

  FeedSource? feedForId(String? id) => _feedsById[id];

  Article? articleForId(String? id) {
    final index = _positions[id];
    return index == null ? null : _articles[index];
  }
}

class _RouteArticles {
  _RouteArticles(this.filter, this.indices);
  final ArticleFilter filter;
  final List<int> indices;
  List<Article>? snapshot;
}
