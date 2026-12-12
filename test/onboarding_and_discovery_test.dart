import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:rsstool/src/models/app_route.dart';
import 'package:rsstool/src/models/feed_source.dart';
import 'package:rsstool/src/models/recommended_feed.dart';
import 'package:rsstool/src/services/cloud_service_router.dart';
import 'package:rsstool/src/services/json_store.dart';
import 'package:rsstool/src/services/rss_service.dart';
import 'package:rsstool/src/state/reader_controller.dart';

import 'test_support/fake_official_cloud_service.dart';

class _StubRssService extends RssService {
  _StubRssService({
    required this.responses,
  });

  final Map<String, ParsedFeedResult> responses;
  int fetchCalls = 0;

  @override
  Future<ParsedFeedResult> fetchSubscription(FeedSource source) async {
    final url = source.url;
    fetchCalls += 1;
    final ParsedFeedResult? result = responses[url];
    if (result == null) {
      throw Exception('Network error for $url');
    }
    return result;
  }
}

void main() {
  group('Recommended feeds catalog', () {
    test('contains unique ids, valid https URLs, and localized descriptions',
        () {
      final Set<String> ids = <String>{};
      final Set<String> urls = <String>{};
      for (final RecommendedFeed feed in kRecommendedFeeds) {
        expect(ids.add(feed.id), isTrue);
        expect(urls.add(feed.url), isTrue);
        final Uri? parsed = Uri.tryParse(feed.url);
        expect(parsed, isNotNull);
        expect(parsed!.scheme, 'https');
        expect(feed.descriptionZhCn.trim(), isNotEmpty);
        expect(feed.descriptionZhHant.trim(), isNotEmpty);
        expect(feed.descriptionEn.trim(), isNotEmpty);
      }
    });

    test('filters by category and prioritizes locale-matching feeds', () {
      final List<RecommendedFeed> zhFeeds = recommendedFeedsFor(
        locale: const Locale('zh', 'CN'),
      );
      final List<RecommendedFeed> enFeeds = recommendedFeedsFor(
        locale: const Locale('en'),
      );
      expect(zhFeeds.first.preferredLocale, 'zh');
      expect(enFeeds.first.preferredLocale, 'en');

      final List<RecommendedFeed> openSourceOnly = recommendedFeedsFor(
        category: RecommendedFeedCategory.openSource,
        locale: const Locale('en'),
      );
      expect(openSourceOnly, isNotEmpty);
      expect(
        openSourceOnly.every(
          (RecommendedFeed item) =>
              item.category == RecommendedFeedCategory.openSource,
        ),
        isTrue,
      );
    });
  });

  group('ReaderController onboarding & recommended discovery', () {
    late Directory documentsDir;
    late JsonStore store;
    late FakeOfficialCloudService cloudService;

    setUp(() async {
      documentsDir =
          await Directory.systemTemp.createTemp('rsstool_onboarding_');
      cloudService = FakeOfficialCloudService();
      store = JsonStore(
        documentsDirectoryResolver: () async => documentsDir,
      );
    });

    tearDown(() async {
      await store.close();
      if (await documentsDir.exists()) {
        await documentsDir.delete(recursive: true);
      }
    });

    test(
        'adds selected recommended feeds, handles partial failure, and exits empty onboarding state',
        () async {
      final RecommendedFeed workingFeed = kRecommendedFeeds.first;
      final RecommendedFeed failingFeed = kRecommendedFeeds[1];
      final _StubRssService rssService = _StubRssService(
        responses: <String, ParsedFeedResult>{
          workingFeed.url: ParsedFeedResult(
            title: workingFeed.title,
            url: workingFeed.url,
            siteUrl: workingFeed.siteUrl,
            articles: <ParsedArticleDraft>[
              ParsedArticleDraft(
                title: 'Starter Article',
                url: '${workingFeed.siteUrl}/post-1',
                publishedAt: DateTime.utc(2026, 5, 12),
                summary: 'Welcome essay.',
              ),
            ],
          ),
        },
      );

      final ReaderController controller = ReaderController(
        store: store,
        cloudServiceResolver: DefaultCloudServiceResolver(
          officialCloudService: cloudService,
        ),
        rssService: rssService,
        contentAutoSyncDebounceDuration: const Duration(milliseconds: 20),
      );
      await controller.initialize();

      expect(controller.isFirstLaunchEmptyLibrary, isTrue);
      expect(controller.isFeedUrlSubscribed(workingFeed.url), isFalse);

      final int added = await controller.addRecommendedFeeds(
        <RecommendedFeed>[workingFeed, failingFeed],
        navigateToReading: true,
      );

      expect(added, 1);
      expect(controller.isFirstLaunchEmptyLibrary, isFalse);
      expect(controller.isFeedUrlSubscribed(workingFeed.url), isTrue);
      expect(controller.currentRoute, AppRouteId.allArticles);
      expect(controller.articles, hasLength(1));

      final int duplicateAdded = await controller.addRecommendedFeeds(
        <RecommendedFeed>[workingFeed],
      );
      expect(duplicateAdded, 0);
      expect(rssService.fetchCalls, 2);

      controller.dispose();
    });

    test(
        'quickAddFeedFromOnboarding adds a feed and keeps user on reading route',
        () async {
      const String feedUrl = 'https://example.com/feed.xml';
      final _StubRssService rssService = _StubRssService(
        responses: <String, ParsedFeedResult>{
          feedUrl: ParsedFeedResult(
            title: 'Example Blog',
            url: feedUrl,
            siteUrl: 'https://example.com',
            articles: <ParsedArticleDraft>[
              ParsedArticleDraft(
                title: 'Hello World',
                url: 'https://example.com/hello',
                publishedAt: DateTime.utc(2026, 5, 12),
                summary: 'First post.',
              ),
            ],
          ),
        },
      );

      final ReaderController controller = ReaderController(
        store: store,
        cloudServiceResolver: DefaultCloudServiceResolver(
          officialCloudService: cloudService,
        ),
        rssService: rssService,
        contentAutoSyncDebounceDuration: const Duration(milliseconds: 20),
      );
      await controller.initialize();

      final bool ok = await controller.quickAddFeedFromOnboarding(url: feedUrl);
      expect(ok, isTrue);
      expect(controller.isFirstLaunchEmptyLibrary, isFalse);
      expect(controller.currentRoute, AppRouteId.allArticles);
      expect(controller.feeds, hasLength(1));
      expect(controller.articles, hasLength(1));

      controller.dispose();
    });
  });
}
