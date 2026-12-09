enum FeedRemovalPolicy {
  keepBookmarked,
  keepAllArticles,
  deleteAll,
}

class ArchivedSourceMeta {
  const ArchivedSourceMeta({
    required this.id,
    required this.title,
    this.iconUrl,
  });

  final String id;
  final String title;
  final String? iconUrl;

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'title': title,
      'iconUrl': iconUrl,
    };
  }

  static ArchivedSourceMeta? fromJson(String id, Object? raw) {
    if (raw is! Map<String, dynamic>) {
      return null;
    }
    final String title = (raw['title'] as String? ?? '').trim();
    if (title.isEmpty) {
      return null;
    }
    final String? iconUrl = (raw['iconUrl'] as String?)?.trim();
    return ArchivedSourceMeta(
      id: id,
      title: title,
      iconUrl: iconUrl != null && iconUrl.isNotEmpty ? iconUrl : null,
    );
  }
}
