import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:html/parser.dart' as html;
import 'package:xml/xml.dart';

import '../models/feed_source.dart';
import 'opml_service.dart';

class ParsedArticleDraft {
  const ParsedArticleDraft({
    required this.title,
    required this.url,
    required this.publishedAt,
    this.entryIdentity,
    this.publishedAtEstimated = false,
    this.author,
    this.summary,
    this.summaryHtml,
    this.content,
    this.contentHtml,
  });

  final String title;
  final String url;
  final DateTime publishedAt;
  final String? entryIdentity;
  final bool publishedAtEstimated;
  final String? author;
  final String? summary;
  final String? summaryHtml;
  final String? content;
  final String? contentHtml;
}

class ParsedFeedResult {
  const ParsedFeedResult({
    required this.title,
    required this.url,
    this.siteUrl,
    this.iconUrl,
    required this.articles,
    this.validators,
    this.notModified = false,
  });

  final String title;
  final String url;
  final String? siteUrl;
  final String? iconUrl;
  final List<ParsedArticleDraft> articles;
  final FeedValidators? validators;
  final bool notModified;
}

class FeedDiscoveryCandidate {
  const FeedDiscoveryCandidate({required this.url, required this.title});

  final String url;
  final String title;
}

class FeedRetryException extends HttpException {
  FeedRetryException(int status, Uri uri, this.retryAt)
    : super('Feed HTTP $status', uri: uri);
  final DateTime retryAt;
}

class _TaskLimit {
  _TaskLimit(this.limit);
  final int limit;
  final Queue<Completer<void>> _waiting = Queue<Completer<void>>();
  int _active = 0;

  Future<T> run<T>(Future<T> Function() task) async {
    if (_active >= limit) {
      final waiter = Completer<void>();
      _waiting.add(waiter);
      await waiter.future;
    } else {
      _active++;
    }
    try {
      return await task();
    } finally {
      if (_waiting.isNotEmpty) {
        _waiting.removeFirst().complete();
      } else {
        _active--;
      }
    }
  }
}

class _FetchedResponse {
  const _FetchedResponse({
    required this.statusCode,
    required this.headers,
    required this.bodyBytes,
    this.resolvedUri,
  });

  final Uri? resolvedUri;
  final int statusCode;
  final Map<String, String> headers;
  final List<int> bodyBytes;
}

/// Scope cancellation to one foreground refresh, not an unrelated worker.
class RssCancellationToken {
  bool _cancelled = false;
  final Set<void Function()> _callbacks = <void Function()>{};
  bool get isCancelled => _cancelled;

  void cancel() {
    if (_cancelled) {
      return;
    }
    _cancelled = true;
    for (final callback in _callbacks.toList()) {
      callback();
    }
    _callbacks.clear();
  }

  void register(void Function() callback) {
    if (_cancelled) {
      callback();
    } else {
      _callbacks.add(callback);
    }
  }

  void unregister(void Function() callback) => _callbacks.remove(callback);
}

class RssService {
  static final Object _cancellationKey = Object();
  static RssCancellationToken? get _cancellation =>
      Zone.current[_cancellationKey] as RssCancellationToken?;

  static Future<T> withCancellation<T>(
    RssCancellationToken token, Future<T> Function() action,
  ) => runZoned(action, zoneValues: <Object, Object>{_cancellationKey: token});

  RssService({http.Client Function()? clientFactory})
      : _clientFactory = clientFactory ?? http.Client.new;

  static const int maxConcurrentRequests = 6;
  static const int maxResponseBytes = 8 * 1024 * 1024;
  static const Duration requestTimeout = Duration(seconds: 25);
  static const Duration readTimeout = Duration(seconds: 12);
  final http.Client Function() _clientFactory;
  final Map<String, ParsedFeedResult> _cache = {};
  final _requests = _TaskLimit(maxConcurrentRequests);
  final Set<http.Client> _activeClients = <http.Client>{};
  final Set<Socket> _activeSockets = <Socket>{};
  int _cancelGeneration = 0;

  /// Cancels requests in this service instance (not other Flutter engines).
  void cancelPendingRequests() {
    _cancelGeneration++;
    for (final http.Client client in _activeClients.toList()) {
      client.close();
    }
    for (final Socket socket in _activeSockets.toList()) {
      socket.destroy();
    }
  }

  void _checkCancelled(int generation) {
    if (generation != _cancelGeneration || (_cancellation?.isCancelled ?? false)) {
      throw const HttpException('Feed request cancelled');
    }
  }

  Future<T> _limited<T>(Future<T> Function(int generation) task) async {
    final int generation = _cancelGeneration;
    return _requests.run(() {
      _checkCancelled(generation);
      return task(generation);
    });
  }

  /// Avoid starting one asynchronous network task per subscription at once.
  static Future<List<R>> mapBounded<T, R>(
    List<T> items,
    Future<R> Function(T item) action,
  ) async {
    final List<R?> results = List<R?>.filled(items.length, null);
    int cursor = 0;
    Future<void> worker() async {
      while (cursor < items.length) {
        final int index = cursor++;
        results[index] = await action(items[index]);
      }
    }
    await Future.wait(List<Future<void>>.generate(
      min(maxConcurrentRequests, items.length), (_) => worker(),
    ));
    return results.cast<R>();
  }

