import 'article.dart';

/// Publisher identity wins over URL. Legacy records keep their original IDs.
class ArticleIdentityIndex {
  ArticleIdentityIndex(Iterable<Article> articles) {
    for (final Article article in articles) {
      put(article);
    }
  }

  final Map<String, Article> byId = <String, Article>{};
  final Map<(String, String), Article> _byIdentity = <(String, String), Article>{};
  final Map<(String, String), Set<String>> _urlIds = <(String, String), Set<String>>{};

  static String urlKey(String value) {
    final Uri? uri = Uri.tryParse(value.trim());
    if (uri == null || !uri.hasAuthority) {
      return value.trim();
    }
    return uri.replace(
      scheme: uri.scheme.toLowerCase(),
      host: uri.host.toLowerCase(),
      path: uri.path.isEmpty ? '/' : uri.path,
    ).toString();
  }

  void put(Article article) {
    final Article? previous = byId[article.id];
    if (previous != null) {
      final String oldUrl = urlKey(previous.url);
      _urlIds[(previous.sourceId, oldUrl)]?.remove(previous.id);
      final String? oldIdentity = previous.entryIdentity;
      if (oldIdentity != null &&
          _byIdentity[(previous.sourceId, oldIdentity)]?.id == previous.id) {
        _byIdentity.remove((previous.sourceId, oldIdentity));
      }
    }
    byId[article.id] = article;
    final String? identity = article.entryIdentity;
    if (identity != null) {
      _byIdentity[(article.sourceId, identity)] = article;
    }
    final String url = urlKey(article.url);
    if (url.isNotEmpty) {
      _urlIds.putIfAbsent((article.sourceId, url), () => <String>{}).add(article.id);
    }
  }

  Article? match(Article candidate) {
    final Article? byCandidateId = byId[candidate.id];
    if (byCandidateId != null && byCandidateId.sourceId != candidate.sourceId) {
      throw StateError('Article ID collision: ${candidate.id}');
    }
    final String? identity = candidate.entryIdentity;
    if (identity != null) {
      final Article? exact = _byIdentity[(candidate.sourceId, identity)];
      if (exact != null) {
        return exact;
      }
    }
    if (byCandidateId != null) {
      return byCandidateId;
    }
    final String url = urlKey(candidate.url);
    if (url.isEmpty) {
      return null;
    }
    final Set<String> ids = _urlIds[(candidate.sourceId, url)] ?? <String>{};
    final List<Article> matches = ids.map((id) => byId[id]!).where(
      (article) => identity == null || article.entryIdentity == null ||
          article.entryIdentity == identity,
    ).toList();
    return matches.length == 1 ? matches.single : null;
  }

  static Article merge(Article candidate, Article? existing) {
    return candidate.copyWith(
      id: existing?.id ?? candidate.id,
      entryIdentity: candidate.entryIdentity ?? existing?.entryIdentity,
      publishedAt: candidate.publishedAtEstimated && existing != null
          ? existing.publishedAt : candidate.publishedAt.toUtc(),
      publishedAtEstimated: candidate.publishedAtEstimated &&
          (existing?.publishedAtEstimated ?? true),
      readState: existing?.readState ?? ArticleReadState.unread,
      starred: existing?.starred ?? false,
      savedForLater: existing?.savedForLater ?? false,
    );
  }
}
