import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_svg/flutter_svg.dart';
import 'package:http/http.dart' as http;

/// Decoded format classification for a RadioDeck Station logo payload.
enum LiveRadioArtworkFormat { svg, raster }

/// Raw validated bytes and format of a fetched RadioDeck Station logo.
class LiveRadioArtworkData {
  final Uint8List bytes;
  final LiveRadioArtworkFormat format;

  const LiveRadioArtworkData({required this.bytes, required this.format});
}

/// Shared authenticated artwork fetcher and bounded LRU memory cache for
/// RadioDeck Station logos across in-app widgets and OS media notifications.
class LiveRadioArtworkCache {
  static const int _maxArtworkBytes = 4 << 20; // 4 MiB safety ceiling (RadioDeck caps at 2 MiB).

  static final LiveRadioArtworkCache instance = LiveRadioArtworkCache();

  final http.Client Function() _httpClientFactory;
  final int maxEntries;

  final LinkedHashMap<String, LiveRadioArtworkData> _entries = LinkedHashMap<String, LiveRadioArtworkData>();
  final Map<String, Future<LiveRadioArtworkData?>> _inFlight = <String, Future<LiveRadioArtworkData?>>{};
  final LinkedHashMap<String, Uint8List> _notificationRasterEntries = LinkedHashMap<String, Uint8List>();
  final Map<String, Future<Uint8List?>> _notificationInFlight = <String, Future<Uint8List?>>{};

  LiveRadioArtworkCache({http.Client Function()? httpClientFactory, this.maxEntries = 256})
    : _httpClientFactory = httpClientFactory ?? http.Client.new;

  static String _buildCacheKey(String url, Map<String, String>? headers) {
    final trimmedUrl = url.trim();
    if (headers == null || headers.isEmpty) return trimmedUrl;
    final sorted = headers.entries.map((e) => '${e.key.toLowerCase()}:${e.value}').toList()..sort();
    return '$trimmedUrl\u0000${sorted.join('\u0001')}';
  }

  /// Synchronously returns cached artwork for [url] + [headers], if resident.
  LiveRadioArtworkData? peek(String url, {Map<String, String>? headers}) {
    if (url.trim().isEmpty) return null;
    final key = _buildCacheKey(url, headers);
    final hit = _entries.remove(key);
    if (hit != null) {
      _entries[key] = hit;
    }
    return hit;
  }

