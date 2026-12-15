import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';

import '../localization/app_language.dart';
import '../localization/app_strings.dart';
import '../localization/cloud_messages.dart';
import '../models/app_route.dart';
import '../models/archived_source.dart';
import '../models/article.dart';
import '../models/auto_refresh.dart';
import '../models/feed_source.dart';
import '../models/full_text_cache.dart';
import '../models/reader_settings.dart';
import '../models/reading_position.dart';
import '../models/recommended_feed.dart';
import '../models/user_profile.dart';
import '../services/auto_refresh_engine.dart';
import '../services/cloud_service_router.dart';
import '../services/full_text_extractor.dart';
import '../services/json_store.dart';
import '../services/opml_service.dart';
import '../services/rss_service.dart';
import '../services/subscription_service.dart';
import 'account/account_coordinator.dart';
import 'account/cloud_sync_coordinator.dart';
import 'library/library_lifecycle.dart';
import 'library/library_state.dart';
import 'reader/full_text_coordinator.dart';
import 'reader/reader_workspace.dart';
import 'reader/reading_service.dart';
import 'reader_activity.dart';
import 'settings/settings_coordinator.dart';
import 'subscriptions/refresh_coordinator.dart';
import 'subscriptions/subscription_coordinator.dart';

export 'library/library_lifecycle.dart' show LibraryStartupState;

class ReaderController extends ChangeNotifier {
  ReaderController({
    required JsonStore store,
    required CloudServiceResolver cloudServiceResolver,
    required RssService rssService,
    FullTextExtractor? fullTextExtractor,
    Duration contentAutoSyncDebounceDuration = const Duration(seconds: 15),
  }) : _store = store,
       _cloudServiceResolver = cloudServiceResolver,
       _rssService = rssService,
       _fullTextExtractor = fullTextExtractor ?? FullTextExtractor(),
       _contentAutoSyncDebounceDuration = contentAutoSyncDebounceDuration;

  final JsonStore _store;
  final CloudServiceResolver _cloudServiceResolver;
  final RssService _rssService;
  final FullTextExtractor _fullTextExtractor;
  late final _subscriptions = SubscriptionService(_store, _rssService);
  final Duration _contentAutoSyncDebounceDuration;
  late final AutoRefreshEngine _autoRefreshEngine = AutoRefreshEngine(
    store: _store,
    rssService: _rssService,
  );

  AutoRefreshEngine get autoRefreshEngine => _autoRefreshEngine;

  final _library = LibraryState();
  late final _workspace = ReaderWorkspace(
    _library,
    _publish,
    ReaderSettings.defaults.startupRoute,
    onPaneWidthChanged: _publishPaneWidth,
  );
  late final _preferences = SettingsCoordinator(
    _store,
    () => isReady,
    _publish,
  );

