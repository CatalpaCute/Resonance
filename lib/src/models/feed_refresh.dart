import 'article.dart';
import 'feed_source.dart';

// Existing transaction callers can submit parsed articles without HTTP metadata.
typedef FeedRefreshInput = ({
  FeedSource source,
  String? fetchedTitle,
  String? fetchedSiteUrl,
  String? fetchedIconUrl,
  List<Article> articles,
});

class FeedRefresh {
  const FeedRefresh(this.input, {this.validators, this.notModified = false});

  final FeedRefreshInput input;
  final FeedValidators? validators;
  final bool notModified;

  FeedRefresh forSource(FeedSource source) => FeedRefresh(
    (
      source: source,
      fetchedTitle: input.fetchedTitle,
      fetchedSiteUrl: input.fetchedSiteUrl,
      fetchedIconUrl: input.fetchedIconUrl,
      articles: input.articles,
    ),
    validators: validators,
    notModified: notModified,
  );
}

typedef RefreshSummary = ({
  List<FeedSource> updatedSources,
  List<Article> newArticles,
});

typedef RefreshCommit = ({
  List<FeedSource> updatedSources,
  List<Article> newArticles,
  List<Article> changedArticles,
});
