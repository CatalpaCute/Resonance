import 'dart:ui';

import '../models/reader_settings.dart';
import '../services/official_cloud_service.dart';
import 'app_language.dart';
import 'app_strings.dart';

class CloudMessages {
  CloudMessages(this._settings);
  final ReaderSettings _settings;
  AppStrings get _strings => AppStrings.fromLanguageMode(
    _settings.appLanguageMode,
    systemLocale: PlatformDispatcher.instance.locale,
  );
  bool get usesPrivateIdentityCloud =>
      _settings.cloudIdentityMode == CloudIdentityMode.privateCloud;
  bool get usesPrivateContentCloud =>
      _settings.cloudContentMode == CloudContentMode.privateCloud;

  String _localizedCloudText({
    required String zhHans,
    String? zhHant,
    required String en,
  }) {
    final Locale locale =
        _settings.appLanguageMode.explicitLocale ??
        PlatformDispatcher.instance.locale;
    if (locale.languageCode == 'zh') {
      final bool traditional =
          locale.scriptCode == 'Hant' || locale.countryCode == 'TW';
      return traditional ? (zhHant ?? zhHans) : zhHans;
    }
    return en;
  }

  String get identityCloudUnavailableMessage {
    if (usesPrivateIdentityCloud) {
      return _localizedCloudText(
        zhHans: '个人云服务器尚未配置。',
        zhHant: '個人雲伺服器尚未設定。',
        en: 'The personal cloud server is not configured yet.',
      );
    }
    return _strings.accountCloudUnavailable;
  }

  String get contentCloudUnavailableMessage {
    if (usesPrivateContentCloud) {
      return _localizedCloudText(
        zhHans: '个人云服务器尚未配置。',
        zhHant: '個人雲伺服器尚未設定。',
        en: 'The personal cloud server is not configured yet.',
      );
    }
    return _strings.accountCloudUnavailable;
  }

  String get cloudConnectionFailedMessage {
    if (usesPrivateIdentityCloud || usesPrivateContentCloud) {
      return _localizedCloudText(
        zhHans: '无法连接个人云服务器。',
        zhHant: '無法連線到個人雲伺服器。',
        en: 'The app could not connect to the personal cloud server.',
      );
    }
    return _strings.accountCloudConnectionFailed;
  }

  String get identityCodeNotFoundMessage {
    if (usesPrivateIdentityCloud) {
      return _localizedCloudText(
        zhHans: '该身份代码不存在于个人云。',
        zhHant: '此身分代碼不存在於個人雲。',
        en: 'This identity code does not exist in the personal cloud.',
      );
    }
    return _strings.accountIdentityCodeNotFound;
  }

  String get accountRegistrationCompletedMessage {
    if (usesPrivateIdentityCloud) {
      return _localizedCloudText(
        zhHans: '身份代码已注册到个人云。',
        zhHant: '身分代碼已註冊到個人雲。',
        en: 'The identity code has been registered with the personal cloud.',
      );
    }
    return _strings.accountCloudRegistrationCompleted;
  }

  String get accountGeneratedAndSignedInMessage {
    if (usesPrivateIdentityCloud) {
      return _localizedCloudText(
        zhHans: '身份代码已创建并连接到个人云，当前身份已启用。',
        zhHant: '身分代碼已建立並連線到個人雲，目前身分已啟用。',
        en: 'The identity code was created in the personal cloud and is now active.',
      );
    }
    return _strings.accountGeneratedAndSignedInCloud;
  }

  String get accountGeneratedOfflinePendingMessage {
    if (usesPrivateIdentityCloud) {
      return _localizedCloudText(
        zhHans: '身份代码已先保存在本地，恢复联网后会自动注册到个人云。',
        zhHant: '身分代碼已先儲存在本機，恢復連線後會自動註冊到個人雲。',
        en: 'The identity code was saved locally and will register with the personal cloud when the app is back online.',
      );
    }
    return _strings.accountGeneratedOfflinePending;
  }

  String get accountLoginLoadedMessage {
    if (usesPrivateIdentityCloud) {
      return _localizedCloudText(
        zhHans: '已从个人云加载当前身份资料。',
        zhHant: '已從個人雲載入目前身分資料。',
        en: 'Loaded the current profile from the personal cloud.',
      );
    }
    return _strings.accountCloudLoginLoaded;
  }

  String get accountSignedInMessage {
    if (usesPrivateIdentityCloud) {
      return _localizedCloudText(
        zhHans: '已通过个人云登录。',
        zhHant: '已透過個人雲登入。',
        en: 'Signed in through the personal cloud.',
      );
    }
    return _strings.accountSignedInCloud;
  }

