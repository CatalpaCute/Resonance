import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:http/http.dart' as http;

class ExtractedFullText {
  const ExtractedFullText({
    required this.contentHtml,
    required this.contentText,
    this.title,
  });

  final String contentHtml;
  final String contentText;
  final String? title;
}

class FullTextExtractor {
  FullTextExtractor({http.Client? client}) : _client = client;

  static const Duration _requestTimeout = Duration(seconds: 15);
  static const int _minMeaningfulChars = 80;

  static const Set<String> _removeTags = <String>{
    'script',
    'style',
    'noscript',
    'iframe',
    'svg',
    'canvas',
    'form',
    'input',
    'button',
    'select',
    'textarea',
    'nav',
    'footer',
    'aside',
    'dialog',
    'template',
    'link',
    'meta',
    'object',
    'embed',
  };

  static const Set<String> _allowedAttributes = <String>{
    'href',
    'src',
    'alt',
    'title',
    'colspan',
    'rowspan',
  };

  static const Set<String> _voidOrMediaTags = <String>{
    'img',
    'br',
    'hr',
    'video',
    'audio',
    'source',
    'picture',
    'pre',
    'code',
    'table',
  };

  static final RegExp _charsetPattern = RegExp(
    r'''charset\s*=\s*["']?([^;"'\s>]+)''',
    caseSensitive: false,
  );

  static final RegExp _negativeHintPattern = RegExp(
    r'comment|sidebar|side-bar|related|recommend|share|social|advert|ad-slot|'
    r'adsense|banner|popup|modal|cookie|newsletter|subscribe|breadcrumb|'
    r'pagination|pager|navbar|nav-bar|menu|promo|sponsor|footer|masthead|'
    r'toolbar|widget|author-box|tag-list|tags',
    caseSensitive: false,
  );

  static final RegExp _positiveHintPattern = RegExp(
    r'article|post-content|entry-content|post-body|entry-body|main-content|'
    r'markdown|prose|story|article-body|article-content|rich-text|content-body',
    caseSensitive: false,
  );

  static final RegExp _punctuationPattern = RegExp(r'[,.;:!?，。；：！？、]');
  static final RegExp _whitespacePattern = RegExp(r'\s+');
  static final RegExp _blankLinePattern = RegExp(r'\n{3,}');

  final http.Client? _client;