  bool _disposed = false;
  late final _lifecycle = LibraryLifecycle(
    _store,
    changed: _publish,
    strings: () => _strings,
    restoreState: (persisted) async {
      await _applyPersistedState(persisted);
      _workspace.start(settings.startupRoute);
    },
    onReady: () => _account.syncPending(),
  );
  LibraryStartupState get startupState => _lifecycle.startupState;
  String? get startupError => _lifecycle.startupError;
  late final _account = AccountCoordinator(
    store: _store,
    activity: _activity,
    services: () => _cloudServices,
    messages: () => CloudMessages(settings),
  );
  late final _cloud = CloudSyncCoordinator(
    store: _store,
    account: _account,
    activity: _activity,
    reload: () => reloadPersistedState(notify: false),
    preferences: () => settings,
    debounceDuration: _contentAutoSyncDebounceDuration,
  );
  late final _activity = ReaderActivity(
    () => isReady,
    () => _strings,
    _publish,
  );
  late final _subscriptionActions = SubscriptionCoordinator(
    activity: _activity,
    store: _store,
    subscriptions: _subscriptions,
    library: _library,
    workspace: _workspace,
    rssService: _rssService,
    reload: () => reloadPersistedState(notify: false),
    contentChanged: _cloud.contentChanged,
  );
  late final _refresh = RefreshCoordinator(
    activity: _activity,
    store: _store,
    subscriptions: _subscriptions,
    library: _library,
    preferences: _preferences,
    engine: _autoRefreshEngine,
    reload: () => reloadPersistedState(notify: false),
    contentChanged: _cloud.contentChanged,
    invalidateFullText: _fullText.invalidate,
  );
  late final _reading = ReadingService(
    store: _store,
    articleForId: articleForId,
    ready: () => isReady,
    onCommitted: _articleCommitted,
  );
  late final _fullText = FullTextCoordinator(
    store: _store,
    extractor: _fullTextExtractor,
    articleForId: articleForId,
    ready: () => isReady,
    strings: () => _strings,
    onChanged: _publish,
    onStatus: (message) => _activity.status = message,
  );
  List<FeedSource> get feeds => _library.feeds;
  List<Article> get articles => _library.articles;
  ReaderSettings get settings => _preferences.value;
  AppRouteId get currentRoute => _workspace.currentRoute;
  BookmarkFilter get bookmarkFilter => _workspace.bookmarkFilter;
  String? get activeSourceId => _workspace.activeSourceId;
  String? get selectedArticleId => _workspace.selectedArticleId;
  bool get showOnlyUnread => _workspace.showOnlyUnread;
  bool get isReady => _lifecycle.isReady;
  bool get isBusy => _activity.busy;
  bool get compactReaderOpen => _workspace.compactReaderOpen;
  double get articleListPaneWidth => _workspace.articleListPaneWidth;
  bool get isSignedIn => _account.isSignedIn;
  UserProfile? get currentUser => _account.currentUser;
  String get currentIdentityCodeDisplay => _account.currentIdentityCodeDisplay;
  String get currentUserDisplayName => _account.currentUserDisplayName;
  CloudServiceBundle get _cloudServices =>
      _cloudServiceResolver.resolve(settings);
  IdentitySyncService get _identitySyncService =>
      _cloudServices.identityService;
  ContentSyncService get _contentSyncService => _cloudServices.contentService;

  bool get isOfficialCloudConfigured => _identitySyncService.isConfigured;
  bool get isIdentityCloudConfigured => _identitySyncService.isConfigured;
  String? get officialCloudBaseUrl => _identitySyncService.baseUrl;
  String? get officialCloudHost {
    final String? baseUrl = officialCloudBaseUrl;
    if (baseUrl == null || baseUrl.isEmpty) {
      return null;
    }
    return Uri.tryParse(baseUrl)?.host;
  }

  bool get isContentCloudConfigured => _contentSyncService.isConfigured;
  String? get contentCloudBaseUrl => _contentSyncService.baseUrl;
  String? get contentCloudHost {
    final String? baseUrl = contentCloudBaseUrl;
    if (baseUrl == null || baseUrl.isEmpty) {
      return null;
    }
    return Uri.tryParse(baseUrl)?.host;
  }

  bool get privateCloudEnabled => settings.privateCloudEnabled;
  bool get advancedCloudModeEnabled => settings.advancedCloudModeEnabled;
  CloudIdentityMode get cloudIdentityMode => settings.cloudIdentityMode;
  CloudContentMode get cloudContentMode => settings.cloudContentMode;
  PrivateCloudProtocol get privateCloudProtocol =>
      settings.privateCloudProtocol;
  bool get cloudServiceEnabled => settings.cloudServiceEnabled;
  bool get cloudAutoSyncEnabled => settings.cloudAutoSyncEnabled;
  String get privateCloudBaseUrl => settings.privateCloudBaseUrl;
  String get privateCloudUsername => settings.privateCloudUsername;
  String get privateCloudPassword => settings.privateCloudPassword;
  String get privateCloudBasePath => settings.privateCloudBasePath;
  bool get usesPrivateIdentityCloud =>
      settings.cloudIdentityMode == CloudIdentityMode.privateCloud;
  bool get usesPrivateContentCloud =>
      settings.cloudContentMode == CloudContentMode.privateCloud;

