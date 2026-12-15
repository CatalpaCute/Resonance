import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import '../../localization/cloud_messages.dart';
import '../../models/article.dart';
import '../../models/feed_source.dart';
import '../../models/reader_settings.dart';
import '../../models/user_profile.dart';
import '../../services/cloud_service_router.dart';
import '../../services/json_store.dart';
import '../../services/official_cloud_service.dart';
import '../../utils/avatar_processor.dart';

import 'account_coordinator.dart';
import '../reader_activity.dart';

class CloudSyncCoordinator {
  CloudSyncCoordinator({
    required JsonStore store,
    required this.account,
    required this.activity,
    required this.reload,
    required this.preferences,
    required Duration debounceDuration,
  }) : _store = store,
       _contentAutoSyncDebounceDuration = debounceDuration;
  final JsonStore _store;
  final AccountCoordinator account;
  final ReaderActivity activity;
  final Future<void> Function() reload;
  final ReaderSettings Function() preferences;
  final Duration _contentAutoSyncDebounceDuration;
  CloudMessages messages() => account.messages();
  IdentitySyncService get _identitySyncService =>
      account.services().identityService;
  ContentSyncService get _contentSyncService =>
      account.services().contentService;
  Timer? _contentCloudSyncDebounceTimer;
  // An upload can acknowledge only the snapshot it started with.
  int _contentVersion = 0;
  bool _contentCloudSyncPending = false;
  bool _syncingContentCloudAutoSync = false;
  bool _downloadingContentFromCloud = false;
  Future<void> uploadCurrentUserToCloud() async {
    final UserProfile? profile = account.currentUser;
    if (profile == null) {
      return;
    }
    if (!preferences().cloudServiceEnabled) {
      return;
    }
    if (!_ensureContentSyncConfigured()) {
      return;
    }

    final session = account.sessionVersion;
    final version = _contentVersion;
    await account.runUserBusyTask(() async {
      await _uploadCurrentContentToCloud(
        profile,
        includeAvatar: true,
        syncIdentityIfNeeded: messages().usesPrivateIdentityCloud,
      );
      if (!account.isCurrent(session)) return;
      await account.saveCurrentProfile(
        session,
        account.currentUser!.copyWith(
          lastCloudSyncAt: DateTime.now(),
          lastCloudSyncStatus: CloudSyncStatus.synced,
          lastCloudSyncMessage: messages().cloudUploadCompletedMessage,
          pendingCloudCreate: false,
          pendingCloudProfileSync: false,
          pendingCloudAvatarSync: false,
          updatedAt: DateTime.now(),
        ),
      );
      if (!account.isCurrent(session)) return;
      _contentCloudSyncPending = version != _contentVersion;
      activity.status = messages().cloudUploadCompletedMessage;
    }, onCloudErrorFallback: messages().cloudUploadFailedMessage);
  }

  Future<void> uploadCurrentUserToOfficialCloud() {
    return uploadCurrentUserToCloud();
  }