  static final RegExp _charsetPattern = RegExp(
    r'''charset\s*=\s*["']?([^;"'\s]+)''',
    caseSensitive: false,
  );
  static final RegExp _xmlEncodingPattern = RegExp(
    r'''encoding\s*=\s*["']([^"']+)["']''',
    caseSensitive: false,
  );
  static final RegExp _htmlCommentPattern = RegExp(r'<!--[\s\S]*?-->');
  static final RegExp _scriptPattern = RegExp(
    r'<script[\s\S]*?</script>',
    caseSensitive: false,
  );
  static final RegExp _stylePattern = RegExp(
    r'<style[\s\S]*?</style>',
    caseSensitive: false,
  );
  static final RegExp _brPattern = RegExp(
    r'<br\s*/?>',
    caseSensitive: false,
  );
  static final RegExp _paragraphClosePattern = RegExp(
    r'</p\s*>',
    caseSensitive: false,
  );
  static final RegExp _divClosePattern = RegExp(
    r'</div\s*>',
    caseSensitive: false,
  );
  static final RegExp _headingClosePattern = RegExp(
    r'</h[1-6]\s*>',
    caseSensitive: false,
  );
  static final RegExp _blockquoteClosePattern = RegExp(
    r'</blockquote\s*>',
    caseSensitive: false,
  );
  static final RegExp _listItemClosePattern = RegExp(
    r'</li\s*>',
    caseSensitive: false,
  );
  static final RegExp _listItemOpenPattern = RegExp(
    r'<li[^>]*>',
    caseSensitive: false,
  );
  static final RegExp _htmlTagPattern = RegExp(r'<[^>]+>');
  static final RegExp _spaceBeforeLineBreakPattern = RegExp(r'[ \t]+\n');
  static final RegExp _spaceAfterLineBreakPattern = RegExp(r'\n[ \t]+');
  static final RegExp _multiSpacePattern = RegExp(r'[ \t]{2,}');
  static final RegExp _multiLineBreakPattern = RegExp(r'\n{3,}');
  static final Map<String, RegExp> _mediaPairPatterns = <String, RegExp>{
    'iframe': RegExp(
      r'<iframe\b([^>]*)>([\s\S]*?)</iframe>',
      caseSensitive: false,
    ),
    'video': RegExp(
      r'<video\b([^>]*)>([\s\S]*?)</video>',
      caseSensitive: false,
    ),
  };
  static final Map<String, RegExp> _mediaSelfClosingPatterns =
      <String, RegExp>{
    'iframe': RegExp(r'<iframe\b([^>]*)/?>', caseSensitive: false),
    'video': RegExp(r'<video\b([^>]*)/?>', caseSensitive: false),
  };
  static final RegExp _lazyMediaPattern = RegExp(
    r'<(img|source)\b([^>]*)>',
    caseSensitive: false,
  );
  static final RegExp _nestedVideoSourcePattern = RegExp(
    r"""<source\b[^>]*\bsrc\s*=\s*["']([^"']+)["']""",
    caseSensitive: false,
  );
  static final RegExp _htmlAssetUrlPattern = RegExp(
    r'''(src|href|poster)\s*=\s*["']([^"']+)["']''',
    caseSensitive: false,
  );
  static final Map<String, RegExp> _attributePatterns = <String, RegExp>{};
  static final Map<String, RegExp> _booleanAttributePatterns =
      <String, RegExp>{};

  static RegExp _attributePatternFor(String name) {
    return _attributePatterns.putIfAbsent(
      name,
      () => RegExp(
        '${RegExp.escape(name)}\\s*=\\s*["\']([^"\']*)["\']',
        caseSensitive: false,
      ),
    );
  }

  static RegExp _booleanAttributePatternFor(String name) {
    return _booleanAttributePatterns.putIfAbsent(
      name,
      () => RegExp(
        '(?:^|\\s)${RegExp.escape(name)}(?:\\s|\$)',
        caseSensitive: false,
      ),
    );
  }

  // Direct URL lookups can replay a cached body. Subscription checks always
  // prefer the validators associated with the committed SQLite revision.
  Future<ParsedFeedResult> fetchFeed(String rawUrl) async {
    final key = _normalizeUri(rawUrl).toString();
    final previous = _cache[key];
    final result = await _requestFeed(key, previous?.validators);
    if (result.notModified) return previous!;
    _cache.remove(key);
    if (result.validators?.hasConditions ?? false) {
      _cache[key] = result;
      if (_cache.length > 8) _cache.remove(_cache.keys.first);
    }
    return result;
  }

  Future<ParsedFeedResult> fetchSubscription(FeedSource source) =>
      _requestFeed(source.url, source.sync.validators);

  Future<ParsedFeedResult> _requestFeed(String url, FeedValidators? cached) {
    return _limited((generation) async {
      final uri = _normalizeUri(url);
      final response = await _fetchWithRetries(
        uri,
        generation: generation,
        cached: cached,
      );
      final resolved = response.resolvedUri ?? uri;
      final unchanged = response.statusCode == 304;
      if (unchanged) {
        if (cached == null || !cached.hasConditions || cached.uri != resolved) {
          throw HttpException('Unexpected HTTP 304', uri: resolved);
        }
      } else {
        _requireSuccessfulResponse(response, uri);
      }
      final etag =
          response.headers[HttpHeaders.etagHeader] ??
          (unchanged ? cached?.etag : null);
      final modified =
          response.headers[HttpHeaders.lastModifiedHeader] ??
          (unchanged ? cached?.lastModified : null);
      final FeedValidators validators = (
        uri: resolved,
        etag: etag,
        lastModified: modified,
      );
      if (unchanged) {
        return ParsedFeedResult(
          title: '',
          url: resolved.toString(),
          articles: const [],
          validators: validators,
          notModified: true,
        );
      }
      final result = await _parseResponse(
        response,
        resolved,
        generation,
        _parseFeed,
      );
      return ParsedFeedResult(
        title: result.title,
        url: result.url,
        siteUrl: result.siteUrl,
        iconUrl: result.iconUrl,
        articles: result.articles,
        validators: validators,
      );
    });
  }

  Future<List<FeedDiscoveryCandidate>> discoverFeeds(String rawUrl) {
    return _limited((generation) async {
      final uri = _normalizeUri(rawUrl);
      final response = await _fetchWithRetries(uri, generation: generation);
      _requireSuccessfulResponse(response, uri);
      return _parseResponse(
        response,
        response.resolvedUri ?? uri,
        generation,
        _parseDiscovery,
      );
    });
  }

  static const int _isolateThreshold = 128 * 1024;
  static final _parsers = _TaskLimit(2);

