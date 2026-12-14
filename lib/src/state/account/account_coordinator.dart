import 'dart:async';
import 'dart:io';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import '../../localization/cloud_messages.dart';
import '../../models/user_profile.dart';
import '../../services/cloud_service_router.dart';
import '../../services/json_store.dart';
import '../../services/official_cloud_service.dart';
import '../../utils/avatar_processor.dart';

import '../reader_activity.dart';

class AccountCoordinator {
  AccountCoordinator({
    required JsonStore store,
    required this.activity,
    required this.services,
    required this.messages,
  }) : _store = store;
  final JsonStore _store;
  final ReaderActivity activity;
  final CloudServiceBundle Function() services;
  final CloudMessages Function() messages;
  IdentitySyncService get _identitySyncService => services().identityService;
  ContentSyncService get _contentSyncService => services().contentService;
  CurrentUserSession _currentUserSession = const CurrentUserSession.signedOut();
  UserProfile? _currentUser;
  int _sessionVersion = 0;
  int get sessionVersion => _sessionVersion;
  bool isCurrent(int version) => activity.ready && version == _sessionVersion;
  bool syncingPendingAccountState = false;
  bool get isSignedIn => _currentUserSession.isSignedIn;
  UserProfile? get currentUser => _currentUser;

  Future<void> saveCurrentProfile(int version, UserProfile profile) async {
    if (!isCurrent(version)) return;
    await _store.saveUserProfile(profile);
    if (isCurrent(version)) _currentUser = profile;
  }

  String get currentIdentityCodeDisplay =>
      _currentUser?.identityCode ?? _currentUserSession.identityCode ?? '';
  String get currentUserDisplayName {
    final String displayName = _currentUser?.displayName.trim() ?? '';
    if (displayName.isNotEmpty) {
      return displayName;
    }
    return activity.strings.accountUnnamedUser;
  }

  Future<void> generateIdentityAndSignIn() async {
    final version = sessionVersion;
    if (!_ensureIdentitySyncConfigured()) {
      return;
    }

    await runUserBusyTask(() async {
      final String initialUserName = defaultCloudUserName;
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

      if (!isCurrent(version)) return;
      if (createdUser == null) {
        final UserProfile offlineProfile = await _createOfflinePendingUser(
          identityCode: offlineCandidateIdentityCode ?? generateIdentityCode(),
          initialUserName: initialUserName,
        );
        await _activateUserSession(
          version,
          offlineProfile,
          statusMessage: messages().accountGeneratedOfflinePendingMessage,
        );
        return;
      }

      final UserProfile profile = await _upsertCloudUserProfile(
        identityCode: createdUser.identityCode,
        userName: createdUser.userName,
        syncStatus: CloudSyncStatus.synced,
        syncMessage: messages().accountRegistrationCompletedMessage,
      );
      await _activateUserSession(
        version,
        profile,
        statusMessage: messages().accountGeneratedAndSignedInMessage,
      );
    });
  }

  Future<void> signInWithIdentityCode(String rawCode) async {
    final version = sessionVersion;
    final String identityCode = rawCode.trim();
    if (!isValidIdentityCode(identityCode)) {
      activity.error = activity.strings.accountIdentityCodeInvalid;
      activity.changed();
      return;
    }

    if (!_ensureIdentitySyncConfigured()) {
      return;
    }

    await runUserBusyTask(() async {
      final CloudUserLookupResult result = await _identitySyncService.getUser(
        identityCode,
      );
      if (!isCurrent(version)) return;
      if (!result.exists) {
        activity.error = messages().identityCodeNotFoundMessage;
        return;
      }

      final UserProfile profile = await _upsertCloudUserProfile(
        identityCode: identityCode,
        userName: result.userName ?? defaultCloudUserName,
        syncStatus: CloudSyncStatus.synced,
        syncMessage: messages().accountLoginLoadedMessage,
      );
      await _activateUserSession(
        version,
        profile,
        statusMessage: messages().accountSignedInMessage,
      );
    });
  }

  Future<void> signOutUser() async {
    if (!activity.ready) return;
    activity.error = null;
    try {
      _sessionVersion++;
      _currentUserSession = const CurrentUserSession.signedOut();
      _currentUser = null;
      await _store.clearCurrentUserSession();
      activity.status = activity.strings.accountSignedOut;
    } catch (error) {
      activity.error = '$error';
    }
    activity.changed();
  }

