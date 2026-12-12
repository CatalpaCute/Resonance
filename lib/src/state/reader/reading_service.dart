import '../../models/article.dart';
import '../../models/reading_position.dart';
import '../../services/json_store.dart';

class ReadingService {
  ReadingService({
    required JsonStore store,
    required this.articleForId,
    required this.ready,
    required this.onCommitted,
  }) : _store = store;
  final JsonStore _store;
  final Article? Function(String) articleForId;
  final bool Function() ready;
  final Future<void> Function(Article?) onCommitted;
  Map<String, ArticleReadingPosition> _readingPositions =
      <String, ArticleReadingPosition>{};

  Future<void> load() async {
    _readingPositions = await _store.loadReadingPositions();
  }

  Future<void> markOpened(String id) =>
      _updateArticle(id, readState: ArticleReadState.read);

  Future<void> markArticleAsRead(Article article) async {
    final Article? current = articleForId(article.id);
    if (current == null || current.isRead) {
      return;
    }
    await markOpened(current.id);
  }

  ArticleReadingPosition? readingPositionFor(String articleId) {
    return _readingPositions[articleId];
  }

  Future<void> saveReadingPosition({
    required String articleId,
    required double scrollOffset,
    required double progressRatio,
  }) async {
    if (!ready() || articleForId(articleId) == null) {
      return;
    }
    final double normalizedOffset = scrollOffset.isFinite && scrollOffset > 0
        ? scrollOffset
        : 0;
    final double normalizedRatio = progressRatio.isFinite
        ? progressRatio.clamp(0.0, 1.0).toDouble()
        : 0;
    final ArticleReadingPosition candidate = ArticleReadingPosition(
      articleId: articleId,
      scrollOffset: normalizedOffset,
      progressRatio: normalizedRatio,
      updatedAt: DateTime.now().toUtc(),
    );
    if (!candidate.isMeaningful) {
      if (_readingPositions.remove(articleId) != null) {
        await _store.updateReadingPosition(candidate);
      }
      return;
    }
    final ArticleReadingPosition? existing = _readingPositions[articleId];
    if (existing != null &&
        (existing.scrollOffset - candidate.scrollOffset).abs() < 6 &&
        (existing.progressRatio - candidate.progressRatio).abs() < 0.005) {
      return;
    }
    _readingPositions[articleId] = candidate;
    if (_readingPositions.length > 500) {
      final List<ArticleReadingPosition> sorted =
          _readingPositions.values.toList(growable: false)..sort(
            (ArticleReadingPosition first, ArticleReadingPosition second) =>
                second.updatedAt.compareTo(first.updatedAt),
          );
      _readingPositions = <String, ArticleReadingPosition>{
        for (final ArticleReadingPosition item in sorted.take(500))
          item.articleId: item,
      };
    }
    await _store.updateReadingPosition(candidate);
  }

  Future<void> toggleReadState(Article article) async {
    await _updateArticle(
      article.id,
      readState: article.isRead
          ? ArticleReadState.unread
          : ArticleReadState.read,
    );
  }

  Future<void> toggleStarred(Article article) =>
      _updateArticle(article.id, starred: !article.starred);

  Future<void> toggleSavedForLater(Article article) =>
      _updateArticle(article.id, savedForLater: !article.savedForLater);

  Future<void> completeReadLaterArticle(Article article) async {
    if (article.savedForLater) {
      await _updateArticle(article.id, savedForLater: false);
    }
  }

  Future<void> _updateArticle(
    String id, {
    ArticleReadState? readState,
    bool? starred,
    bool? savedForLater,
  }) async {
    if (!ready()) return;
    final updated = await _store.updateArticleFlags(
      id,
      readState: readState,
      starred: starred,
      savedForLater: savedForLater,
    );
    if (ready()) await onCommitted(updated);
  }
}