  String get accountDisplayNameUpdatedMessage {
    if (usesPrivateIdentityCloud) {
      return _localizedCloudText(
        zhHans: '用户名已更新并同步到个人云。',
        zhHant: '使用者名稱已更新並同步到個人雲。',
        en: 'The user name was updated and synced to the personal cloud.',
      );
    }
    return _strings.accountDisplayNameUpdatedCloud;
  }

  String get accountUserNameSyncFailedMessage {
    if (usesPrivateIdentityCloud) {
      return _localizedCloudText(
        zhHans: '用户名已保存在本地，但同步到个人云失败了。',
        zhHant: '使用者名稱已儲存在本機，但同步到個人雲失敗了。',
        en: 'The user name was updated locally, but syncing it to the personal cloud failed.',
      );
    }
    return _strings.accountUserNameSyncFailed;
  }

  String get accountAvatarPendingSyncMessage {
    if (usesPrivateContentCloud || usesPrivateIdentityCloud) {
      return _localizedCloudText(
        zhHans: '头像已更新，本地保存后会自动同步到个人云。',
        zhHant: '頭像已更新，本機儲存後會自動同步到個人雲。',
        en: 'The avatar was updated locally and will sync to the personal cloud automatically.',
      );
    }
    return _strings.accountAvatarPendingSync;
  }

  String get accountCloudCreatePendingMessage {
    if (usesPrivateIdentityCloud) {
      return _localizedCloudText(
        zhHans: '该身份代码已保存在本地，恢复联网后会注册到个人云。',
        zhHant: '此身分代碼已儲存在本機，恢復連線後會註冊到個人雲。',
        en: 'This identity code was saved locally and will register with the personal cloud once the app is back online.',
      );
    }
    return _strings.accountCloudCreatePending;
  }

  String get accountCloudAutoSyncPendingMessage {
    if (usesPrivateIdentityCloud || usesPrivateContentCloud) {
      return _localizedCloudText(
        zhHans: '个人云还有待同步的资料，应用恢复联网后会继续补传。',
        zhHant: '個人雲仍有待同步資料，應用恢復連線後會繼續補傳。',
        en: 'Some personal cloud data is still pending and will sync after the app is back online.',
      );
    }
    return _strings.accountCloudAutoSyncPending;
  }

  String get accountCloudAutoSyncCompletedMessage {
    if (usesPrivateIdentityCloud || usesPrivateContentCloud) {
      return _localizedCloudText(
        zhHans: '应用恢复联网后，个人云资料已自动同步完成。',
        zhHant: '應用恢復連線後，個人雲資料已自動同步完成。',
        en: 'The app is back online and personal cloud data finished syncing automatically.',
      );
    }
    return _strings.accountCloudAutoSyncCompleted;
  }

  String get cloudUploadCompletedMessage {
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

  String get cloudContentAutoSyncCompletedMessage {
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

  String get cloudUploadFailedMessage {
    if (usesPrivateContentCloud) {
      return _localizedCloudText(
        zhHans: '上传到个人云失败了，本地数据没有被改动。',
        zhHant: '上傳到個人雲失敗了，本機資料沒有被改動。',
        en: 'Uploading to the personal cloud failed. Local data was left unchanged.',
      );
    }
    return _strings.accountCloudUploadFailed;
  }

  String get cloudContentAutoSyncFailedMessage {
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

  String get cloudDownloadCompletedMessage {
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

  String get cloudDownloadFailedMessage {
    if (usesPrivateContentCloud) {
      return _localizedCloudText(
        zhHans: '从个人云下载失败了，本地数据没有被覆盖。',
        zhHant: '從個人雲下載失敗了，本機資料沒有被覆蓋。',
        en: 'Downloading from the personal cloud failed. Local data was not overwritten.',
      );
    }
    return _strings.accountCloudDownloadFailed;
  }

  String cloudOperationMessage(
    CloudServiceException error, {
    required String fallback,
  }) {
    switch (error.kind) {
      case CloudServiceErrorKind.notConfigured:
        return usesPrivateIdentityCloud || usesPrivateContentCloud
            ? contentCloudUnavailableMessage
            : _strings.accountCloudUnavailable;
      case CloudServiceErrorKind.network:
        return cloudConnectionFailedMessage;
      case CloudServiceErrorKind.notFound:
        return identityCodeNotFoundMessage;
      case CloudServiceErrorKind.conflict:
      case CloudServiceErrorKind.invalidResponse:
      case CloudServiceErrorKind.rejected:
        return fallback;
    }
  }
}
