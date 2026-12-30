import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../media/media_server_client.dart';
import '../../models/livetv_channel.dart';

/// Decoded payload format for a Live TV channel logo.
enum LiveTvLogoFormat { svg, raster }

/// Validated bytes and format classification of a fetched Live TV channel logo.
class LiveTvLogoData {
  final Uint8List bytes;
  final LiveTvLogoFormat format;

  const LiveTvLogoData({required this.bytes, required this.format});
}

class _LogoCandidate {
  final String url;
  final Map<String, String> headers;

  const _LogoCandidate({required this.url, this.headers = const {}});
}

/// Resilient fetcher, format validator, bounded in-memory LRU cache, and
/// persistent disk cache for Live TV channel logos.
///
/// Channel lineups backed by XMLTV / M3U proxies (such as Threadfin) routinely
/// mix Plex-relative paths, LAN HTTP endpoints that Plex's photo transcoder
/// blocks under SSRF rules, vector `.svg` marks that Flutter's raster codec
/// and Plex's transcoder reject, and dead external links that return HTML 404
/// pages. [LiveTvLogoCache] tries ordered candidate URLs per channel, validates
/// payload magic bytes / `<svg>` roots before persisting to disk, and records
/// short-lived in-memory negative entries so EPG scrolling stays smooth.
class LiveTvLogoCache {
  static const int _maxLogoBytes = 4 << 20; // 4 MiB ceiling for low-RAM TV hardware.
  static const int _maxNegativeEntries = 512;
  static const int _targetLogoWidth = 240;
  static const int _targetLogoHeight = 160;
  static const String _diskSubdirectory = 'live_tv_logos';

  static final LiveTvLogoCache instance = LiveTvLogoCache();

  final Future<Directory?> Function() _cacheDirectoryProvider;
  final http.Client Function() _httpClientFactory;
  final DateTime Function() _clock;
  final int maxMemoryEntries;
  final int maxDiskEntries;
  final Duration negativeCacheTtl;

  final LinkedHashMap<String, LiveTvLogoData> _memoryEntries = LinkedHashMap<String, LiveTvLogoData>();
  final LinkedHashMap<String, DateTime> _negativeEntries = LinkedHashMap<String, DateTime>();
  final Map<String, Future<LiveTvLogoData?>> _inFlight = <String, Future<LiveTvLogoData?>>{};
  Future<Directory?>? _resolvedCacheDirFuture;
  int _writesSincePrune = 0;
  int _tempFileSeq = 0;

  LiveTvLogoCache({
    Directory? cacheDirectory,
    Future<Directory?> Function()? cacheDirectoryProvider,
    http.Client Function()? httpClientFactory,
    DateTime Function()? clock,
    this.maxMemoryEntries = 150,
    this.maxDiskEntries = 600,
    this.negativeCacheTtl = const Duration(minutes: 5),
  }) : _cacheDirectoryProvider = cacheDirectory != null
           ? (() async => cacheDirectory)
           : (cacheDirectoryProvider ?? _defaultCacheDirectoryProvider),
       _httpClientFactory = httpClientFactory ?? http.Client.new,
       _clock = clock ?? DateTime.now;

  static Future<Directory?> _defaultCacheDirectoryProvider() async {
    try {
      final base = await getApplicationCacheDirectory();
      return Directory(p.join(base.path, _diskSubdirectory));
    } catch (_) {
      return null;
    }
  }

  static final RegExp _credentialQueryParam = RegExp(
    r'((?:X-Plex-Token|api_key|ApiKey)(?:=|%3D|%253D))[^&#%]+',
    caseSensitive: false,
  );

  static String _cacheKeyFor(LiveTvChannel channel, {MediaServerClient? client}) {
    final rawThumb = channel.thumb?.trim() ?? '';
    if (rawThumb.isEmpty) return '';
    final isHttp = rawThumb.startsWith('http://') || rawThumb.startsWith('https://');
    final identity = isHttp
        ? rawThumb.replaceAllMapped(_credentialQueryParam, (m) => m[1]!)
        : '${client?.serverId ?? channel.serverId ?? ''}\u0000$rawThumb';
    return sha256.convert(utf8.encode(identity)).toString();
  }