  CloudSyncStatus get currentCloudSyncStatus =>
      currentUser?.lastCloudSyncStatus ?? CloudSyncStatus.idle;
  DateTime? get currentCloudSyncAt => currentUser?.lastCloudSyncAt;
  String? get currentCloudSyncMessage => currentUser?.lastCloudSyncMessage;

  String? get errorMessage => startupError ?? _activity.error;
  String? get statusMessage => _activity.status;
  Locale? get appLocale => settings.appLanguageMode.explicitLocale;
  AppStrings get _strings => AppStrings.fromLanguageMode(
    settings.appLanguageMode,
    systemLocale: PlatformDispatcher.instance.locale,
  );

  FeedSource? get activeSource => _library.feedForId(_workspace.activeSourceId);
  Article? get selectedArticle =>
      _library.articleForId(_workspace.selectedArticleId);
  bool get shouldShowReadLaterDoneAction =>
      _workspace.shouldShowReadLaterDoneAction;
  bool get routeUsesReaderWorkspace => _workspace.routeUsesReaderWorkspace;
  Future<int> estimateCurrentUserContentSyncBytes() async {
    final String identityCode = currentIdentityCodeDisplay.trim();
    if (identityCode.isEmpty) {
      return 0;
    }
    return _store.estimateCurrentUserContentSyncBytes(identityCode);
  }

  int get totalUnreadCount => _library.totalUnreadCount;

  String get currentRouteTitle => _strings.routeTitle(
    _workspace.currentRoute,
    activeSourceTitle: activeSource?.title,
    selectedArticleTitle: selectedArticle?.title,
    bookmarkFilter: _workspace.bookmarkFilter,
  );

  String get startupSummary =>
      _strings.startupSummary(settings.startupHomeMode);

  List<Article> get visibleArticles => visibleArticlesForRoute(currentRoute);
  List<Article> articlesForRoute(AppRouteId route) =>
      List.of(visibleArticlesForRoute(route));

  List<Article> visibleArticlesForRoute(AppRouteId route) =>
      _library.visibleArticles(_workspace.filterFor(route));
  Future<void> initialize() => _lifecycle.initialize();

  Future<Uint8List> exportRawLibrary() => _lifecycle.exportRawLibrary();

  Future<void> restoreLibraryBackup(Uint8List bytes) =>
      _lifecycle.restoreLibraryBackup(bytes);

  void setCurrentRoute(AppRouteId route) => _workspace.setCurrentRoute(route);

  void selectSource(FeedSource? source, {bool enterSourceDetail = false}) =>
      _workspace.selectSource(source, enterSourceDetail: enterSourceDetail);

  void clearSourceFilter() => _workspace.clearSourceFilter();

  void selectBookmarkFilter(BookmarkFilter filter) =>
      _workspace.selectBookmarkFilter(filter);

  /// 设计意图：
  /// Android 后台 Worker 可能在独立 isolate 中已经把订阅和文章写回本地。
  /// 应用恢复到前台时，需要从持久化状态重新对账，而不是继续使用过期内存。
  Future<void> reloadPersistedState({bool notify = true}) async {
    if (!isReady) return;
    _refresh.flush();
    final PersistedReaderState persisted = await _store.load();
    await _applyPersistedState(persisted);
    _workspace.reconcile();
    if (notify) _publish();
  }

  Future<void> _applyPersistedState(PersistedReaderState persisted) async {
    _library.load(persisted.feeds, persisted.articles);
    _preferences.value = persisted.settings;
    await _loadReadingState();
    await _account.load();
  }