  Future<void> downloadCurrentUserFromCloud() async {
    final UserProfile? profile = account.currentUser;
    if (profile == null) {
      return;
    }
    if (!preferences().cloudServiceEnabled) {
      return;
    }
    if (!_ensureContentSyncConfigured()) {
      return;
    }

    final session = account.sessionVersion;
    final version = _contentVersion;
    await account.runUserBusyTask(() async {
      _downloadingContentFromCloud = true;
      CloudUserLookupResult? identityResult;
      if (messages().usesPrivateIdentityCloud) {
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
      if (!account.isCurrent(session)) return;
      final UserProfile refreshedProfile =
          await _buildProfileWithDownloadedAvatar(profile, avatarBytes);

      if (!account.isCurrent(session)) return;
      if (version != _contentVersion) {
        throw const CloudServiceException(CloudServiceErrorKind.conflict);
      }
      await _store.replaceLibrary(
        feeds: downloadedFeeds,
        articles: downloadedArticles,
      );
      await reload();
      activity.changed();
      if (!account.isCurrent(session)) return;
      await account.saveCurrentProfile(
        session,
        refreshedProfile.copyWith(
          displayName: identityResult?.userName == null
              ? refreshedProfile.displayName
              : account.normalizeCloudUserName(identityResult!.userName!),
          lastCloudSyncAt: DateTime.now(),
          lastCloudSyncStatus: CloudSyncStatus.synced,
          lastCloudSyncMessage: messages().cloudDownloadCompletedMessage,
          pendingCloudCreate: false,
          pendingCloudProfileSync: false,
          pendingCloudAvatarSync: false,
          updatedAt: DateTime.now(),
        ),
      );
      if (!account.isCurrent(session)) return;
      _contentCloudSyncPending = version != _contentVersion;
      activity.status = messages().cloudDownloadCompletedMessage;
    }, onCloudErrorFallback: messages().cloudDownloadFailedMessage);
    _downloadingContentFromCloud = false;
    if (version != _contentVersion) trigger();
  }

  Future<void> downloadCurrentUserFromOfficialCloud() {
    return downloadCurrentUserFromCloud();
  }

  Future<void> _uploadCurrentContentToCloud(
    UserProfile profile, {
    required bool includeAvatar,
    required bool syncIdentityIfNeeded,
  }) async {
    final session = account.sessionVersion;
    final services = account.services();
    if (syncIdentityIfNeeded) {
      final CloudUserLookupResult userLookup = await services.identityService
          .getUser(profile.identityCode);
      if (!account.isCurrent(session)) return;
      if (!userLookup.exists) {
        await services.identityService.createUser(
          profile.identityCode,
          account.normalizeCloudUserName(profile.displayName),
        );
      } else {
        await services.identityService.updateUser(
          profile.identityCode,
          account.normalizeCloudUserName(profile.displayName),
        );
      }
    }
    if (!account.isCurrent(session)) return;
    final snapshot = await _store.load();
    if (!account.isCurrent(session)) return;
    await services.contentService.uploadFeeds(
      profile.identityCode,
      buildCloudFeedsPayload(profile.identityCode, snapshot.feeds),
    );
    if (!account.isCurrent(session)) return;
    await services.contentService.uploadArticles(
      profile.identityCode,
      buildCloudArticlesPayload(profile.identityCode, snapshot.articles),
    );
    if (!includeAvatar || !profile.hasAvatar || profile.avatarPath == null) {
      return;
    }
    final File avatarFile = File(profile.avatarPath!);
    if (await avatarFile.exists()) {
      if (!account.isCurrent(session)) return;
      await services.contentService.uploadAvatar(
        profile.identityCode,
        await avatarFile.readAsBytes(),
        'image/jpeg',
      );
    }
  }

  void contentChanged() {
    _contentVersion++;
    _contentCloudSyncPending = true;
    _scheduleContentAutoSync();
  }

  void trigger({bool immediate = false}) {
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

  void cancel({bool resetPending = false}) {
    _contentCloudSyncDebounceTimer?.cancel();
    _contentCloudSyncDebounceTimer = null;
    if (resetPending) {
      _contentCloudSyncPending = false;
    }
  }

  bool _shouldAutoSyncContent() {
    return activity.ready &&
        _contentCloudSyncPending &&
        !_downloadingContentFromCloud &&
        !_syncingContentCloudAutoSync &&
        !account.syncingPendingAccountState &&
        account.currentUser != null &&
        preferences().cloudServiceEnabled &&
        preferences().cloudAutoSyncEnabled &&
        _contentSyncService.isConfigured;
  }

  Future<void> _runContentAutoSyncUpload() async {
    _contentCloudSyncDebounceTimer = null;
    if (!_shouldAutoSyncContent()) {
      return;
    }
    if (activity.busy) {
      _scheduleContentAutoSync(delay: const Duration(seconds: 3));
      return;
    }

    final UserProfile? profile = account.currentUser;
    if (profile == null) {
      return;
    }

    final session = account.sessionVersion;
    final version = _contentVersion;
    _syncingContentCloudAutoSync = true;
    try {
      await _uploadCurrentContentToCloud(
        profile,
        includeAvatar: false,
        syncIdentityIfNeeded: false,
      );
      if (!account.isCurrent(session)) return;
      await account.saveCurrentProfile(
        session,
        account.currentUser!.copyWith(
          lastCloudSyncAt: DateTime.now(),
          lastCloudSyncStatus: CloudSyncStatus.synced,
          lastCloudSyncMessage: messages().cloudContentAutoSyncCompletedMessage,
        ),
      );
      if (!account.isCurrent(session)) return;
      _contentCloudSyncPending = version != _contentVersion;
      activity.status = messages().cloudContentAutoSyncCompletedMessage;
    } on CloudServiceException catch (error) {
      if (!account.isCurrent(session)) return;
      final UserProfile? latest = account.currentUser;
      if (latest != null) {
        await account.saveCurrentProfile(
          session,
          latest.copyWith(
            lastCloudSyncStatus: CloudSyncStatus.failed,
            lastCloudSyncMessage: messages().cloudOperationMessage(
              error,
              fallback: messages().cloudContentAutoSyncFailedMessage,
            ),
          ),
        );
      }
      activity.error = messages().cloudOperationMessage(
        error,
        fallback: messages().cloudContentAutoSyncFailedMessage,
      );
    } catch (error) {
      if (account.isCurrent(session)) activity.error = '$error';
    } finally {
      _syncingContentCloudAutoSync = false;
      if (version != _contentVersion) trigger();
      activity.changed();
    }
  }

  bool _ensureContentSyncConfigured() {
    if (_contentSyncService.isConfigured) {
      return true;
    }
    activity.error = messages().contentCloudUnavailableMessage;
    activity.changed();
    return false;
  }

  List<FeedSource> _decodeCloudFeedsPayload(Map<String, dynamic> payload) {
    final Object? rawFeeds = payload['feeds'];
    if (rawFeeds is! List<dynamic> ||
        rawFeeds.any((item) => item is! Map<String, dynamic>)) {
      throw const CloudServiceException(CloudServiceErrorKind.invalidResponse);
    }
    return rawFeeds.whereType<Map<dynamic, dynamic>>().map((
      Map<dynamic, dynamic> json,
    ) {
      return FeedSource.fromJson(Map<String, dynamic>.from(json));
    }).toList();
  }

  List<Article> _decodeCloudArticlesPayload(Map<String, dynamic> payload) {
    final Object? rawArticles = payload['articles'];
    if (rawArticles is! List<dynamic> ||
        rawArticles.any((item) => item is! Map<String, dynamic>)) {
      throw const CloudServiceException(CloudServiceErrorKind.invalidResponse);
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

    final Uint8List normalizedAvatar = AvatarProcessor(
      activity.strings.accountAvatarUnsupported,
    ).normalize(avatarBytes);
    final String avatarPath = await _store.saveUserAvatar(
      profile.identityCode,
      normalizedAvatar,
    );
    return profile.copyWith(avatarPath: avatarPath);
  }
}