  Future<ExtractedFullText> extractFromUrl(String rawUrl) async {
    final Uri? uri = Uri.tryParse(rawUrl.trim());
    if (uri == null ||
        !uri.hasScheme ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      throw const FormatException('Invalid article URL.');
    }

    final bool ownsClient = _client == null;
    final http.Client client = _client ?? http.Client();
    try {
      final http.Response response = await client.get(
        uri,
        headers: const <String, String>{
          'User-Agent':
              'Mozilla/5.0 (compatible; ResonanceRSS/1.0; +https://github.com/CatalpaCute/Resonance)',
          'Accept':
              'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
        },
      ).timeout(_requestTimeout);

      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw FormatException('HTTP ${response.statusCode}');
      }

      final String htmlString = _decodeBody(
        response.bodyBytes,
        response.headers['content-type'],
      );
      return extractFromHtml(htmlString, baseUri: uri);
    } finally {
      if (ownsClient) {
        client.close();
      }
    }
  }

  ExtractedFullText extractFromHtml(String rawHtml, {Uri? baseUri}) {
    final dom.Document document = html_parser.parse(rawHtml);
    final String? title = _extractTitle(document);

    _stripUnwantedElements(document);

    final dom.Element? root = _selectBestContentElement(document);
    if (root == null) {
      throw const FormatException('No readable article body found.');
    }

    _cleanSubtree(root, baseUri: baseUri);

    final String contentText = _extractPlainText(root);
    final int nonWhitespaceChars =
        contentText.replaceAll(_whitespacePattern, '').length;
    if (nonWhitespaceChars < _minMeaningfulChars) {
      throw const FormatException('Extracted content is too short.');
    }

    final String contentHtml = root.innerHtml.trim();
    return ExtractedFullText(
      contentHtml: contentHtml,
      contentText: contentText,
      title: title,
    );
  }

  String _decodeBody(List<int> bytes, String? contentTypeHeader) {
    final String? headerCharset = _extractCharset(contentTypeHeader);
    if (headerCharset != null) {
      final Encoding? encoding = Encoding.getByName(headerCharset);
      if (encoding != null) {
        return encoding.decode(bytes);
      }
    }

    final String headProbe = latin1.decode(
      bytes.length > 2048 ? bytes.sublist(0, 2048) : bytes,
      allowInvalid: true,
    );
    final String? metaCharset = _extractCharset(headProbe);
    if (metaCharset != null) {
      final Encoding? encoding = Encoding.getByName(metaCharset);
      if (encoding != null) {
        return encoding.decode(bytes);
      }
    }

    return utf8.decode(bytes, allowMalformed: true);
  }

  String? _extractCharset(String? raw) {
    if (raw == null || raw.isEmpty) {
      return null;
    }
    final RegExpMatch? match = _charsetPattern.firstMatch(raw);
    return match?.group(1)?.trim().toLowerCase();
  }

  String? _extractTitle(dom.Document document) {
    final dom.Element? ogTitle =
        document.querySelector('meta[property="og:title"]');
    final String? ogContent = ogTitle?.attributes['content']?.trim();
    if (ogContent != null && ogContent.isNotEmpty) {
      return ogContent;
    }
    final String? h1Text = document.querySelector('h1')?.text.trim();
    if (h1Text != null && h1Text.isNotEmpty) {
      return h1Text;
    }
    final String? docTitle = document.querySelector('title')?.text.trim();
    if (docTitle != null && docTitle.isNotEmpty) {
      return docTitle;
    }
    return null;
  }

  void _stripUnwantedElements(dom.Document document) {
    final List<dom.Element> allElements = document.querySelectorAll('*');
    final List<dom.Element> toRemove = <dom.Element>[];

    for (final dom.Element element in allElements) {
      final String tag = element.localName?.toLowerCase() ?? '';
      if (_removeTags.contains(tag)) {
        toRemove.add(element);
        continue;
      }
      if (element.attributes.containsKey('hidden') ||
          element.attributes['aria-hidden']?.toLowerCase() == 'true') {
        toRemove.add(element);
        continue;
      }
      if (tag == 'header' && !_hasAncestorTag(element, const <String>{'article', 'main'})) {
        toRemove.add(element);
        continue;
      }
      if (tag == 'html' || tag == 'body' || tag == 'article' || tag == 'main') {
        continue;
      }
      final String hint =
          '${element.className} ${element.id}'.trim();
      if (hint.isNotEmpty &&
          _negativeHintPattern.hasMatch(hint) &&
          !_positiveHintPattern.hasMatch(hint)) {
        toRemove.add(element);
      }
    }

    for (final dom.Element element in toRemove) {
      element.remove();
    }
  }

  bool _hasAncestorTag(dom.Element element, Set<String> tags) {
    dom.Element? parent = element.parent;
    while (parent != null) {
      final String? name = parent.localName?.toLowerCase();
      if (name != null && tags.contains(name)) {
        return true;
      }
      parent = parent.parent;
    }
    return false;
  }

  dom.Element? _selectBestContentElement(dom.Document document) {
    final dom.Element? body = document.body;
    if (body == null) {
      return null;
    }

    final List<dom.Element> candidates = <dom.Element>[
      ...body.querySelectorAll('article, main, [role="main"], section, div'),
    ];
    if (candidates.isEmpty) {
      return body;
    }

    dom.Element? bestElement;
    double bestScore = -1;

    for (final dom.Element candidate in candidates) {
      final double score = _scoreCandidate(candidate);
      if (score > bestScore) {
        bestScore = score;
        bestElement = candidate;
      }
    }

    if (bestElement == null || bestScore < 40) {
      return body;
    }
    return bestElement;
  }

  double _scoreCandidate(dom.Element element) {
    final String text = _normalizeInlineText(element.text);
    final int totalLength = text.length;
    if (totalLength < _minMeaningfulChars) {
      return 0;
    }

    double score = 0;
    final String tag = element.localName?.toLowerCase() ?? '';
    if (tag == 'article') {
      score += 45;
    } else if (tag == 'main' || element.attributes['role'] == 'main') {
      score += 35;
    } else if (tag == 'section') {
      score += 10;
    }

    final String hint = '${element.className} ${element.id}';
    if (_positiveHintPattern.hasMatch(hint)) {
      score += 35;
    }
    if (_negativeHintPattern.hasMatch(hint)) {
      score -= 40;
    }

    final List<dom.Element> paragraphs = element.querySelectorAll('p');
    int paragraphChars = 0;
    for (final dom.Element paragraph in paragraphs) {
      final String pText = _normalizeInlineText(paragraph.text);
      if (pText.length >= 25) {
        paragraphChars += pText.length;
        score += 12;
        score += _punctuationPattern.allMatches(pText).length * 2.5;
      }
    }

    if (paragraphChars == 0) {
      score += totalLength.clamp(0, 1200) * 0.08;
      score += _punctuationPattern.allMatches(text).length * 1.5;
    } else {
      score += paragraphChars.clamp(0, 4000) * 0.12;
    }

    score += element.querySelectorAll('pre, blockquote').length * 14;
    score += element.querySelectorAll('h2, h3').length * 8;

    int linkTextLength = 0;
    for (final dom.Element anchor in element.querySelectorAll('a')) {
      linkTextLength += _normalizeInlineText(anchor.text).length;
    }
    final double linkDensity = linkTextLength / totalLength;
    if (linkDensity > 0.5) {
      score *= 0.25;
    } else if (linkDensity > 0.3) {
      score *= 0.6;
    } else {
      score *= (1.0 - linkDensity * 0.4);
    }

    return score;
  }

  void _cleanSubtree(dom.Element root, {Uri? baseUri}) {
    final List<dom.Element> elements = root.querySelectorAll('*');
    for (final dom.Element element in elements) {
      final String tag = element.localName?.toLowerCase() ?? '';

      if (tag == 'img') {
        _normalizeImageElement(element, baseUri: baseUri);
        if (_isTrackingPixel(element)) {
          element.remove();
          continue;
        }
      } else if (tag == 'a') {
        _resolveAttributeUrl(element, 'href', baseUri: baseUri);
      }

      final List<Object> attrKeys = element.attributes.keys.toList();
      for (final Object key in attrKeys) {
        final String keyName = key.toString().toLowerCase();
        if (!_allowedAttributes.contains(keyName)) {
          element.attributes.remove(key);
        }
      }
    }

    final List<dom.Element> removable = root
        .querySelectorAll('div, section, p, span')
        .reversed
        .toList(growable: false);
    for (final dom.Element element in removable) {
      final bool hasText = _normalizeInlineText(element.text).isNotEmpty;
      final bool hasMedia = element
          .querySelectorAll(_voidOrMediaTags.join(','))
          .isNotEmpty;
      if (!hasText && !hasMedia) {
        element.remove();
      }
    }
  }

  void _normalizeImageElement(dom.Element img, {Uri? baseUri}) {
    final String currentSrc = (img.attributes['src'] ?? '').trim();
    if (currentSrc.isEmpty || currentSrc.startsWith('data:image/')) {
      const List<String> lazyAttrs = <String>[
        'data-src',
        'data-original',
        'data-lazy-src',
        'data-actualsrc',
      ];
      for (final String attr in lazyAttrs) {
        final String? candidate = img.attributes[attr]?.trim();
        if (candidate != null &&
            candidate.isNotEmpty &&
            !candidate.startsWith('data:image/')) {
          img.attributes['src'] = candidate;
          break;
        }
      }
    }
    _resolveAttributeUrl(img, 'src', baseUri: baseUri);
  }

  bool _isTrackingPixel(dom.Element img) {
    final String? src = img.attributes['src']?.trim();
    if (src == null || src.isEmpty) {
      return true;
    }
    final String? width = img.attributes['width']?.trim();
    final String? height = img.attributes['height']?.trim();
    return width == '1' || height == '1';
  }

  void _resolveAttributeUrl(
    dom.Element element,
    String attribute, {
    Uri? baseUri,
  }) {
    final String? raw = element.attributes[attribute]?.trim();
    if (raw == null || raw.isEmpty || baseUri == null) {
      return;
    }
    if (raw.startsWith('#') ||
        raw.startsWith('mailto:') ||
        raw.startsWith('javascript:')) {
      return;
    }
    try {
      element.attributes[attribute] = baseUri.resolve(raw).toString();
    } on FormatException {
      // Keep raw attribute if URL resolution fails.
    }
  }

  String _extractPlainText(dom.Element root) {
    final StringBuffer buffer = StringBuffer();
    final List<dom.Element> blocks =
        root.querySelectorAll('h1, h2, h3, h4, p, li, blockquote, pre');
    if (blocks.isNotEmpty) {
      for (final dom.Element block in blocks) {
        final String line = _normalizeInlineText(block.text);
        if (line.isNotEmpty) {
          buffer.writeln(line);
          buffer.writeln();
        }
      }
    }
    final String structured =
        buffer.toString().replaceAll(_blankLinePattern, '\n\n').trim();
    if (structured.isNotEmpty) {
      return structured;
    }
    return _normalizeInlineText(root.text);
  }

  String _normalizeInlineText(String raw) {
    return raw.replaceAll(_whitespacePattern, ' ').trim();
  }
}