  /// Synchronously returns cached logo bytes if already resident in memory.
  LiveTvLogoData? peek(LiveTvChannel channel, {MediaServerClient? client}) {
    final key = _cacheKeyFor(channel, client: client);
    if (key.isEmpty) return null;
    final hit = _memoryEntries.remove(key);
    if (hit != null) {
      _memoryEntries[key] = hit;
    }
    return hit;
  }

  /// Whether [channel]'s logo recently failed all candidate URLs and is still
  /// within [negativeCacheTtl].
  bool isNegativelyCached(LiveTvChannel channel, {MediaServerClient? client}) {
    final key = _cacheKeyFor(channel, client: client);
    if (key.isEmpty) return false;
    return _isKeyNegativelyCached(key);
  }

  bool _isKeyNegativelyCached(String key) {
    final expiresAt = _negativeEntries[key];
    if (expiresAt == null) return false;
    if (!expiresAt.isAfter(_clock())) {
      _negativeEntries.remove(key);
      return false;
    }
    return true;
  }

  void _recordNegative(String key) {
    if (negativeCacheTtl <= Duration.zero) return;
    _negativeEntries.remove(key);
    _negativeEntries[key] = _clock().add(negativeCacheTtl);
    while (_negativeEntries.length > _maxNegativeEntries) {
      _negativeEntries.remove(_negativeEntries.keys.first);
    }
  }

  /// Loads [channel]'s logo from memory, disk, or ordered candidate URLs.
  Future<LiveTvLogoData?> fetch(
    LiveTvChannel channel, {
    MediaServerClient? client,
    Duration timeout = const Duration(seconds: 8),
  }) {
    final key = _cacheKeyFor(channel, client: client);
    if (key.isEmpty) return Future<LiveTvLogoData?>.value(null);

    final resident = peek(channel, client: client);
    if (resident != null) return Future<LiveTvLogoData?>.value(resident);

    if (_isKeyNegativelyCached(key)) {
      return Future<LiveTvLogoData?>.value(null);
    }

    final existing = _inFlight[key];
    if (existing != null) return existing;

    late final Future<LiveTvLogoData?> future;
    future = _resolve(key, channel, client: client, timeout: timeout).whenComplete(() {
      if (identical(_inFlight[key], future)) {
        _inFlight.remove(key);
      }
    });
    _inFlight[key] = future;
    return future;
  }

  Future<LiveTvLogoData?> _resolve(
    String key,
    LiveTvChannel channel, {
    MediaServerClient? client,
    required Duration timeout,
  }) async {
    final fromDisk = await _readFromDisk(key);
    if (fromDisk != null) {
      _negativeEntries.remove(key);
      _putMemory(key, fromDisk);
      return fromDisk;
    }

    final candidates = _buildCandidates(channel, client: client);
    if (candidates.isEmpty) {
      // Do not negatively cache when no URL could be constructed (e.g. relative
      // path while MultiServerProvider is still reconnecting).
      return null;
    }

    for (final candidate in candidates) {
      final data = await _downloadUrl(candidate.url, headers: candidate.headers, timeout: timeout);
      if (data != null) {
        _negativeEntries.remove(key);
        _putMemory(key, data);
        await _writeToDisk(key, data.bytes);
        return data;
      }
    }

    _recordNegative(key);
    return null;
  }

