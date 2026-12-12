import 'dart:ui';

enum RecommendedFeedCategory {
  techAndDev,
  essaysAndCulture,
  designAndProduct,
  openSource,
}

class RecommendedFeed {
  const RecommendedFeed({
    required this.id,
    required this.title,
    required this.url,
    required this.siteUrl,
    required this.category,
    required this.descriptionZhCn,
    required this.descriptionZhHant,
    required this.descriptionEn,
    this.preferredLocale = 'all',
  });

  final String id;
  final String title;
  final String url;
  final String siteUrl;
  final RecommendedFeedCategory category;
  final String descriptionZhCn;
  final String descriptionZhHant;
  final String descriptionEn;
  final String preferredLocale;
}

const List<RecommendedFeed> kRecommendedFeeds = <RecommendedFeed>[
  RecommendedFeed(
    id: 'sspai',
    title: '少数派',
    url: 'https://sspai.com/feed',
    siteUrl: 'https://sspai.com',
    category: RecommendedFeedCategory.designAndProduct,
    descriptionZhCn: '数字生活、效率工具与精选应用评测。',
    descriptionZhHant: '數位生活、效率工具與精選應用評測。',
    descriptionEn:
        'Digital life, productivity workflows, and thoughtful app reviews.',
    preferredLocale: 'zh',
  ),
  RecommendedFeed(
    id: 'ruanyifeng',
    title: '阮一峰的网络日志',
    url: 'https://www.ruanyifeng.com/blog/atom.xml',
    siteUrl: 'https://www.ruanyifeng.com/blog/',
    category: RecommendedFeedCategory.techAndDev,
    descriptionZhCn: '科技爱好者周刊、软件工程与独立观察。',
    descriptionZhHant: '科技愛好者週刊、軟體工程與獨立觀察。',
    descriptionEn:
        'Weekly tech digest, software engineering essays, and web commentary.',
    preferredLocale: 'zh',
  ),
  RecommendedFeed(
    id: 'gcores',
    title: '机核 GCORES',
    url: 'https://www.gcores.com/rss',
    siteUrl: 'https://www.gcores.com',
    category: RecommendedFeedCategory.essaysAndCulture,
    descriptionZhCn: '游戏文化、深度专题与长文漫谈。',
    descriptionZhHant: '遊戲文化、深度專題與長文漫談。',
    descriptionEn: 'Games culture, longform features, and cultural essays.',
    preferredLocale: 'zh',
  ),
  RecommendedFeed(
    id: 'geekpark',
    title: '极客公园',
    url: 'https://www.geekpark.net/rss',
    siteUrl: 'https://www.geekpark.net',
    category: RecommendedFeedCategory.techAndDev,
    descriptionZhCn: '前沿科技动态、产品趋势与行业观察。',
    descriptionZhHant: '前沿科技動態、產品趨勢與產業觀察。',
    descriptionEn: 'Emerging tech news, product trends, and industry insights.',
    preferredLocale: 'zh',
  ),
  RecommendedFeed(
    id: 'hacker-news',
    title: 'Hacker News',
    url: 'https://hnrss.org/frontpage',
    siteUrl: 'https://news.ycombinator.com',
    category: RecommendedFeedCategory.techAndDev,
    descriptionZhCn: '全球开发者社区热议的技术文章与讨论。',
    descriptionZhHant: '全球開發者社群熱議的技術文章與討論。',
    descriptionEn:
        'Frontpage stories and engineering discussions from the developer community.',
    preferredLocale: 'en',
  ),
  RecommendedFeed(
    id: 'github-blog',
    title: 'The GitHub Blog',
    url: 'https://github.blog/feed/',
    siteUrl: 'https://github.blog',
    category: RecommendedFeedCategory.openSource,
    descriptionZhCn: '开源生态、工程实践与开发者工具更新。',
    descriptionZhHant: '開源生態、工程實踐與開發者工具更新。',
    descriptionEn:
        'Open-source stories, engineering deep dives, and developer tooling.',
    preferredLocale: 'all',
  ),
  RecommendedFeed(
    id: 'flutter-blog',
    title: 'Flutter Blog',
    url: 'https://blog.flutter.dev/feed',
    siteUrl: 'https://blog.flutter.dev',
    category: RecommendedFeedCategory.openSource,
    descriptionZhCn: 'Flutter 官方发布说明、渲染架构与跨平台实践。',
    descriptionZhHant: 'Flutter 官方發布說明、渲染架構與跨平台實踐。',
    descriptionEn:
        'Official Flutter releases, rendering architecture, and multi-platform engineering.',
    preferredLocale: 'all',
  ),
  RecommendedFeed(
    id: 'smashing-magazine',
    title: 'Smashing Magazine',
    url: 'https://www.smashingmagazine.com/feed/',
    siteUrl: 'https://www.smashingmagazine.com',
    category: RecommendedFeedCategory.designAndProduct,
    descriptionZhCn: '界面设计、排版美学与前端交互长文。',
    descriptionZhHant: '介面設計、排版美學與前端互動長文。',
    descriptionEn:
        'Practical essays on interface design, typography, and front-end craft.',
    preferredLocale: 'en',
  ),
  RecommendedFeed(
    id: 'daring-fireball',
    title: 'Daring Fireball',
    url: 'https://daringfireball.net/feeds/main',
    siteUrl: 'https://daringfireball.net',
    category: RecommendedFeedCategory.essaysAndCulture,
    descriptionZhCn: '关于产品工艺、消费电子与软件设计的独立评论。',
    descriptionZhHant: '關於產品工藝、消費電子與軟體設計的獨立評論。',
    descriptionEn:
        'Independent commentary on software craft, design, and personal computing.',
    preferredLocale: 'en',
  ),
  RecommendedFeed(
    id: 'the-verge',
    title: 'The Verge',
    url: 'https://www.theverge.com/rss/index.xml',
    siteUrl: 'https://www.theverge.com',
    category: RecommendedFeedCategory.essaysAndCulture,
    descriptionZhCn: '科技文化、硬件评测与数字社会深度报道。',
    descriptionZhHant: '科技文化、硬體評測與數位社會深度報導。',
    descriptionEn: 'Technology, culture, hardware reviews, and digital life.',
    preferredLocale: 'en',
  ),
];

List<RecommendedFeed> recommendedFeedsFor({
  RecommendedFeedCategory? category,
  required Locale locale,
}) {
  final Iterable<RecommendedFeed> filtered = category == null
      ? kRecommendedFeeds
      : kRecommendedFeeds.where(
          (RecommendedFeed item) => item.category == category,
        );
  final bool preferZh = locale.languageCode.toLowerCase() == 'zh';
  int localeRank(RecommendedFeed feed) {
    if (preferZh) {
      if (feed.preferredLocale == 'zh') {
        return 0;
      }
      if (feed.preferredLocale == 'all') {
        return 1;
      }
      return 2;
    }
    if (feed.preferredLocale == 'en') {
      return 0;
    }
    if (feed.preferredLocale == 'all') {
      return 1;
    }
    return 2;
  }

  return filtered.toList(growable: false)
    ..sort(
      (RecommendedFeed first, RecommendedFeed second) =>
          localeRank(first).compareTo(localeRank(second)),
    );
}
