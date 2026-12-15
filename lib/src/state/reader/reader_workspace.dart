import '../../models/app_route.dart';
import '../../models/article.dart';
import '../../models/feed_source.dart';

import '../library/library_state.dart';

class ReaderWorkspace {
  ReaderWorkspace(
    this.library,
    this._changed,
    this._currentRoute, {
    void Function()? onPaneWidthChanged,
  }) : _paneWidthChanged = onPaneWidthChanged ?? _changed,
       _lastWorkspaceRoute = _currentRoute;
  final LibraryState library;
  final void Function() _changed;
  final void Function() _paneWidthChanged;
  AppRouteId _currentRoute;
  AppRouteId _lastWorkspaceRoute;
  BookmarkFilter _bookmarkFilter = BookmarkFilter.starred;
  String? _activeSourceId;
  String? _selectedArticleId;
  bool _showOnlyUnread = false;
  bool _compactReaderOpen = false;
  double _articleListPaneWidth = 360;
  AppRouteId get currentRoute => _currentRoute;
  BookmarkFilter get bookmarkFilter => _bookmarkFilter;
  String? get activeSourceId => _activeSourceId;
  String? get selectedArticleId => _selectedArticleId;
  bool get showOnlyUnread => _showOnlyUnread;
  bool get compactReaderOpen => _compactReaderOpen;
  double get articleListPaneWidth => _articleListPaneWidth;
  FeedSource? get activeSource => library.feedForId(_activeSourceId);
  Article? get selectedArticle => library.articleForId(_selectedArticleId);
  bool get shouldShowReadLaterDoneAction {
    final Article? article = selectedArticle;
    final bool readingFromBookmarks =
        _currentRoute == AppRouteId.bookmarks ||
        (_currentRoute == AppRouteId.readerDetail &&
            _lastWorkspaceRoute == AppRouteId.bookmarks);
    return readingFromBookmarks &&
        _bookmarkFilter == BookmarkFilter.savedForLater &&
        (article?.savedForLater ?? false);
  }

  bool get routeUsesReaderWorkspace {
    return _currentRoute == AppRouteId.allArticles ||
        _currentRoute == AppRouteId.bookmarks ||
        _currentRoute == AppRouteId.readerDetail;
  }

  ArticleFilter filterFor(AppRouteId route) => (
    route: route,
    bookmark: route == AppRouteId.bookmarks
        ? _bookmarkFilter
        : BookmarkFilter.starred,
    source: _activeSourceId,
    selection: route == AppRouteId.readerDetail ? _selectedArticleId : null,
    unread: _showOnlyUnread,
  );
  void start(AppRouteId route) {
    _currentRoute = _lastWorkspaceRoute = route;
    _activeSourceId = null;
  }

  void afterSubscriptionAdded({required String? sourceId, AppRouteId? route}) {
    _activeSourceId = sourceId;
    if (route != null) _currentRoute = route;
  }

  void selectFirstSource() {
    if (library.feeds.isNotEmpty) _activeSourceId = library.feeds.first.id;
  }

  void returnToWorkspace() {
    if (_currentRoute == AppRouteId.readerDetail &&
        (_lastWorkspaceRoute == AppRouteId.allArticles ||
            _lastWorkspaceRoute == AppRouteId.bookmarks)) {
      closeReaderRoute();
    }
  }

  void reconcile() {
    if (_activeSourceId != null && library.feedForId(_activeSourceId) == null) {
      _activeSourceId = null;
    }
    if (_selectedArticleId != null &&
        library.articleForId(_selectedArticleId) == null) {
      _selectedArticleId = null;
    }

    if (_currentRoute == AppRouteId.readerDetail &&
        _selectedArticleId == null &&
        (_lastWorkspaceRoute == AppRouteId.allArticles ||
            _lastWorkspaceRoute == AppRouteId.bookmarks)) {
      _currentRoute = _lastWorkspaceRoute;
      _compactReaderOpen = false;
    }
  }

  void openArticle(String id, {required bool openInReaderRoute}) {
    _selectedArticleId = id;
    if (openInReaderRoute) {
      _lastWorkspaceRoute = _currentRoute;
      _currentRoute = AppRouteId.readerDetail;
    }
    _compactReaderOpen = openInReaderRoute;
  }

  void setCurrentRoute(AppRouteId route) {
    if (route == AppRouteId.sources || route == AppRouteId.sourceDetail) {
      route = AppRouteId.allArticles;
    }
    _currentRoute = route;
    _compactReaderOpen = false;
    if (route == AppRouteId.allArticles || route == AppRouteId.bookmarks) {
      _activeSourceId = null;
      _lastWorkspaceRoute = route;
    }
    if (route == AppRouteId.bookmarks) {
      _selectedArticleId = null;
    }
    _changed();
  }

  void selectSource(FeedSource? source, {bool enterSourceDetail = false}) {
    _activeSourceId = source?.id;
    if (enterSourceDetail) {
      _currentRoute = AppRouteId.allArticles;
    }
    _compactReaderOpen = false;
    _selectedArticleId = null;
    _changed();
  }

  void clearSourceFilter() {
    _activeSourceId = null;
    _changed();
  }

  void selectBookmarkFilter(BookmarkFilter filter) {
    _bookmarkFilter = filter;
    if (_activeSourceId != null &&
        !library.bookmarkFilterHasSource(filter, _activeSourceId!)) {
      _activeSourceId = null;
    }
    _selectedArticleId = null;
    _changed();
  }

  void closeReaderRoute() {
    _compactReaderOpen = false;
    if (_currentRoute == AppRouteId.readerDetail) {
      _currentRoute = _lastWorkspaceRoute;
    }
    _changed();
  }

  void closeCompactReader() {
    closeReaderRoute();
  }

  Future<void> setShowOnlyUnread(bool value) async {
    _showOnlyUnread = value;
    _changed();
  }

  void setArticleListPaneWidth(double width) {
    _articleListPaneWidth = width.clamp(280, 520);
    _paneWidthChanged();
  }

  Future<void> navigateToHomeFromNotification() async {
    _currentRoute = AppRouteId.allArticles;
    _lastWorkspaceRoute = AppRouteId.allArticles;
    _activeSourceId = null;
    _selectedArticleId = null;
    _compactReaderOpen = false;
    _changed();
  }

  Future<void> navigateToSourceFromNotification(String sourceId) async {
    final FeedSource? source = library.feedForId(sourceId);
    if (source == null) {
      await navigateToHomeFromNotification();
      return;
    }
    _currentRoute = AppRouteId.allArticles;
    _lastWorkspaceRoute = AppRouteId.allArticles;
    _activeSourceId = source.id;
    _selectedArticleId = null;
    _compactReaderOpen = false;
    _changed();
  }

  Future<Article?> prepareArticleNotification(String articleId) async {
    final Article? article = library.articleForId(articleId);
    if (article == null) {
      await navigateToHomeFromNotification();
      return null;
    }
    _currentRoute = AppRouteId.allArticles;
    _lastWorkspaceRoute = AppRouteId.allArticles;
    final FeedSource? source = library.feedForId(article.sourceId);
    if (source != null) {
      _activeSourceId = source.id;
    }
    return article;
  }
}
