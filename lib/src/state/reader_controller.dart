import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:ui';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import '../localization/app_language.dart';
import '../localization/app_strings.dart';
import '../models/app_route.dart';
import '../models/article.dart';
import '../models/archived_source.dart';
import '../models/feed_refresh.dart';
import '../models/recommended_feed.dart';
import '../models/auto_refresh.dart';
import '../models/feed_source.dart';
import '../models/full_text_cache.dart';
import '../models/reader_settings.dart';
import '../models/reading_position.dart';
import '../models/user_profile.dart';
import '../services/auto_refresh_engine.dart';
import '../services/cloud_service_router.dart';
import '../services/full_text_extractor.dart';
import '../services/json_store.dart';
import '../services/official_cloud_service.dart';

import '../services/rss_service.dart';
import '../services/opml_service.dart';
import '../services/subscription_service.dart';

import 'library/library_state.dart';
import 'reader/reader_workspace.dart';
import 'settings/settings_coordinator.dart';

enum LibraryStartupState { loading, migrating, ready, recoveryRequired }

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
    notifyListeners,
    ReaderSettings.defaults.startupRoute,
  );
  late final _preferences = SettingsCoordinator(
    _store,
    () => isReady,
    notifyListeners,
  );
  LibraryStartupState _startupState = LibraryStartupState.loading;
  Future<void>? _initialization;
  String? _startupError;
  LibraryStartupState get startupState => _startupState;
  String? get startupError => _startupError;
  bool _isBusy = false;
  CurrentUserSession _currentUserSession = const CurrentUserSession.signedOut();
  UserProfile? _currentUser;
  String? _errorMessage;
  String? _statusMessage;
  final Set<String> _refreshingFeedIds = <String>{};
  Map<String, ArticleReadingPosition> _readingPositions =
      <String, ArticleReadingPosition>{};
  Set<String> _cachedFullTextIds = <String>{};
  final Map<String, CachedFullText> _loadedFullTexts =
      <String, CachedFullText>{};
  final Set<String> _activeFullTextIds = <String>{};
  final Set<String> _extractingFullTextIds = <String>{};
  final Map<String, String> _fullTextErrors = <String, String>{};
  bool _syncingPendingAccountState = false;
  Timer? _contentCloudSyncDebounceTimer;
  bool _contentCloudSyncPending = false;
  bool _syncingContentCloudAutoSync = false;
  bool _downloadingContentFromCloud = false;

  List<FeedSource> get feeds => _library.feeds;
  List<Article> get articles => _library.articles;
  ReaderSettings get settings => _preferences.value;
  AppRouteId get currentRoute => _workspace.currentRoute;
  BookmarkFilter get bookmarkFilter => _workspace.bookmarkFilter;
  String? get activeSourceId => _workspace.activeSourceId;
  String? get selectedArticleId => _workspace.selectedArticleId;
  bool get showOnlyUnread => _workspace.showOnlyUnread;
  bool get isReady => _startupState == LibraryStartupState.ready;
  bool get isBusy => _isBusy;
  bool get compactReaderOpen => _workspace.compactReaderOpen;
  double get articleListPaneWidth => _workspace.articleListPaneWidth;
  bool get isSignedIn => _currentUserSession.isSignedIn;
  UserProfile? get currentUser => _currentUser;
  String get currentIdentityCodeDisplay =>
      _currentUser?.identityCode ?? _currentUserSession.identityCode ?? '';
  String get currentUserDisplayName {
    final String displayName = _currentUser?.displayName.trim() ?? '';
    if (displayName.isNotEmpty) {
      return displayName;
    }
    return _strings.accountUnnamedUser;
  }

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
      _currentUser?.lastCloudSyncStatus ?? CloudSyncStatus.idle;
  DateTime? get currentCloudSyncAt => _currentUser?.lastCloudSyncAt;
  String? get currentCloudSyncMessage => _currentUser?.lastCloudSyncMessage;

  String? get errorMessage => _startupError ?? _errorMessage;
  String? get statusMessage => _statusMessage;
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

  List<Article> get visibleArticles =>
      _library.visibleArticles(_workspace.filterFor(currentRoute));
  List<Article> articlesForRoute(AppRouteId route) =>
      _library.articlesForRoute(_workspace.filterFor(route));
  Future<void> initialize() {
    final pending = _initialization;
    if (pending != null) return pending;
    if (isReady || _startupState == LibraryStartupState.migrating) {
      return Future.value();
    }
    _startupState = LibraryStartupState.loading;
    return _initialization = Future.microtask(_initialize).whenComplete(() {
      _initialization = null;
    });
  }

  Future<void> _initialize() async {
    _startupError = null;
    notifyListeners();
    try {
      final persisted = await _store.load(
        onMigration: () {
          _startupState = LibraryStartupState.migrating;
          notifyListeners();
        },
      );
      _library.setFeeds(persisted.feeds);
      _library.setArticles(persisted.articles);
      _preferences.value = persisted.settings;
      await _loadReadingState();
      await _loadUserState();
      _workspace.start(settings.startupRoute);
      await _store.finishStartup();
      _startupState = LibraryStartupState.ready;
    } catch (error) {
      _startupError = _strings.initializationFailed(error);
      try {
        await _store.enterRecovery();
      } catch (markerError) {
        _startupError = '$_startupError\n$markerError';
      }
      _startupState = LibraryStartupState.recoveryRequired;
    }
    notifyListeners();
    if (isReady) await _syncPendingAccountStateIfNeeded();
  }

  Future<Uint8List> exportRawLibrary() {
    if (_startupState != LibraryStartupState.recoveryRequired) {
      throw StateError('Library recovery is not active.');
    }
    return _store.exportRawLibrary();
  }

  Future<void> restoreLibraryBackup(Uint8List bytes) async {
    if (_startupState != LibraryStartupState.recoveryRequired) return;
    _startupState = LibraryStartupState.migrating;
    notifyListeners();
    try {
      await _store.restoreLibraryBackup(bytes);
    } catch (error) {
      _startupState = LibraryStartupState.recoveryRequired;
      notifyListeners();
      rethrow;
    }
    _startupState = LibraryStartupState.loading;
    await initialize();
  }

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
    _flushRefreshes();
    final PersistedReaderState persisted = await _store.load();
    _library.setFeeds(persisted.feeds);
    _library.setArticles(persisted.articles);
    _preferences.value = persisted.settings;
    await _loadReadingState();
    await _loadUserState();

    _workspace.reconcile();

    if (notify) {
      notifyListeners();
    }
  }

  Future<void> selectArticle(
    Article article, {
    required bool openInReaderRoute,
  }) async {
    if (!isReady) return;
    _workspace.openArticle(article.id, openInReaderRoute: openInReaderRoute);
    if (!article.isRead &&
        settings.markAsReadBehavior == MarkAsReadBehavior.onOpen) {
      await _updateArticle(article.id, readState: ArticleReadState.read);
    } else {
      notifyListeners();
    }
  }

  Future<void> markArticleAsRead(Article article) async {
    final Article? current = _library.articleForId(article.id);
    if (current == null || current.isRead) {
      return;
    }
    await _updateArticle(current.id, readState: ArticleReadState.read);
  }

  ArticleReadingPosition? readingPositionFor(String articleId) {
    return _readingPositions[articleId];
  }

  bool isViewingFullText(String articleId) {
    return _activeFullTextIds.contains(articleId) &&
        _loadedFullTexts.containsKey(articleId);
  }

  bool hasCachedFullText(String articleId) {
    return _cachedFullTextIds.contains(articleId) ||
        _loadedFullTexts.containsKey(articleId);
  }

  bool isExtractingFullText(String articleId) {
    return _extractingFullTextIds.contains(articleId);
  }

  String? fullTextErrorFor(String articleId) {
    return _fullTextErrors[articleId];
  }

  CachedFullText? activeFullTextFor(String articleId) {
    if (!_activeFullTextIds.contains(articleId)) {
      return null;
    }
    return _loadedFullTexts[articleId];
  }

  void useOriginalContentForArticle(String articleId) {
    final bool removedActive = _activeFullTextIds.remove(articleId);
    final bool removedError = _fullTextErrors.remove(articleId) != null;
    if (removedActive || removedError) {
      notifyListeners();
    }
  }

  void dismissFullTextError(String articleId) {
    if (_fullTextErrors.remove(articleId) != null) {
      notifyListeners();
    }
  }

  Future<void> toggleFullTextForArticle(Article article) async {
    if (isViewingFullText(article.id)) {
      useOriginalContentForArticle(article.id);
      return;
    }
    await extractFullTextForArticle(article);
  }

  Future<void> extractFullTextForArticle(
    Article article, {
    bool forceRefresh = false,
  }) async {
    final String articleId = article.id;
    if (!isReady ||
        _library.articleForId(articleId)?.url != article.url ||
        _extractingFullTextIds.contains(articleId)) {
      return;
    }

    _fullTextErrors.remove(articleId);

    if (!forceRefresh) {
      final CachedFullText? inMemory = _loadedFullTexts[articleId];
      if (inMemory != null) {
        _activeFullTextIds.add(articleId);
        notifyListeners();
        return;
      }
      if (_cachedFullTextIds.contains(articleId)) {
        final CachedFullText? stored = await _store.loadFullTextCache(
          articleId,
        );
        if (_library.articleForId(articleId)?.url != article.url) return;
        if (stored != null && stored.url == article.url.trim()) {
          _loadedFullTexts[articleId] = stored;
          _activeFullTextIds.add(articleId);
          notifyListeners();
          return;
        }
        _cachedFullTextIds.remove(articleId);
      }
    }

    if (article.url.trim().isEmpty) {
      _fullTextErrors[articleId] = _strings.fullTextMissingUrl;
      notifyListeners();
      return;
    }

    _extractingFullTextIds.add(articleId);
    notifyListeners();

    try {
      final ExtractedFullText extracted = await _fullTextExtractor
          .extractFromUrl(article.url);
      final CachedFullText entry = CachedFullText(
        articleId: articleId,
        url: article.url.trim(),
        contentHtml: extracted.contentHtml,
        contentText: extracted.contentText,
        fetchedAt: DateTime.now().toUtc(),
        title: extracted.title,
      );
      if (!await _store.saveFullTextCache(entry) ||
          _library.articleForId(articleId)?.url != article.url) {
        return;
      }
      _cachedFullTextIds.add(articleId);
      _loadedFullTexts[articleId] = entry;
      _activeFullTextIds.add(articleId);
      _statusMessage = _strings.fullTextLoadedStatus;
    } on Object {
      if (_library.articleForId(articleId)?.url == article.url) {
        _fullTextErrors[articleId] = _strings.fullTextExtractionFailed;
      }
    } finally {
      _extractingFullTextIds.remove(articleId);
      notifyListeners();
    }
  }

  Future<void> saveReadingPosition({
    required String articleId,
    required double scrollOffset,
    required double progressRatio,
  }) async {
    if (!isReady || _library.articleForId(articleId) == null) {
      return;
    }
    final double normalizedOffset = scrollOffset.isFinite && scrollOffset > 0
        ? scrollOffset
        : 0;
    final double normalizedRatio = progressRatio.isFinite
        ? progressRatio.clamp(0.0, 1.0).toDouble()
        : 0;
    final ArticleReadingPosition candidate = ArticleReadingPosition(
      articleId: articleId,
      scrollOffset: normalizedOffset,
      progressRatio: normalizedRatio,
      updatedAt: DateTime.now().toUtc(),
    );
    if (!candidate.isMeaningful) {
      if (_readingPositions.remove(articleId) != null) {
        await _store.updateReadingPosition(candidate);
      }
      return;
    }
    final ArticleReadingPosition? existing = _readingPositions[articleId];
    if (existing != null &&
        (existing.scrollOffset - candidate.scrollOffset).abs() < 6 &&
        (existing.progressRatio - candidate.progressRatio).abs() < 0.005) {
      return;
    }
    _readingPositions[articleId] = candidate;
    if (_readingPositions.length > 500) {
      final List<ArticleReadingPosition> sorted =
          _readingPositions.values.toList(growable: false)..sort(
            (ArticleReadingPosition first, ArticleReadingPosition second) =>
                second.updatedAt.compareTo(first.updatedAt),
          );
      _readingPositions = <String, ArticleReadingPosition>{
        for (final ArticleReadingPosition item in sorted.take(500))
          item.articleId: item,
      };
    }
    await _store.updateReadingPosition(candidate);
  }

  void closeReaderRoute() => _workspace.closeReaderRoute();

  void closeCompactReader() => _workspace.closeCompactReader();

  Future<void> toggleReadState(Article article) async {
    await _updateArticle(
      article.id,
      readState: article.isRead
          ? ArticleReadState.unread
          : ArticleReadState.read,
    );
  }

  Future<void> toggleStarred(Article article) =>
      _updateArticle(article.id, starred: !article.starred);

  Future<void> toggleSavedForLater(Article article) =>
      _updateArticle(article.id, savedForLater: !article.savedForLater);

  Future<void> completeReadLaterArticle(Article article) async {
    if (article.savedForLater) {
      await _updateArticle(article.id, savedForLater: false);
    }
  }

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
      _cancelContentAutoSync();
      return;
    }
    _triggerContentAutoSyncIfPossible();
  }

  Future<void> setCloudAutoSyncEnabled(bool value) async {
    await _preferences.setCloudAutoSyncEnabled(value);
    if (!value) {
      _cancelContentAutoSync();
      return;
    }
    _triggerContentAutoSyncIfPossible();
  }

  Future<void> setCloudContentModeSelection(CloudContentMode mode) async {
    await _preferences.setCloudContentModeSelection(mode);
    _triggerContentAutoSyncIfPossible();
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
    _triggerPendingAccountSyncIfPossible();
    _triggerContentAutoSyncIfPossible();
  }

  Future<void> setAdvancedCloudModeEnabled(bool value) async {
    await _preferences.setAdvancedCloudModeEnabled(value);
    _triggerPendingAccountSyncIfPossible();
  }

  Future<void> setAppLanguageMode(AppLanguageMode mode) =>
      _preferences.setAppLanguageMode(mode);

  Future<void> generateIdentityAndSignIn() async {
    if (!_canCreateIdentityCode()) {
      return;
    }

    await _runUserBusyTask(() async {
      final String initialUserName = _defaultCloudUserName;
      CloudCreateUserResult? createdUser;
      String? offlineCandidateIdentityCode;

      for (int attempt = 0; attempt < 20; attempt += 1) {
        final String identityCode = generateIdentityCode();
        final UserProfile? localProfile = await _store.loadUserProfile(
          identityCode,
        );
        if (localProfile != null) {
          continue;
        }
        try {
          createdUser = await _identitySyncService.createUser(
            identityCode,
            initialUserName,
          );
          break;
        } on CloudServiceException catch (error) {
          if (error.kind == CloudServiceErrorKind.conflict) {
            continue;
          }
          if (_canFallbackToOfflineCreate(error)) {
            offlineCandidateIdentityCode = identityCode;
            break;
          }
          rethrow;
        }
      }

      if (createdUser == null) {
        final UserProfile offlineProfile = await _createOfflinePendingUser(
          identityCode: offlineCandidateIdentityCode ?? generateIdentityCode(),
          initialUserName: initialUserName,
        );
        await _activateUserSession(
          offlineProfile,
          statusMessage: _accountGeneratedOfflinePendingMessage,
        );
        return;
      }

      final UserProfile profile = await _upsertCloudUserProfile(
        identityCode: createdUser.identityCode,
        userName: createdUser.userName,
        syncStatus: CloudSyncStatus.synced,
        syncMessage: _accountRegistrationCompletedMessage,
      );
      await _activateUserSession(
        profile,
        statusMessage: _accountGeneratedAndSignedInMessage,
      );
    });
  }

  Future<void> signInWithIdentityCode(String rawCode) async {
    final String identityCode = rawCode.trim();
    if (!isValidIdentityCode(identityCode)) {
      _errorMessage = _strings.accountIdentityCodeInvalid;
      notifyListeners();
      return;
    }

    if (!_ensureIdentitySyncConfigured()) {
      return;
    }

    await _runUserBusyTask(() async {
      final CloudUserLookupResult result = await _identitySyncService.getUser(
        identityCode,
      );
      if (!result.exists) {
        _errorMessage = _identityCodeNotFoundMessage;
        return;
      }

      final UserProfile profile = await _upsertCloudUserProfile(
        identityCode: identityCode,
        userName: result.userName ?? _defaultCloudUserName,
        syncStatus: CloudSyncStatus.synced,
        syncMessage: _accountLoginLoadedMessage,
      );
      await _activateUserSession(
        profile,
        statusMessage: _accountSignedInMessage,
      );
    });
  }

  Future<void> signOutUser() async {
    if (!isReady) return;
    _errorMessage = null;
    try {
      _cancelContentAutoSync(resetPending: true);
      _currentUserSession = const CurrentUserSession.signedOut();
      _currentUser = null;
      await _store.clearCurrentUserSession();
      _statusMessage = _strings.accountSignedOut;
    } catch (error) {
      _errorMessage = '$error';
    }
    notifyListeners();
  }

  Future<void> updateUserDisplayName(String value) async {
    final UserProfile? profile = _currentUser;
    if (profile == null) {
      return;
    }
    if (!_ensureIdentitySyncConfigured()) {
      return;
    }

    await _runUserBusyTask(() async {
      final String normalizedUserName = _normalizeCloudUserName(value);
      UserProfile nextProfile = profile.copyWith(
        displayName: normalizedUserName,
        updatedAt: DateTime.now(),
      );
      await _store.saveUserProfile(nextProfile);
      _currentUser = nextProfile;
      notifyListeners();

      try {
        await _identitySyncService.updateUser(
          profile.identityCode,
          normalizedUserName,
        );
        nextProfile = await _persistUserProfile(
          nextProfile.copyWith(
            lastCloudSyncAt: DateTime.now(),
            lastCloudSyncStatus: CloudSyncStatus.synced,
            lastCloudSyncMessage: _accountDisplayNameUpdatedMessage,
            pendingCloudCreate: false,
            pendingCloudProfileSync: false,
          ),
        );
        _currentUser = nextProfile;
        _statusMessage = _accountDisplayNameUpdatedMessage;
      } on CloudServiceException catch (error) {
        nextProfile = await _persistUserProfile(
          nextProfile.copyWith(
            lastCloudSyncStatus: CloudSyncStatus.failed,
            lastCloudSyncMessage: _accountUserNameSyncFailedMessage,
            pendingCloudProfileSync: true,
          ),
        );
        _currentUser = nextProfile;
        _errorMessage = _cloudOperationMessage(
          error,
          fallback: _accountUserNameSyncFailedMessage,
        );
      }
    });
  }

  /// 设计意图：
  /// 账号资料自动补传只挂在“重新回到前台”这个自然事件上，
  /// 不做后台低频轮询，避免长期驻留重试。
  Future<void> handleAppResumed() async {
    if (!isReady) return;
    await _syncPendingAccountStateIfNeeded();
    _triggerContentAutoSyncIfPossible(immediate: true);
  }

  Future<void> pickAndSaveUserAvatar() async {
    if (!isReady) return;
    final UserProfile? profile = _currentUser;
    if (profile == null) {
      return;
    }
    if (kIsWeb) {
      _errorMessage = _strings.accountAvatarUnsupported;
      notifyListeners();
      return;
    }

    _errorMessage = null;
    try {
      final XFile? pickedFile = await openFile(
        acceptedTypeGroups: <XTypeGroup>[
          const XTypeGroup(
            label: 'images',
            extensions: <String>['jpg', 'jpeg', 'png', 'webp', 'bmp', 'gif'],
          ),
        ],
      );
      if (pickedFile == null) {
        return;
      }

      final Uint8List avatarBytes = _buildCenteredSquareAvatar(
        await pickedFile.readAsBytes(),
      );
      final String avatarPath = await _store.saveUserAvatar(
        profile.identityCode,
        avatarBytes,
      );
      final UserProfile nextProfile = await _persistUserProfile(
        profile.copyWith(
          avatarPath: avatarPath,
          updatedAt: DateTime.now(),
          pendingCloudAvatarSync: true,
          lastCloudSyncStatus: CloudSyncStatus.failed,
          lastCloudSyncMessage: _accountAvatarPendingSyncMessage,
        ),
      );
      _currentUser = nextProfile;
      _statusMessage = _strings.accountAvatarUpdated;
      _triggerPendingAccountSyncIfPossible();
    } on FormatException catch (_) {
      _errorMessage = _strings.accountAvatarUnsupported;
    } catch (error) {
      _errorMessage = '$error';
    }
    notifyListeners();
  }

  Future<void> uploadCurrentUserToCloud() async {
    final UserProfile? profile = _currentUser;
    if (profile == null) {
      return;
    }
    if (!cloudServiceEnabled) {
      return;
    }
    if (!_ensureContentSyncConfigured()) {
      return;
    }

    await _runUserBusyTask(() async {
      await _uploadCurrentContentToCloud(
        profile,
        includeAvatar: true,
        syncIdentityIfNeeded: usesPrivateIdentityCloud,
      );
      _currentUser = await _persistUserProfile(
        profile.copyWith(
          lastCloudSyncAt: DateTime.now(),
          lastCloudSyncStatus: CloudSyncStatus.synced,
          lastCloudSyncMessage: _cloudUploadCompletedMessage,
          pendingCloudCreate: false,
          pendingCloudProfileSync: false,
          pendingCloudAvatarSync: false,
          updatedAt: DateTime.now(),
        ),
      );
      _contentCloudSyncPending = false;
      _statusMessage = _cloudUploadCompletedMessage;
    }, onCloudErrorFallback: _cloudUploadFailedMessage);
  }

  Future<void> uploadCurrentUserToOfficialCloud() {
    return uploadCurrentUserToCloud();
  }

  Future<void> downloadCurrentUserFromCloud() async {
    final UserProfile? profile = _currentUser;
    if (profile == null) {
      return;
    }
    if (!cloudServiceEnabled) {
      return;
    }
    if (!_ensureContentSyncConfigured()) {
      return;
    }

    await _runUserBusyTask(() async {
      _downloadingContentFromCloud = true;
      CloudUserLookupResult? identityResult;
      if (usesPrivateIdentityCloud) {
        identityResult = await _identitySyncService.getUser(
          profile.identityCode,
        );
        if (!identityResult.exists) {
          throw const CloudServiceException(CloudServiceErrorKind.notFound);
        }
      }
      final Map<String, dynamic> feedsPayload = await _contentSyncService
          .downloadFeeds(profile.identityCode);
      final Map<String, dynamic> articlesPayload = await _contentSyncService
          .downloadArticles(profile.identityCode);
      final Uint8List? avatarBytes = await _contentSyncService.downloadAvatar(
        profile.identityCode,
      );

      final List<FeedSource> downloadedFeeds = _decodeCloudFeedsPayload(
        feedsPayload,
      );
      final List<Article> downloadedArticles = _decodeCloudArticlesPayload(
        articlesPayload,
      );
      final UserProfile refreshedProfile =
          await _buildProfileWithDownloadedAvatar(profile, avatarBytes);

      await _store.replaceLibrary(
        feeds: downloadedFeeds,
        articles: downloadedArticles,
      );
      await reloadPersistedState(notify: false);
      notifyListeners();
      _currentUser = await _persistUserProfile(
        refreshedProfile.copyWith(
          displayName: identityResult?.userName == null
              ? refreshedProfile.displayName
              : _normalizeCloudUserName(identityResult!.userName!),
          lastCloudSyncAt: DateTime.now(),
          lastCloudSyncStatus: CloudSyncStatus.synced,
          lastCloudSyncMessage: _cloudDownloadCompletedMessage,
          pendingCloudCreate: false,
          pendingCloudProfileSync: false,
          pendingCloudAvatarSync: false,
          updatedAt: DateTime.now(),
        ),
      );
      _contentCloudSyncPending = false;
      _statusMessage = _cloudDownloadCompletedMessage;
    }, onCloudErrorFallback: _cloudDownloadFailedMessage);
    _downloadingContentFromCloud = false;
  }

  Future<void> downloadCurrentUserFromOfficialCloud() {
    return downloadCurrentUserFromCloud();
  }

  void setArticleListPaneWidth(double width) =>
      _workspace.setArticleListPaneWidth(width);

  Future<List<FeedDiscoveryCandidate>> discoverFeeds(String url) =>
      _rssService.discoverFeeds(url);

  bool get isFirstLaunchEmptyLibrary =>
      isReady && feeds.isEmpty && articles.isEmpty;

  bool isFeedUrlSubscribed(String url) {
    try {
      final key = SubscriptionService.normalizeInput(url);
      return feeds.any((feed) => OpmlService.existingUrlKey(feed.url) == key);
    } on FormatException {
      return false;
    }
  }

  Future<int> importOpmlEntries(List<OpmlEntry> entries) async {
    if (_isBusy || !isReady || entries.isEmpty) return 0;
    int imported = 0;
    await _runBusy(_strings.opmlImport, () async {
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
        await _reloadSchedule();
        _markContentChangedForAutoSync();
      }
      _statusMessage = _strings.opmlImported(imported);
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
    if (!isReady || _isBusy) return false;
    bool added = false;
    await _runBusy(_strings.addingSubscription, () async {
      if (candidate.url.trim().isEmpty) {
        throw FormatException(_strings.enterFeedAddress);
      }
      final result = await _subscriptions.addSubscriptions([
        candidate,
      ], fetchPolicy: InitialFetchPolicy.immediate);
      if (result.failures.isNotEmpty) throw result.failures.values.first;
      if (result.added.isEmpty) {
        _errorMessage = _strings.duplicateFeedAddress;
        return;
      }
      final source = result.added.single;
      await reloadPersistedState(notify: false);
      _workspace.afterSubscriptionAdded(
        sourceId: openReader ? null : source.id,
        route: openReader
            ? AppRouteId.allArticles
            : AppRouteId.discoverAddSource,
      );
      _markContentChangedForAutoSync();
      _statusMessage = _strings.addedFeed(source.title);
      added = true;
    });
    return added;
  }

  Future<int> addRecommendedFeeds(
    List<RecommendedFeed> picks, {
    bool navigateToReading = true,
  }) async {
    if (!isReady || _isBusy || picks.isEmpty) return 0;
    var added = 0;
    await _runBusy(_strings.addingRecommendedFeeds(picks.length), () async {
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
          _errorMessage = _strings.addedRecommendedFeedsFailed;
        } else {
          _statusMessage = _strings.recommendedFeedsAlreadySubscribed;
        }
        return;
      }
      await reloadPersistedState(notify: false);
      _workspace.afterSubscriptionAdded(
        sourceId: null,
        route: navigateToReading ? AppRouteId.allArticles : null,
      );
      _markContentChangedForAutoSync();
      _statusMessage = result.failures.isEmpty
          ? _strings.addedRecommendedFeeds(added)
          : _strings.addedRecommendedFeedsPartial(
              added,
              result.failures.length,
            );
    });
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
    if (!isReady || _isBusy) return;
    await _runBusy(_strings.updatingSubscription, () async {
      final normalized = SubscriptionService.normalizeInput(url);
      if (feeds.any(
        (other) =>
            other.id != original.id &&
            OpmlService.existingUrlKey(other.url) == normalized,
      )) {
        _errorMessage = _strings.updatingFeedAddressInUse;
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
      await reloadPersistedState(notify: false);
      _markContentChangedForAutoSync();
      _statusMessage = _strings.updatedFeed(
        _library.feedForId(original.id)?.title ?? edited.title,
      );
    });
  }

  ({int totalCount, int bookmarkedCount}) articleRemovalStatsForSource(
    String sourceId,
  ) => _library.articleRemovalStatsForSource(sourceId);
  Future<void> removeFeed(
    String sourceId, {
    FeedRemovalPolicy policy = FeedRemovalPolicy.keepBookmarked,
  }) async {
    final FeedSource? source = _library.feedForId(sourceId);
    if (source == null) {
      return;
    }
    if (!isReady) return;
    final wasActive = _workspace.activeSourceId == sourceId;
    final retainedFromSource = await _store.deleteFeed(
      sourceId,
      policy: policy,
    );
    await reloadPersistedState(notify: false);
    if (wasActive) _workspace.selectFirstSource();
    _markContentChangedForAutoSync();
    _statusMessage = switch (policy) {
      FeedRemovalPolicy.keepBookmarked =>
        retainedFromSource > 0
            ? _strings.removedFeedKeepingBookmarked(
                source.title,
                retainedFromSource,
              )
            : _strings.removedFeed(source.title),
      FeedRemovalPolicy.keepAllArticles =>
        retainedFromSource > 0
            ? _strings.removedFeedKeepingHistory(
                source.title,
                retainedFromSource,
              )
            : _strings.removedFeed(source.title),
      FeedRemovalPolicy.deleteAll => _strings.removedFeedCompletely(
        source.title,
      ),
    };
    notifyListeners();
  }

  Future<void> moveFeed(int oldIndex, int newIndex) async {
    if (!isReady ||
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
    await reloadPersistedState();
    _markContentChangedForAutoSync();
  }

  RssCancellationToken? _manualRefreshToken;
  bool get canCancelManualRefresh =>
      _manualRefreshToken != null && !_manualRefreshToken!.isCancelled;

  void cancelManualRefresh() {
    _manualRefreshToken?.cancel();
    _statusMessage = _strings.refreshCancelled;
    notifyListeners();
  }

  Future<void> refreshAllFeeds() async {
    if (_isBusy || !isReady) return;
    final candidates = feeds.where((source) => source.enabled).toList();
    if (candidates.isEmpty) {
      _errorMessage = _strings.noRefreshableFeeds;
      notifyListeners();
      return;
    }
    await _refreshManual(candidates, all: true);
  }

  Future<void> refreshSource(String sourceId) async {
    final source = _library.feedForId(sourceId);
    if (_isBusy || !isReady || source == null) return;
    await _refreshManual([source], all: false);
  }

  Future<void> _refreshManual(
    List<FeedSource> candidates, {
    required bool all,
  }) async {
    final status = all
        ? _strings.refreshingAllFeeds
        : _strings.refreshingFeed(candidates.single.title);
    await _runBusy(status, () async {
      final token = RssCancellationToken();
      _manualRefreshToken = token;
      _refreshingFeedIds.addAll(candidates.map((source) => source.id));
      notifyListeners();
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
        _flushRefreshes();
        if (skipped) {
          await reloadPersistedState(notify: false);
        } else if (failures.isNotEmpty) {
          await _reloadSchedule();
        }
        if (token.isCancelled) {
          _statusMessage = _strings.refreshCancelled;
        } else if (all) {
          _statusMessage = _strings.refreshedAllFeeds(refreshedCount);
        } else {
          _statusMessage = refreshedCount > 0
              ? _strings.refreshedFeed(candidates.single.title)
              : _strings.refreshSkipped;
        }
        if (failures.isNotEmpty) _errorMessage = failures.take(5).join('\n');
      } finally {
        _manualRefreshToken = null;
        _refreshingFeedIds.clear();
        _flushRefreshes();
      }
    });
  }

  // Coalesce nearby commits while still surfacing fast feeds during a slow run.
  final Map<String, FeedSource> _pendingFeeds = {};
  final Map<String, Article> _pendingArticles = {};
  Timer? _refreshTimer;

  void _queueRefresh(RefreshCommit commit) {
    for (final feed in commit.updatedSources) {
      _pendingFeeds[feed.id] = feed;
    }
    for (final article in commit.changedArticles) {
      final previous =
          _pendingArticles[article.id] ?? _library.articleForId(article.id);
      if (previous != null && previous.url != article.url) {
        _loadedFullTexts.remove(article.id);
        _activeFullTextIds.remove(article.id);
        _cachedFullTextIds.remove(article.id);
        _fullTextErrors.remove(article.id);
      }
      _pendingArticles[article.id] = article;
    }
    _refreshTimer ??= Timer(const Duration(milliseconds: 100), _flushRefreshes);
  }

  void _flushRefreshes() {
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
      _markContentChangedForAutoSync();
    }
    _pendingFeeds.clear();
    _pendingArticles.clear();
    notifyListeners();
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
    if (!isReady || _isBusy) {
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
    _flushRefreshes();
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
        await reloadPersistedState(notify: false);
      } else {
        _library.setFeeds(state.feeds);
        _preferences.value = state.settings;
      }
      notifyListeners();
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
    _errorMessage = null;
    notifyListeners();
  }

  void clearStatus() {
    _statusMessage = null;
    notifyListeners();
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
    _readingPositions = await _store.loadReadingPositions();
    _library.setArchivedSources(await _store.loadArchivedSources());
    _cachedFullTextIds = await _store.loadCachedFullTextIds();
    _loadedFullTexts.removeWhere(
      (id, entry) =>
          !_cachedFullTextIds.contains(id) ||
          _library.articleForId(id)?.url.trim() != entry.url,
    );
    _activeFullTextIds.retainAll(_loadedFullTexts.keys);
    _fullTextErrors.removeWhere((id, _) => _library.articleForId(id) == null);
  }

  Future<void> _loadUserState() async {
    _currentUserSession = await _store.loadCurrentUserSession();
    final String? identityCode = _currentUserSession.identityCode;
    if (identityCode == null || identityCode.isEmpty) {
      _currentUser = null;
      return;
    }

    _currentUser =
        await _store.loadUserProfile(identityCode) ??
        await _createLocalUserProfile(identityCode);
  }

  Future<void> _updateArticle(
    String id, {
    ArticleReadState? readState,
    bool? starred,
    bool? savedForLater,
  }) async {
    if (!isReady) return;
    final updated = await _store.updateArticleFlags(
      id,
      readState: readState,
      starred: starred,
      savedForLater: savedForLater,
    );
    if (updated == null) {
      await reloadPersistedState();
      return;
    }
    _pendingArticles.remove(id);
    _library.applyArticle(updated);
    _markContentChangedForAutoSync();
    notifyListeners();
  }

  Future<void> _uploadCurrentContentToCloud(
    UserProfile profile, {
    required bool includeAvatar,
    required bool syncIdentityIfNeeded,
  }) async {
    if (syncIdentityIfNeeded) {
      final CloudUserLookupResult userLookup = await _identitySyncService
          .getUser(profile.identityCode);
      if (!userLookup.exists) {
        await _identitySyncService.createUser(
          profile.identityCode,
          _normalizeCloudUserName(profile.displayName),
        );
      } else {
        await _identitySyncService.updateUser(
          profile.identityCode,
          _normalizeCloudUserName(profile.displayName),
        );
      }
    }
    final snapshot = await _store.load();
    await _contentSyncService.uploadFeeds(
      profile.identityCode,
      buildCloudFeedsPayload(profile.identityCode, snapshot.feeds),
    );
    await _contentSyncService.uploadArticles(
      profile.identityCode,
      buildCloudArticlesPayload(profile.identityCode, snapshot.articles),
    );
    if (!includeAvatar || !profile.hasAvatar || profile.avatarPath == null) {
      return;
    }
    final File avatarFile = File(profile.avatarPath!);
    if (await avatarFile.exists()) {
      await _contentSyncService.uploadAvatar(
        profile.identityCode,
        await avatarFile.readAsBytes(),
        'image/jpeg',
      );
    }
  }

  void _markContentChangedForAutoSync() {
    _contentCloudSyncPending = true;
    _scheduleContentAutoSync();
  }

  void _triggerContentAutoSyncIfPossible({bool immediate = false}) {
    if (!_contentCloudSyncPending) {
      return;
    }
    _scheduleContentAutoSync(
      delay: immediate ? Duration.zero : _contentAutoSyncDebounceDuration,
    );
  }

  void _scheduleContentAutoSync({Duration? delay}) {
    if (!_shouldAutoSyncContent()) {
      return;
    }
    _contentCloudSyncDebounceTimer?.cancel();
    _contentCloudSyncDebounceTimer = Timer(
      delay ?? _contentAutoSyncDebounceDuration,
      () => unawaited(_runContentAutoSyncUpload()),
    );
  }

  void _cancelContentAutoSync({bool resetPending = false}) {
    _contentCloudSyncDebounceTimer?.cancel();
    _contentCloudSyncDebounceTimer = null;
    if (resetPending) {
      _contentCloudSyncPending = false;
    }
  }

  bool _shouldAutoSyncContent() {
    return isReady &&
        _contentCloudSyncPending &&
        !_downloadingContentFromCloud &&
        !_syncingContentCloudAutoSync &&
        !_syncingPendingAccountState &&
        _currentUser != null &&
        cloudServiceEnabled &&
        cloudAutoSyncEnabled &&
        _contentSyncService.isConfigured;
  }

  Future<void> _runContentAutoSyncUpload() async {
    _contentCloudSyncDebounceTimer = null;
    if (!_shouldAutoSyncContent()) {
      return;
    }
    if (_isBusy) {
      _scheduleContentAutoSync(delay: const Duration(seconds: 3));
      return;
    }

    final UserProfile? profile = _currentUser;
    if (profile == null) {
      return;
    }

    _syncingContentCloudAutoSync = true;
    try {
      await _uploadCurrentContentToCloud(
        profile,
        includeAvatar: false,
        syncIdentityIfNeeded: false,
      );
      _contentCloudSyncPending = false;
      _currentUser = await _persistUserProfile(
        profile.copyWith(
          lastCloudSyncAt: DateTime.now(),
          lastCloudSyncStatus: CloudSyncStatus.synced,
          lastCloudSyncMessage: _cloudContentAutoSyncCompletedMessage,
        ),
      );
      _statusMessage = _cloudContentAutoSyncCompletedMessage;
    } on CloudServiceException catch (error) {
      final UserProfile? latest = _currentUser;
      if (latest != null) {
        _currentUser = await _persistUserProfile(
          latest.copyWith(
            lastCloudSyncStatus: CloudSyncStatus.failed,
            lastCloudSyncMessage: _cloudOperationMessage(
              error,
              fallback: _cloudContentAutoSyncFailedMessage,
            ),
          ),
        );
      }
      _errorMessage = _cloudOperationMessage(
        error,
        fallback: _cloudContentAutoSyncFailedMessage,
      );
    } catch (error) {
      _errorMessage = '$error';
    } finally {
      _syncingContentCloudAutoSync = false;
      notifyListeners();
    }
  }

  Future<void> _activateUserSession(
    UserProfile profile, {
    required String statusMessage,
  }) async {
    _errorMessage = null;
    final CurrentUserSession session = CurrentUserSession(
      identityCode: profile.identityCode,
    );
    await _store.saveCurrentUserSession(session);
    _currentUserSession = session;
    _currentUser = profile;
    _statusMessage = statusMessage;
  }

  @override
  void dispose() {
    _manualRefreshToken?.cancel();
    _refreshTimer?.cancel();
    _cancelContentAutoSync();
    unawaited(_store.close());
    super.dispose();
  }

  Future<void> _runBusy(String status, Future<void> Function() action) async {
    if (!isReady) return;
    _errorMessage = null;
    _statusMessage = status;
    _isBusy = true;
    notifyListeners();
    try {
      await action();
    } catch (error) {
      _errorMessage = error.toString();
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  Future<void> _runUserBusyTask(
    Future<void> Function() action, {
    String? onCloudErrorFallback,
  }) async {
    if (!isReady) return;
    _errorMessage = null;
    _isBusy = true;
    notifyListeners();
    try {
      await action();
    } on CloudServiceException catch (error) {
      _errorMessage = _cloudOperationMessage(
        error,
        fallback: onCloudErrorFallback ?? _strings.accountCloudUnavailable,
      );
    } catch (error) {
      _errorMessage = '$error';
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  bool _canCreateIdentityCode() {
    if (_identitySyncService.isConfigured) {
      return true;
    }
    _errorMessage = _identityCloudUnavailableMessage;
    notifyListeners();
    return false;
  }

  bool _ensureIdentitySyncConfigured() {
    if (_identitySyncService.isConfigured) {
      return true;
    }
    _errorMessage = _identityCloudUnavailableMessage;
    notifyListeners();
    return false;
  }

  bool _ensureContentSyncConfigured() {
    if (_contentSyncService.isConfigured) {
      return true;
    }
    _errorMessage = _contentCloudUnavailableMessage;
    notifyListeners();
    return false;
  }

  Future<UserProfile> _createLocalUserProfile(String identityCode) async {
    final UserProfile profile = UserProfile.createEmpty(identityCode);
    await _store.saveUserProfile(profile);
    return profile;
  }

  Future<UserProfile> _createOfflinePendingUser({
    required String identityCode,
    required String initialUserName,
  }) async {
    final DateTime now = DateTime.now();
    final UserProfile profile = UserProfile.createEmpty(identityCode, now: now)
        .copyWith(
          displayName: _normalizeCloudUserName(initialUserName),
          updatedAt: now,
          lastCloudSyncStatus: CloudSyncStatus.failed,
          lastCloudSyncMessage: _accountCloudCreatePendingMessage,
          pendingCloudCreate: true,
        );
    return _persistUserProfile(profile);
  }

  Future<UserProfile> _persistUserProfile(UserProfile profile) async {
    await _store.saveUserProfile(profile);
    return profile;
  }

  Future<UserProfile> _upsertCloudUserProfile({
    required String identityCode,
    required String userName,
    required CloudSyncStatus syncStatus,
    required String syncMessage,
  }) async {
    final DateTime now = DateTime.now();
    final UserProfile baseProfile =
        await _store.loadUserProfile(identityCode) ??
        UserProfile.createEmpty(identityCode, now: now);
    final UserProfile nextProfile = baseProfile.copyWith(
      displayName: _normalizeCloudUserName(userName),
      updatedAt: now,
      lastCloudSyncAt: now,
      lastCloudSyncStatus: syncStatus,
      lastCloudSyncMessage: syncMessage,
      pendingCloudCreate: false,
      pendingCloudProfileSync: false,
    );
    return _persistUserProfile(nextProfile);
  }

  String get _defaultCloudUserName => _strings.accountUnnamedUser;

  String _normalizeCloudUserName(String rawValue) {
    final String trimmed = rawValue.trim();
    final String normalized = trimmed.isEmpty ? _defaultCloudUserName : trimmed;
    if (normalized.length <= 64) {
      return normalized;
    }
    return normalized.substring(0, 64);
  }

  String _localizedCloudText({
    required String zhHans,
    String? zhHant,
    required String en,
  }) {
    final Locale locale =
        settings.appLanguageMode.explicitLocale ??
        PlatformDispatcher.instance.locale;
    if (locale.languageCode == 'zh') {
      final bool traditional =
          locale.scriptCode == 'Hant' || locale.countryCode == 'TW';
      return traditional ? (zhHant ?? zhHans) : zhHans;
    }
    return en;
  }

  String get _identityCloudUnavailableMessage {
    if (usesPrivateIdentityCloud) {
      return _localizedCloudText(
        zhHans: '个人云服务器尚未配置。',
        zhHant: '個人雲伺服器尚未設定。',
        en: 'The personal cloud server is not configured yet.',
      );
    }
    return _strings.accountCloudUnavailable;
  }

  String get _contentCloudUnavailableMessage {
    if (usesPrivateContentCloud) {
      return _localizedCloudText(
        zhHans: '个人云服务器尚未配置。',
        zhHant: '個人雲伺服器尚未設定。',
        en: 'The personal cloud server is not configured yet.',
      );
    }
    return _strings.accountCloudUnavailable;
  }

  String get _cloudConnectionFailedMessage {
    if (usesPrivateIdentityCloud || usesPrivateContentCloud) {
      return _localizedCloudText(
        zhHans: '无法连接个人云服务器。',
        zhHant: '無法連線到個人雲伺服器。',
        en: 'The app could not connect to the personal cloud server.',
      );
    }
    return _strings.accountCloudConnectionFailed;
  }

  String get _identityCodeNotFoundMessage {
    if (usesPrivateIdentityCloud) {
      return _localizedCloudText(
        zhHans: '该身份代码不存在于个人云。',
        zhHant: '此身分代碼不存在於個人雲。',
        en: 'This identity code does not exist in the personal cloud.',
      );
    }
    return _strings.accountIdentityCodeNotFound;
  }

  String get _accountRegistrationCompletedMessage {
    if (usesPrivateIdentityCloud) {
      return _localizedCloudText(
        zhHans: '身份代码已注册到个人云。',
        zhHant: '身分代碼已註冊到個人雲。',
        en: 'The identity code has been registered with the personal cloud.',
      );
    }
    return _strings.accountCloudRegistrationCompleted;
  }

  String get _accountGeneratedAndSignedInMessage {
    if (usesPrivateIdentityCloud) {
      return _localizedCloudText(
        zhHans: '身份代码已创建并连接到个人云，当前身份已启用。',
        zhHant: '身分代碼已建立並連線到個人雲，目前身分已啟用。',
        en: 'The identity code was created in the personal cloud and is now active.',
      );
    }
    return _strings.accountGeneratedAndSignedInCloud;
  }

  String get _accountGeneratedOfflinePendingMessage {
    if (usesPrivateIdentityCloud) {
      return _localizedCloudText(
        zhHans: '身份代码已先保存在本地，恢复联网后会自动注册到个人云。',
        zhHant: '身分代碼已先儲存在本機，恢復連線後會自動註冊到個人雲。',
        en: 'The identity code was saved locally and will register with the personal cloud when the app is back online.',
      );
    }
    return _strings.accountGeneratedOfflinePending;
  }

  String get _accountLoginLoadedMessage {
    if (usesPrivateIdentityCloud) {
      return _localizedCloudText(
        zhHans: '已从个人云加载当前身份资料。',
        zhHant: '已從個人雲載入目前身分資料。',
        en: 'Loaded the current profile from the personal cloud.',
      );
    }
    return _strings.accountCloudLoginLoaded;
  }

  String get _accountSignedInMessage {
    if (usesPrivateIdentityCloud) {
      return _localizedCloudText(
        zhHans: '已通过个人云登录。',
        zhHant: '已透過個人雲登入。',
        en: 'Signed in through the personal cloud.',
      );
    }
    return _strings.accountSignedInCloud;
  }

  String get _accountDisplayNameUpdatedMessage {
    if (usesPrivateIdentityCloud) {
      return _localizedCloudText(
        zhHans: '用户名已更新并同步到个人云。',
        zhHant: '使用者名稱已更新並同步到個人雲。',
        en: 'The user name was updated and synced to the personal cloud.',
      );
    }
    return _strings.accountDisplayNameUpdatedCloud;
  }

  String get _accountUserNameSyncFailedMessage {
    if (usesPrivateIdentityCloud) {
      return _localizedCloudText(
        zhHans: '用户名已保存在本地，但同步到个人云失败了。',
        zhHant: '使用者名稱已儲存在本機，但同步到個人雲失敗了。',
        en: 'The user name was updated locally, but syncing it to the personal cloud failed.',
      );
    }
    return _strings.accountUserNameSyncFailed;
  }

  String get _accountAvatarPendingSyncMessage {
    if (usesPrivateContentCloud || usesPrivateIdentityCloud) {
      return _localizedCloudText(
        zhHans: '头像已更新，本地保存后会自动同步到个人云。',
        zhHant: '頭像已更新，本機儲存後會自動同步到個人雲。',
        en: 'The avatar was updated locally and will sync to the personal cloud automatically.',
      );
    }
    return _strings.accountAvatarPendingSync;
  }

  String get _accountCloudCreatePendingMessage {
    if (usesPrivateIdentityCloud) {
      return _localizedCloudText(
        zhHans: '该身份代码已保存在本地，恢复联网后会注册到个人云。',
        zhHant: '此身分代碼已儲存在本機，恢復連線後會註冊到個人雲。',
        en: 'This identity code was saved locally and will register with the personal cloud once the app is back online.',
      );
    }
    return _strings.accountCloudCreatePending;
  }

  String get _accountCloudAutoSyncPendingMessage {
    if (usesPrivateIdentityCloud || usesPrivateContentCloud) {
      return _localizedCloudText(
        zhHans: '个人云还有待同步的资料，应用恢复联网后会继续补传。',
        zhHant: '個人雲仍有待同步資料，應用恢復連線後會繼續補傳。',
        en: 'Some personal cloud data is still pending and will sync after the app is back online.',
      );
    }
    return _strings.accountCloudAutoSyncPending;
  }

  String get _accountCloudAutoSyncCompletedMessage {
    if (usesPrivateIdentityCloud || usesPrivateContentCloud) {
      return _localizedCloudText(
        zhHans: '应用恢复联网后，个人云资料已自动同步完成。',
        zhHant: '應用恢復連線後，個人雲資料已自動同步完成。',
        en: 'The app is back online and personal cloud data finished syncing automatically.',
      );
    }
    return _strings.accountCloudAutoSyncCompleted;
  }

  String get _cloudUploadCompletedMessage {
    if (usesPrivateContentCloud && usesPrivateIdentityCloud) {
      return _localizedCloudText(
        zhHans: '账号信息与内容已同步到个人云。',
        zhHant: '帳號資訊與內容已同步到個人雲。',
        en: 'Account details and content were synced to the personal cloud.',
      );
    }
    if (usesPrivateContentCloud) {
      return _localizedCloudText(
        zhHans: '订阅、文章和头像已同步到个人云。',
        zhHant: '訂閱、文章與頭像已同步到個人雲。',
        en: 'Subscriptions, articles, and avatar were synced to the personal cloud.',
      );
    }
    return _strings.accountCloudUploadCompleted;
  }

  String get _cloudContentAutoSyncCompletedMessage {
    if (usesPrivateContentCloud) {
      return _localizedCloudText(
        zhHans: '订阅和文章已自动同步到个人云。',
        zhHant: '訂閱和文章已自動同步到個人雲。',
        en: 'Subscriptions and articles were synced to the personal cloud automatically.',
      );
    }
    return _localizedCloudText(
      zhHans: '订阅和文章已自动同步到折纸云。',
      zhHant: '訂閱和文章已自動同步到摺紙雲。',
      en: 'Subscriptions and articles were synced to Origami Cloud automatically.',
    );
  }

  String get _cloudUploadFailedMessage {
    if (usesPrivateContentCloud) {
      return _localizedCloudText(
        zhHans: '上传到个人云失败了，本地数据没有被改动。',
        zhHant: '上傳到個人雲失敗了，本機資料沒有被改動。',
        en: 'Uploading to the personal cloud failed. Local data was left unchanged.',
      );
    }
    return _strings.accountCloudUploadFailed;
  }

  String get _cloudContentAutoSyncFailedMessage {
    if (usesPrivateContentCloud) {
      return _localizedCloudText(
        zhHans: '自动同步到个人云失败了，本地内容没有丢失。',
        zhHant: '自動同步到個人雲失敗了，本地內容沒有遺失。',
        en: 'Automatic sync to the personal cloud failed. Local content was kept.',
      );
    }
    return _localizedCloudText(
      zhHans: '自动同步到折纸云失败了，本地内容没有丢失。',
      zhHant: '自動同步到摺紙雲失敗了，本地內容沒有遺失。',
      en: 'Automatic sync to Origami Cloud failed. Local content was kept.',
    );
  }

  String get _cloudDownloadCompletedMessage {
    if (usesPrivateContentCloud && usesPrivateIdentityCloud) {
      return _localizedCloudText(
        zhHans: '账号信息与内容已从个人云下载到本机。',
        zhHant: '帳號資訊與內容已從個人雲下載到本機。',
        en: 'Account details and content were downloaded from the personal cloud.',
      );
    }
    if (usesPrivateContentCloud) {
      return _localizedCloudText(
        zhHans: '个人云中的订阅、文章和头像已下载到本机。',
        zhHant: '個人雲中的訂閱、文章與頭像已下載到本機。',
        en: 'Subscriptions, articles, and avatar were downloaded from the personal cloud.',
      );
    }
    return _strings.accountCloudDownloadCompleted;
  }

  String get _cloudDownloadFailedMessage {
    if (usesPrivateContentCloud) {
      return _localizedCloudText(
        zhHans: '从个人云下载失败了，本地数据没有被覆盖。',
        zhHant: '從個人雲下載失敗了，本機資料沒有被覆蓋。',
        en: 'Downloading from the personal cloud failed. Local data was not overwritten.',
      );
    }
    return _strings.accountCloudDownloadFailed;
  }

  String _cloudOperationMessage(
    CloudServiceException error, {
    required String fallback,
  }) {
    switch (error.kind) {
      case CloudServiceErrorKind.notConfigured:
        return usesPrivateIdentityCloud || usesPrivateContentCloud
            ? _contentCloudUnavailableMessage
            : _strings.accountCloudUnavailable;
      case CloudServiceErrorKind.network:
        return _cloudConnectionFailedMessage;
      case CloudServiceErrorKind.notFound:
        return _identityCodeNotFoundMessage;
      case CloudServiceErrorKind.conflict:
      case CloudServiceErrorKind.invalidResponse:
      case CloudServiceErrorKind.rejected:
        return fallback;
    }
  }

  bool _canFallbackToOfflineCreate(CloudServiceException error) {
    return error.kind == CloudServiceErrorKind.network;
  }

  bool _shouldAutoSyncPendingAccountState() {
    final UserProfile? profile = _currentUser;
    if (!isReady || profile == null || !profile.hasPendingAccountSync) {
      return false;
    }
    final bool needsIdentitySync =
        profile.pendingCloudCreate || profile.pendingCloudProfileSync;
    final bool needsContentSync = profile.pendingCloudAvatarSync;
    return (needsIdentitySync && _identitySyncService.isConfigured) ||
        (needsContentSync && _contentSyncService.isConfigured);
  }

  void _triggerPendingAccountSyncIfPossible() {
    if (!_shouldAutoSyncPendingAccountState()) {
      return;
    }
    unawaited(_syncPendingAccountStateIfNeeded());
  }

  Future<void> _syncPendingAccountStateIfNeeded() async {
    if (_syncingPendingAccountState || !_shouldAutoSyncPendingAccountState()) {
      return;
    }
    final UserProfile? currentProfile = _currentUser;
    if (currentProfile == null) {
      return;
    }

    _syncingPendingAccountState = true;
    try {
      UserProfile profile = currentProfile;
      final String normalizedUserName = _normalizeCloudUserName(
        profile.displayName,
      );

      if (profile.pendingCloudCreate && _identitySyncService.isConfigured) {
        try {
          await _identitySyncService.createUser(
            profile.identityCode,
            normalizedUserName,
          );
        } on CloudServiceException catch (error) {
          if (error.kind != CloudServiceErrorKind.conflict) {
            rethrow;
          }
        }
        profile = await _persistUserProfile(
          profile.copyWith(
            pendingCloudCreate: false,
            pendingCloudProfileSync: true,
            lastCloudSyncStatus: CloudSyncStatus.failed,
            lastCloudSyncMessage: _accountCloudCreatePendingMessage,
          ),
        );
      }

      if (profile.pendingCloudProfileSync &&
          _identitySyncService.isConfigured) {
        await _identitySyncService.updateUser(
          profile.identityCode,
          normalizedUserName,
        );
        profile = await _persistUserProfile(
          profile.copyWith(pendingCloudProfileSync: false),
        );
      }

      if (_contentSyncService.isConfigured &&
          profile.pendingCloudAvatarSync &&
          profile.hasAvatar &&
          profile.avatarPath != null) {
        final File avatarFile = File(profile.avatarPath!);
        if (await avatarFile.exists()) {
          await _contentSyncService.uploadAvatar(
            profile.identityCode,
            await avatarFile.readAsBytes(),
            'image/jpeg',
          );
        }
        profile = await _persistUserProfile(
          profile.copyWith(pendingCloudAvatarSync: false),
        );
      }

      final bool hasRemainingPending = profile.hasPendingAccountSync;
      profile = await _persistUserProfile(
        profile.copyWith(
          lastCloudSyncAt: DateTime.now(),
          lastCloudSyncStatus: hasRemainingPending
              ? CloudSyncStatus.failed
              : CloudSyncStatus.synced,
          lastCloudSyncMessage: hasRemainingPending
              ? _accountCloudAutoSyncPendingMessage
              : _accountCloudAutoSyncCompletedMessage,
        ),
      );
      _currentUser = profile;
    } on CloudServiceException catch (error) {
      final UserProfile? latest = _currentUser;
      if (latest != null) {
        _currentUser = await _persistUserProfile(
          latest.copyWith(
            lastCloudSyncStatus: CloudSyncStatus.failed,
            lastCloudSyncMessage: _cloudOperationMessage(
              error,
              fallback: _accountCloudAutoSyncPendingMessage,
            ),
          ),
        );
      }
    } finally {
      _syncingPendingAccountState = false;
      notifyListeners();
    }
  }

  List<FeedSource> _decodeCloudFeedsPayload(Map<String, dynamic> payload) {
    final Object? rawFeeds = payload['feeds'];
    if (rawFeeds is! List<dynamic>) {
      return <FeedSource>[];
    }
    return rawFeeds.whereType<Map<dynamic, dynamic>>().map((
      Map<dynamic, dynamic> json,
    ) {
      return FeedSource.fromJson(Map<String, dynamic>.from(json));
    }).toList();
  }

  List<Article> _decodeCloudArticlesPayload(Map<String, dynamic> payload) {
    final Object? rawArticles = payload['articles'];
    if (rawArticles is! List<dynamic>) {
      return <Article>[];
    }
    return rawArticles.whereType<Map<dynamic, dynamic>>().map((
        Map<dynamic, dynamic> json,
      ) {
        return Article.fromJson(Map<String, dynamic>.from(json));
      }).toList()
      ..sort((Article a, Article b) => b.publishedAt.compareTo(a.publishedAt));
  }

  Future<UserProfile> _buildProfileWithDownloadedAvatar(
    UserProfile profile,
    Uint8List? avatarBytes,
  ) async {
    if (avatarBytes == null) {
      await _store.deleteUserAvatar(profile.identityCode);
      return profile.copyWith(clearAvatarPath: true);
    }

    final Uint8List normalizedAvatar = _normalizeAvatarBytesAsJpg(avatarBytes);
    final String avatarPath = await _store.saveUserAvatar(
      profile.identityCode,
      normalizedAvatar,
    );
    return profile.copyWith(avatarPath: avatarPath);
  }

  Uint8List _buildCenteredSquareAvatar(Uint8List sourceBytes) {
    final img.Image? decoded = _decodeSupportedAvatarImage(sourceBytes);
    if (decoded == null) {
      throw FormatException(_strings.accountAvatarUnsupported);
    }

    final int squareSize = min(decoded.width, decoded.height);
    final int cropX = ((decoded.width - squareSize) / 2).round();
    final int cropY = ((decoded.height - squareSize) / 2).round();
    final img.Image cropped = img.copyCrop(
      decoded,
      x: cropX,
      y: cropY,
      width: squareSize,
      height: squareSize,
    );
    final img.Image resized = squareSize > 512
        ? img.copyResize(cropped, width: 512, height: 512)
        : cropped;
    return Uint8List.fromList(img.encodeJpg(resized, quality: 88));
  }

  Uint8List _normalizeAvatarBytesAsJpg(Uint8List sourceBytes) {
    final img.Image? decoded = _decodeSupportedAvatarImage(sourceBytes);
    if (decoded == null) {
      throw FormatException(_strings.accountAvatarUnsupported);
    }
    final img.Image resized = decoded.width > 512 || decoded.height > 512
        ? img.copyResize(
            decoded,
            width: decoded.width >= decoded.height ? 512 : null,
            height: decoded.height > decoded.width ? 512 : null,
          )
        : decoded;
    return Uint8List.fromList(img.encodeJpg(resized, quality: 88));
  }

  // Restrict decoding to JPEG, PNG, and WebP so Dart AOT can tree-shake the
  // remaining formats bundled in package:image.
  img.Image? _decodeSupportedAvatarImage(Uint8List bytes) {
    if (bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      return img.decodeJpg(bytes);
    }
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47 &&
        bytes[4] == 0x0D &&
        bytes[5] == 0x0A &&
        bytes[6] == 0x1A &&
        bytes[7] == 0x0A) {
      return img.decodePng(bytes);
    }
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return img.decodeWebP(bytes);
    }
    return null;
  }
}
