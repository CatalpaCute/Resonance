class CachedFullText {
  const CachedFullText({
    required this.articleId,
    required this.url,
    required this.contentHtml,
    required this.contentText,
    required this.fetchedAt,
    this.title,
  });

  final String articleId;
  final String url;
  final String contentHtml;
  final String contentText;
  final DateTime fetchedAt;
  final String? title;

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'articleId': articleId,
      'url': url,
      'contentHtml': contentHtml,
      'contentText': contentText,
      'fetchedAt': fetchedAt.toUtc().toIso8601String(),
      'title': title,
    };
  }

  static CachedFullText? fromJson(Object? raw) {
    if (raw is! Map<String, dynamic>) {
      return null;
    }
    final String articleId = (raw['articleId'] as String? ?? '').trim();
    final String url = (raw['url'] as String? ?? '').trim();
    final String contentHtml = (raw['contentHtml'] as String? ?? '').trim();
    final String contentText = (raw['contentText'] as String? ?? '').trim();
    if (articleId.isEmpty || (contentHtml.isEmpty && contentText.isEmpty)) {
      return null;
    }
    final DateTime fetchedAt =
        DateTime.tryParse(raw['fetchedAt'] as String? ?? '')?.toUtc() ??
            DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    final String? title = (raw['title'] as String?)?.trim();
    return CachedFullText(
      articleId: articleId,
      url: url,
      contentHtml: contentHtml,
      contentText: contentText,
      fetchedAt: fetchedAt,
      title: title != null && title.isNotEmpty ? title : null,
    );
  }
}