  /// Fetches and validates a Station logo from [url] with optional [headers],
  /// deduplicating concurrent requests and caching valid SVG/raster payloads.
  Future<LiveRadioArtworkData?> fetch(
    String url, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 10),
  }) {
    final trimmedUrl = url.trim();
    if (trimmedUrl.isEmpty) return Future<LiveRadioArtworkData?>.value(null);

    final cached = peek(trimmedUrl, headers: headers);
    if (cached != null) return Future<LiveRadioArtworkData?>.value(cached);

    final key = _buildCacheKey(trimmedUrl, headers);
    final existing = _inFlight[key];
    if (existing != null) return existing;

    late final Future<LiveRadioArtworkData?> future;
    future = _downloadAndClassify(trimmedUrl, headers: headers, timeout: timeout).then(
      (data) {
        if (identical(_inFlight[key], future)) {
          _inFlight.remove(key);
        }
        if (data != null && maxEntries > 0) {
          _put(key, data);
        }
        return data;
      },
      onError: (_) {
        if (identical(_inFlight[key], future)) {
          _inFlight.remove(key);
        }
        return null;
      },
    );

    _inFlight[key] = future;
    return future;
  }

  void _put(String key, LiveRadioArtworkData data) {
    _entries.remove(key);
    _entries[key] = data;
    while (_entries.length > maxEntries) {
      _entries.remove(_entries.keys.first);
    }
  }

  Future<LiveRadioArtworkData?> _downloadAndClassify(
    String url, {
    Map<String, String>? headers,
    required Duration timeout,
  }) async {
    Uri uri;
    try {
      uri = Uri.parse(url);
    } on FormatException {
      return null;
    }

    final client = _httpClientFactory();
    try {
      final requestHeaders = <String, String>{
        'Accept': 'image/svg+xml,image/png,image/jpeg,image/webp,image/*;q=0.8',
        if (headers != null && headers.isNotEmpty) ...headers,
      };
      final response = await client.get(uri, headers: requestHeaders).timeout(timeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return null;
      }
      final bytes = response.bodyBytes;
      if (bytes.isEmpty || bytes.length > _maxArtworkBytes) {
        return null;
      }
      final format = classifyFormat(bytes, contentType: response.headers['content-type']);
      if (format == null) return null;
      return LiveRadioArtworkData(bytes: bytes, format: format);
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }

  /// Classifies raw payload [bytes] (and optional HTTP [contentType]) as
  /// [LiveRadioArtworkFormat.raster], [LiveRadioArtworkFormat.svg], or `null`
  /// when the payload is neither a supported raster image nor a valid SVG root.
  static LiveRadioArtworkFormat? classifyFormat(Uint8List bytes, {String? contentType}) {
    if (bytes.isEmpty) return null;

    // 1. Raster magic bytes (checked before Content-Type so mislabeled PNG/JPEG/WebP still render).
    if (_isRasterMagic(bytes)) {
      return LiveRadioArtworkFormat.raster;
    }

    // 2. SVG XML signature (excluding HTML error/fallback pages).
    if (_looksLikeSvgXml(bytes)) {
      return LiveRadioArtworkFormat.svg;
    }

    // 3. Fallback to explicit raster Content-Type only when not HTML/JSON text.
    final normalizedType = contentType?.toLowerCase().trim() ?? '';
    if (normalizedType.startsWith('image/') && !normalizedType.contains('svg')) {
      return LiveRadioArtworkFormat.raster;
    }

    return null;
  }

  static bool _isRasterMagic(Uint8List b) {
    // PNG: 89 50 4E 47 0D 0A 1A 0A
    if (b.length >= 8 &&
        b[0] == 0x89 &&
        b[1] == 0x50 &&
        b[2] == 0x4E &&
        b[3] == 0x47 &&
        b[4] == 0x0D &&
        b[5] == 0x0A &&
        b[6] == 0x1A &&
        b[7] == 0x0A) {
      return true;
    }
    // JPEG: FF D8 FF
    if (b.length >= 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF) {
      return true;
    }
    // WebP: RIFF....WEBP
    if (b.length >= 12 &&
        b[0] == 0x52 &&
        b[1] == 0x49 &&
        b[2] == 0x46 &&
        b[3] == 0x46 &&
        b[8] == 0x57 &&
        b[9] == 0x45 &&
        b[10] == 0x42 &&
        b[11] == 0x50) {
      return true;
    }
    // GIF: GIF87a / GIF89a
    if (b.length >= 6 &&
        b[0] == 0x47 &&
        b[1] == 0x49 &&
        b[2] == 0x46 &&
        b[3] == 0x38 &&
        (b[4] == 0x37 || b[4] == 0x39) &&
        b[5] == 0x61) {
      return true;
    }
    // BMP: BM
    if (b.length >= 2 && b[0] == 0x42 && b[1] == 0x4D) {
      return true;
    }
    return false;
  }

  static bool _looksLikeSvgXml(Uint8List bytes) {
    final sampleLen = bytes.length < 4096 ? bytes.length : 4096;
    final head = utf8.decode(bytes.sublist(0, sampleLen), allowMalformed: true);
    var trimmed = head.trimLeft();
    if (trimmed.startsWith('\uFEFF')) {
      trimmed = trimmed.substring(1).trimLeft();
    }
    if (!trimmed.startsWith('<')) return false;
    final lower = trimmed.toLowerCase();
    if (lower.startsWith('<!doctype html') || lower.startsWith('<html')) {
      return false;
    }
    return lower.contains('<svg');
  }

  /// Returns raster image bytes suitable for OS `MediaSession` / lock-screen
  /// notifications (`BitmapFactory` on Android, `UIImage`/`NSImage` on Apple,
  /// MPRIS runtime file on Linux), rasterizing `.svg` Station logos to PNG.
  Future<Uint8List?> fetchNotificationRasterBytes(String url, {Map<String, String>? headers, int dimension = 512}) {
    final trimmedUrl = url.trim();
    if (trimmedUrl.isEmpty || dimension <= 0) return Future<Uint8List?>.value(null);

    final rasterKey = '${_buildCacheKey(trimmedUrl, headers)}\u0000@$dimension';
    final cachedPng = _notificationRasterEntries.remove(rasterKey);
    if (cachedPng != null) {
      _notificationRasterEntries[rasterKey] = cachedPng;
      return Future<Uint8List?>.value(cachedPng);
    }

    final existing = _notificationInFlight[rasterKey];
    if (existing != null) return existing;

    late final Future<Uint8List?> future;
    future = _loadAndRasterizeForNotification(trimmedUrl, headers: headers, dimension: dimension).then(
      (bytes) {
        if (identical(_notificationInFlight[rasterKey], future)) {
          _notificationInFlight.remove(rasterKey);
        }
        if (bytes != null && bytes.isNotEmpty && maxEntries > 0) {
          _notificationRasterEntries.remove(rasterKey);
          _notificationRasterEntries[rasterKey] = bytes;
          while (_notificationRasterEntries.length > maxEntries) {
            _notificationRasterEntries.remove(_notificationRasterEntries.keys.first);
          }
        }
        return bytes;
      },
      onError: (_) {
        if (identical(_notificationInFlight[rasterKey], future)) {
          _notificationInFlight.remove(rasterKey);
        }
        return null;
      },
    );

    _notificationInFlight[rasterKey] = future;
    return future;
  }

  Future<Uint8List?> _loadAndRasterizeForNotification(
    String url, {
    Map<String, String>? headers,
    required int dimension,
  }) async {
    final data = await fetch(url, headers: headers);
    if (data == null) return null;
    if (data.format == LiveRadioArtworkFormat.raster) {
      return data.bytes;
    }
    return rasterizeSvgToPng(data.bytes, dimension: dimension);
  }

  /// Rasterizes UTF-8 [svgBytes] into a square [dimension]x[dimension] PNG.
  static Future<Uint8List?> rasterizeSvgToPng(Uint8List svgBytes, {int dimension = 512}) async {
    if (svgBytes.isEmpty || dimension <= 0) return null;
    PictureInfo? pictureInfo;
    ui.Picture? recordedPicture;
    ui.Image? image;
    try {
      pictureInfo = await vg.loadPicture(SvgBytesLoader(svgBytes), null);
      final target = dimension.toDouble();
      final srcW = pictureInfo.size.width > 0 ? pictureInfo.size.width : target;
      final srcH = pictureInfo.size.height > 0 ? pictureInfo.size.height : target;
      final scale = math.min(target / srcW, target / srcH);
      final dx = (target - srcW * scale) / 2.0;
      final dy = (target - srcH * scale) / 2.0;

      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder, ui.Rect.fromLTWH(0, 0, target, target));
      if (dx != 0 || dy != 0) {
        canvas.translate(dx, dy);
      }
      canvas.scale(scale, scale);
      canvas.drawPicture(pictureInfo.picture);
      recordedPicture = recorder.endRecording();

      image = await recordedPicture.toImage(dimension, dimension);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) return null;
      return byteData.buffer.asUint8List(byteData.offsetInBytes, byteData.lengthInBytes);
    } catch (_) {
      return null;
    } finally {
      image?.dispose();
      recordedPicture?.dispose();
      pictureInfo?.picture.dispose();
    }
  }

  void clear() {
    _entries.clear();
    _inFlight.clear();
    _notificationRasterEntries.clear();
    _notificationInFlight.clear();
  }
}
