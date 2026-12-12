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
import 'reader_activity.dart';
import 'subscriptions/subscription_coordinator.dart';
import 'subscriptions/refresh_coordinator.dart';
import 'reader/reader_workspace.dart';
import 'reader/reading_service.dart';
import 'reader/full_text_coordinator.dart';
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
  late final _activity = ReaderActivity(
    () => isReady,
    () => _strings,
    notifyListeners,
  );
  late final _subscriptionActions = SubscriptionCoordinator(
    activity: _activity,
    store: _store,
    subscriptions: _subscriptions,
    library: _library,
    workspace: _workspace,
    rssService: _rssService,
    reload: () => reloadPersistedState(notify: false),
    contentChanged: _markContentChangedForAutoSync,
  );
  late final _refresh = RefreshCoordinator(
    activity: _activity,
    store: _store,
    subscriptions: _subscriptions,
    library: _library,
    preferences: _preferences,
    engine: _autoRefreshEngine,
    reload: () => reloadPersistedState(notify: false),
    contentChanged: _markContentChangedForAutoSync,
    invalidateFullText: _fullText.invalidate,
  );
  CurrentUserSession _currentUserSession = const CurrentUserSession.signedOut();
  UserProfile? _currentUser;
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
    onChanged: notifyListeners,
    onStatus: (message) => _activity.status = message,
  );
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
  bool get isBusy => _activity.busy;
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

  String? get errorMessage => _startupError ?? _activity.error;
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
    _refresh.flush();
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
      await _reading.markOpened(article.id);
    } else {
      notifyListeners();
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
      _activity.error = _strings.accountIdentityCodeInvalid;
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
        _activity.error = _identityCodeNotFoundMessage;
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
    _activity.error = null;
    try {
      _cancelContentAutoSync(resetPending: true);
      _currentUserSession = const CurrentUserSession.signedOut();
      _currentUser = null;
      await _store.clearCurrentUserSession();
      _activity.status = _strings.accountSignedOut;
    } catch (error) {
      _activity.error = '$error';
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
        _activity.status = _accountDisplayNameUpdatedMessage;
      } on CloudServiceException catch (error) {
        nextProfile = await _persistUserProfile(
          nextProfile.copyWith(
            lastCloudSyncStatus: CloudSyncStatus.failed,
            lastCloudSyncMessage: _accountUserNameSyncFailedMessage,
            pendingCloudProfileSync: true,
          ),
        );
        _currentUser = nextProfile;
        _activity.error = _cloudOperationMessage(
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
      _activity.error = _strings.accountAvatarUnsupported;
      notifyListeners();
      return;
    }

    _activity.error = null;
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
      _activity.status = _strings.accountAvatarUpdated;
      _triggerPendingAccountSyncIfPossible();
    } on FormatException catch (_) {
      _activity.error = _strings.accountAvatarUnsupported;
    } catch (error) {
      _activity.error = '$error';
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
      _activity.status = _cloudUploadCompletedMessage;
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
      _activity.status = _cloudDownloadCompletedMessage;
    }, onCloudErrorFallback: _cloudDownloadFailedMessage);
    _downloadingContentFromCloud = false;
  }

  Future<void> downloadCurrentUserFromOfficialCloud() {
    return downloadCurrentUserFromCloud();
  }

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
    notifyListeners();
  }

  void clearStatus() {
    _activity.status = null;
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
    await _reading.load();
    _library.setArchivedSources(await _store.loadArchivedSources());
    await _fullText.load();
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
    if (_activity.busy) {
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
      _activity.status = _cloudContentAutoSyncCompletedMessage;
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
      _activity.error = _cloudOperationMessage(
        error,
        fallback: _cloudContentAutoSyncFailedMessage,
      );
    } catch (error) {
      _activity.error = '$error';
    } finally {
      _syncingContentCloudAutoSync = false;
      notifyListeners();
    }
  }

  Future<void> _activateUserSession(
    UserProfile profile, {
    required String statusMessage,
  }) async {
    _activity.error = null;
    final CurrentUserSession session = CurrentUserSession(
      identityCode: profile.identityCode,
    );
    await _store.saveCurrentUserSession(session);
    _currentUserSession = session;
    _currentUser = profile;
    _activity.status = statusMessage;
  }

  @override
  void dispose() {
    _refresh.dispose();
    _cancelContentAutoSync();
    unawaited(_store.close());
    super.dispose();
  }

  Future<void> _runUserBusyTask(
    Future<void> Function() action, {
    String? onCloudErrorFallback,
  }) => _activity.run(
    null,
    action,
    describeError: (error) => error is CloudServiceException
        ? _cloudOperationMessage(
            error,
            fallback: onCloudErrorFallback ?? _strings.accountCloudUnavailable,
          )
        : error.toString(),
  );

  bool _canCreateIdentityCode() {
    if (_identitySyncService.isConfigured) {
      return true;
    }
    _activity.error = _identityCloudUnavailableMessage;
    notifyListeners();
    return false;
  }

  bool _ensureIdentitySyncConfigured() {
    if (_identitySyncService.isConfigured) {
      return true;
    }
    _activity.error = _identityCloudUnavailableMessage;
    notifyListeners();
    return false;
  }

  bool _ensureContentSyncConfigured() {
    if (_contentSyncService.isConfigured) {
      return true;
    }
    _activity.error = _contentCloudUnavailableMessage;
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