  Future<void> updateUserDisplayName(String value) async {
    final version = sessionVersion;
    final UserProfile? profile = _currentUser;
    if (profile == null) {
      return;
    }
    if (!_ensureIdentitySyncConfigured()) {
      return;
    }

    await runUserBusyTask(() async {
      final String normalizedUserName = normalizeCloudUserName(value);
      UserProfile nextProfile = profile.copyWith(
        displayName: normalizedUserName,
        updatedAt: DateTime.now(),
      );
      await _store.saveUserProfile(nextProfile);
      if (!isCurrent(version)) return;
      _currentUser = nextProfile;
      activity.changed();

      try {
        await _identitySyncService.updateUser(
          profile.identityCode,
          normalizedUserName,
        );
        if (!isCurrent(version)) return;
        nextProfile = await persistUserProfile(
          nextProfile.copyWith(
            lastCloudSyncAt: DateTime.now(),
            lastCloudSyncStatus: CloudSyncStatus.synced,
            lastCloudSyncMessage: messages().accountDisplayNameUpdatedMessage,
            pendingCloudCreate: false,
            pendingCloudProfileSync: false,
          ),
        );
        if (!isCurrent(version)) return;
        _currentUser = nextProfile;
        activity.status = messages().accountDisplayNameUpdatedMessage;
      } on CloudServiceException catch (error) {
        if (!isCurrent(version)) return;
        nextProfile = await persistUserProfile(
          nextProfile.copyWith(
            lastCloudSyncStatus: CloudSyncStatus.failed,
            lastCloudSyncMessage: messages().accountUserNameSyncFailedMessage,
            pendingCloudProfileSync: true,
          ),
        );
        if (!isCurrent(version)) return;
        _currentUser = nextProfile;
        activity.error = messages().cloudOperationMessage(
          error,
          fallback: messages().accountUserNameSyncFailedMessage,
        );
      }
    });
  }