  Future<void> selectArticle(
    Article article, {
    required bool openInReaderRoute,
  }) async {
    if (!isReady) return;
    _workspace.openArticle(article.id, openInReaderRoute: openInReaderRoute);
    if (!article.isRead &&
        settings.markAsReadBehavior == MarkAsReadBehavior.onOpen) {
      await _reading.markOpened(article.id);
    } else {
      _publish();
    }
  }

  Future<void> markArticleAsRead(Article article) =>
      _reading.markArticleAsRead(article);

  ArticleReadingPosition? readingPositionFor(String articleId) =>
      _reading.readingPositionFor(articleId);

  bool isViewingFullText(String articleId) =>
      _fullText.isViewingFullText(articleId);

  bool hasCachedFullText(String articleId) =>
      _fullText.hasCachedFullText(articleId);

  bool isExtractingFullText(String articleId) =>
      _fullText.isExtractingFullText(articleId);

  String? fullTextErrorFor(String articleId) =>
      _fullText.fullTextErrorFor(articleId);

  CachedFullText? activeFullTextFor(String articleId) =>
      _fullText.activeFullTextFor(articleId);

  void useOriginalContentForArticle(String articleId) =>
      _fullText.useOriginalContentForArticle(articleId);

  void dismissFullTextError(String articleId) =>
      _fullText.dismissFullTextError(articleId);

  Future<void> toggleFullTextForArticle(Article article) =>
      _fullText.toggleFullTextForArticle(article);

  Future<void> extractFullTextForArticle(
    Article article, {
    bool forceRefresh = false,
  }) =>
      _fullText.extractFullTextForArticle(article, forceRefresh: forceRefresh);

  Future<void> saveReadingPosition({
    required String articleId,
    required double scrollOffset,
    required double progressRatio,
  }) => _reading.saveReadingPosition(
    articleId: articleId,
    scrollOffset: scrollOffset,
    progressRatio: progressRatio,
  );

  void closeReaderRoute() => _workspace.closeReaderRoute();

  void closeCompactReader() => _workspace.closeCompactReader();

  Future<void> toggleReadState(Article article) =>
      _reading.toggleReadState(article);

  Future<void> toggleStarred(Article article) =>
      _reading.toggleStarred(article);

  Future<void> toggleSavedForLater(Article article) =>
      _reading.toggleSavedForLater(article);

  Future<void> completeReadLaterArticle(Article article) =>
      _reading.completeReadLaterArticle(article);

  Future<void> setShowOnlyUnread(bool value) =>
      _workspace.setShowOnlyUnread(value);

  Future<void> setDesktopSidebarCollapsed(bool value) =>
      _preferences.setDesktopSidebarCollapsed(value);

  Future<void> setMobileSidebarMode(MobileSidebarMode mode) =>
      _preferences.setMobileSidebarMode(mode);

  Future<void> setMobileWorkspaceMode(MobileWorkspaceMode mode) async {
    await _preferences.setMobileWorkspaceMode(mode);
    if (mode == MobileWorkspaceMode.multiPane) _workspace.returnToWorkspace();
  }

  Future<void> setDesktopWorkspaceMode(DesktopWorkspaceMode mode) async {
    await _preferences.setDesktopWorkspaceMode(mode);
    if (mode == DesktopWorkspaceMode.threePane) _workspace.returnToWorkspace();
  }

  Future<void> setDesktopContentSurfaceMode(DesktopContentSurfaceMode mode) =>
      _preferences.setDesktopContentSurfaceMode(mode);

  Future<void> setAutoRefreshEnabled(bool value) =>
      _preferences.setAutoRefreshEnabled(value);

  Future<void> applyRefreshPreset(int? minutes) =>
      _preferences.applyRefreshPreset(minutes);

  Future<void> setAutoRefreshMode(AutoRefreshMode mode) =>
      _preferences.setAutoRefreshMode(mode);

