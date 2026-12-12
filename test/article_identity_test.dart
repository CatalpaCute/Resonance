import 'package:flutter_test/flutter_test.dart';
import 'package:rsstool/src/models/article.dart';
import 'package:rsstool/src/models/article_identity.dart';
import 'package:rsstool/src/services/rss_service.dart';

void main() {
  final RssService rss = RssService();
  ParsedArticleDraft parse(String link, String guid) => rss.parseFeedXml(
    '<rss><channel><title>News</title><item><title>Story</title>'
    '<guid isPermaLink="false">$guid</guid>$link<description>Body</description>'
    '</item></channel></rss>',
    sourceUrl: 'https://example.com/feed',
  ).articles.single;

  Article toArticle(ParsedArticleDraft draft) => Article(
    id: rss.stableArticleId('source', draft), sourceId: 'source',
    title: draft.title, url: draft.url, publishedAt: draft.publishedAt,
    entryIdentity: draft.entryIdentity, publishedAtEstimated: draft.publishedAtEstimated,
    readState: ArticleReadState.unread, starred: false, savedForLater: false,
  );

  test('GUID survives URL changes and preserves legacy ID and reading state', () {
    final first = toArticle(parse('<link>https://example.com/old</link>', 'item-1'));
    final old = first.copyWith(id: 'legacy-id', starred: true,
        readState: ArticleReadState.read, publishedAt: DateTime.utc(2020));
    final index = ArticleIdentityIndex([old]);
    final next = toArticle(parse('<link>https://example.com/new</link>', 'item-1'));
    expect(first.id, next.id);
    final merged = ArticleIdentityIndex.merge(next, index.match(next));
    expect(merged.id, 'legacy-id');
    expect(merged.starred, isTrue);
    expect(merged.readState, ArticleReadState.read);
    expect(merged.publishedAt, DateTime.utc(2020));
    expect(merged.url, 'https://example.com/new');
  });

  test('adopts a GUID on a legacy URL match without replacing legacy ID', () {
    final candidate = toArticle(parse('<link>https://example.com/a</link>', 'one'));
    final legacy = Article(
      id: 'old', sourceId: 'source', title: 'Old', url: candidate.url,
      publishedAt: DateTime.utc(2021), readState: ArticleReadState.read,
      starred: true, savedForLater: true,
    );
    final index = ArticleIdentityIndex([legacy]);
    final adopted = ArticleIdentityIndex.merge(candidate, index.match(candidate));
    index.put(adopted);
    expect(adopted.id, 'old');
    expect(adopted.entryIdentity, candidate.entryIdentity);
    expect(adopted.publishedAt, legacy.publishedAt);
    final distinct = toArticle(parse('<link>https://example.com/a</link>', 'two'));
    expect(index.match(distinct), isNull);
  });

  test('retains linkless GUID entries and stable dates for missing timestamps', () {
    final draft = parse('', 'linkless');
    expect(draft.url, isEmpty);
    expect(draft.publishedAtEstimated, isTrue);
    expect(rss.stableArticleId('source', draft), rss.stableArticleId('source', parse('', 'linkless')));
  });
}
