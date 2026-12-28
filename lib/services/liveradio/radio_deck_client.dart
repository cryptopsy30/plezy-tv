import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../models/liveradio/live_radio_models.dart';

/// Structured error raised when a RadioDeck `/api/v1` request returns a non-2xx
/// HTTP response.
class RadioDeckApiException implements Exception {
  final int statusCode;
  final String code;
  final String message;

  const RadioDeckApiException({required this.statusCode, required this.code, required this.message});

  factory RadioDeckApiException.fromResponse(int statusCode, String body) {
    final fallbackCode = 'http_$statusCode';
    final fallbackMessage = 'HTTP $statusCode';
    if (body.trim().isEmpty) {
      return RadioDeckApiException(statusCode: statusCode, code: fallbackCode, message: fallbackMessage);
    }
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) {
        final envelope = decoded['error'];
        final map = envelope is Map<String, dynamic> ? envelope : decoded;
        final code = (map['code'] as String?)?.trim();
        final message = (map['message'] as String?)?.trim();
        return RadioDeckApiException(
          statusCode: statusCode,
          code: code != null && code.isNotEmpty ? code : fallbackCode,
          message: message != null && message.isNotEmpty ? message : fallbackMessage,
        );
      }
    } catch (_) {
      // Non-JSON upstream/reverse-proxy error body; fall back to HTTP status tag.
    }
    return RadioDeckApiException(statusCode: statusCode, code: fallbackCode, message: fallbackMessage);
  }

  @override
  String toString() => 'RadioDeckApiException($statusCode, $code: $message)';
}

/// Deep HTTP and Server-Sent Events adapter for RadioDeck `/api/v1`.
class RadioDeckClient {
  final String baseUrl;
  final String? bearerToken;
  final http.Client _httpClient;
  final bool _ownsHttpClient;

  RadioDeckClient({required String baseUrl, String? bearerToken, http.Client? httpClient})
    : baseUrl = normalizeBaseUrl(baseUrl),
      bearerToken = _normalizeToken(bearerToken),
      _httpClient = httpClient ?? http.Client(),
      _ownsHttpClient = httpClient == null;

  static String normalizeBaseUrl(String raw) {
    var trimmed = raw.trim();
    while (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    return trimmed;
  }

  static String? _normalizeToken(String? raw) {
    final trimmed = raw?.trim();
    return trimmed == null || trimmed.isEmpty ? null : trimmed;
  }

  Map<String, String> get authHeaders {
    final token = bearerToken;
    if (token == null || token.isEmpty) return const {};
    return {'Authorization': 'Bearer $token'};
  }

  void close() {
    if (_ownsHttpClient) {
      _httpClient.close();
    }
  }

  String resolveUrl(String relativeOrAbsolute) {
    final trimmed = relativeOrAbsolute.trim();
    if (trimmed.isEmpty) return baseUrl;
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return trimmed;
    }
    if (trimmed.startsWith('/')) {
      return '$baseUrl$trimmed';
    }
    return '$baseUrl/$trimmed';
  }

  String resolveHlsUrl(RadioStation station) {
    final path = station.hlsUrl.trim().isNotEmpty
        ? station.hlsUrl
        : '/api/v1/stations/${Uri.encodeComponent(station.id)}/hls/index.m3u8';
    return resolveUrl(path);
  }

  Uri _buildUri(String path, [Map<String, dynamic>? queryParameters]) {
    final baseUri = Uri.parse(resolveUrl(path));
    if (queryParameters == null || queryParameters.isEmpty) return baseUri;
    return baseUri.replace(queryParameters: queryParameters);
  }

  Map<String, String> _jsonHeaders({bool includeContentType = false}) {
    return {'Accept': 'application/json', if (includeContentType) 'Content-Type': 'application/json', ...authHeaders};
  }

  String _decodeBody(http.Response response) {
    try {
      return utf8.decode(response.bodyBytes);
    } on FormatException {
      return response.body;
    }
  }