  static List<_LogoCandidate> _buildCandidates(LiveTvChannel channel, {MediaServerClient? client}) {
    final rawThumb = channel.thumb?.trim() ?? '';
    if (rawThumb.isEmpty) return const [];

    final isHttp = rawThumb.startsWith('http://') || rawThumb.startsWith('https://');
    if (!isHttp) {
      if (client == null) return const [];
      final serverHeaders = client.streamHeaders;
      final sized = client.thumbnailUrl(rawThumb, width: _targetLogoWidth, height: _targetLogoHeight, cover: false);
      final unsized = client.thumbnailUrl(rawThumb);
      final out = <_LogoCandidate>[];
      if (sized.isNotEmpty) {
        out.add(_LogoCandidate(url: sized, headers: serverHeaders));
      }
      if (unsized.isNotEmpty && unsized != sized) {
        out.add(_LogoCandidate(url: unsized, headers: serverHeaders));
      }
      return out;
    }

    final uri = Uri.tryParse(rawThumb);
    if (uri == null || uri.host.isEmpty) return const [];

    final serverProbeUrl = client?.thumbnailUrl('/');
    final directHeaders = (client != null && serverProbeUrl != null && _isSameOrigin(uri, serverProbeUrl))
        ? client.streamHeaders
        : const <String, String>{};

    // Already a Plex photo transcode URL: do not wrap in externalImageUrl again.
    if (rawThumb.contains('/photo/:/transcode')) {
      return [_LogoCandidate(url: rawThumb, headers: directHeaders)];
    }

    // Pre-absolutized Jellyfin URL carrying its own api_key.
    if (rawThumb.contains('api_key=') || rawThumb.contains('ApiKey=')) {
      final params = Map<String, String>.from(uri.queryParameters);
      final lowerKeys = params.keys.map((k) => k.toLowerCase()).toSet();
      if (!lowerKeys.contains('maxwidth') && !lowerKeys.contains('width')) {
        params['maxWidth'] = '$_targetLogoWidth';
      }
      if (!lowerKeys.contains('maxheight') && !lowerKeys.contains('height')) {
        params['maxHeight'] = '$_targetLogoHeight';
      }
      final sizedUrl = uri.replace(queryParameters: params).toString();
      return [
        _LogoCandidate(url: sizedUrl, headers: directHeaders),
        if (sizedUrl != rawThumb) _LogoCandidate(url: rawThumb, headers: directHeaders),
      ];
    }

    final directCandidate = _LogoCandidate(url: rawThumb, headers: directHeaders);
    if (client == null) {
      return [directCandidate];
    }

    final proxiedUrl = client.externalImageUrl(
      rawThumb,
      width: _targetLogoWidth,
      height: _targetLogoHeight,
      cover: false,
    );
    if (proxiedUrl.isEmpty || proxiedUrl == rawThumb) {
      return [directCandidate];
    }
    final proxiedCandidate = _LogoCandidate(url: proxiedUrl, headers: client.streamHeaders);

    // Plex's `/photo/:/transcode` cannot rasterize SVGs and blocks RFC-1918 /
    // loopback LAN hosts (such as local Threadfin instances) under SSRF rules.
    // Try direct first for those URLs and keep the server proxy as fallback.
    final preferDirectFirst = _isSvgPath(uri) || _isLocalOrPrivateHost(uri.host);
    return preferDirectFirst ? [directCandidate, proxiedCandidate] : [proxiedCandidate, directCandidate];
  }

  static bool _isSameOrigin(Uri target, String otherUrl) {
    final other = Uri.tryParse(otherUrl);
    if (other == null || other.host.isEmpty) return false;
    int effectivePort(Uri u) => u.hasPort ? u.port : (u.scheme == 'https' ? 443 : 80);
    return target.scheme.toLowerCase() == other.scheme.toLowerCase() &&
        target.host.toLowerCase() == other.host.toLowerCase() &&
        effectivePort(target) == effectivePort(other);
  }

  static bool _isSvgPath(Uri uri) {
    final lowerPath = uri.path.toLowerCase();
    return lowerPath.endsWith('.svg') || lowerPath.endsWith('.svgz');
  }

  static bool _isLocalOrPrivateHost(String rawHost) {
    var host = rawHost.trim().toLowerCase();
    if (host.startsWith('[') && host.endsWith(']')) {
      host = host.substring(1, host.length - 1);
    }
    if (host.isEmpty) return false;
    if (host == 'localhost' ||
        host == '::1' ||
        !host.contains('.') ||
        host.endsWith('.local') ||
        host.endsWith('.lan') ||
        host.endsWith('.home') ||
        host.endsWith('.internal') ||
        host.endsWith('.arpa')) {
      return true;
    }
    if (host.startsWith('fe80:') || host.startsWith('fc') || host.startsWith('fd')) {
      // Check IPv6 ULA / link-local (`fc00::/7`, `fe80::/10`)
      if (host.contains(':')) return true;
    }
    final parts = host.split('.');
    if (parts.length == 4) {
      final octets = parts.map(int.tryParse).toList(growable: false);
      if (octets.every((o) => o != null && o >= 0 && o <= 255)) {
        final a = octets[0]!;
        final b = octets[1]!;
        if (a == 0 || a == 10 || a == 127) return true;
        if (a == 100 && b >= 64 && b <= 127) return true;
        if (a == 192 && b == 168) return true;
        if (a == 172 && b >= 16 && b <= 31) return true;
        if (a == 169 && b == 254) return true;
      }
    }
    return false;
  }