  Future<void> pickAndSaveUserAvatar() async {
    if (!activity.ready) return;
    final version = sessionVersion;
    final UserProfile? profile = _currentUser;
    if (profile == null) {
      return;
    }
    if (kIsWeb) {
      activity.error = activity.strings.accountAvatarUnsupported;
      activity.changed();
      return;
    }

    activity.error = null;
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

      final Uint8List avatarBytes = AvatarProcessor(
        activity.strings.accountAvatarUnsupported,
      ).centerSquare(await pickedFile.readAsBytes());
      if (!isCurrent(version)) return;
      final String avatarPath = await _store.saveUserAvatar(
        profile.identityCode,
        avatarBytes,
      );
      final UserProfile nextProfile = await persistUserProfile(
        profile.copyWith(
          avatarPath: avatarPath,
          updatedAt: DateTime.now(),
          pendingCloudAvatarSync: true,
          lastCloudSyncStatus: CloudSyncStatus.failed,
          lastCloudSyncMessage: messages().accountAvatarPendingSyncMessage,
        ),
      );
      if (!isCurrent(version)) return;
      _currentUser = nextProfile;
      activity.status = activity.strings.accountAvatarUpdated;
      triggerPendingSync();
    } on FormatException catch (_) {
      activity.error = activity.strings.accountAvatarUnsupported;
    } catch (error) {
      activity.error = '$error';
    }
    activity.changed();
  }

  Future<void> load() async {
    final version = _sessionVersion;
    final session = await _store.loadCurrentUserSession();
    final id = session.identityCode;
    final profile = id == null || id.isEmpty
        ? null
        : await _store.loadUserProfile(id) ?? await _createLocalUserProfile(id);
    if (version != _sessionVersion) return;
    if (id != _currentUserSession.identityCode) _sessionVersion++;
    _currentUserSession = session;
    _currentUser = profile;
  }

  Future<void> _activateUserSession(
    int version,
    UserProfile profile, {
    required String statusMessage,
  }) async {
    if (!isCurrent(version)) return;
    activity.error = null;
    final CurrentUserSession session = CurrentUserSession(
      identityCode: profile.identityCode,
    );
    await _store.saveCurrentUserSession(session);
    if (!isCurrent(version)) return;
    _sessionVersion++;
    _currentUserSession = session;
    _currentUser = profile;
    activity.status = statusMessage;
  }

  Future<void> runUserBusyTask(
    Future<void> Function() action, {
    String? onCloudErrorFallback,
  }) {
    final version = sessionVersion;
    return activity.run(
      null,
      () async {
        try {
          await action();
        } catch (_) {
          if (isCurrent(version)) rethrow;
        }
      },
      describeError: (error) => error is CloudServiceException
          ? messages().cloudOperationMessage(
              error,
              fallback:
                  onCloudErrorFallback ??
                  activity.strings.accountCloudUnavailable,
            )
          : error.toString(),
    );
  }

  bool _ensureIdentitySyncConfigured() {
    if (_identitySyncService.isConfigured) {
      return true;
    }
    activity.error = messages().identityCloudUnavailableMessage;
    activity.changed();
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
          displayName: normalizeCloudUserName(initialUserName),
          updatedAt: now,
          lastCloudSyncStatus: CloudSyncStatus.failed,
          lastCloudSyncMessage: messages().accountCloudCreatePendingMessage,
          pendingCloudCreate: true,
        );
    return persistUserProfile(profile);
  }

  Future<UserProfile> persistUserProfile(UserProfile profile) async {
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
      displayName: normalizeCloudUserName(userName),
      updatedAt: now,
      lastCloudSyncAt: now,
      lastCloudSyncStatus: syncStatus,
      lastCloudSyncMessage: syncMessage,
      pendingCloudCreate: false,
      pendingCloudProfileSync: false,
    );
    return persistUserProfile(nextProfile);
  }

  String get defaultCloudUserName => activity.strings.accountUnnamedUser;

  String normalizeCloudUserName(String rawValue) {
    final String trimmed = rawValue.trim();
    final String normalized = trimmed.isEmpty ? defaultCloudUserName : trimmed;
    if (normalized.length <= 64) {
      return normalized;
    }
    return normalized.substring(0, 64);
  }

  bool _canFallbackToOfflineCreate(CloudServiceException error) {
    return error.kind == CloudServiceErrorKind.network;
  }

  bool _shouldAutoSyncPendingAccountState() {
    final UserProfile? profile = _currentUser;
    if (!activity.ready || profile == null || !profile.hasPendingAccountSync) {
      return false;
    }
    final bool needsIdentitySync =
        profile.pendingCloudCreate || profile.pendingCloudProfileSync;
    final bool needsContentSync = profile.pendingCloudAvatarSync;
    return (needsIdentitySync && _identitySyncService.isConfigured) ||
        (needsContentSync && _contentSyncService.isConfigured);
  }

  void triggerPendingSync() {
    if (!_shouldAutoSyncPendingAccountState()) {
      return;
    }
    unawaited(syncPending());
  }

  Future<void> syncPending() async {
    if (syncingPendingAccountState || !_shouldAutoSyncPendingAccountState()) {
      return;
    }
    final UserProfile? currentProfile = _currentUser;
    if (currentProfile == null) {
      return;
    }

    final version = sessionVersion;
    syncingPendingAccountState = true;
    try {
      UserProfile profile = currentProfile;
      final String normalizedUserName = normalizeCloudUserName(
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
        if (!isCurrent(version)) return;
        profile = await persistUserProfile(
          profile.copyWith(
            pendingCloudCreate: false,
            pendingCloudProfileSync: true,
            lastCloudSyncStatus: CloudSyncStatus.failed,
            lastCloudSyncMessage: messages().accountCloudCreatePendingMessage,
          ),
        );
      }

      if (profile.pendingCloudProfileSync &&
          _identitySyncService.isConfigured) {
        await _identitySyncService.updateUser(
          profile.identityCode,
          normalizedUserName,
        );
        if (!isCurrent(version)) return;
        profile = await persistUserProfile(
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
        if (!isCurrent(version)) return;
        profile = await persistUserProfile(
          profile.copyWith(pendingCloudAvatarSync: false),
        );
      }

      if (!isCurrent(version)) return;
      final bool hasRemainingPending = profile.hasPendingAccountSync;
      profile = await persistUserProfile(
        profile.copyWith(
          lastCloudSyncAt: DateTime.now(),
          lastCloudSyncStatus: hasRemainingPending
              ? CloudSyncStatus.failed
              : CloudSyncStatus.synced,
          lastCloudSyncMessage: hasRemainingPending
              ? messages().accountCloudAutoSyncPendingMessage
              : messages().accountCloudAutoSyncCompletedMessage,
        ),
      );
      if (isCurrent(version)) _currentUser = profile;
    } on CloudServiceException catch (error) {
      if (!isCurrent(version)) return;
      final UserProfile? latest = _currentUser;
      if (latest != null) {
        await saveCurrentProfile(
          version,
          latest.copyWith(
            lastCloudSyncStatus: CloudSyncStatus.failed,
            lastCloudSyncMessage: messages().cloudOperationMessage(
              error,
              fallback: messages().accountCloudAutoSyncPendingMessage,
            ),
          ),
        );
      }
    } finally {
      syncingPendingAccountState = false;
      activity.changed();
    }
  }
}