  Future<T> _parseResponse<T>(
    _FetchedResponse response,
    Uri resolved,
    int generation,
    T Function(List<int>, Uri, String?) parse,
  ) async {
    final bytes = response.bodyBytes;
    final contentType = response.headers[HttpHeaders.contentTypeHeader];
    if (bytes.length < _isolateThreshold) {
      return parse(bytes, resolved, contentType);
    }
    final result = await _parsers.run(() {
      _checkCancelled(generation);
      return _parseInIsolate(parse, bytes, resolved, contentType);
    });
    _checkCancelled(generation);
    return result;
  }

  // Keep the worker closure independent of sockets, HTTP clients and zones.
  static Future<T> _parseInIsolate<T>(
    T Function(List<int>, Uri, String?) parse,
    List<int> bytes,
    Uri uri,
    String? contentType,
  ) => Isolate.run(() => parse(bytes, uri, contentType));

  static ParsedFeedResult _parseFeed(
    List<int> bytes,
    Uri uri,
    String? contentType,
  ) => RssService().parseFeedBytes(
    bytes,
    sourceUrl: uri.toString(),
    contentTypeHeader: contentType,
  );

  static List<FeedDiscoveryCandidate> _parseDiscovery(
    List<int> bytes,
    Uri resolved,
    String? contentType,
  ) {
    final parser = RssService();
    final decoded = parser._decodeFeedPayload(
      bytes,
      contentTypeHeader: contentType,
    );
    try {
      final feed = parser.parseFeedXml(decoded, sourceUrl: resolved.toString());
      return [
        FeedDiscoveryCandidate(url: resolved.toString(), title: feed.title),
      ];
    } on FormatException {
      return parser.discoverFromHtml(decoded, resolved);
    }
  }

  List<FeedDiscoveryCandidate> discoverFromHtml(String source, Uri page) {
    final document = html.parse(source);
    Uri base = page;
    final String? baseHref = document.querySelector('base[href]')?.attributes['href'];
    if (baseHref != null) {
      final Uri? parsedBase = Uri.tryParse(baseHref);
      if (parsedBase != null) {
        final Uri resolved = page.resolveUri(parsedBase);
        if (_isHttpUri(resolved)) {
          base = resolved;
        }
      }
    }
    final Map<String, FeedDiscoveryCandidate> found = <String, FeedDiscoveryCandidate>{};
    for (final element in document.querySelectorAll('link[rel][type][href]')) {
      final List<String> rel = element.attributes['rel']!.toLowerCase().split(RegExp(r'\s+'));
      final String type = element.attributes['type']!.split(';').first.trim().toLowerCase();
      if (!rel.contains('alternate') ||
          !<String>{'application/rss+xml', 'application/atom+xml', 'application/rdf+xml'}.contains(type)) {
        continue;
      }
      final String href = element.attributes['href']!.trim();
      final Uri? relative = Uri.tryParse(href);
      if (relative == null || href.isEmpty) {
        continue;
      }
      final Uri target = base.resolveUri(relative).removeFragment();
      if (!_isHttpUri(target)) {
        continue;
      }
      final String title = element.attributes['title']?.trim() ?? '';
      found.putIfAbsent(target.toString(), () => FeedDiscoveryCandidate(
        url: target.toString(), title: title.isEmpty ? target.toString() : title,
      ));
      if (found.length >= 50) {
        break;
      }
    }
    return found.values.toList(growable: false);
  }

  bool _isHttpUri(Uri uri) => <String>{'http', 'https'}.contains(uri.scheme) &&
      uri.host.isNotEmpty && uri.userInfo.isEmpty;