  void _putMemory(String key, LiveTvLogoData data) {
    if (maxMemoryEntries <= 0) return;
    _memoryEntries.remove(key);
    _memoryEntries[key] = data;
    while (_memoryEntries.length > maxMemoryEntries) {
      _memoryEntries.remove(_memoryEntries.keys.first);
    }
  }

  Future<Directory?> _getCacheDirectory() {
    return _resolvedCacheDirFuture ??= () async {
      try {
        final dir = await _cacheDirectoryProvider();
        if (dir == null) return null;
        if (!await dir.exists()) {
          await dir.create(recursive: true);
        }
        return dir;
      } catch (_) {
        return null;
      }
    }();
  }

  Future<LiveTvLogoData?> _readFromDisk(String key) async {
    final dir = await _getCacheDirectory();
    if (dir == null) return null;
    final file = File(p.join(dir.path, '$key.logo'));
    try {
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty || bytes.length > _maxLogoBytes) {
        await file.delete();
        return null;
      }
      final format = classifyFormat(bytes);
      if (format == null) {
        await file.delete();
        return null;
      }
      return LiveTvLogoData(bytes: bytes, format: format);
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeToDisk(String key, Uint8List bytes) async {
    final dir = await _getCacheDirectory();
    if (dir == null) return;
    final targetPath = p.join(dir.path, '$key.logo');
    final tempFile = File('$targetPath.tmp.${_clock().microsecondsSinceEpoch}.${_tempFileSeq++}');
    try {
      await tempFile.writeAsBytes(bytes, flush: true);
      await tempFile.rename(targetPath);
      final pruneInterval = maxDiskEntries < 32 ? 1 : 32;
      if (maxDiskEntries > 0 && (++_writesSincePrune >= pruneInterval)) {
        _writesSincePrune = 0;
        await _pruneDiskDirectory(dir);
      }
    } catch (_) {
      try {
        if (await tempFile.exists()) await tempFile.delete();
      } catch (_) {}
    }
  }

  Future<void> _pruneDiskDirectory(Directory dir) async {
    try {
      final files = <(File, DateTime)>[];
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is File && entity.path.endsWith('.logo')) {
          final stat = await entity.stat();
          files.add((entity, stat.modified));
        }
      }
      if (files.length <= maxDiskEntries) return;
      files.sort((a, b) => a.$2.compareTo(b.$2));
      final toDelete = files.length - maxDiskEntries;
      for (var i = 0; i < toDelete; i++) {
        try {
          await files[i].$1.delete();
        } catch (_) {}
      }
    } catch (_) {}
  }

  Future<LiveTvLogoData?> _downloadUrl(String url, {Map<String, String>? headers, required Duration timeout}) async {
    Uri uri;
    try {
      uri = Uri.parse(url);
    } on FormatException {
      return null;
    }

    final httpClient = _httpClientFactory();
    try {
      final request = http.Request('GET', uri)
        ..headers.addAll(<String, String>{
          'User-Agent': 'Plezy',
          'Accept': 'image/svg+xml,image/png,image/jpeg,image/webp,image/*;q=0.8',
          if (headers != null && headers.isNotEmpty) ...headers,
        });
      // Stream response chunks under a single deadline so an oversized or
      // runaway upstream response aborts before buffering past _maxLogoBytes.
      return await () async {
        final response = await httpClient.send(request);
        if (response.statusCode < 200 || response.statusCode >= 300) {
          return null;
        }
        final declaredLength = response.contentLength;
        if (declaredLength != null && declaredLength > _maxLogoBytes) {
          return null;
        }
        final builder = BytesBuilder(copy: false);
        await for (final chunk in response.stream) {
          if (builder.length + chunk.length > _maxLogoBytes) {
            return null;
          }
          builder.add(chunk);
        }
        final bytes = builder.takeBytes();
        if (bytes.isEmpty) {
          return null;
        }
        final format = classifyFormat(bytes, contentType: response.headers['content-type']);
        if (format == null) return null;
        return LiveTvLogoData(bytes: bytes, format: format);
      }().timeout(timeout);
    } catch (_) {
      return null;
    } finally {
      httpClient.close();
    }
  }

  /// Classifies raw payload [bytes] as [LiveTvLogoFormat.raster],
  /// [LiveTvLogoFormat.svg], or `null` when the payload is neither a supported
  /// raster image nor a valid SVG document.
  ///
  /// Deliberately requires magic-byte or `<svg>` root verification even when
  /// [contentType] claims `image/*` so HTML 404 pages or empty error bodies
  /// never poison the disk cache.
  static LiveTvLogoFormat? classifyFormat(Uint8List bytes, {String? contentType}) {
    if (bytes.isEmpty) return null;
    if (_isRasterMagic(bytes)) {
      return LiveTvLogoFormat.raster;
    }
    if (_looksLikeSvgXml(bytes)) {
      return LiveTvLogoFormat.svg;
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
    // BMP: 'BM' with reserved 0 bytes at offset 6..9
    if (b.length >= 14 && b[0] == 0x42 && b[1] == 0x4D && b[6] == 0 && b[7] == 0 && b[8] == 0 && b[9] == 0) {
      return true;
    }
    // ICO: 00 00 01 00 with non-zero image count
    if (b.length >= 6 && b[0] == 0 && b[1] == 0 && b[2] == 1 && b[3] == 0 && (b[4] != 0 || b[5] != 0)) {
      return true;
    }
    // ISO-BMFF AVIF / HEIC (`ftypavif`, `ftypavis`, `ftypheic`, `ftypmif1`)
    if (b.length >= 12 && b[4] == 0x66 && b[5] == 0x74 && b[6] == 0x79 && b[7] == 0x70) {
      final brand = String.fromCharCodes(b.sublist(8, 12));
      if (brand == 'avif' || brand == 'avis' || brand == 'heic' || brand == 'mif1') {
        return true;
      }
    }
    return false;
  }

  static bool _looksLikeSvgXml(Uint8List bytes) {
    final sampleLen = bytes.length < 16384 ? bytes.length : 16384;
    var cursor = utf8.decode(bytes.sublist(0, sampleLen), allowMalformed: true).trimLeft();
    if (cursor.startsWith('\uFEFF')) {
      cursor = cursor.substring(1).trimLeft();
    }
    if (!cursor.startsWith('<')) return false;

    // Advance past XML declarations, comments, and SVG DOCTYPE prologs so we
    // verify the actual root element is `<svg>` rather than `<html>` containing
    // an inline SVG icon on an error page.
    while (true) {
      if (cursor.startsWith('<?')) {
        final end = cursor.indexOf('?>');
        if (end < 0) return false;
        cursor = cursor.substring(end + 2).trimLeft();
        continue;
      }
      if (cursor.startsWith('<!--')) {
        final end = cursor.indexOf('-->');
        if (end < 0) return false;
        cursor = cursor.substring(end + 3).trimLeft();
        continue;
      }
      if (cursor.toLowerCase().startsWith('<!doctype svg')) {
        final end = _skipDoctype(cursor);
        if (end < 0) return false;
        cursor = cursor.substring(end).trimLeft();
        continue;
      }
      break;
    }

    final lowerRoot = cursor.toLowerCase();
    if (!lowerRoot.startsWith('<svg')) return false;
    if (lowerRoot.length > 4) {
      final next = lowerRoot.codeUnitAt(4);
      final isDelimiter = next == 0x20 || next == 0x09 || next == 0x0A || next == 0x0D || next == 0x3E || next == 0x2F;
      if (!isDelimiter) return false;
    }
    return true;
  }

  static int _skipDoctype(String source) {
    var bracketDepth = 0;
    String? quote;
    for (var i = 0; i < source.length; i++) {
      final ch = source[i];
      if (quote != null) {
        if (ch == quote) quote = null;
        continue;
      }
      if (ch == '"' || ch == "'") {
        quote = ch;
      } else if (ch == '[') {
        bracketDepth++;
      } else if (ch == ']' && bracketDepth > 0) {
        bracketDepth--;
      } else if (ch == '>' && bracketDepth == 0) {
        return i + 1;
      }
    }
    return -1;
  }

  /// Clears in-memory LRU, negative cache, and in-flight entries.
  void clearMemory() {
    _memoryEntries.clear();
    _negativeEntries.clear();
    _inFlight.clear();
  }
}
