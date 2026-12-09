import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rsstool/src/services/rss_service.dart';

void main() {
  test('discovers relative alternate links, deduplicates, ignores unsafe URLs', () {
    final candidates = RssService().discoverFromHtml(
      '<html><head><base href="/blog/"><link rel="alternate" type="application/rss+xml" href="feed.xml">'
      '<link rel="alternate" type="application/rss+xml" href="feed.xml#duplicate">'
      '<link rel="alternate" type="application/atom+xml" href="javascript:alert(1)">'
      '<link rel="stylesheet" type="text/css" href="/style.css"></head></html>',
      Uri.parse('https://example.com/'),
    );
    expect(candidates.map((item) => item.url), <String>['https://example.com/blog/feed.xml']);
  });

  test('sends validators and reuses cached feed on HTTP 304', () async {
    int calls = 0;
    final service = RssService(clientFactory: () => MockClient((request) async {
      calls++;
      if (calls == 1) {
        return http.Response('<rss version="2.0"><channel><title>Feed</title><link>https://example.com</link></channel></rss>',
            200, headers: <String, String>{'etag': '"version1"'});
      }
      expect(request.headers['if-none-match'], '"version1"');
      return http.Response('', 304);
    }));
    final first = await service.fetchFeed('https://example.com/feed');
    final second = await service.fetchFeed('https://example.com/feed');
    expect(second, same(first));
    expect(calls, 2);
  });

  test('limits worker fan-out and keeps result ordering', () async {
    int active = 0;
    int peak = 0;
    final values = await RssService.mapBounded<int, int>(
      List<int>.generate(30, (index) => index), (value) async {
        active++;
        if (active > peak) {
          peak = active;
        }
        await Future<void>.delayed(const Duration(milliseconds: 1));
        active--;
        return value * 2;
      },
    );
    expect(peak, lessThanOrEqualTo(RssService.maxConcurrentRequests));
    expect(values, List<int>.generate(30, (index) => index * 2));
  });

  test('does not retry before a long Retry-After expires', () async {
    int calls = 0;
    final service = RssService(clientFactory: () => MockClient((request) async {
      calls++;
      return http.Response('', 429, headers: <String, String>{'retry-after': '300'});
    }));
    await expectLater(service.fetchFeed('https://example.com/feed'), throwsA(isA<Exception>()));
    expect(calls, 1);
  });
}
