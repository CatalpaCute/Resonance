import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rsstool/src/models/article.dart';
import 'package:rsstool/src/models/feed_source.dart';
import 'package:rsstool/src/services/cloud_service_router.dart';
import 'package:rsstool/src/services/json_store.dart';
import 'package:rsstool/src/services/rss_service.dart';
import 'package:rsstool/src/state/reader_controller.dart';

import 'test_support/fake_official_cloud_service.dart';

class _PausedCloud extends FakeOfficialCloudService {
  final started = Completer<void>();
  final resume = Completer<void>();

  @override
  Future<void> uploadFeeds(String identityCode, Object payload) async {
    if (!started.isCompleted) {
      started.complete();
      await resume.future;
    }
    await super.uploadFeeds(identityCode, payload);
  }
}

void main() {
  const code = 'AbCd1234EfGh56';
  late ReaderController controller;
  late _PausedCloud cloud;
  late JsonStore store;
  setUp(() async {
    final directory = await Directory.systemTemp.createTemp('reader_sync_');
    store = JsonStore(documentsDirectoryResolver: () async => directory);
    cloud = _PausedCloud()..usersByIdentityCode[code] = 'Reader';
    controller = ReaderController(
      store: store,
      cloudServiceResolver: DefaultCloudServiceResolver(
        officialCloudService: cloud,
      ),
      rssService: RssService(),
      contentAutoSyncDebounceDuration: Duration.zero,
    );
    addTearDown(() async {
      controller.dispose();
      await store.close();
      await directory.delete(recursive: true);
    });
    await store.saveFeeds(const [
      FeedSource(
        id: 'one',
        title: 'Journal',
        url: 'https://example.org/rss',
        enabled: true,
        autoRefreshEnabled: false,
        notificationEnabled: false,
        autoRefreshIntervalMinutes: 60,
      ),
    ]);
    await store.saveArticles([
      Article(
        id: 'entry',
        sourceId: 'one',
        title: 'Entry',
        publishedAt: DateTime.utc(2020),
        url: 'https://example.org/1',
        readState: ArticleReadState.unread,
        starred: false,
        savedForLater: false,
      ),
    ]);
    await controller.initialize();
    await controller.signInWithIdentityCode(code);
    await controller.setCloudServiceEnabled(true);
  });

  test(
    'an upload finishing after sign out cannot reactivate the session',
    () async {
      final upload = controller.uploadCurrentUserToCloud();
      await cloud.started.future;
      await controller.signOutUser();
      final message = controller.statusMessage;
      cloud.resume.complete();
      await upload;
      expect(controller.currentUser, isNull);
      expect(controller.isBusy, isFalse);
      expect(controller.statusMessage, message);
      expect((await store.loadCurrentUserSession()).isSignedIn, isFalse);
      expect(cloud.uploadLog, ['feeds']);
    },
  );

  test('malformed cloud collection cannot erase the local library', () async {
    cloud.feedsByIdentityCode[code] = {'feeds': []};
    cloud.articlesByIdentityCode[code] = {'articles': 'invalid'};

    await controller.downloadCurrentUserFromCloud();

    final snapshot = await store.load();
    expect(snapshot.feeds.single.id, 'one');
    expect(snapshot.articles.single.id, 'entry');
  });

  test('invalid rows cannot be silently skipped during restore', () async {
    cloud.feedsByIdentityCode[code] = {'feeds': [null]};
    cloud.articlesByIdentityCode[code] = {'articles': []};

    await controller.downloadCurrentUserFromCloud();

    final snapshot = await store.load();
    expect(snapshot.feeds.single.id, 'one');
    expect(snapshot.articles.single.id, 'entry');
  });

  test('local changes during auto upload cause a second snapshot', () async {
    final synced = Completer<void>();
    controller.addListener(() {
      if (cloud.uploadLog.length == 4 && !synced.isCompleted) synced.complete();
    });
    await controller.setCloudAutoSyncEnabled(true);
    await controller.toggleStarred(controller.articles.single);
    await cloud.started.future;
    await controller.toggleSavedForLater(controller.articles.single);
    cloud.resume.complete();
    await synced.future.timeout(const Duration(seconds: 10));
    expect(cloud.uploadLog, ['feeds', 'articles', 'feeds', 'articles']);
    final rows = cloud.articlesByIdentityCode[code]!['articles'] as List;
    expect(rows.single['savedForLater'], isTrue);
    expect(rows.single['starred'], isTrue);
  });
}