  Future<void> setGlobalAutoRefreshIntervalMinutes(int minutes) =>
      _preferences.setGlobalAutoRefreshIntervalMinutes(minutes);

  Future<void> setSubscriptionNotificationMode(
    SubscriptionNotificationMode mode,
  ) => _preferences.setSubscriptionNotificationMode(mode);

  Future<void> dismissSourceFilterHint() =>
      _preferences.dismissSourceFilterHint();

  Future<void> setStartupHomeMode(StartupHomeMode mode) =>
      _preferences.setStartupHomeMode(mode);

  Future<void> setThemeId(String themeId) => _preferences.setThemeId(themeId);

  Future<void> setAppearanceMode(AppearanceMode mode) =>
      _preferences.setAppearanceMode(mode);

  Future<void> setArticleListDensity(ArticleListDensity density) =>
      _preferences.setArticleListDensity(density);

  Future<void> setArticleContentMode(ArticleContentMode mode) =>
      _preferences.setArticleContentMode(mode);

  Future<void> setMarkAsReadBehavior(MarkAsReadBehavior behavior) =>
      _preferences.setMarkAsReadBehavior(behavior);

  Future<void> setReaderFontSize(ReaderFontSize size) =>
      _preferences.setReaderFontSize(size);

  Future<void> setReaderLineHeight(ReaderLineHeight lineHeight) =>
      _preferences.setReaderLineHeight(lineHeight);

  Future<void> setReaderContentWidth(ReaderContentWidth width) =>
      _preferences.setReaderContentWidth(width);

  Future<void> setBlurEffectsEnabled(bool value) =>
      _preferences.setBlurEffectsEnabled(value);

  Future<void> setCloudServiceEnabled(bool value) async {
    await _preferences.setCloudServiceEnabled(value);
    if (!value) {
      _cloud.cancel();
      return;
    }
    _cloud.trigger();
  }

  Future<void> setCloudAutoSyncEnabled(bool value) async {
    await _preferences.setCloudAutoSyncEnabled(value);
    if (!value) {
      _cloud.cancel();
      return;
    }
    _cloud.trigger();
  }

  Future<void> setCloudContentModeSelection(CloudContentMode mode) async {
    await _preferences.setCloudContentModeSelection(mode);
    _cloud.trigger();
  }

  Future<void> setPrivateCloudProtocol(PrivateCloudProtocol protocol) =>
      _preferences.setPrivateCloudProtocol(protocol);

  Future<void> setPrivateCloudServerConfig({
    required String baseUrl,
    required String username,
    required String password,
    required String basePath,
  }) async {
    await _preferences.setPrivateCloudServerConfig(
      baseUrl: baseUrl,
      username: username,
      password: password,
      basePath: basePath,
    );
    _account.triggerPendingSync();
    _cloud.trigger();
  }

  Future<void> setAdvancedCloudModeEnabled(bool value) async {
    await _preferences.setAdvancedCloudModeEnabled(value);
    _account.triggerPendingSync();
  }

  Future<void> setAppLanguageMode(AppLanguageMode mode) =>
      _preferences.setAppLanguageMode(mode);

  Future<void> generateIdentityAndSignIn() =>
      _account.generateIdentityAndSignIn();

  Future<void> signInWithIdentityCode(String rawCode) =>
      _account.signInWithIdentityCode(rawCode);

  Future<void> signOutUser() async {
    if (!isReady) return;
    _cloud.cancel(resetPending: true);
    await _account.signOutUser();
  }

  Future<void> updateUserDisplayName(String value) =>
      _account.updateUserDisplayName(value);

  /// 设计意图：
  /// 账号资料自动补传只挂在“重新回到前台”这个自然事件上，
  /// 不做后台低频轮询，避免长期驻留重试。
  Future<void> handleAppResumed() async {
    if (!isReady) return;
    await _account.syncPending();
    _cloud.trigger(immediate: true);
  }