  void _requireSuccessfulResponse(_FetchedResponse response, Uri uri) {
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpException('Feed HTTP ${response.statusCode}', uri: uri);
    }
  }

  Future<_FetchedResponse> _fetchWithRetries(
    Uri uri, {
    required int generation,
    FeedValidators? cached,
  }) async {
    for (int attempt = 0; ; attempt++) {
      _checkCancelled(generation);
      Duration delay = Duration(
        milliseconds: 400 * (1 << attempt) + Random().nextInt(250),
      );
      try {
        final _FetchedResponse result = await _fetchResponse(
          uri,
          generation: generation,
          deadline: DateTime.now().add(requestTimeout),
          cached: cached,
        );
        _checkCancelled(generation);
        if (!<int>{408, 429, 500, 502, 503, 504}.contains(result.statusCode)) {
          return result;
        }
        final String? retryAfter = result.headers['retry-after'];
        if (retryAfter != null) {
          final int? seconds = int.tryParse(retryAfter);
          Duration? requested;
          if (seconds != null && seconds >= 0) {
            requested = Duration(seconds: min(seconds, 31536000));
          } else {
            try {
              requested = HttpDate.parse(retryAfter).difference(DateTime.now());
            } on FormatException {
              // Ignore malformed retry hints.
            } on HttpException {
              // Ignore malformed retry hints.
            }
          }
          if (requested != null) {
            // Do not retry earlier than the server requested; a long cooldown
            // is reported to the caller rather than holding a worker slot.
            if (requested > const Duration(seconds: 15) || attempt >= 2) {
              throw FeedRetryException(
                result.statusCode,
                uri,
                DateTime.now().toUtc().add(requested),
              );
            }
            if (requested > delay) {
              delay = requested;
            }
          }
        }
        if (attempt >= 2) return result;
      } on Object catch (error) {
        _checkCancelled(generation);
        if (attempt >= 2 ||
            (error is! SocketException &&
                error is! http.ClientException &&
                error is! TimeoutException)) {
          rethrow;
        }
      }
      final token = _cancellation;
      final wait = Completer<void>();
      void finish() {
        if (!wait.isCompleted) wait.complete();
      }

      final timer = Timer(delay, finish);
      token?.register(finish);
      try {
        await wait.future;
      } finally {
        timer.cancel();
        token?.unregister(finish);
      }
    }
  }

  Duration _remaining(DateTime deadline) {
    final Duration duration = deadline.difference(DateTime.now());
    if (duration <= Duration.zero) {
      throw TimeoutException('Feed request timed out');
    }
    return duration;
  }

  Future<_FetchedResponse> _fetchResponse(
    Uri uri, {
    required int generation,
    required DateTime deadline,
    FeedValidators? cached,
    int redirectCount = 0,
  }) async {
    _checkCancelled(generation);
    if (redirectCount > 5 || !_isHttpUri(uri)) {
      throw HttpException('Invalid or excessive feed redirect', uri: uri);
    }
    final Map<String, String> headers = <String, String>{
      HttpHeaders.userAgentHeader: 'Resonance/0.16',
      HttpHeaders.acceptHeader:
          'application/rss+xml, application/atom+xml, application/xml, text/xml, text/html;q=0.9, */*;q=0.8',
      HttpHeaders.acceptEncodingHeader: 'identity',
      if (cached?.uri == uri && cached?.etag != null)
        HttpHeaders.ifNoneMatchHeader: cached!.etag!,
      if (cached?.uri == uri && cached?.lastModified != null)
        HttpHeaders.ifModifiedSinceHeader: cached!.lastModified!,
    };
    late final _FetchedResponse response;
    try {
      response = await _fetchStreaming(uri, headers, deadline);
    } catch (error) {
      _checkCancelled(generation);
      if (!_shouldRetryWithLooseHttp(error)) {
        rethrow;
      }
      response = await _fetchResponseViaRawSocket(
        uri, headers: headers, deadline: deadline, generation: generation,
      );
    }
    if (response.statusCode >= 300 && response.statusCode < 400 &&
        response.statusCode != 304) {
      final String? location = response.headers['location'];
      if (location != null && location.trim().isNotEmpty) {
        return _fetchResponse(
          uri.resolve(location.trim()).removeFragment(),
          generation: generation,
          deadline: deadline,
          cached: cached,
          redirectCount: redirectCount + 1,
        );
      }
    }
    return _FetchedResponse(
      statusCode: response.statusCode, headers: response.headers,
      bodyBytes: response.bodyBytes, resolvedUri: uri,
    );
  }

  Future<_FetchedResponse> _fetchStreaming(
    Uri uri, Map<String, String> headers, DateTime deadline,
  ) async {
    final http.Client client = _clientFactory();
    _activeClients.add(client);
    final RssCancellationToken? token = _cancellation;
    final void Function() cancel = client.close;
    token?.register(cancel);
    try {
      final http.Request request = http.Request('GET', uri)
        ..followRedirects = false
        ..headers.addAll(headers);
      return await (() async {
        final http.StreamedResponse response = await client.send(request);
        if ((response.contentLength ?? 0) > maxResponseBytes) {
          throw const FormatException('Feed response exceeds 8 MiB.');
        }
        final bytes = BytesBuilder(copy: false);
        await for (final List<int> chunk in response.stream.timeout(
          readTimeout,
        )) {
          if (bytes.length + chunk.length > maxResponseBytes) {
            throw const FormatException('Feed response exceeds 8 MiB.');
          }
          bytes.add(chunk);
        }
        return _FetchedResponse(
          statusCode: response.statusCode,
          headers: response.headers,
          bodyBytes: bytes.takeBytes(),
        );
      })().timeout(_remaining(deadline));
    } finally {
      token?.unregister(cancel);
      _activeClients.remove(client);
      client.close();
    }
  }

  bool _shouldRetryWithLooseHttp(Object error) {
    final String message = error.toString().toLowerCase();
    return message.contains('invalid http date') ||
        message.contains('invalid header') ||
        message.contains('http parser');
  }

  Future<_FetchedResponse> _fetchResponseViaRawSocket(
    Uri uri, {
    required Map<String, String> headers,
    required DateTime deadline,
    required int generation,
  }) async {
    final String host = uri.host;
    final int port = uri.hasPort
        ? uri.port
        : (uri.scheme == 'https' ? 443 : 80);
    final String path = uri.path.isEmpty ? '/' : uri.path;
    final String requestTarget =
        uri.hasQuery ? '$path?${uri.query}' : path;

    final Socket socket = uri.scheme == 'https'
        ? await SecureSocket.connect(
            host,
            port,
            timeout: _remaining(deadline),
          )
        : await Socket.connect(
            host,
            port,
            timeout: _remaining(deadline),
          );

    _activeSockets.add(socket);
    final RssCancellationToken? token = _cancellation;
    final void Function() cancel = socket.destroy;
    token?.register(cancel);
    try {
      _checkCancelled(generation);
      final StringBuffer request = StringBuffer()
        ..write('GET $requestTarget HTTP/1.1\r\n')
        ..write('Host: $host\r\n')
        ..write('Connection: close\r\n');
      headers.forEach((String key, String value) {
        request.write('$key: $value\r\n');
      });
      request.write('\r\n');

      socket.add(ascii.encode(request.toString()));
      await socket.flush().timeout(_remaining(deadline));

      final List<int> bytes = await _collectSocketBytes(socket).timeout(_remaining(deadline));
      return _parseRawHttpResponse(bytes);
    } finally {
      token?.unregister(cancel);
      _activeSockets.remove(socket);
      socket.destroy();
    }
  }

  Future<List<int>> _collectSocketBytes(Socket socket) async {
    final List<int> bytes = <int>[];
    await for (final List<int> chunk in socket.timeout(readTimeout)) {
      if (bytes.length + chunk.length > maxResponseBytes) {
        throw const FormatException('Feed response exceeds 8 MiB.');
      }
      bytes.addAll(chunk);
    }
    return bytes;
  }

  _FetchedResponse _parseRawHttpResponse(List<int> bytes) {
    final int headerEnd = _indexOfSublist(bytes, const <int>[13, 10, 13, 10]);
    if (headerEnd == -1) {
      throw const FormatException('未找到 HTTP 响应头');
    }

    final String headerText = latin1.decode(bytes.sublist(0, headerEnd));
    final List<String> lines = headerText.split('\r\n');
    if (lines.isEmpty) {
      throw const FormatException('HTTP 响应头为空');
    }

    final List<String> statusParts = lines.first.split(' ');
    if (statusParts.length < 2) {
      throw FormatException('无法解析 HTTP 状态行: ${lines.first}');
    }
    final int statusCode = int.tryParse(statusParts[1]) ?? 0;

    final Map<String, String> headers = <String, String>{};
    for (final String line in lines.skip(1)) {
      final int separator = line.indexOf(':');
      if (separator <= 0) {
        continue;
      }
      final String key = line.substring(0, separator).trim().toLowerCase();
      final String value = line.substring(separator + 1).trim();
      headers[key] = value;
    }

    List<int> body = bytes.sublist(headerEnd + 4);
    final String transferEncoding =
        headers[HttpHeaders.transferEncodingHeader]?.toLowerCase() ?? '';
    if (transferEncoding.contains('chunked')) {
      body = _decodeChunkedBody(body);
    } else {
      final int? contentLength = int.tryParse(
        headers[HttpHeaders.contentLengthHeader] ?? '',
      );
      if (contentLength != null &&
          contentLength >= 0 &&
          body.length > contentLength) {
        body = body.sublist(0, contentLength);
      }
    }

    return _FetchedResponse(
      statusCode: statusCode,
      headers: headers,
      bodyBytes: body,
    );
  }

  List<int> _decodeChunkedBody(List<int> body) {
    final List<int> decoded = <int>[];
    int index = 0;

    while (index < body.length) {
      final int lineEnd =
          _indexOfSublist(body, const <int>[13, 10], start: index);
      if (lineEnd == -1) {
        break;
      }
      final String lengthLine =
          ascii.decode(body.sublist(index, lineEnd)).split(';').first.trim();
      final int chunkLength = int.tryParse(lengthLine, radix: 16) ?? 0;
      index = lineEnd + 2;
      if (chunkLength == 0) {
        break;
      }
      final int nextIndex = index + chunkLength;
      if (nextIndex > body.length) {
        throw const FormatException('Chunked HTTP body 不完整');
      }
      decoded.addAll(body.sublist(index, nextIndex));
      index = nextIndex + 2;
    }

    return decoded;
  }

  int _indexOfSublist(
    List<int> source,
    List<int> pattern, {
    int start = 0,
  }) {
    if (pattern.isEmpty || source.length < pattern.length) {
      return -1;
    }
    for (int i = start; i <= source.length - pattern.length; i += 1) {
      bool matched = true;
      for (int j = 0; j < pattern.length; j += 1) {
        if (source[i + j] != pattern[j]) {
          matched = false;
          break;
        }
      }
      if (matched) {
        return i;
      }
    }
    return -1;
  }

  ParsedFeedResult parseFeedXml(String xmlText, {required String sourceUrl}) {
    final XmlDocument document = XmlDocument.parse(xmlText);
    final XmlElement root = document.rootElement;
    final String rootName = root.name.local.toLowerCase();
    if (rootName == 'rss') {
      return _parseRss(root, sourceUrl: sourceUrl);
    }
    if (rootName == 'feed') {
      return _parseAtom(root, sourceUrl: sourceUrl);
    }
    throw const FormatException('暂不支持该订阅格式');
  }

  ParsedFeedResult parseFeedBytes(
    List<int> bytes, {
    required String sourceUrl,
    String? contentTypeHeader,
  }) {
    final String xmlText =
        _decodeFeedPayload(bytes, contentTypeHeader: contentTypeHeader);
    return parseFeedXml(xmlText, sourceUrl: sourceUrl);
  }

  ParsedFeedResult _parseRss(XmlElement root, {required String sourceUrl}) {
    final XmlElement? channel = _firstChild(root, <String>{'channel'});
    if (channel == null) {
      throw const FormatException('RSS 缺少 channel 节点');
    }

    final String title =
        _textOf(channel, <String>{'title'}) ?? _hostLabel(sourceUrl);
    final String? siteUrl = _textOf(channel, <String>{'link'});
    final String? iconUrl =
        _rssIcon(channel, sourceUrl: sourceUrl, siteUrl: siteUrl);

    final List<ParsedArticleDraft> articles = channel.children
        .whereType<XmlElement>()
        .where((XmlElement element) => element.name.local == 'item')
        .map((XmlElement item) => _rssItemToDraft(item, sourceUrl: sourceUrl))
        .whereType<ParsedArticleDraft>()
        .toList();

    return ParsedFeedResult(
      title: title,
      url: sourceUrl,
      siteUrl: siteUrl,
      iconUrl: iconUrl,
      articles: articles,
    );
  }

  ParsedFeedResult _parseAtom(XmlElement root, {required String sourceUrl}) {
    final String title =
        _textOf(root, <String>{'title'}) ?? _hostLabel(sourceUrl);
    final String siteUrl = _atomSiteUrl(root) ?? sourceUrl;
    final String? iconUrl =
        _textOf(root, <String>{'icon', 'logo'}) ?? _faviconFromUrl(siteUrl);

    final List<ParsedArticleDraft> articles = root.children
        .whereType<XmlElement>()
        .where((XmlElement element) => element.name.local == 'entry')
        .map((XmlElement entry) =>
            _atomEntryToDraft(entry, sourceUrl: sourceUrl))
        .whereType<ParsedArticleDraft>()
        .toList();

    return ParsedFeedResult(
      title: title,
      url: sourceUrl,
      siteUrl: siteUrl,
      iconUrl: iconUrl,
      articles: articles,
    );
  }

  ParsedArticleDraft? _rssItemToDraft(
    XmlElement item, {
    required String sourceUrl,
  }) {
    final String? guid = _textOf(item, <String>{'guid'})?.trim();
    final String? link = _textOf(item, <String>{'link'}) ?? _guidLink(item);
    final String resolvedUrl = link == null || link.trim().isEmpty
        ? '' : _resolveUrl(sourceUrl, link);
    final String baseUrl = resolvedUrl.isEmpty ? sourceUrl : resolvedUrl;
    final String title = (_textOf(item, <String>{'title'}) ?? '未命名文章').trim();
    final String? summaryHtml = _sanitizeHtmlFragment(
      _textOf(item, <String>{'description'}),
      baseUrl: baseUrl,
    );
    final String? contentHtml = _sanitizeHtmlFragment(
      _textOf(item, <String>{'encoded', 'content'}),
      baseUrl: baseUrl,
    );
    final String? summary = _extractReadableText(summaryHtml);
    final String? content = _extractReadableText(contentHtml);
    final String? author = _textOf(item, <String>{'author', 'creator'});
    final DateTime? publishedAt = _parseDate(
          _textOf(item, <String>{'pubDate', 'published', 'updated'}),
        );

    if (resolvedUrl.isEmpty && (guid == null || guid.isEmpty) &&
        title.isEmpty && (summary?.isEmpty ?? true) && (content?.isEmpty ?? true)) {
      return null;
    }
    return ParsedArticleDraft(
      title: title.isEmpty ? '未命名文章' : title,
      url: resolvedUrl,
      publishedAt: publishedAt ?? DateTime.now().toUtc(),
      publishedAtEstimated: publishedAt == null,
      entryIdentity: guid == null || guid.isEmpty ? null : 'publisher:$guid',
      author: author?.trim().isEmpty ?? true ? null : author?.trim(),
      summary: summary,
      summaryHtml: summaryHtml,
      content: content,
      contentHtml: contentHtml,
    );
  }

  ParsedArticleDraft? _atomEntryToDraft(
    XmlElement entry, {
    required String sourceUrl,
  }) {
    final String? guid = _textOf(entry, <String>{'id'})?.trim();
    final String? link = _atomEntryUrl(entry);
    final String resolvedUrl = link == null || link.trim().isEmpty
        ? '' : _resolveUrl(sourceUrl, link);
    final String baseUrl = resolvedUrl.isEmpty ? sourceUrl : resolvedUrl;
    final String title = (_textOf(entry, <String>{'title'}) ?? '未命名文章').trim();
    final String? summaryHtml = _sanitizeHtmlFragment(
      _textOf(entry, <String>{'summary'}),
      baseUrl: baseUrl,
    );
    final String? contentHtml = _sanitizeHtmlFragment(
      _textOf(entry, <String>{'content'}),
      baseUrl: baseUrl,
    );
    final String? summary = _extractReadableText(summaryHtml);
    final String? content = _extractReadableText(contentHtml);
    final XmlElement? authorElement = _firstChild(entry, <String>{'author'});
    final String? author =
        authorElement == null ? null : _textOf(authorElement, <String>{'name'});
    final DateTime? publishedAt = _parseDate(
          _textOf(entry, <String>{'updated', 'published'}),
        );

    if (resolvedUrl.isEmpty && (guid == null || guid.isEmpty) &&
        title.isEmpty && (summary?.isEmpty ?? true) && (content?.isEmpty ?? true)) {
      return null;
    }
    return ParsedArticleDraft(
      title: title.isEmpty ? '未命名文章' : title,
      url: resolvedUrl,
      publishedAt: publishedAt ?? DateTime.now().toUtc(),
      publishedAtEstimated: publishedAt == null,
      entryIdentity: guid == null || guid.isEmpty ? null : 'publisher:$guid',
      author: author?.trim().isEmpty ?? true ? null : author?.trim(),
      summary: summary,
      summaryHtml: summaryHtml,
      content: content,
      contentHtml: contentHtml,
    );
  }

  Uri _normalizeUri(String rawUrl) =>
      Uri.parse(OpmlService.normalizeUrl(rawUrl, allowBareHost: true));

  // 设计意图：优先从 BOM、HTTP 头和 XML 声明恢复真实编码，
  // 避免订阅源没显式声明 charset 时被错误解码。
  String _decodeFeedPayload(List<int> bytes, {String? contentTypeHeader}) {
    if (bytes.isEmpty) {
      return '';
    }

    final String? bomEncoding = _detectBomEncoding(bytes);
    final String? headerEncoding = _charsetFromContentType(contentTypeHeader);
    final String? xmlEncoding = _xmlDeclaredEncoding(bytes);
    final List<String> candidates = <String>[
      ?bomEncoding,
      if (headerEncoding != bomEncoding) ?headerEncoding,
      if (xmlEncoding != bomEncoding && xmlEncoding != headerEncoding)
        ?xmlEncoding,
      'utf-8',
      'latin1',
    ];

    Object? lastError;
    for (final String candidate in candidates) {
      try {
        return _decodeWithEncoding(bytes, candidate);
      } catch (error) {
        lastError = error;
      }
    }

    throw FormatException(
      '无法识别订阅源编码${lastError == null ? '' : '：$lastError'}',
    );
  }

  String? _detectBomEncoding(List<int> bytes) {
    if (bytes.length >= 3 &&
        bytes[0] == 0xEF &&
        bytes[1] == 0xBB &&
        bytes[2] == 0xBF) {
      return 'utf-8';
    }
    if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
      return 'utf-16le';
    }
    if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
      return 'utf-16be';
    }
    return null;
  }

  String? _charsetFromContentType(String? contentTypeHeader) {
    if (contentTypeHeader == null || contentTypeHeader.isEmpty) {
      return null;
    }
    final RegExpMatch? match = _charsetPattern.firstMatch(contentTypeHeader);
    return match == null ? null : _normalizeEncodingName(match.group(1)!);
  }

  String? _xmlDeclaredEncoding(List<int> bytes) {
    final int sampleLength = bytes.length > 256 ? 256 : bytes.length;
    final String sample = latin1.decode(bytes.take(sampleLength).toList());
    final RegExpMatch? match = _xmlEncodingPattern.firstMatch(sample);
    return match == null ? null : _normalizeEncodingName(match.group(1)!);
  }

  String _decodeWithEncoding(List<int> bytes, String encodingName) {
    final String normalized = _normalizeEncodingName(encodingName);
    switch (normalized) {
      case 'utf-8':
      case 'utf8':
        return utf8.decode(bytes);
      case 'latin1':
      case 'iso-8859-1':
      case 'iso8859-1':
        return latin1.decode(bytes);
      case 'ascii':
      case 'us-ascii':
        return ascii.decode(bytes);
      case 'utf-16':
      case 'utf-16le':
        return _decodeUtf16(bytes, littleEndian: true);
      case 'utf-16be':
        return _decodeUtf16(bytes, littleEndian: false);
      default:
        throw UnsupportedError('暂不支持编码 $encodingName');
    }
  }

  String _decodeUtf16(List<int> bytes, {required bool littleEndian}) {
    int start = 0;
    if (bytes.length >= 2) {
      final bool hasLittleEndianBom = bytes[0] == 0xFF && bytes[1] == 0xFE;
      final bool hasBigEndianBom = bytes[0] == 0xFE && bytes[1] == 0xFF;
      if (hasLittleEndianBom || hasBigEndianBom) {
        start = 2;
      }
    }

    final List<int> codeUnits = <int>[];
    for (int index = start; index + 1 < bytes.length; index += 2) {
      final int codeUnit = littleEndian
          ? bytes[index] | (bytes[index + 1] << 8)
          : (bytes[index] << 8) | bytes[index + 1];
      codeUnits.add(codeUnit);
    }
    return String.fromCharCodes(codeUnits);
  }

  String _normalizeEncodingName(String raw) {
    return raw.trim().toLowerCase().replaceAll('_', '-');
  }

  XmlElement? _firstChild(XmlElement parent, Set<String> localNames) {
    for (final XmlNode node in parent.children) {
      if (node is XmlElement && localNames.contains(node.name.local)) {
        return node;
      }
    }
    return null;
  }

  String? _textOf(XmlElement parent, Set<String> localNames) {
    final XmlElement? match = _firstChild(parent, localNames);
    if (match == null) {
      return null;
    }
    final String text = match.innerText.trim();
    return text.isEmpty ? null : text;
  }

  String? _guidLink(XmlElement item) {
    final XmlElement? guid = _firstChild(item, <String>{'guid'});
    if (guid == null || guid.getAttribute('isPermaLink')?.toLowerCase() == 'false') {
      return null;
    }
    final String text = guid.innerText.trim();
    if (text.startsWith('http://') || text.startsWith('https://')) {
      return text;
    }
    return null;
  }

  String? _atomSiteUrl(XmlElement root) {
    for (final XmlNode node in root.children) {
      if (node is! XmlElement || node.name.local != 'link') {
        continue;
      }
      final String rel = node.getAttribute('rel') ?? '';
      final String? href = node.getAttribute('href');
      if (href == null || href.isEmpty) {
        continue;
      }
      if (rel.isEmpty || rel == 'alternate') {
        return href;
      }
    }
    return null;
  }

  String? _atomEntryUrl(XmlElement entry) {
    for (final XmlNode node in entry.children) {
      if (node is! XmlElement || node.name.local != 'link') {
        continue;
      }
      final String rel = node.getAttribute('rel') ?? '';
      final String? href = node.getAttribute('href');
      if (href == null || href.isEmpty) {
        continue;
      }
      if (rel.isEmpty || rel == 'alternate') {
        return href;
      }
    }
    return null;
  }

  String? _rssIcon(
    XmlElement channel, {
    required String sourceUrl,
    String? siteUrl,
  }) {
    final XmlElement? image = _firstChild(channel, <String>{'image'});
    final String? directUrl =
        image == null ? null : _textOf(image, <String>{'url'});
    return directUrl ?? _faviconFromUrl(siteUrl ?? sourceUrl);
  }

  String? _faviconFromUrl(String? rawUrl) {
    if (rawUrl == null || rawUrl.isEmpty) {
      return null;
    }
    final Uri? uri = Uri.tryParse(rawUrl);
    if (uri == null || uri.host.isEmpty) {
      return null;
    }
    return '${uri.scheme.isEmpty ? 'https' : uri.scheme}://$uri.host/favicon.ico';
  }

  String _resolveUrl(String sourceUrl, String relativeOrAbsolute) {
    final Uri base = Uri.parse(sourceUrl);
    return base.resolve(relativeOrAbsolute).toString();
  }

  DateTime? _parseDate(String? raw) {
    if (raw == null || raw.trim().isEmpty) {
      return null;
    }
    final String value = raw.trim();
    final DateTime? iso = DateTime.tryParse(value);
    if (iso != null) {
      return iso.toLocal();
    }
    try {
      return HttpDate.parse(value).toLocal();
    } on FormatException {
      return null;
    }
  }

  String? _sanitizeHtmlFragment(String? raw, {required String baseUrl}) {
    if (raw == null || raw.trim().isEmpty) {
      return null;
    }

    String html = raw.trim();
    html = html
        .replaceAll(_htmlCommentPattern, '')
        .replaceAll(_scriptPattern, '')
        .replaceAll(_stylePattern, '');

    // Normalize lazy media markup before further HTML rewriting so the reader
    // can handle common blog-engine patterns consistently.
    html = _normalizeLazyMediaAttributes(html);
    html = _replaceMediaEmbedWithLink(html, tagName: 'iframe');
    html = _replaceMediaEmbedWithLink(html, tagName: 'video');
    html = _resolveHtmlAssetUrls(html, baseUrl: baseUrl);
    html = html.trim();
    return html.isEmpty ? null : html;
  }

  String? _extractReadableText(String? rawHtml) {
    if (rawHtml == null || rawHtml.trim().isEmpty) {
      return null;
    }

    final String normalized = rawHtml
        .replaceAll(_brPattern, '\n')
        .replaceAll(_paragraphClosePattern, '\n\n')
        .replaceAll(_divClosePattern, '\n\n')
        .replaceAll(_headingClosePattern, '\n\n')
        .replaceAll(_blockquoteClosePattern, '\n\n')
        .replaceAll(_listItemClosePattern, '\n')
        .replaceAll(_listItemOpenPattern, '• ')
        .replaceAll(_htmlTagPattern, ' ');

    final String withoutEntities = _decodeBasicHtmlEntities(normalized)
        .replaceAll(_spaceBeforeLineBreakPattern, '\n')
        .replaceAll(_spaceAfterLineBreakPattern, '\n')
        .replaceAll(_multiSpacePattern, ' ')
        .replaceAll(_multiLineBreakPattern, '\n\n')
        .trim();

    return withoutEntities.isEmpty ? null : withoutEntities;
  }

  String _replaceMediaEmbedWithLink(String html, {required String tagName}) {
    final String normalizedTagName = tagName.toLowerCase();
    final RegExp pair = _mediaPairPatterns[normalizedTagName] ??
        RegExp(
          '<$tagName\\b([^>]*)>([\\s\\S]*?)</$tagName>',
          caseSensitive: false,
        );
    final RegExp selfClosing = _mediaSelfClosingPatterns[normalizedTagName] ??
        RegExp(
          '<$tagName\\b([^>]*)/?>',
          caseSensitive: false,
        );

    String replaceMatch(Match match) {
      final String attrs = match.group(1) ?? '';
      final String innerHtml = match.groupCount >= 2 ? (match.group(2) ?? '') : '';
      final String? src = _mediaSourceUrl(
        tagName: tagName,
        attributes: attrs,
        innerHtml: innerHtml,
      );
      if (src == null || src.isEmpty) {
        return '';
      }
      final String label =
          tagName.toLowerCase() == 'video' ? '打开视频内容' : '打开内嵌内容';
      return '''
<div class="resonance-media-placeholder">
  <p><a href="$src" target="_blank" rel="noopener noreferrer">$label</a></p>
</div>
''';
    }

    return html.replaceAllMapped(pair, replaceMatch).replaceAllMapped(
          selfClosing,
          replaceMatch,
        );
  }

  String _normalizeLazyMediaAttributes(String html) {
    return html.replaceAllMapped(
      _lazyMediaPattern,
      (Match match) {
        final String tagName = match.group(1) ?? '';
        String attributes = match.group(2) ?? '';

        final String? normalizedSrc = _firstAttributeValue(
          attributes,
          <String>[
            'data-src',
            'data-original',
            'data-lazy-src',
            'data-lazyload',
            'data-url',
            'src',
          ],
        );
        final String? normalizedSrcSet = _firstAttributeValue(
          attributes,
          <String>[
            'data-srcset',
            'data-original-srcset',
            'srcset',
          ],
        );

        if (normalizedSrc != null && normalizedSrc.isNotEmpty) {
          attributes = _upsertAttribute(attributes, 'src', normalizedSrc);
        }
        if (normalizedSrcSet != null && normalizedSrcSet.isNotEmpty) {
          attributes = _upsertAttribute(attributes, 'srcset', normalizedSrcSet);
        }

        attributes = _removeBooleanAttribute(attributes, 'lazyload');
        return '<$tagName$attributes>';
      },
    );
  }

  String? _mediaSourceUrl({
    required String tagName,
    required String attributes,
    required String innerHtml,
  }) {
    final String? directSrc = _firstAttributeValue(
      attributes,
      <String>['src', 'data-src', 'poster'],
    );
    if (directSrc != null && directSrc.isNotEmpty) {
      return directSrc;
    }

    if (tagName.toLowerCase() == 'video') {
      final RegExpMatch? nestedSource =
          _nestedVideoSourcePattern.firstMatch(innerHtml);
      if (nestedSource != null) {
        return nestedSource.group(1);
      }
    }

    return null;
  }

  String _resolveHtmlAssetUrls(String html, {required String baseUrl}) {
    final Uri base = Uri.parse(baseUrl);
    return html.replaceAllMapped(
      _htmlAssetUrlPattern,
      (Match match) {
        final String attribute = match.group(1)!;
        final String rawValue = match.group(2)!;
        if (rawValue.startsWith('data:') ||
            rawValue.startsWith('javascript:') ||
            rawValue.startsWith('mailto:') ||
            rawValue.startsWith('#')) {
          return match.group(0)!;
        }
        final String resolved = base.resolve(rawValue).toString();
        return '$attribute="$resolved"';
      },
    );
  }

  String? _attributeValue(String attributes, String name) {
    final RegExpMatch? match =
        _attributePatternFor(name).firstMatch(attributes);
    return match?.group(1);
  }

  String? _firstAttributeValue(String attributes, List<String> names) {
    for (final String name in names) {
      final String? value = _attributeValue(attributes, name);
      if (value != null && value.trim().isNotEmpty) {
        return value.trim();
      }
    }
    return null;
  }

  String _upsertAttribute(String attributes, String name, String value) {
    final RegExp pattern = _attributePatternFor(name);
    if (pattern.hasMatch(attributes)) {
      return attributes.replaceFirst(pattern, '$name="$value"');
    }
    return '$attributes $name="$value"';
  }

  String _removeBooleanAttribute(String attributes, String name) {
    return attributes.replaceAll(
      _booleanAttributePatternFor(name),
      ' ',
    );
  }

  String _decodeBasicHtmlEntities(String value) {
    return value
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&#x27;', "'")
        .replaceAll('&#x2F;', '/');
  }

  String _hostLabel(String sourceUrl) {
    final Uri? uri = Uri.tryParse(sourceUrl);
    if (uri == null || uri.host.isEmpty) {
      return '未命名订阅';
    }
    return uri.host;
  }

  String stableArticleId(String sourceId, ParsedArticleDraft article) {
    final String? identity = article.entryIdentity;
    final Uri? uri = Uri.tryParse(article.url.trim());
    final String url = uri != null && uri.hasAuthority
        ? uri.replace(
            scheme: uri.scheme.toLowerCase(), host: uri.host.toLowerCase(),
            path: uri.path.isEmpty ? '/' : uri.path,
          ).toString()
        : article.url.trim();
    final List<Object?> key = <Object?>[
      sourceId,
      if (identity != null) ...<Object?>['publisher', identity]
      else if (url.isNotEmpty) ...<Object?>['url', url]
      else ...<Object?>[
        'content', article.title, article.author, article.summary, article.content,
        if (!article.publishedAtEstimated) article.publishedAt.toUtc().toIso8601String(),
      ],
    ];
    return '${sourceId}_${sha256.convert(utf8.encode(jsonEncode(key)))}';
  }
}
