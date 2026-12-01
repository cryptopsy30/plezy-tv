import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../../utils/app_logger.dart';

/// Selected GitHub release asset for the current platform/ABI.
class ReleaseDownloadAsset {
  final String name;
  final String downloadUrl;
  final int? sizeBytes;

  const ReleaseDownloadAsset({required this.name, required this.downloadUrl, this.sizeBytes});
}

enum ApkInstallResult { launchedInstaller, needsUnknownSourcesPermission, failed }

/// Downloads and launches signed Plezy TV APK updates directly on Android /
/// Fire TV Stick via [com.plezy/apk_updater], selecting the smallest matching
/// ABI split (`arm64-v8a` / `armeabi-v7a`) with automatic universal fallback.
class ApkUpdateInstaller {
  static const MethodChannel _channel = MethodChannel('com.plezy/apk_updater');

  static bool get isSupported => Platform.isAndroid;

  static Future<List<String>> getSupportedAbis() async {
    if (!Platform.isAndroid) return const [];
    try {
      final raw = await _channel.invokeListMethod<String>('getSupportedAbis');
      return raw ?? const [];
    } catch (e) {
      appLogger.w('Failed to query supported ABIs', error: e);
      return const [];
    }
  }

  static Future<bool> canRequestPackageInstalls() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('canRequestPackageInstalls') ?? false;
    } catch (_) {
      return true;
    }
  }

  static Future<bool> openUnknownSourcesSettings() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('openUnknownSourcesSettings') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Parse the `assets` list stored inside [UpdateService] payloads.
  static List<ReleaseDownloadAsset> parseAssets(Map<String, dynamic> updateInfo) {
    final raw = updateInfo['assets'];
    if (raw is! List) return const [];
    final out = <ReleaseDownloadAsset>[];
    for (final entry in raw) {
      if (entry is Map && entry['name'] is String && entry['downloadUrl'] is String) {
        out.add(
          ReleaseDownloadAsset(
            name: entry['name'] as String,
            downloadUrl: entry['downloadUrl'] as String,
            sizeBytes: entry['size'] is int ? entry['size'] as int : null,
          ),
        );
      }
    }
    return out;
  }

  /// Pick the best Android APK from [assets] for [supportedAbis]:
  /// prefers ABI-specific splits in device priority order, falling back to
  /// `universal` (or any `.apk` asset).
  static ReleaseDownloadAsset? selectAndroidApk(List<ReleaseDownloadAsset> assets, List<String> supportedAbis) {
    final apks = assets.where((a) => a.name.toLowerCase().endsWith('.apk')).toList();
    if (apks.isEmpty) return null;

    for (final abi in supportedAbis) {
      final lowerAbi = abi.toLowerCase();
      for (final asset in apks) {
        if (asset.name.toLowerCase().contains(lowerAbi)) return asset;
      }
    }
    for (final asset in apks) {
      if (asset.name.toLowerCase().contains('universal')) return asset;
    }
    return apks.first;
  }

  /// Pick the portable Windows zip asset if published on the release.
  static ReleaseDownloadAsset? selectWindowsAsset(List<ReleaseDownloadAsset> assets) {
    for (final asset in assets) {
      final lower = asset.name.toLowerCase();
      if (lower.contains('windows') && lower.endsWith('.zip')) return asset;
    }
    return null;
  }

  /// Stream-download [asset] into the app's cache directory and invoke Android's
  /// package installer through `FileProvider`.
  static Future<ApkInstallResult> downloadAndInstall({
    required ReleaseDownloadAsset asset,
    required void Function(double? progress) onProgress,
    http.Client? client,
  }) async {
    if (!Platform.isAndroid) return ApkInstallResult.failed;

    if (!await canRequestPackageInstalls()) {
      await openUnknownSourcesSettings();
      return ApkInstallResult.needsUnknownSourcesPermission;
    }

    final ownedClient = client == null;
    final httpClient = client ?? http.Client();
    IOSink? sink;
    File? partFile;

    try {
      final tempDir = await getTemporaryDirectory();
      final updatesDir = Directory('${tempDir.path}/updates');
      if (!await updatesDir.exists()) {
        await updatesDir.create(recursive: true);
      }
      final apkFile = File('${updatesDir.path}/plezy-tv-update.apk');
      partFile = File('${apkFile.path}.part');
      if (await partFile.exists()) await partFile.delete();

      final request = http.Request('GET', Uri.parse(asset.downloadUrl))..headers['Accept'] = 'application/octet-stream';
      final response = await httpClient.send(request);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        await response.stream.drain<void>();
        appLogger.w('APK update download failed with HTTP ${response.statusCode}');
        return ApkInstallResult.failed;
      }

      final totalBytes = response.contentLength ?? asset.sizeBytes ?? 0;
      var receivedBytes = 0;
      onProgress(totalBytes > 0 ? 0.0 : null);

      sink = partFile.openWrite();
      await for (final chunk in response.stream) {
        sink.add(chunk);
        receivedBytes += chunk.length;
        if (totalBytes > 0) {
          onProgress((receivedBytes / totalBytes).clamp(0.0, 1.0));
        }
      }
      await sink.flush();
      await sink.close();
      sink = null;

      if (await apkFile.exists()) await apkFile.delete();
      await partFile.rename(apkFile.path);
      partFile = null;

      onProgress(1.0);
      final launched = await _channel.invokeMethod<bool>('installApk', {'path': apkFile.path}) ?? false;
      return launched ? ApkInstallResult.launchedInstaller : ApkInstallResult.failed;
    } catch (e, st) {
      appLogger.e('Failed to download or install Plezy TV APK update', error: e, stackTrace: st);
      return ApkInstallResult.failed;
    } finally {
      try {
        await sink?.close();
      } catch (_) {}
      if (partFile != null && await partFile.exists()) {
        try {
          await partFile.delete();
        } catch (_) {}
      }
      if (ownedClient) httpClient.close();
    }
  }
}