  Future<void> pickAndSaveUserAvatar() => _account.pickAndSaveUserAvatar();

  Future<void> uploadCurrentUserToCloud() => _cloud.uploadCurrentUserToCloud();

  Future<void> uploadCurrentUserToOfficialCloud() =>
      _cloud.uploadCurrentUserToOfficialCloud();

  Future<void> downloadCurrentUserFromCloud() =>
      _cloud.downloadCurrentUserFromCloud();

  Future<void> downloadCurrentUserFromOfficialCloud() =>
      _cloud.downloadCurrentUserFromOfficialCloud();

  void setArticleListPaneWidth(double width) =>
      _workspace.setArticleListPaneWidth(width);

  bool get isFirstLaunchEmptyLibrary =>
      _subscriptionActions.isFirstLaunchEmptyLibrary;
  Future<List<FeedDiscoveryCandidate>> discoverFeeds(String url) =>
      _subscriptionActions.discoverFeeds(url);

  bool isFeedUrlSubscribed(String url) =>
      _subscriptionActions.isFeedUrlSubscribed(url);

  Future<int> importOpmlEntries(List<OpmlEntry> entries) =>
      _subscriptionActions.importOpmlEntries(entries);

  Future<String> exportOpml() => _subscriptionActions.exportOpml();

  Future<void> addFeed({
    required String url,
    String? title,
    bool autoRefreshEnabled = false,
    bool notificationEnabled = false,
    int autoRefreshIntervalMinutes = kDefaultAutoRefreshIntervalMinutes,
  }) => _subscriptionActions.addFeed(
    url: url,
    title: title,
    autoRefreshEnabled: autoRefreshEnabled,
    notificationEnabled: notificationEnabled,
    autoRefreshIntervalMinutes: autoRefreshIntervalMinutes,
  );

  Future<bool> quickAddFeedFromOnboarding({
    required String url,
    String? title,
  }) => _subscriptionActions.quickAddFeedFromOnboarding(url: url, title: title);

  Future<int> addRecommendedFeeds(
    List<RecommendedFeed> picks, {
    bool navigateToReading = true,
  }) => _subscriptionActions.addRecommendedFeeds(
    picks,
    navigateToReading: navigateToReading,
  );

  Future<void> updateFeed({
    required FeedSource original,
    required String url,
    required String title,
    required bool autoRefreshEnabled,
    required bool notificationEnabled,
    required int autoRefreshIntervalMinutes,
  }) => _subscriptionActions.updateFeed(
    original: original,
    url: url,
    title: title,
    autoRefreshEnabled: autoRefreshEnabled,
    notificationEnabled: notificationEnabled,
    autoRefreshIntervalMinutes: autoRefreshIntervalMinutes,
  );

  Future<void> removeFeed(
    String sourceId, {
    FeedRemovalPolicy policy = FeedRemovalPolicy.keepBookmarked,
  }) => _subscriptionActions.removeFeed(sourceId, policy: policy);

  Future<void> moveFeed(int oldIndex, int newIndex) =>
      _subscriptionActions.moveFeed(oldIndex, newIndex);

  ({int totalCount, int bookmarkedCount}) articleRemovalStatsForSource(
    String sourceId,
  ) => _library.articleRemovalStatsForSource(sourceId);
  bool get canCancelManualRefresh => _refresh.canCancelManualRefresh;
  void cancelManualRefresh() => _refresh.cancelManualRefresh();

  Future<void> refreshAllFeeds() => _refresh.refreshAllFeeds();

  Future<void> refreshSource(String sourceId) =>
      _refresh.refreshSource(sourceId);

  DateTime? nextAutoRefreshAt({DateTime? now}) =>
      _refresh.nextAutoRefreshAt(now: now);

  List<FeedSource> dueAutoRefreshFeeds({DateTime? now}) =>
      _refresh.dueAutoRefreshFeeds(now: now);