  Map<String, dynamic> _decodeJsonObject(http.Response response) {
    final body = _decodeBody(response);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw RadioDeckApiException.fromResponse(response.statusCode, body);
    }
    if (body.trim().isEmpty) return const {};
    final decoded = jsonDecode(body);
    if (decoded is Map<String, dynamic>) return decoded;
    throw const FormatException('Expected JSON object from RadioDeck');
  }

  Future<RadioAuthStatus> fetchAuthMe({Duration timeout = const Duration(seconds: 6)}) async {
    final response = await _httpClient.get(_buildUri('/api/v1/auth/me'), headers: _jsonHeaders()).timeout(timeout);
    return RadioAuthStatus.fromJson(_decodeJsonObject(response));
  }

  Future<({String sessionId, String token, String userKey, String userName, String label})> exchangePlexSession({
    required String plexToken,
    required String clientName,
    required String deviceName,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final response = await _httpClient
        .post(
          _buildUri('/api/v1/sessions/plex'),
          headers: _jsonHeaders(includeContentType: true),
          body: jsonEncode({'plexToken': plexToken, 'clientName': clientName, 'deviceName': deviceName}),
        )
        .timeout(timeout);
    final json = _decodeJsonObject(response);
    return (
      sessionId: json['sessionId'] as String? ?? '',
      token: json['token'] as String? ?? '',
      userKey: json['userKey'] as String? ?? '',
      userName: json['userName'] as String? ?? '',
      label: json['label'] as String? ?? '',
    );
  }

  Future<void> revokeCurrentSession({Duration timeout = const Duration(seconds: 6)}) async {
    final response = await _httpClient
        .delete(_buildUri('/api/v1/sessions/current'), headers: _jsonHeaders())
        .timeout(timeout);
    _decodeJsonObject(response);
  }

  Future<List<RadioStation>> fetchStations({
    String? query,
    String? region,
    List<String>? tags,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final params = <String, String>{};
    if (query != null && query.trim().isNotEmpty) {
      params['q'] = query.trim();
    }
    if (region != null && region.trim().isNotEmpty) {
      params['region'] = region.trim();
    }
    if (tags != null && tags.isNotEmpty) {
      final cleaned = tags.map((t) => t.trim()).where((t) => t.isNotEmpty).toList(growable: false);
      if (cleaned.isNotEmpty) {
        params['tag'] = cleaned.join(',');
      }
    }
    final response = await _httpClient
        .get(_buildUri('/api/v1/stations', params.isEmpty ? null : params), headers: _jsonHeaders())
        .timeout(timeout);
    final json = _decodeJsonObject(response);
    final raw = json['stations'];
    if (raw is! List) return const [];
    return List<RadioStation>.unmodifiable(raw.whereType<Map<String, dynamic>>().map(RadioStation.fromJson));
  }

  Future<List<RadioRegionCount>> fetchRegions({Duration timeout = const Duration(seconds: 10)}) async {
    final response = await _httpClient.get(_buildUri('/api/v1/regions'), headers: _jsonHeaders()).timeout(timeout);
    final json = _decodeJsonObject(response);
    final raw = json['regions'];
    if (raw is! List) return const [];
    return List<RadioRegionCount>.unmodifiable(raw.whereType<Map<String, dynamic>>().map(RadioRegionCount.fromJson));
  }

  Future<List<RadioTagCount>> fetchTags({Duration timeout = const Duration(seconds: 10)}) async {
    final response = await _httpClient.get(_buildUri('/api/v1/tags'), headers: _jsonHeaders()).timeout(timeout);
    final json = _decodeJsonObject(response);
    final raw = json['tags'];
    if (raw is! List) return const [];
    return List<RadioTagCount>.unmodifiable(raw.whereType<Map<String, dynamic>>().map(RadioTagCount.fromJson));
  }

  Future<({RadioNowPlaying? nowPlaying, List<RadioNowPlaying> tracks})> fetchStationTracks(
    String stationId, {
    int limit = 50,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final encodedId = Uri.encodeComponent(stationId);
    final response = await _httpClient
        .get(_buildUri('/api/v1/stations/$encodedId/tracks', {'limit': '$limit'}), headers: _jsonHeaders())
        .timeout(timeout);
    final json = _decodeJsonObject(response);
    final rawNowPlaying = json['nowPlaying'];
    final rawTracks = json['tracks'];
    final tracks = rawTracks is List
        ? List<RadioNowPlaying>.unmodifiable(rawTracks.whereType<Map<String, dynamic>>().map(RadioNowPlaying.fromJson))
        : const <RadioNowPlaying>[];
    final nowPlaying = rawNowPlaying is Map<String, dynamic>
        ? RadioNowPlaying.fromJson(rawNowPlaying)
        : (tracks.isNotEmpty ? tracks.first : null);
    return (nowPlaying: nowPlaying, tracks: tracks);
  }

  Future<RadioBufferStatus> fetchBufferStatus(String stationId, {Duration timeout = const Duration(seconds: 8)}) async {
    final encodedId = Uri.encodeComponent(stationId);
    final response = await _httpClient
        .get(_buildUri('/api/v1/stations/$encodedId/buffer'), headers: _jsonHeaders())
        .timeout(timeout);
    return RadioBufferStatus.fromJson(_decodeJsonObject(response));
  }

  Future<List<String>> fetchFavorites({Duration timeout = const Duration(seconds: 8)}) async {
    final response = await _httpClient.get(_buildUri('/api/v1/favorites'), headers: _jsonHeaders()).timeout(timeout);
    final json = _decodeJsonObject(response);
    final raw = json['stationIds'];
    if (raw is! List) return const [];
    return List<String>.unmodifiable(raw.whereType<String>());
  }

  Future<void> addFavorite(String stationId, {Duration timeout = const Duration(seconds: 8)}) async {
    final encodedId = Uri.encodeComponent(stationId);
    final response = await _httpClient
        .put(_buildUri('/api/v1/favorites/$encodedId'), headers: _jsonHeaders())
        .timeout(timeout);
    _decodeJsonObject(response);
  }

  Future<void> removeFavorite(String stationId, {Duration timeout = const Duration(seconds: 8)}) async {
    final encodedId = Uri.encodeComponent(stationId);
    final response = await _httpClient
        .delete(_buildUri('/api/v1/favorites/$encodedId'), headers: _jsonHeaders())
        .timeout(timeout);
    _decodeJsonObject(response);
  }

  Stream<({String stationId, RadioNowPlaying nowPlaying})> subscribeNowPlayingEvents({String? stationId}) {
    late final StreamController<({String stationId, RadioNowPlaying nowPlaying})> controller;
    StreamSubscription<String>? upstreamSub;
    var cancelled = false;

    controller = StreamController<({String stationId, RadioNowPlaying nowPlaying})>(
      onListen: () async {
        final query = stationId != null && stationId.trim().isNotEmpty ? {'stationId': stationId.trim()} : null;
        final request = http.Request('GET', _buildUri('/api/v1/events', query))
          ..headers.addAll({'Accept': 'text/event-stream', 'Cache-Control': 'no-cache', ...authHeaders});
        http.StreamedResponse streamedResponse;
        try {
          streamedResponse = await _httpClient.send(request);
        } catch (error, stackTrace) {
          if (!cancelled && !controller.isClosed) {
            controller.addError(error, stackTrace);
            unawaited(controller.close());
          }
          return;
        }

        if (cancelled) {
          unawaited(streamedResponse.stream.listen(null).cancel());
          return;
        }

        if (streamedResponse.statusCode < 200 || streamedResponse.statusCode >= 300) {
          try {
            final body = await streamedResponse.stream.bytesToString();
            if (!cancelled && !controller.isClosed) {
              controller.addError(RadioDeckApiException.fromResponse(streamedResponse.statusCode, body));
              unawaited(controller.close());
            }
          } catch (error, stackTrace) {
            if (!cancelled && !controller.isClosed) {
              controller.addError(error, stackTrace);
              unawaited(controller.close());
            }
          }
          return;
        }

        var carry = '';
        var eventName = '';
        final dataLines = <String>[];

        upstreamSub = streamedResponse.stream
            .transform(const Utf8Decoder(allowMalformed: true))
            .listen(
              (chunk) {
                carry += chunk;
                final lines = carry.split('\n');
                carry = lines.removeLast();
                for (var rawLine in lines) {
                  if (rawLine.endsWith('\r')) {
                    rawLine = rawLine.substring(0, rawLine.length - 1);
                  }
                  if (rawLine.isEmpty) {
                    _dispatchNowPlayingFrame(eventName, dataLines, controller);
                    eventName = '';
                    dataLines.clear();
                    continue;
                  }
                  if (rawLine.startsWith(':')) continue;
                  final colon = rawLine.indexOf(':');
                  final field = colon >= 0 ? rawLine.substring(0, colon) : rawLine;
                  var value = colon >= 0 ? rawLine.substring(colon + 1) : '';
                  if (value.startsWith(' ')) {
                    value = value.substring(1);
                  }
                  if (field == 'event') {
                    eventName = value.trim();
                  } else if (field == 'data') {
                    dataLines.add(value);
                  }
                }
              },
              onError: (Object error, StackTrace stackTrace) {
                if (!cancelled && !controller.isClosed) {
                  controller.addError(error, stackTrace);
                }
              },
              onDone: () {
                if (!cancelled && !controller.isClosed) {
                  if (dataLines.isNotEmpty) {
                    _dispatchNowPlayingFrame(eventName, dataLines, controller);
                  }
                  unawaited(controller.close());
                }
              },
              cancelOnError: false,
            );
      },
      onCancel: () async {
        cancelled = true;
        await upstreamSub?.cancel();
        upstreamSub = null;
      },
    );

    return controller.stream;
  }

  void _dispatchNowPlayingFrame(
    String eventName,
    List<String> dataLines,
    StreamController<({String stationId, RadioNowPlaying nowPlaying})> controller,
  ) {
    if (controller.isClosed || dataLines.isEmpty) return;
    if (eventName.isNotEmpty && eventName != 'now_playing') return;
    try {
      final decoded = jsonDecode(dataLines.join('\n'));
      if (decoded is! Map<String, dynamic>) return;
      final stationId = (decoded['stationId'] as String?)?.trim() ?? '';
      if (stationId.isEmpty) return;
      final nestedEntry = decoded['entry'] ?? decoded['nowPlaying'];
      final nowPlaying = nestedEntry is Map<String, dynamic>
          ? RadioNowPlaying.fromJson(nestedEntry)
          : RadioNowPlaying.fromJson(decoded);
      controller.add((stationId: stationId, nowPlaying: nowPlaying));
    } catch (_) {
      // Malformed individual SSE event payloads are ignored so the stream stays alive.
    }
  }
}
