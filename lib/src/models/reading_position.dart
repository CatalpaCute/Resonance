class ArticleReadingPosition {
  const ArticleReadingPosition({
    required this.articleId,
    required this.scrollOffset,
    required this.progressRatio,
    required this.updatedAt,
  });

  final String articleId;
  final double scrollOffset;
  final double progressRatio;
  final DateTime updatedAt;

  bool get isMeaningful => scrollOffset > 24 || progressRatio >= 0.03;

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'articleId': articleId,
      'scrollOffset': scrollOffset,
      'progressRatio': progressRatio,
      'updatedAt': updatedAt.toUtc().toIso8601String(),
    };
  }

  static ArticleReadingPosition? fromJson(
    String articleId,
    Object? raw,
  ) {
    if (raw is! Map<String, dynamic>) {
      return null;
    }
    final num? offsetRaw = raw['scrollOffset'] as num?;
    final num? ratioRaw = raw['progressRatio'] as num?;
    if (offsetRaw == null || ratioRaw == null) {
      return null;
    }
    final double offset = offsetRaw.toDouble();
    final double ratio = ratioRaw.toDouble();
    if (!offset.isFinite || !ratio.isFinite || offset < 0) {
      return null;
    }
    final DateTime updatedAt =
        DateTime.tryParse(raw['updatedAt'] as String? ?? '')?.toUtc() ??
            DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    return ArticleReadingPosition(
      articleId: articleId,
      scrollOffset: offset,
      progressRatio: ratio.clamp(0.0, 1.0).toDouble(),
      updatedAt: updatedAt,
    );
  }
}
