import 'package:flutter/foundation.dart';
import 'package:auto_updater/auto_updater.dart';
import 'package:plezy/utils/app_logger.dart';
import 'package:plezy/utils/app_version.dart';
import 'package:plezy/utils/media_server_http_client.dart';
import 'package:plezy/utils/platform_detector.dart';
import 'base_shared_preferences_service.dart';

/// Service to check for new versions on GitHub
/// Only enabled when ENABLE_UPDATE_CHECK build flag is set
///
/// On macOS (non-Homebrew) and installed Windows: delegates to Sparkle/WinSparkle
/// via auto_updater for native update dialogs and in-app installs.
/// On all other platforms: falls back to GitHub API check + browser link dialog.
class UpdateService {
  static const String _githubRepo = 'cryptopsy30/plezy-tv';
  static const String _feedUrl = 'https://cdn.jsdelivr.net/gh/edde746/plezy@appcast/appcast.xml';
  static const String _devReleaseTag = 'dev-latest';
  static const String _compiledGitCommit = String.fromEnvironment('GIT_COMMIT');

  static const String _keySkippedVersion = 'update_skipped_version';
  static const String _keyLastCheckTime = 'update_last_check_time';

  // Check cooldown: 6 hours
  static const Duration _checkCooldown = Duration(hours: 6);

  static bool _nativeUpdaterInitialized = false;

  /// Check if update checking is enabled via build flag
  static bool get isUpdateCheckEnabled {
    return const bool.fromEnvironment('ENABLE_UPDATE_CHECK', defaultValue: false);
  }

  /// Whether any in-app update path applies to this install.
  /// False inside a packaged (MSIX/Store) install: the Store owns updates and
  /// the package directory is read-only, so neither WinSparkle nor the GitHub
  /// fallback dialog has anything it can do. Gates the settings entry too, so
  /// no dead affordance ships.
  static bool get isUpdateCheckAvailable => isUpdateCheckEnabled && !PlatformDetector.isPackagedInstall();

  /// Plezy TV distributes portable Windows zips and signed Android/Firestick
  /// APKs via GitHub Releases rather than upstream's Sparkle/WinSparkle feed,
  /// so always route through the in-app GitHub release checker & APK updater.
  static bool get useNativeUpdater => false;

  /// Initialize the native auto_updater (Sparkle/WinSparkle).
  /// Call once at startup if [useNativeUpdater] is true.
  static Future<void> initNativeUpdater() async {
    if (_nativeUpdaterInitialized) return;

    try {
      await autoUpdater.setFeedURL(_feedUrl);
      _nativeUpdaterInitialized = true;
    } catch (error, stackTrace) {
      appLogger.e('Failed to initialize native auto updater', error: error, stackTrace: stackTrace);
    }
  }

  /// Trigger a background update check via Sparkle/WinSparkle.
  /// Only shows UI if an update is found.
  static Future<void> checkForUpdatesNative({bool inBackground = true}) async {
    if (!_nativeUpdaterInitialized) {
      await initNativeUpdater();
      if (!_nativeUpdaterInitialized) return;
    }
    try {
      await autoUpdater.checkForUpdates(inBackground: inBackground);
    } catch (error, stackTrace) {
      appLogger.e('Native update check failed', error: error, stackTrace: stackTrace);
    }
  }

  static Future<void> skipVersion(String version) async {
    final prefs = await BaseSharedPreferencesService.sharedCache();
    await prefs.setString(_keySkippedVersion, version);
  }

  static Future<String?> getSkippedVersion() async {
    final prefs = await BaseSharedPreferencesService.sharedCache();
    return prefs.getString(_keySkippedVersion);
  }

  /// Check if cooldown period has passed since last check
  static Future<bool> shouldCheckForUpdates() async {
    final prefs = await BaseSharedPreferencesService.sharedCache();
    final lastCheckString = prefs.getString(_keyLastCheckTime);
    if (lastCheckString == null) return true;

    final now = DateTime.now();
    final lastCheck = DateTime.tryParse(lastCheckString);
    if (lastCheck == null || lastCheck.isAfter(now)) {
      await prefs.remove(_keyLastCheckTime);
      return true;
    }

    return now.difference(lastCheck) >= _checkCooldown;
  }

  static Future<void> _updateLastCheckTime() async {
    final prefs = await BaseSharedPreferencesService.sharedCache();
    await prefs.setString(_keyLastCheckTime, DateTime.now().toIso8601String());
  }

