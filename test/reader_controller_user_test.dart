import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:rsstool/src/models/article.dart';
import 'package:rsstool/src/models/feed_source.dart';
import 'package:rsstool/src/models/user_profile.dart';
import 'package:rsstool/src/services/cloud_service_router.dart';
import 'package:rsstool/src/services/json_store.dart';
import 'package:rsstool/src/services/rss_service.dart';
import 'package:rsstool/src/state/reader_controller.dart';

import 'test_support/fake_official_cloud_service.dart';

void main() {
  group('ReaderController user flows', () {
    late Directory documentsDir;
    late JsonStore store;
    late ReaderController controller;
    late FakeOfficialCloudService cloudService;

    setUp(() async {
      documentsDir =
          await Directory.systemTemp.createTemp('rsstool_controller_');
      store = JsonStore(
        documentsDirectoryResolver: () async => documentsDir,
      );
      cloudService = FakeOfficialCloudService();
      controller = ReaderController(
        store: store,
        cloudServiceResolver: DefaultCloudServiceResolver(
          officialCloudService: cloudService,
        ),
        rssService: RssService(),
        contentAutoSyncDebounceDuration: const Duration(milliseconds: 20),
      );
      await controller.initialize();
    });

    tearDown(() async {
      controller.dispose();
      await store.close();
      if (await documentsDir.exists()) {
        await documentsDir.delete(recursive: true);
      }
    });

    test('generates a valid identity code and signs in after cloud create',
        () async {
      await controller.generateIdentityAndSignIn();

      expect(controller.isSignedIn, isTrue);
      expect(controller.currentIdentityCodeDisplay, hasLength(14));
      expect(
          controller.currentIdentityCodeDisplay, matches(r'^[A-Za-z0-9]{14}$'));
      expect(controller.currentUser, isNotNull);
      expect(
        cloudService.usersByIdentityCode[controller.currentIdentityCodeDisplay],
        isNotNull,
      );
    });

    test('rejects invalid identity code without persisting a session',
        () async {
      await controller.signInWithIdentityCode('bad-code');

      expect(controller.isSignedIn, isFalse);
      expect(controller.errorMessage, isNotNull);
      expect((await store.loadCurrentUserSession()).isSignedIn, isFalse);
    });

    test('does not sign in when the cloud does not know the identity code',
        () async {
      await controller.signInWithIdentityCode('AbCd1234EfGh56');

      expect(controller.isSignedIn, isFalse);
      expect(await store.loadUserProfile('AbCd1234EfGh56'), isNull);
    });

    test('loads a cloud-backed profile when the code exists', () async {
      cloudService.usersByIdentityCode['AbCd1234EfGh56'] = 'Cloud Catal';

      await controller.signInWithIdentityCode('AbCd1234EfGh56');

      expect(controller.isSignedIn, isTrue);
      expect(controller.currentUser?.identityCode, 'AbCd1234EfGh56');
      expect(await store.loadUserProfile('AbCd1234EfGh56'), isNotNull);
      expect(controller.currentUser?.displayName, 'Cloud Catal');
    });

    test('loads an existing profile and keeps display name changes', () async {
      cloudService.usersByIdentityCode['AbCd1234EfGh56'] = 'Cloud Catal';
      await controller.signInWithIdentityCode('AbCd1234EfGh56');
      await controller.updateUserDisplayName('Catal');

      final ReaderController reloaded = ReaderController(
        store: store,
        cloudServiceResolver: DefaultCloudServiceResolver(
          officialCloudService: cloudService,
        ),
        rssService: RssService(),
      );
      await reloaded.initialize();

      expect(reloaded.isSignedIn, isTrue);
      expect(reloaded.currentUser?.identityCode, 'AbCd1234EfGh56');
      expect(reloaded.currentUser?.displayName, 'Catal');
      expect(reloaded.currentUserDisplayName, 'Catal');
      expect(cloudService.usersByIdentityCode['AbCd1234EfGh56'], 'Catal');
    });

    test('retries when create hits a cloud conflict', () async {
      cloudService.createConflictCount = 1;

      await controller.generateIdentityAndSignIn();

      expect(controller.isSignedIn, isTrue);
      expect(cloudService.usersByIdentityCode, isNotEmpty);
    });

    test('does not keep a local identity when cloud create fails', () async {
      cloudService.configured = false;

      await controller.generateIdentityAndSignIn();

      expect(controller.isSignedIn, isFalse);
      expect(controller.currentUser, isNull);
    });

    test('offline create keeps a local user and auto-registers later',
        () async {
      cloudService.failCreateWithNetwork = true;

      await controller.generateIdentityAndSignIn();

      expect(controller.isSignedIn, isTrue);
      final String identityCode = controller.currentIdentityCodeDisplay;
      expect(identityCode, hasLength(14));
      expect(controller.currentUser?.pendingCloudCreate, isTrue);

      cloudService.failCreateWithNetwork = false;
      await controller.handleAppResumed();

      expect(cloudService.usersByIdentityCode[identityCode], isNotNull);
      expect(controller.currentUser?.pendingCloudCreate, isFalse);
      expect(controller.currentCloudSyncStatus, CloudSyncStatus.synced);
    });

    test('manual upload sends feeds before articles', () async {
      cloudService.usersByIdentityCode['AbCd1234EfGh56'] = 'Cloud Catal';
      await store.saveFeeds(<FeedSource>[
        FeedSource(
          id: 'feed_1',
          title: 'Feed One',
          url: 'https://example.com/rss.xml',
          enabled: true,
          autoRefreshEnabled: false,
          notificationEnabled: false,
          autoRefreshIntervalMinutes: 60,
        ),
      ]);
      await store.saveArticles(<Article>[
        Article(
          id: 'article_1',
          sourceId: 'feed_1',
          title: 'Article One',
          publishedAt: DateTime.parse('2026-05-18T12:00:00Z'),
          url: 'https://example.com/article-1',
          readState: ArticleReadState.unread,
          starred: false,
          savedForLater: false,
        ),
      ]);
      await controller.reloadPersistedState();
      await controller.signInWithIdentityCode('AbCd1234EfGh56');
      await controller.setCloudServiceEnabled(true);

      await controller.uploadCurrentUserToOfficialCloud();

      expect(cloudService.uploadLog.take(2).toList(), <String>[
        'feeds',
        'articles',
      ]);
      expect(
        cloudService.feedsByIdentityCode['AbCd1234EfGh56']?['feeds'],
        isA<List<dynamic>>(),
      );
      expect(
        cloudService.articlesByIdentityCode['AbCd1234EfGh56']?['articles'],
        isA<List<dynamic>>(),
      );
    });

    test('failed user-name sync is retried automatically when cloud is back',
        () async {
      cloudService.usersByIdentityCode['AbCd1234EfGh56'] = 'Cloud Catal';
      await controller.signInWithIdentityCode('AbCd1234EfGh56');

      cloudService.failUpdateUserWithNetwork = true;
      await controller.updateUserDisplayName('Offline Rename');
      expect(controller.currentUser?.pendingCloudProfileSync, isTrue);

      cloudService.failUpdateUserWithNetwork = false;
      await controller.handleAppResumed();

      expect(
        cloudService.usersByIdentityCode['AbCd1234EfGh56'],
        'Offline Rename',
      );
      expect(controller.currentUser?.pendingCloudProfileSync, isFalse);
      expect(controller.currentCloudSyncStatus, CloudSyncStatus.synced);
    });

    test('manual download replaces local feeds and articles', () async {
      cloudService.usersByIdentityCode['AbCd1234EfGh56'] = 'Cloud Catal';
      cloudService.feedsByIdentityCode['AbCd1234EfGh56'] = <String, dynamic>{
        'identityCode': 'AbCd1234EfGh56',
        'updatedAt': '2026-05-18T12:00:00Z',
        'feeds': <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'feed_cloud',
            'title': 'Cloud Feed',
            'url': 'https://example.com/cloud.xml',
            'enabled': true,
            'autoRefreshEnabled': false,
            'notificationEnabled': false,
            'autoRefreshIntervalMinutes': 60,
          },
        ],
      };
      cloudService.articlesByIdentityCode['AbCd1234EfGh56'] = <String, dynamic>{
        'identityCode': 'AbCd1234EfGh56',
        'updatedAt': '2026-05-18T12:00:00Z',
        'articles': <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'article_cloud',
            'sourceId': 'feed_cloud',
            'title': 'Cloud Article',
            'publishedAt': '2026-05-18T12:00:00Z',
            'url': 'https://example.com/cloud-article',
            'readState': 'unread',
            'starred': false,
            'savedForLater': false,
          },
        ],
      };
      await controller.signInWithIdentityCode('AbCd1234EfGh56');
      await controller.setCloudServiceEnabled(true);

      await controller.downloadCurrentUserFromOfficialCloud();

      expect(controller.feeds, hasLength(1));
      expect(controller.feeds.first.title, 'Cloud Feed');
      expect(controller.articles, hasLength(1));
      expect(controller.articles.first.title, 'Cloud Article');
      final PersistedReaderState persisted = await store.load();
      expect(persisted.feeds.first.id, 'feed_cloud');
      expect(persisted.articles.first.id, 'article_cloud');
    });

    test('debounces content auto sync into a single upload', () async {
      cloudService.usersByIdentityCode['AbCd1234EfGh56'] = 'Cloud Catal';
      await store.saveFeeds(<FeedSource>[
        FeedSource(
          id: 'feed_1',
          title: 'Feed One',
          url: 'https://example.com/rss.xml',
          enabled: true,
          autoRefreshEnabled: false,
          notificationEnabled: false,
          autoRefreshIntervalMinutes: 60,
        ),
      ]);
      await store.saveArticles(<Article>[
        Article(
          id: 'article_1',
          sourceId: 'feed_1',
          title: 'Article One',
          publishedAt: DateTime.parse('2026-05-18T12:00:00Z'),
          url: 'https://example.com/article-1',
          readState: ArticleReadState.unread,
          starred: false,
          savedForLater: false,
        ),
      ]);
      await controller.reloadPersistedState();
      await controller.signInWithIdentityCode('AbCd1234EfGh56');
      await controller.setCloudServiceEnabled(true);
      await controller.setCloudAutoSyncEnabled(true);

      await controller.toggleStarred(controller.articles.first);
      await controller.toggleSavedForLater(controller.articles.first);
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(cloudService.uploadLog, <String>['feeds', 'articles']);
    });

    test('does not auto sync content while the auto-sync switch is off',
        () async {
      cloudService.usersByIdentityCode['AbCd1234EfGh56'] = 'Cloud Catal';
      await store.saveFeeds(<FeedSource>[
        FeedSource(
          id: 'feed_1',
          title: 'Feed One',
          url: 'https://example.com/rss.xml',
          enabled: true,
          autoRefreshEnabled: false,
          notificationEnabled: false,
          autoRefreshIntervalMinutes: 60,
        ),
      ]);
      await store.saveArticles(<Article>[
        Article(
          id: 'article_1',
          sourceId: 'feed_1',
          title: 'Article One',
          publishedAt: DateTime.parse('2026-05-18T12:00:00Z'),
          url: 'https://example.com/article-1',
          readState: ArticleReadState.unread,
          starred: false,
          savedForLater: false,
        ),
      ]);
      await controller.reloadPersistedState();
      await controller.signInWithIdentityCode('AbCd1234EfGh56');
      await controller.setCloudServiceEnabled(true);

      await controller.toggleStarred(controller.articles.first);
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(cloudService.uploadLog, isEmpty);
    });

    test(
        'normalizes JPEG, PNG, and WebP cloud avatars to JPEG and rejects unsupported bytes',
        () async {
      const String code = 'AbCd1234EfGh56';
      cloudService.usersByIdentityCode[code] = 'Cloud Catal';
      await controller.signInWithIdentityCode(code);
      await controller.setCloudServiceEnabled(true);

      final img.Image sample = img.Image(width: 16, height: 12);
      final Map<String, Uint8List> validInputs = <String, Uint8List>{
        'jpg': Uint8List.fromList(img.encodeJpg(sample, quality: 85)),
        'png': Uint8List.fromList(img.encodePng(sample)),
        // Minimal 1x1 lossless WebP (VP8L) image.
        'webp': Uint8List.fromList(const <int>[
          0x52, 0x49, 0x46, 0x46, 0x1A, 0x00, 0x00, 0x00,
          0x57, 0x45, 0x42, 0x50, 0x56, 0x50, 0x38, 0x4C,
          0x0D, 0x00, 0x00, 0x00, 0x2F, 0x00, 0x00, 0x00,
          0x10, 0x07, 0x10, 0x11, 0x11, 0x88, 0x88, 0xFE,
          0x07, 0x00,
        ]),
      };

      for (final MapEntry<String, Uint8List> entry in validInputs.entries) {
        cloudService.avatarsByIdentityCode[code] = entry.value;
        await controller.downloadCurrentUserFromCloud();

        final String? avatarPath = controller.currentUser?.avatarPath;
        expect(avatarPath, isNotNull, reason: 'Failed for ${entry.key}');
        final Uint8List savedBytes = await File(avatarPath!).readAsBytes();
        expect(savedBytes.length, greaterThan(3));
        expect(
          savedBytes[0],
          0xFF,
          reason: 'Expected JPEG header for ${entry.key}',
        );
        expect(
          savedBytes[1],
          0xD8,
          reason: 'Expected JPEG header for ${entry.key}',
        );
        expect(
          savedBytes[2],
          0xFF,
          reason: 'Expected JPEG header for ${entry.key}',
        );
      }

      cloudService.avatarsByIdentityCode[code] = Uint8List.fromList(
        const <int>[0x42, 0x4D, 0x00, 0x01, 0x02, 0x03],
      );
      await controller.downloadCurrentUserFromCloud();
      expect(controller.errorMessage, isNotNull);
    });
  });
}