  Future<AutoRefreshRunResult> refreshDueAutoRefreshFeeds({DateTime? now}) =>
      _refresh.refreshDueAutoRefreshFeeds(now: now);

  bool isFeedRefreshing(String sourceId) => _refresh.isFeedRefreshing(sourceId);

  bool isFeedEffectivelyAutoRefreshEnabled(FeedSource source) =>
      _refresh.isFeedEffectivelyAutoRefreshEnabled(source);

  bool isFeedNotificationConfigurable(FeedSource source) =>
      _refresh.isFeedNotificationConfigurable(source);

  bool isFeedEffectivelyNotificationEnabled(FeedSource source) =>
      _refresh.isFeedEffectivelyNotificationEnabled(source);

  int effectiveAutoRefreshIntervalMinutesForFeed(FeedSource source) =>
      _refresh.effectiveAutoRefreshIntervalMinutesForFeed(source);

  int unreadCountForSource(String? sourceId) =>
      _library.unreadCountForSource(sourceId);

  int articleCountForSource(String? sourceId) =>
      _library.articleCountForSource(sourceId);

  String sourceTitleForArticle(Article article) =>
      _library.sourceTitleForArticle(article) ?? _strings.unknownSource;
  Article? articleForId(String articleId) => _library.articleForId(articleId);

  FeedSource? feedForId(String feedId) => _library.feedForId(feedId);

  String? sourceIconForArticle(Article article) =>
      _library.sourceIconForArticle(article);

  DateTime? lastSyncedAtForSource(String? sourceId) =>
      _library.lastSyncedAtForSource(sourceId);

  void clearError() {
    _activity.error = null;
    _publish();
  }

  void clearStatus() {
    _activity.status = null;
    _publish();
  }

  Future<void> navigateToHomeFromNotification() =>
      _workspace.navigateToHomeFromNotification();

  Future<void> navigateToSourceFromNotification(String sourceId) =>
      _workspace.navigateToSourceFromNotification(sourceId);

  Future<void> navigateToArticleFromNotification(String articleId) async {
    final article = await _workspace.prepareArticleNotification(articleId);
    if (article == null) return;
    await selectArticle(article, openInReaderRoute: true);
  }

  Future<void> _loadReadingState() async {
    await _reading.load();
    _library.setArchivedSources(await _store.loadArchivedSources());
    await _fullText.load();
  }

  Future<void> _articleCommitted(Article? updated) async {
    if (updated == null) {
      await reloadPersistedState();
      return;
    }
    _refresh.discardPendingArticle(updated.id);
    if (articleForId(updated.id)?.url != updated.url) {
      _fullText.invalidate(updated.id);
    }
    _library.applyArticle(updated);
    _cloud.contentChanged();
    _publish();
  }

  // Platform listeners still observe every completed change.
  // Only dependencies read by ReaderApp should trigger a new MaterialApp.
  (LibraryStartupState, String?, String, AppearanceMode, Locale?)
  get _appState => (
    startupState,
    startupError,
    settings.themeId,
    settings.appearanceMode,
    appLocale,
  );
  late final _appChanges = ValueNotifier(_appState);
  Listenable get appChanges => _appChanges;

  // Width updates affect only the resizable workspaces. Keep notifying the
  // original controller listeners, including integrations outside ReaderHome.
  final _shellChanges = ValueNotifier<int>(0);
  Listenable get shellChanges => _shellChanges;

  void _publishPaneWidth() {
    if (!_disposed) super.notifyListeners();
  }

  void _publish() {
    if (_disposed) return;
    _appChanges.value = _appState;
    _shellChanges.value++;
    super.notifyListeners();
  }

  @override
  void dispose() {
    _shellChanges.dispose();
    _appChanges.dispose();
    _disposed = true;
    _lifecycle.dispose();
    _refresh.dispose();
    _cloud.cancel();
    unawaited(_store.close());
    super.dispose();
  }
}
