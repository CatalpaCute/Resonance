import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rsstool/src/models/archived_source.dart';
import 'package:rsstool/src/models/article.dart';
import 'package:rsstool/src/models/feed_source.dart';
import 'package:rsstool/src/models/reader_settings.dart';
import 'package:rsstool/src/services/cloud_service_router.dart';
import 'package:rsstool/src/services/full_text_extractor.dart';
import 'package:rsstool/src/services/json_store.dart';
import 'package:rsstool/src/services/rss_service.dart';
import 'package:rsstool/src/state/reader_controller.dart';

import 'test_support/fake_official_cloud_service.dart';

void main() {
  group('FullTextExtractor', () {
    test('extracts main article body, cleans boilerplate, and resolves URLs',
        () {
      const String sampleHtml = '''
<!doctype html>
<html>
  <head>
    <title>Site Name</title>
    <meta property="og:title" content="Deep Dive into Local-First RSS" />
  </head>
  <body>
    <header><nav><a href="/">Home</a><a href="/about">About</a></nav></header>
    <aside class="sidebar">Subscribe to our newsletter for weekly updates!</aside>
    <main>
      <article class="post-content">
        <h1>Deep Dive into Local-First RSS</h1>
        <p style="color: red" onclick="alert(1)">
          Local-first RSS readers keep your reading archive fast, private, and resilient even when you are completely offline.
        </p>
        <p>
          By separating feed syncing from on-demand full-text extraction, readers can read clean essays without clutter or trackers.
        </p>
        <img data-src="/images/diagram.png" alt="Architecture" />
        <img src="/pixel.gif" width="1" height="1" />
        <p>Read the <a href="/specs/v2">full specification</a> for details.</p>
      </article>
      <div class="comments-section">User comment noise that should be stripped.</div>
    </main>
    <footer>Copyright Example</footer>
    <script>console.log('tracking');</script>
  </body>
</html>
''';

      final FullTextExtractor extractor = FullTextExtractor();
      final ExtractedFullText result = extractor.extractFromHtml(
        sampleHtml,
        baseUri: Uri.parse('https://blog.example.com/posts/local-first'),
      );

      expect(result.title, 'Deep Dive into Local-First RSS');
      expect(result.contentText, contains('Local-first RSS readers'));
      expect(result.contentText, isNot(contains('newsletter')));
      expect(result.contentText, isNot(contains('User comment noise')));
      expect(
        result.contentHtml,
        contains('https://blog.example.com/images/diagram.png'),
      );
      expect(
        result.contentHtml,
        contains('https://blog.example.com/specs/v2'),
      );
      expect(result.contentHtml, isNot(contains('pixel.gif')));
      expect(result.contentHtml, isNot(contains('onclick')));
      expect(result.contentHtml, isNot(contains('style=')));
    });

    test('throws FormatException when page has too little readable content',
        () {
      final FullTextExtractor extractor = FullTextExtractor();
      expect(
        () => extractor
            .extractFromHtml('<html><body><p>Too short.</p></body></html>'),
        throwsFormatException,
      );
    });
  });

  group('ReaderController full-text caching & fallback', () {
    late Directory documentsDir;
    late JsonStore store;
    late FakeOfficialCloudService cloudService;

    const FeedSource source = FeedSource(
      id: 'feed-ft',
      title: 'Summary Feed',
      url: 'https://summary.example.com/rss.xml',
      enabled: true,
      autoRefreshEnabled: false,
      notificationEnabled: false,
      autoRefreshIntervalMinutes: 1440,
    );

    final Article article = Article(
      id: 'art-ft-1',
      sourceId: 'feed-ft',
      title: 'Summary Only Post',
      publishedAt: DateTime.utc(2026, 5, 10),
      summary: 'Original RSS summary.',
      summaryHtml: '<p>Original RSS summary.</p>',
      url: 'https://summary.example.com/posts/1',
      readState: ArticleReadState.unread,
      starred: false,
      savedForLater: false,
    );

    setUp(() async {
      documentsDir =
          await Directory.systemTemp.createTemp('rsstool_fulltext_');
      cloudService = FakeOfficialCloudService();
      store = JsonStore(
        documentsDirectoryResolver: () async => documentsDir,
      );
      await store.saveAll(
        feeds: <FeedSource>[source],
        articles: <Article>[article],
        settings: ReaderSettings.defaults,
      );
      await store.close();
    });

    tearDown(() async {
      await store.close();
      if (await documentsDir.exists()) {
        await documentsDir.delete(recursive: true);
      }
    });

    test(
        'caches extracted full text offline across restarts and allows instant fallback',
        () async {
      int fetchCount = 0;
      final MockClient mockClient = MockClient((http.Request request) async {
        fetchCount += 1;
        return http.Response(
          '<html><body><article>'
          '<p>This is the full extracted article body that goes far beyond the brief RSS summary provided in the original feed.</p>'
          '<p>Second paragraph ensures sufficient length and punctuation for extraction scoring.</p>'
          '</article></body></html>',
          200,
          headers: const <String, String>{
            'content-type': 'text/html; charset=utf-8',
          },
        );
      });

      store = JsonStore(documentsDirectoryResolver: () async => documentsDir);
      ReaderController controller = ReaderController(
        store: store,
        cloudServiceResolver: DefaultCloudServiceResolver(
          officialCloudService: cloudService,
        ),
        rssService: RssService(),
        fullTextExtractor: FullTextExtractor(client: mockClient),
        contentAutoSyncDebounceDuration: const Duration(milliseconds: 20),
      );
      await controller.initialize();

      await controller.toggleFullTextForArticle(article);
      expect(fetchCount, 1);
      expect(controller.isViewingFullText(article.id), isTrue);
      expect(controller.hasCachedFullText(article.id), isTrue);
      expect(
        controller.activeFullTextFor(article.id)?.contentText,
        contains('full extracted article body'),
      );

      controller.useOriginalContentForArticle(article.id);
      expect(controller.isViewingFullText(article.id), isFalse);
      expect(controller.activeFullTextFor(article.id), isNull);
      expect(controller.articles.first.summary, 'Original RSS summary.');

      controller.dispose();
      await store.close();

      store = JsonStore(documentsDirectoryResolver: () async => documentsDir);
      controller = ReaderController(
        store: store,
        cloudServiceResolver: DefaultCloudServiceResolver(
          officialCloudService: cloudService,
        ),
        rssService: RssService(),
        fullTextExtractor: FullTextExtractor(client: mockClient),
        contentAutoSyncDebounceDuration: const Duration(milliseconds: 20),
      );
      await controller.initialize();
      expect(controller.hasCachedFullText(article.id), isTrue);

      await controller.toggleFullTextForArticle(article);
      expect(fetchCount, 1);
      expect(controller.isViewingFullText(article.id), isTrue);
      expect(
        controller.activeFullTextFor(article.id)?.contentText,
        contains('full extracted article body'),
      );

      await controller.removeFeed(
        source.id,
        policy: FeedRemovalPolicy.deleteAll,
      );
      expect(controller.hasCachedFullText(article.id), isFalse);
      expect(await store.loadFullTextCache(article.id), isNull);

      controller.dispose();
    });

    test('a late extraction cannot recreate deleted offline content', () async {
      final started = Completer<void>();
      final response = Completer<http.Response>();
      final client = MockClient((request) async {
        started.complete();
        return response.future;
      });
      store = JsonStore(documentsDirectoryResolver: () async => documentsDir);
      final controller = ReaderController(
        store: store,
        cloudServiceResolver: DefaultCloudServiceResolver(
          officialCloudService: cloudService,
        ),
        rssService: RssService(),
        fullTextExtractor: FullTextExtractor(client: client),
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      final pending = controller.extractFullTextForArticle(article);
      await started.future;
      await controller.removeFeed(
        source.id,
        policy: FeedRemovalPolicy.deleteAll,
      );
      response.complete(
        http.Response(
          '<article><p>This is the full extracted article body that goes far beyond the brief RSS summary provided in the original feed.</p>'
          '<p>Second paragraph ensures sufficient length and punctuation for extraction scoring.</p></article>',
          200,
        ),
      );
      await pending;
      expect(controller.fullTextErrorFor(article.id), isNull);
      expect(controller.hasCachedFullText(article.id), isFalse);
      expect(await store.loadFullTextCache(article.id), isNull);
    });

    test(
        'preserves original RSS content and records error when extraction fails',
        () async {
      final MockClient failingClient = MockClient((http.Request request) async {
        return http.Response('Not Found', 404);
      });

      store = JsonStore(documentsDirectoryResolver: () async => documentsDir);
      final ReaderController controller = ReaderController(
        store: store,
        cloudServiceResolver: DefaultCloudServiceResolver(
          officialCloudService: cloudService,
        ),
        rssService: RssService(),
        fullTextExtractor: FullTextExtractor(client: failingClient),
        contentAutoSyncDebounceDuration: const Duration(milliseconds: 20),
      );
      await controller.initialize();

      await controller.toggleFullTextForArticle(article);
      expect(controller.isViewingFullText(article.id), isFalse);
      expect(controller.fullTextErrorFor(article.id), isNotNull);
      expect(controller.articles.first.summary, 'Original RSS summary.');

      controller.dispose();
    });
  });
}
