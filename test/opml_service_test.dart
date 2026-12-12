import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rsstool/src/models/feed_source.dart';
import 'package:rsstool/src/services/opml_service.dart';

void main() {
  test('imports nested OPML, normalizes and deduplicates URLs', () {
    final entries = OpmlService().parse(utf8.encode(
      '<opml version="2.0"><body><outline text="Tech">'
      '<outline text="Dart"><outline text="News &amp; notes" xmlUrl="https://EXAMPLE.com/feed#fragment"/>'
      '<outline text="Duplicate" xmlUrl="https://example.com/feed"/></outline>'
      '</outline></body></opml>',
    ));
    expect(entries, hasLength(1));
    expect(entries.single.groups, <String>['Tech', 'Dart']);
    expect(entries.single.title, 'News & notes');
    final feed = FeedSource(
      id: 'old-id', title: entries.single.title, url: entries.single.url,
      folderId: entries.single.folderId, enabled: true, autoRefreshEnabled: false,
      notificationEnabled: false, autoRefreshIntervalMinutes: 60,
    );
    final roundTrip = OpmlService().parse(utf8.encode(OpmlService().encode([feed])));
    expect(roundTrip.single.groups, entries.single.groups);
    expect(roundTrip.single.url, 'https://example.com/feed');
    expect(roundTrip.single.title, 'News & notes');
  });

  test('rejects invalid and non-http subscription URLs', () {
    expect(() => OpmlService().parse(utf8.encode('<html/>')), throwsFormatException);
    expect(() => OpmlService().parse(utf8.encode(
      '<opml><body><outline xmlUrl="file:///secret"/></body></opml>',
    )), throwsFormatException);
  });
}
