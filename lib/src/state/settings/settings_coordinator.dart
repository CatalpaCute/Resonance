import '../../localization/app_language.dart';
import '../../models/auto_refresh.dart';
import '../../models/reader_settings.dart';
import '../../services/json_store.dart';
import '../../services/private_webdav_service.dart';

class SettingsCoordinator {
  SettingsCoordinator(this._store, this._ready, this._changed);
  final JsonStore _store;
  final bool Function() _ready;
  final void Function() _changed;
  ReaderSettings value = ReaderSettings.defaults;
  Future<void> _updateSettings(
    ReaderSettings Function(ReaderSettings) change,
  ) async {
    if (!_ready()) return;
    value = await _store.updateSettings(change);
    _changed();
  }

  Future<void> setDesktopSidebarCollapsed(bool value) async {
    await _updateSettings(
      (settings) => settings.copyWith(desktopSidebarCollapsed: value),
    );
  }

  Future<void> setMobileSidebarMode(MobileSidebarMode mode) async {
    await _updateSettings(
      (settings) => settings.copyWith(mobileSidebarMode: mode),
    );
  }

  Future<void> setMobileWorkspaceMode(MobileWorkspaceMode mode) async {
    await _updateSettings(
      (settings) => settings.copyWith(mobileWorkspaceMode: mode),
    );
  }

  Future<void> setDesktopWorkspaceMode(DesktopWorkspaceMode mode) async {
    await _updateSettings(
      (settings) => settings.copyWith(desktopWorkspaceMode: mode),
    );
  }

  Future<void> setDesktopContentSurfaceMode(
    DesktopContentSurfaceMode mode,
  ) async {
    await _updateSettings(
      (settings) => settings.copyWith(desktopContentSurfaceMode: mode),
    );
  }

  Future<void> setAutoRefreshEnabled(bool value) async {
    await _updateSettings(
      (settings) => settings.copyWith(
        autoRefreshMode: value
            ? (settings.autoRefreshMode == AutoRefreshMode.allOn
                  ? AutoRefreshMode.allOn
                  : AutoRefreshMode.partial)
            : AutoRefreshMode.allOff,
      ),
    );
  }

  /// Set mode and interval in one settings save, preserving explicit opt-in.
  Future<void> applyRefreshPreset(int? minutes) async {
    await _updateSettings(
      (settings) => settings.copyWith(
        autoRefreshMode: minutes == null
            ? AutoRefreshMode.allOff
            : AutoRefreshMode.allOn,
        globalAutoRefreshIntervalMinutes:
            minutes ?? settings.globalAutoRefreshIntervalMinutes,
      ),
    );
  }

  Future<void> setAutoRefreshMode(AutoRefreshMode mode) async {
    await _updateSettings(
      (settings) => settings.copyWith(autoRefreshMode: mode),
    );
  }

  Future<void> setGlobalAutoRefreshIntervalMinutes(int minutes) async {
    await _updateSettings(
      (settings) => settings.copyWith(
        globalAutoRefreshIntervalMinutes: normalizeAutoRefreshInterval(minutes),
      ),
    );
  }

  Future<void> setSubscriptionNotificationMode(
    SubscriptionNotificationMode mode,
  ) async {
    await _updateSettings(
      (settings) => settings.copyWith(subscriptionNotificationMode: mode),
    );
  }

  Future<void> dismissSourceFilterHint() async {
    if (value.sourceFilterHintDismissed) {
      return;
    }
    await _updateSettings(
      (settings) => settings.copyWith(sourceFilterHintDismissed: true),
    );
  }

  Future<void> setStartupHomeMode(StartupHomeMode mode) async {
    await _updateSettings(
      (settings) => settings.copyWith(startupHomeMode: mode),
    );
  }

  Future<void> setThemeId(String themeId) async {
    await _updateSettings((settings) => settings.copyWith(themeId: themeId));
  }

  Future<void> setAppearanceMode(AppearanceMode mode) async {
    await _updateSettings(
      (settings) => settings.copyWith(appearanceMode: mode),
    );
  }

  Future<void> setArticleListDensity(ArticleListDensity density) async {
    await _updateSettings(
      (settings) => settings.copyWith(articleListDensity: density),
    );
  }

  Future<void> setArticleContentMode(ArticleContentMode mode) async {
    await _updateSettings(
      (settings) => settings.copyWith(articleContentMode: mode),
    );
  }

  Future<void> setMarkAsReadBehavior(MarkAsReadBehavior behavior) async {
    await _updateSettings(
      (settings) => settings.copyWith(markAsReadBehavior: behavior),
    );
  }

  Future<void> setReaderFontSize(ReaderFontSize size) async {
    await _updateSettings(
      (settings) => settings.copyWith(readerFontSize: size),
    );
  }

  Future<void> setReaderLineHeight(ReaderLineHeight lineHeight) async {
    await _updateSettings(
      (settings) => settings.copyWith(readerLineHeight: lineHeight),
    );
  }

  Future<void> setReaderContentWidth(ReaderContentWidth width) async {
    await _updateSettings(
      (settings) => settings.copyWith(readerContentWidth: width),
    );
  }

  Future<void> setBlurEffectsEnabled(bool value) async {
    await _updateSettings(
      (settings) => settings.copyWith(blurEffectsEnabled: value),
    );
  }

  Future<void> setCloudServiceEnabled(bool value) async {
    await _updateSettings(
      (settings) => settings.copyWith(cloudServiceEnabled: value),
    );
  }

  Future<void> setCloudAutoSyncEnabled(bool value) async {
    await _updateSettings(
      (settings) => settings.copyWith(cloudAutoSyncEnabled: value),
    );
  }

  Future<void> setCloudContentModeSelection(CloudContentMode mode) async {
    await _updateSettings(
      (settings) => settings.copyWith(
        cloudContentMode: mode,
        privateCloudEnabled: mode == CloudContentMode.privateCloud,
        advancedCloudModeEnabled: mode == CloudContentMode.privateCloud
            ? settings.advancedCloudModeEnabled
            : false,
        cloudIdentityMode:
            mode == CloudContentMode.privateCloud &&
                settings.advancedCloudModeEnabled
            ? CloudIdentityMode.privateCloud
            : CloudIdentityMode.official,
      ),
    );
  }

  Future<void> setPrivateCloudProtocol(PrivateCloudProtocol protocol) async {
    await _updateSettings(
      (settings) => settings.copyWith(privateCloudProtocol: protocol),
    );
  }

  Future<void> setPrivateCloudServerConfig({
    required String baseUrl,
    required String username,
    required String password,
    required String basePath,
  }) async {
    await _updateSettings(
      (settings) => settings.copyWith(
        privateCloudBaseUrl: normalizePrivateCloudBaseUrl(baseUrl),
        privateCloudUsername: username.trim(),
        privateCloudPassword: password,
        privateCloudBasePath: normalizePrivateCloudBasePath(basePath),
      ),
    );
  }

  Future<void> setAdvancedCloudModeEnabled(bool value) async {
    await _updateSettings(
      (settings) => settings.copyWith(
        advancedCloudModeEnabled: value,
        cloudIdentityMode: value && settings.privateCloudEnabled
            ? CloudIdentityMode.privateCloud
            : CloudIdentityMode.official,
      ),
    );
  }

  Future<void> setAppLanguageMode(AppLanguageMode mode) async {
    await _updateSettings(
      (settings) => settings.copyWith(appLanguageMode: mode),
    );
  }
}
