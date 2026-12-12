import 'auto_refresh.dart';

class FeedSource {
  const FeedSource({
    required this.id,
    required this.title,
    required this.url,
    this.siteUrl,
    this.iconUrl,
    this.folderId,
    required this.enabled,
    required this.autoRefreshEnabled,
    required this.notificationEnabled,
    required this.autoRefreshIntervalMinutes,
    this.lastAutoRefreshAttemptAt,
    this.lastFetchedAt,
    this.refreshRevision = 0,
  });

  final String id;
  final String title;
  final String url;
  final String? siteUrl;
  final String? iconUrl;
  final String? folderId;
  final bool enabled;
  final bool autoRefreshEnabled;
  final bool notificationEnabled;
  final int autoRefreshIntervalMinutes;
  final DateTime? lastAutoRefreshAttemptAt;
  final DateTime? lastFetchedAt;

  /// SQLite concurrency token. Never exported to cloud or legacy JSON.
  final int refreshRevision;

  FeedSource copyWith({
    String? id,
    String? title,
    String? url,
    String? siteUrl,
    String? iconUrl,
    String? folderId,
    bool? enabled,
    bool? autoRefreshEnabled,
    bool? notificationEnabled,
    int? autoRefreshIntervalMinutes,
    DateTime? lastAutoRefreshAttemptAt,
    DateTime? lastFetchedAt,
    int? refreshRevision,
    bool clearSiteUrl = false,
    bool clearIconUrl = false,
    bool clearFolderId = false,
    bool clearLastAutoRefreshAttemptAt = false,
  }) {
    return FeedSource(
      id: id ?? this.id,
      refreshRevision: refreshRevision ?? this.refreshRevision,
      title: title ?? this.title,
      url: url ?? this.url,
      siteUrl: clearSiteUrl ? null : (siteUrl ?? this.siteUrl),
      iconUrl: clearIconUrl ? null : (iconUrl ?? this.iconUrl),
      folderId: clearFolderId ? null : (folderId ?? this.folderId),
      enabled: enabled ?? this.enabled,
      autoRefreshEnabled: autoRefreshEnabled ?? this.autoRefreshEnabled,
      notificationEnabled: notificationEnabled ?? this.notificationEnabled,
      autoRefreshIntervalMinutes: normalizeAutoRefreshInterval(
        autoRefreshIntervalMinutes ?? this.autoRefreshIntervalMinutes,
      ),
      lastAutoRefreshAttemptAt: clearLastAutoRefreshAttemptAt
          ? null
          : (lastAutoRefreshAttemptAt ?? this.lastAutoRefreshAttemptAt),
      lastFetchedAt: lastFetchedAt ?? this.lastFetchedAt,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'title': title,
      'url': url,
      'siteUrl': siteUrl,
      'iconUrl': iconUrl,
      'folderId': folderId,
      'enabled': enabled,
      'autoRefreshEnabled': autoRefreshEnabled,
      'notificationEnabled': notificationEnabled,
      'autoRefreshIntervalMinutes': autoRefreshIntervalMinutes,
      'lastAutoRefreshAttemptAt': lastAutoRefreshAttemptAt?.toIso8601String(),
      'lastFetchedAt': lastFetchedAt?.toIso8601String(),
    };
  }

  factory FeedSource.fromJson(Map<String, dynamic> json) {
    return FeedSource(
      id: json['id'] as String,
      title: json['title'] as String? ?? '',
      url: json['url'] as String,
      siteUrl: json['siteUrl'] as String?,
      iconUrl: json['iconUrl'] as String?,
      folderId: json['folderId'] as String?,
      enabled: json['enabled'] as bool? ?? true,
      autoRefreshEnabled: json['autoRefreshEnabled'] as bool? ?? false,
      notificationEnabled: json['notificationEnabled'] as bool? ?? false,
      autoRefreshIntervalMinutes: normalizeAutoRefreshInterval(
        json['autoRefreshIntervalMinutes'] as int? ??
            kDefaultAutoRefreshIntervalMinutes,
      ),
      lastAutoRefreshAttemptAt: _dateTimeOrNull(json['lastAutoRefreshAttemptAt']),
      lastFetchedAt: _dateTimeOrNull(json['lastFetchedAt']),
    );
  }

  static DateTime? _dateTimeOrNull(dynamic raw) {
    if (raw is! String || raw.isEmpty) {
      return null;
    }
    return DateTime.tryParse(raw);
  }
}
