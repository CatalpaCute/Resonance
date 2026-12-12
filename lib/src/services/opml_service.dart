import 'dart:convert';

import 'package:xml/xml.dart';

import '../models/feed_source.dart';

class OpmlEntry {
  const OpmlEntry({
    required this.url,
    required this.title,
    this.siteUrl,
    this.groups = const <String>[],
  });

  final String url;
  final String title;
  final String? siteUrl;
  final List<String> groups;

  String? get folderId =>
      groups.isEmpty ? null : 'opml:${jsonEncode(groups)}';
}

/// OPML describes subscriptions, not article contents or reading state.
class OpmlService {
  static const int maxBytes = 5 * 1024 * 1024;
  static const int maxEntries = 10000;

  static String existingUrlKey(String url) {
    try {
      return normalizeUrl(url, allowBareHost: true);
    } on FormatException {
      return url;
    }
  }

  static String normalizeUrl(String raw, {bool allowBareHost = false}) {
    var input = raw.trim();
    if (allowBareHost) {
      // A host with an explicit port can look like a URI scheme.
      final hasScheme = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*:').hasMatch(input);
      final hasPort = RegExp(r'^[^:/?#]+:[0-9]+(?:[/?#]|$)').hasMatch(input);
      if (!hasScheme || hasPort) input = 'https://$input';
    }
    final Uri? uri = Uri.tryParse(input);
    if (uri == null ||
        !<String>{'http', 'https'}.contains(uri.scheme.toLowerCase()) ||
        uri.host.isEmpty ||
        uri.host.contains('%20') ||
        uri.userInfo.isNotEmpty) {
      throw const FormatException('Expected an HTTP or HTTPS feed URL.');
    }
    return uri
        .replace(
          scheme: uri.scheme.toLowerCase(),
          host: uri.host.toLowerCase(),
          path: uri.path.isEmpty ? '/' : uri.path,
          fragment: '',
        )
        .removeFragment()
        .toString();
  }

  List<OpmlEntry> parse(List<int> bytes) {
    if (bytes.length > maxBytes) {
      throw const FormatException('OPML file exceeds 5 MiB.');
    }
    final String input = utf8.decode(bytes);
    if (RegExp(r'<!DOCTYPE|<!ENTITY', caseSensitive: false).hasMatch(input)) {
      throw const FormatException('OPML document declarations are not supported.');
    }
    final XmlElement root = XmlDocument.parse(input).rootElement;
    if (root.name.local.toLowerCase() != 'opml') {
      throw const FormatException('Not an OPML document.');
    }
    final String? version = root.getAttribute('version');
    if (version != null && !<String>{'1.0', '1.1', '2.0'}.contains(version)) {
      throw const FormatException('Unsupported OPML version.');
    }
    final List<XmlElement> bodies = root.childElements
        .where((element) => element.name.local == 'body')
        .toList();
    if (bodies.length != 1) {
      throw const FormatException('OPML must contain one body.');
    }
    final Map<String, OpmlEntry> entries = <String, OpmlEntry>{};
    int count = 0;
    void visit(XmlElement parent, List<String> groups, int depth) {
      if (depth > 32) {
        throw const FormatException('OPML nesting exceeds 32 levels.');
      }
      for (final XmlElement node in parent.childElements) {
        if (node.name.local != 'outline') {
          continue;
        }
        if (++count > maxEntries) {
          throw const FormatException('OPML contains too many outlines.');
        }
        final String title =
            (node.getAttribute('title') ?? node.getAttribute('text') ?? '').trim();
        final String? raw = node.getAttribute('xmlUrl');
        if (raw != null) {
          final String url = normalizeUrl(raw);
          final String? site = node.getAttribute('htmlUrl');
          String? siteUrl;
          if (site != null && site.trim().isNotEmpty) {
            try {
              siteUrl = normalizeUrl(site);
            } on FormatException {
              // A broken optional website link does not invalidate a feed.
            }
          }
          entries.putIfAbsent(
            url,
            () => OpmlEntry(
              url: url,
              title: title.isEmpty ? Uri.parse(url).host : title,
              siteUrl: siteUrl,
              groups: List<String>.unmodifiable(groups),
            ),
          );
        } else {
          visit(node, <String>[...groups, if (title.isNotEmpty) title], depth + 1);
        }
      }
    }

    visit(bodies.single, const <String>[], 0);
    return entries.values.toList(growable: false);
  }

  static List<String> groupsFor(String? folderId) {
    if (folderId == null || folderId.isEmpty) {
      return const <String>[];
    }
    if (folderId.startsWith('opml:')) {
      try {
        final Object? value = jsonDecode(folderId.substring(5));
        if (value is List<dynamic> && value.every((item) => item is String)) {
          return value.cast<String>();
        }
      } on FormatException {
        // Preserve opaque legacy folder identifiers below.
      }
    }
    return <String>[folderId];
  }

  String encode(List<FeedSource> feeds) {
    final _OpmlGroup root = _OpmlGroup();
    for (final FeedSource feed in feeds) {
      _OpmlGroup group = root;
      for (final String name in groupsFor(feed.folderId)) {
        group = group.children.putIfAbsent(name, _OpmlGroup.new);
      }
      group.feeds.add(feed);
    }
    final XmlBuilder builder = XmlBuilder();
    builder.processing('xml', 'version="1.0" encoding="UTF-8"');
    void writeGroup(_OpmlGroup group) {
      for (final entry in group.children.entries) {
        builder.element('outline', attributes: <String, String>{
          'text': entry.key,
          'title': entry.key,
        }, nest: () => writeGroup(entry.value));
      }
      for (final FeedSource feed in group.feeds) {
        builder.element('outline', attributes: <String, String>{
          'type': 'rss',
          'text': feed.title,
          'title': feed.title,
          'xmlUrl': feed.url,
          if (feed.siteUrl != null) 'htmlUrl': feed.siteUrl!,
        });
      }
    }
    builder.element('opml', attributes: <String, String>{'version': '2.0'},
        nest: () {
      builder.element('head', nest: () {
        builder.element('title', nest: 'Resonance subscriptions');
      });
      builder.element('body', nest: () => writeGroup(root));
    });
    return builder.buildDocument().toXmlString(pretty: true);
  }
}

class _OpmlGroup {
  final Map<String, _OpmlGroup> children = <String, _OpmlGroup>{};
  final List<FeedSource> feeds = <FeedSource>[];
}
