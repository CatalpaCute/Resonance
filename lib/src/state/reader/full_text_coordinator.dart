import '../../localization/app_strings.dart';
import '../../models/article.dart';
import '../../models/full_text_cache.dart';
import '../../services/full_text_extractor.dart';
import '../../services/json_store.dart';

class FullTextCoordinator {
  FullTextCoordinator({
    required JsonStore store,
    required FullTextExtractor extractor,
    required this.articleForId,
    required this.ready,
    required this.strings,
    required this.onChanged,
    required this.onStatus,
  }) : _store = store,
       _fullTextExtractor = extractor;
  final JsonStore _store;
  final FullTextExtractor _fullTextExtractor;
  final Article? Function(String) articleForId;
  final bool Function() ready;
  final AppStrings Function() strings;
  final void Function() onChanged;
  final void Function(String) onStatus;
  Set<String> _cachedFullTextIds = <String>{};
  final Map<String, CachedFullText> _loadedFullTexts =
      <String, CachedFullText>{};
  final Set<String> _activeFullTextIds = <String>{};
  final Set<String> _extractingFullTextIds = <String>{};
  final Map<String, String> _fullTextErrors = <String, String>{};

  void invalidate(String id) {
    _loadedFullTexts.remove(id);
    _activeFullTextIds.remove(id);
    _cachedFullTextIds.remove(id);
    _fullTextErrors.remove(id);
  }

  Future<void> load() async {
    _cachedFullTextIds = await _store.loadCachedFullTextIds();
    _loadedFullTexts.removeWhere(
      (id, entry) =>
          !_cachedFullTextIds.contains(id) ||
          articleForId(id)?.url.trim() != entry.url,
    );
    _activeFullTextIds.retainAll(_loadedFullTexts.keys);
    _fullTextErrors.removeWhere((id, _) => articleForId(id) == null);
  }

  bool isViewingFullText(String articleId) {
    return _activeFullTextIds.contains(articleId) &&
        _loadedFullTexts.containsKey(articleId);
  }

  bool hasCachedFullText(String articleId) {
    return _cachedFullTextIds.contains(articleId) ||
        _loadedFullTexts.containsKey(articleId);
  }

  bool isExtractingFullText(String articleId) {
    return _extractingFullTextIds.contains(articleId);
  }

  String? fullTextErrorFor(String articleId) {
    return _fullTextErrors[articleId];
  }

  CachedFullText? activeFullTextFor(String articleId) {
    if (!_activeFullTextIds.contains(articleId)) {
      return null;
    }
    return _loadedFullTexts[articleId];
  }

  void useOriginalContentForArticle(String articleId) {
    final bool removedActive = _activeFullTextIds.remove(articleId);
    final bool removedError = _fullTextErrors.remove(articleId) != null;
    if (removedActive || removedError) {
      onChanged();
    }
  }

  void dismissFullTextError(String articleId) {
    if (_fullTextErrors.remove(articleId) != null) {
      onChanged();
    }
  }

  Future<void> toggleFullTextForArticle(Article article) async {
    if (isViewingFullText(article.id)) {
      useOriginalContentForArticle(article.id);
      return;
    }
    await extractFullTextForArticle(article);
  }

  Future<void> extractFullTextForArticle(
    Article article, {
    bool forceRefresh = false,
  }) async {
    final String articleId = article.id;
    if (!ready() ||
        articleForId(articleId)?.url != article.url ||
        _extractingFullTextIds.contains(articleId)) {
      return;
    }

    _fullTextErrors.remove(articleId);

    if (!forceRefresh) {
      final CachedFullText? inMemory = _loadedFullTexts[articleId];
      if (inMemory != null) {
        _activeFullTextIds.add(articleId);
        onChanged();
        return;
      }
      if (_cachedFullTextIds.contains(articleId)) {
        final CachedFullText? stored = await _store.loadFullTextCache(
          articleId,
        );
        if (!ready() || articleForId(articleId)?.url != article.url) return;
        if (stored != null && stored.url == article.url.trim()) {
          _loadedFullTexts[articleId] = stored;
          _activeFullTextIds.add(articleId);
          onChanged();
          return;
        }
        _cachedFullTextIds.remove(articleId);
      }
    }

    if (article.url.trim().isEmpty) {
      _fullTextErrors[articleId] = strings().fullTextMissingUrl;
      onChanged();
      return;
    }

    _extractingFullTextIds.add(articleId);
    onChanged();

    try {
      final ExtractedFullText extracted = await _fullTextExtractor
          .extractFromUrl(article.url);
      if (!ready() || articleForId(articleId)?.url != article.url) return;
      final CachedFullText entry = CachedFullText(
        articleId: articleId,
        url: article.url.trim(),
        contentHtml: extracted.contentHtml,
        contentText: extracted.contentText,
        fetchedAt: DateTime.now().toUtc(),
        title: extracted.title,
      );
      if (!await _store.saveFullTextCache(entry) ||
          articleForId(articleId)?.url != article.url) {
        return;
      }
      _cachedFullTextIds.add(articleId);
      _loadedFullTexts[articleId] = entry;
      _activeFullTextIds.add(articleId);
      onStatus(strings().fullTextLoadedStatus);
    } on Object {
      if (articleForId(articleId)?.url == article.url) {
        _fullTextErrors[articleId] = strings().fullTextExtractionFailed;
      }
    } finally {
      _extractingFullTextIds.remove(articleId);
      onChanged();
    }
  }
}