  /// Internal method that performs the actual update check
  /// [respectCooldown] - if true, checks cooldown and records the attempt before the request
  /// [throwOnFailure] - if true, a failed check (network, non-200, bad payload)
  /// is rethrown instead of reading as "no update"
  static Future<Map<String, dynamic>?> _performUpdateCheck({
    required bool respectCooldown,
    MediaServerHttpClient? client,
    bool forceEnabled = false,
    bool throwOnFailure = false,
    String? currentCommitOverride,
  }) async {
    if (!forceEnabled && !isUpdateCheckAvailable) {
      return null;
    }

    // Check cooldown if requested
    if (respectCooldown && !await shouldCheckForUpdates()) {
      return null;
    }

    try {
      // Without the running version there is nothing to compare a release to.
      final currentVersion = (await AppVersion.current()).version;
      if (currentVersion == null) throw StateError('App version unknown');

      if (respectCooldown) {
        await _updateLastCheckTime();
      }

      final http = client ?? httpClient;
      final localCommit = (currentCommitOverride ?? _compiledGitCommit).trim();

      final latestResponse = await http.get(
        'https://api.github.com/repos/$_githubRepo/releases/latest',
        headers: {'Accept': 'application/vnd.github+json'},
      );

      if (latestResponse.statusCode == 200) {
        final data = latestResponse.data;
        final latestVersion = data['tag_name'] as String;
        final cleanVersion = latestVersion.startsWith('v') ? latestVersion.substring(1) : latestVersion;

        if (_isNewerVersion(cleanVersion, currentVersion)) {
          final skippedVersion = await getSkippedVersion();
          if (skippedVersion == cleanVersion) return null;
          return _buildUpdatePayload(
            data: data as Map<String, dynamic>,
            currentVersion: currentVersion,
            latestVersion: cleanVersion,
          );
        }
      } else if (latestResponse.statusCode != 404) {
        throw StateError('Release check returned HTTP ${latestResponse.statusCode}');
      }

      // Rolling `dev-latest` fallback: when running a CI build stamped with
      // `GIT_COMMIT` and no newer stable tag exists yet, compare against the
      // `dev-latest` pre-release commit SHA so family devices stay up to date.
      if (localCommit.isNotEmpty) {
        final devResponse = await http.get(
          'https://api.github.com/repos/$_githubRepo/releases/tags/$_devReleaseTag',
          headers: {'Accept': 'application/vnd.github+json'},
        );
        if (devResponse.statusCode == 200) {
          final data = devResponse.data as Map<String, dynamic>;
          final remoteCommit = (data['target_commitish'] as String?)?.trim() ?? '';
          if (remoteCommit.isNotEmpty && !_isSameCommit(localCommit, remoteCommit)) {
            final remoteShort = _shortCommit(remoteCommit);
            final localShort = _shortCommit(localCommit);
            final versionLabel = 'dev-$remoteShort';
            final skippedVersion = await getSkippedVersion();
            if (skippedVersion == versionLabel) return null;
            return _buildUpdatePayload(
              data: data,
              currentVersion: '$currentVersion ($localShort)',
              latestVersion: versionLabel,
            );
          }
        } else if (latestResponse.statusCode == 404 && devResponse.statusCode != 404) {
          throw StateError('Dev release check returned HTTP ${devResponse.statusCode}');
        }
      }
    } catch (error, stackTrace) {
      appLogger.e('Failed to check for updates', error: error, stackTrace: stackTrace);
      if (throwOnFailure) rethrow;
    }

    return null;
  }

  static Map<String, dynamic> _buildUpdatePayload({
    required Map<String, dynamic> data,
    required String currentVersion,
    required String latestVersion,
  }) {
    final rawAssets = data['assets'];
    final assets = <Map<String, dynamic>>[
      if (rawAssets is List)
        for (final entry in rawAssets)
          if (entry is Map && entry['name'] is String && entry['browser_download_url'] is String)
            {
              'name': entry['name'] as String,
              'downloadUrl': entry['browser_download_url'] as String,
              if (entry['size'] is int) 'size': entry['size'] as int,
            },
    ];
    return {
      'hasUpdate': true,
      'currentVersion': currentVersion,
      'latestVersion': latestVersion,
      'releaseUrl': data['html_url'] as String,
      'releaseName': data['name'] as String? ?? 'Version $latestVersion',
      'releaseNotes': data['body'] as String? ?? '',
      'publishedAt': data['published_at'] as String? ?? '',
      'assets': assets,
    };
  }

  static String _shortCommit(String commit) => commit.length > 9 ? commit.substring(0, 9) : commit;

  static bool _isSameCommit(String a, String b) {
    final left = a.toLowerCase();
    final right = b.toLowerCase();
    return left == right || left.startsWith(right) || right.startsWith(left);
  }

  @visibleForTesting
  static Future<Map<String, dynamic>?> debugPerformUpdateCheck({
    required bool respectCooldown,
    required MediaServerHttpClient client,
    bool throwOnFailure = false,
    String? currentCommitOverride,
  }) {
    return _performUpdateCheck(
      respectCooldown: respectCooldown,
      client: client,
      forceEnabled: true,
      throwOnFailure: throwOnFailure,
      currentCommitOverride: currentCommitOverride,
    );
  }

  /// Check for updates on GitHub (manual check, ignores cooldown)
  /// Returns a map with update info, or null when there is no update (or the
  /// release is skipped). Throws when the check itself fails, so the caller
  /// can say so instead of reporting the latest version.
  static Future<Map<String, dynamic>?> checkForUpdates() {
    return _performUpdateCheck(respectCooldown: false, throwOnFailure: true);
  }

  /// Check for updates on startup (respects cooldown and skipped versions)
  /// Returns update info if available, null otherwise
  static Future<Map<String, dynamic>?> checkForUpdatesOnStartup() {
    return _performUpdateCheck(respectCooldown: true);
  }

  /// Parse version string into list of integers
  /// Handles versions like "1.2.3+4" by taking only the numeric parts
  static List<int> _parseVersionParts(String version) {
    return version.split('.').map((p) {
      final numPart = p.split('+').first.split('-').first;
      return int.tryParse(numPart) ?? 0;
    }).toList();
  }

  /// Compare two version strings
  /// Returns true if newVersion is newer than currentVersion
  static bool _isNewerVersion(String newVersion, String currentVersion) {
    try {
      final newParts = _parseVersionParts(newVersion);
      final currentParts = _parseVersionParts(currentVersion);

      // Compare each part
      final maxLength = newParts.length > currentParts.length ? newParts.length : currentParts.length;

      for (int i = 0; i < maxLength; i++) {
        final newPart = i < newParts.length ? newParts[i] : 0;
        final currentPart = i < currentParts.length ? currentParts[i] : 0;

        if (newPart > currentPart) return true;
        if (newPart < currentPart) return false;
      }

      return false;
    } catch (error, stackTrace) {
      appLogger.e('Error comparing versions', error: error, stackTrace: stackTrace);
      return false;
    }
  }
}
