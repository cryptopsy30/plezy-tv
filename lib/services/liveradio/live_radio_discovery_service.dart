import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../connection/connection.dart';
import '../../media/ids.dart';
import '../../models/liveradio/live_radio_models.dart';
import '../../providers/multi_server_provider.dart';
import '../../utils/app_logger.dart';
import '../base_shared_preferences_service.dart';
import '../credential_vault.dart';
import '../jellyfin_client.dart';
import '../multi_server_manager.dart';
import '../plex_client.dart';
import 'radio_deck_client.dart';

/// Candidate media server record inspected during Tier 1–3 RadioDeck discovery
/// and silent Plex session exchange.
@immutable
class LiveRadioCandidateServer {
  final String machineId;
  final List<String> connectionUrls;
  final String? plexToken;
  final bool isPlex;

  const LiveRadioCandidateServer({
    required this.machineId,
    required this.connectionUrls,
    this.plexToken,
    this.isPlex = false,
  });

  /// Extracts candidate servers from persisted [Connection] records
  /// (e.g. from `ConnectionRegistry.list()`).
  static List<LiveRadioCandidateServer> fromConnections(Iterable<Connection> connections) {
    final results = <LiveRadioCandidateServer>[];
    for (final connection in connections) {
      if (connection is PlexAccountConnection) {
        final accountToken = connection.accountToken.trim();
        for (final server in connection.servers) {
          final urls = server.connections.map((c) => c.uri.trim()).where((u) => u.isNotEmpty).toList(growable: false);
          final serverToken = server.accessToken.trim();
          final token = accountToken.isNotEmpty ? accountToken : (serverToken.isNotEmpty ? serverToken : null);
          results.add(
            LiveRadioCandidateServer(
              machineId: server.clientIdentifier,
              connectionUrls: urls,
              plexToken: token,
              isPlex: true,
            ),
          );
        }
      } else if (connection is JellyfinConnection) {
        results.add(
          LiveRadioCandidateServer(
            machineId: connection.serverMachineId,
            connectionUrls: connection.baseUrls,
            isPlex: false,
          ),
        );
      }
    }
    return results;
  }

  /// Extracts candidate servers from a live [MultiServerManager].
  static List<LiveRadioCandidateServer> fromMultiServerManager(
    MultiServerManager manager, {
    Iterable<String>? serverIds,
  }) {
    final ids = serverIds ?? manager.onlineServerIds.where((id) => manager.isServerVisible(ServerId(id)));
    final results = <LiveRadioCandidateServer>[];
    for (final id in ids) {
      final client = manager.getClient(ServerId(id));
      if (client is PlexClient) {
        final accountToken = client.plexAccountToken?.trim() ?? '';
        final serverToken = client.config.token?.trim() ?? '';
        final token = accountToken.isNotEmpty ? accountToken : (serverToken.isNotEmpty ? serverToken : null);
        results.add(
          LiveRadioCandidateServer(
            machineId: id,
            connectionUrls: [client.config.baseUrl],
            plexToken: token,
            isPlex: true,
          ),
        );
      } else if (client is JellyfinClient) {
        results.add(
          LiveRadioCandidateServer(
            machineId: client.connection.serverMachineId,
            connectionUrls: client.connection.baseUrls,
            isPlex: false,
          ),
        );
      }
    }
    return results;
  }

  /// Extracts candidate servers from a [MultiServerProvider], optionally
  /// enriching endpoint URL lists from persisted [connections].
  static List<LiveRadioCandidateServer> fromMultiServerProvider(
    MultiServerProvider provider, {
    Iterable<Connection>? connections,
  }) {
    final live = fromMultiServerManager(provider.serverManager, serverIds: provider.onlineServerIds);
    if (connections == null) return live;
    final stored = fromConnections(connections);
    return merge(live, stored);
  }

  /// Merges two candidate lists by `machineId`, preserving URL discovery order
  /// and preferring non-empty Plex tokens from [primary].
  static List<LiveRadioCandidateServer> merge(
    Iterable<LiveRadioCandidateServer> primary,
    Iterable<LiveRadioCandidateServer> secondary,
  ) {
    final byId = <String, LiveRadioCandidateServer>{};
    final order = <String>[];

    void ingest(LiveRadioCandidateServer candidate) {
      final key = '${candidate.isPlex ? 'plex' : 'mb'}:${candidate.machineId}';
      final existing = byId[key];
      if (existing == null) {
        order.add(key);
        byId[key] = candidate;
        return;
      }
      final mergedUrls = <String>[];
      final seenUrls = <String>{};
      for (final url in [...existing.connectionUrls, ...candidate.connectionUrls]) {
        if (url.isNotEmpty && seenUrls.add(url)) {
          mergedUrls.add(url);
        }
      }
      final existingToken = existing.plexToken;
      final token = existingToken != null && existingToken.isNotEmpty ? existingToken : candidate.plexToken;
      byId[key] = LiveRadioCandidateServer(
        machineId: existing.machineId,
        connectionUrls: List<String>.unmodifiable(mergedUrls),
        plexToken: token,
        isPlex: existing.isPlex || candidate.isPlex,
      );
    }

    primary.forEach(ingest);
    secondary.forEach(ingest);
    return [for (final key in order) byId[key]!];
  }
}

/// Profile-scoped key-value persistence seam for Live Radio discovery,
/// encrypted session/custom tokens, local anonymous Favorites, recents, and volume.
abstract class LiveRadioPrefsStore {
  Future<String?> readCustomUrl(String profileId);
  Future<void> writeCustomUrl(String profileId, String? url);

  Future<String?> readCustomToken(String profileId);
  Future<void> writeCustomToken(String profileId, String? token);

  Future<String?> readSessionToken(String profileId, String baseUrl);
  Future<void> writeSessionToken(String profileId, String baseUrl, String? token);

  Future<List<String>> readLocalFavorites(String profileId);
  Future<void> writeLocalFavorites(String profileId, List<String> stationIds);

  Future<bool> readLocalFavoritesSynced(String profileId, String baseUrl, String userKey);
  Future<void> writeLocalFavoritesSynced(String profileId, String baseUrl, String userKey, bool synced);

  Future<List<String>> readRecentStationIds(String profileId);
  Future<void> writeRecentStationIds(String profileId, List<String> stationIds);

  Future<String?> readLastPlayedStationId(String profileId);
  Future<void> writeLastPlayedStationId(String profileId, String? stationId);

  Future<double?> readVolume(String profileId);
  Future<void> writeVolume(String profileId, double volume);
}

/// Fast in-memory [LiveRadioPrefsStore] adapter for isolated unit tests.
class InMemoryLiveRadioPrefsStore implements LiveRadioPrefsStore {
  final Map<String, Object?> _data = {};

  String _scope(String profileId) => profileId.trim().isEmpty ? 'default' : profileId.trim();

  @override
  Future<String?> readCustomUrl(String profileId) async => _data['${_scope(profileId)}:custom_url'] as String?;

  @override
  Future<void> writeCustomUrl(String profileId, String? url) async {
    final key = '${_scope(profileId)}:custom_url';
    if (url == null || url.trim().isEmpty) {
      _data.remove(key);
    } else {
      _data[key] = url.trim();
    }
  }

  @override
  Future<String?> readCustomToken(String profileId) async => _data['${_scope(profileId)}:custom_token'] as String?;

  @override
  Future<void> writeCustomToken(String profileId, String? token) async {
    final key = '${_scope(profileId)}:custom_token';
    if (token == null || token.trim().isEmpty) {
      _data.remove(key);
    } else {
      _data[key] = token.trim();
    }
  }

  @override
  Future<String?> readSessionToken(String profileId, String baseUrl) async =>
      _data['${_scope(profileId)}:sess:${RadioDeckClient.normalizeBaseUrl(baseUrl)}'] as String?;

  @override
  Future<void> writeSessionToken(String profileId, String baseUrl, String? token) async {
    final key = '${_scope(profileId)}:sess:${RadioDeckClient.normalizeBaseUrl(baseUrl)}';
    if (token == null || token.trim().isEmpty) {
      _data.remove(key);
    } else {
      _data[key] = token.trim();
    }
  }

  @override
  Future<List<String>> readLocalFavorites(String profileId) async =>
      List<String>.unmodifiable((_data['${_scope(profileId)}:favorites'] as List<String>?) ?? const <String>[]);

  @override
  Future<void> writeLocalFavorites(String profileId, List<String> stationIds) async {
    _data['${_scope(profileId)}:favorites'] = List<String>.unmodifiable(stationIds);
  }

  @override
  Future<bool> readLocalFavoritesSynced(String profileId, String baseUrl, String userKey) async =>
      (_data['${_scope(profileId)}:fav_sync:${RadioDeckClient.normalizeBaseUrl(baseUrl)}:$userKey'] as bool?) ?? false;

  @override
  Future<void> writeLocalFavoritesSynced(String profileId, String baseUrl, String userKey, bool synced) async {
    _data['${_scope(profileId)}:fav_sync:${RadioDeckClient.normalizeBaseUrl(baseUrl)}:$userKey'] = synced;
  }

  @override
  Future<List<String>> readRecentStationIds(String profileId) async =>
      List<String>.unmodifiable((_data['${_scope(profileId)}:recents'] as List<String>?) ?? const <String>[]);

  @override
  Future<void> writeRecentStationIds(String profileId, List<String> stationIds) async {
    _data['${_scope(profileId)}:recents'] = List<String>.unmodifiable(stationIds);
  }

  @override
  Future<String?> readLastPlayedStationId(String profileId) async =>
      _data['${_scope(profileId)}:last_played'] as String?;

  @override
  Future<void> writeLastPlayedStationId(String profileId, String? stationId) async {
    final key = '${_scope(profileId)}:last_played';
    if (stationId == null || stationId.trim().isEmpty) {
      _data.remove(key);
    } else {
      _data[key] = stationId.trim();
    }
  }

  @override
  Future<double?> readVolume(String profileId) async => _data['${_scope(profileId)}:volume'] as double?;

  @override
  Future<void> writeVolume(String profileId, double volume) async {
    _data['${_scope(profileId)}:volume'] = volume;
  }
}

/// Production [LiveRadioPrefsStore] backed by [BaseSharedPreferencesService.sharedCache]
/// with AES-256-GCM token encryption through [CredentialVault] (keyed by
/// `credentialVaultKeyPref` in `sensitive_prefs.dart`).
class SharedPreferencesLiveRadioPrefsStore implements LiveRadioPrefsStore {
  final Future<SharedPreferencesWithCache> Function() _prefsProvider;
  final Future<String> Function(String plaintext) _protectToken;
  final Future<String?> Function(String ciphertext) _revealToken;

  SharedPreferencesLiveRadioPrefsStore({
    Future<SharedPreferencesWithCache> Function()? prefsProvider,
    Future<String> Function(String plaintext)? protectToken,
    Future<String?> Function(String ciphertext)? revealToken,
  }) : _prefsProvider = prefsProvider ?? BaseSharedPreferencesService.sharedCache,
       _protectToken = protectToken ?? CredentialVault.protect,
       _revealToken = revealToken ?? CredentialVault.reveal;

  String _scope(String profileId) {
    final trimmed = profileId.trim();
    return trimmed.isEmpty ? 'default' : trimmed;
  }

  String _hashKey(String input) => sha256.convert(utf8.encode(input)).toString().substring(0, 16);

  String _key(String profileId, String suffix) => 'user_${_scope(profileId)}_liveradio_$suffix';

  @override
  Future<String?> readCustomUrl(String profileId) async {
    final prefs = await _prefsProvider();
    final value = readTolerantString(prefs, _key(profileId, 'custom_url'));
    return value == null || value.trim().isEmpty ? null : value.trim();
  }

  @override
  Future<void> writeCustomUrl(String profileId, String? url) async {
    final prefs = await _prefsProvider();
    final key = _key(profileId, 'custom_url');
    if (url == null || url.trim().isEmpty) {
      await prefs.remove(key);
    } else {
      await prefs.setString(key, url.trim());
    }
  }

  @override
  Future<String?> readCustomToken(String profileId) async {
    final prefs = await _prefsProvider();
    final raw = readTolerantString(prefs, _key(profileId, 'custom_token'));
    if (raw == null || raw.isEmpty) return null;
    final revealed = await _revealToken(raw);
    return revealed == null || revealed.trim().isEmpty ? null : revealed.trim();
  }

  @override
  Future<void> writeCustomToken(String profileId, String? token) async {
    final prefs = await _prefsProvider();
    final key = _key(profileId, 'custom_token');
    if (token == null || token.trim().isEmpty) {
      await prefs.remove(key);
    } else {
      final encrypted = await _protectToken(token.trim());
      await prefs.setString(key, encrypted);
    }
  }

  @override
  Future<String?> readSessionToken(String profileId, String baseUrl) async {
    final prefs = await _prefsProvider();
    final normalized = RadioDeckClient.normalizeBaseUrl(baseUrl);
    final raw = readTolerantString(prefs, _key(profileId, 'session_${_hashKey(normalized)}'));
    if (raw == null || raw.isEmpty) return null;
    final revealed = await _revealToken(raw);
    return revealed == null || revealed.trim().isEmpty ? null : revealed.trim();
  }

  @override
  Future<void> writeSessionToken(String profileId, String baseUrl, String? token) async {
    final prefs = await _prefsProvider();
    final normalized = RadioDeckClient.normalizeBaseUrl(baseUrl);
    final key = _key(profileId, 'session_${_hashKey(normalized)}');
    if (token == null || token.trim().isEmpty) {
      await prefs.remove(key);
    } else {
      final encrypted = await _protectToken(token.trim());
      await prefs.setString(key, encrypted);
    }
  }

  @override
  Future<List<String>> readLocalFavorites(String profileId) async {
    final prefs = await _prefsProvider();
    final key = _key(profileId, 'local_favorites');
    final list = readPreferenceTolerantly<List<String>>(prefs, key, () => prefs.getStringList(key));
    return list == null ? const [] : List<String>.unmodifiable(list);
  }

  @override
  Future<void> writeLocalFavorites(String profileId, List<String> stationIds) async {
    final prefs = await _prefsProvider();
    await prefs.setStringList(_key(profileId, 'local_favorites'), stationIds);
  }

  @override
  Future<bool> readLocalFavoritesSynced(String profileId, String baseUrl, String userKey) async {
    final prefs = await _prefsProvider();
    final normalized = RadioDeckClient.normalizeBaseUrl(baseUrl);
    final key = _key(profileId, 'fav_synced_${_hashKey('$normalized|$userKey')}');
    return readPreferenceTolerantly<bool>(prefs, key, () => prefs.getBool(key)) ?? false;
  }

  @override
  Future<void> writeLocalFavoritesSynced(String profileId, String baseUrl, String userKey, bool synced) async {
    final prefs = await _prefsProvider();
    final normalized = RadioDeckClient.normalizeBaseUrl(baseUrl);
    await prefs.setBool(_key(profileId, 'fav_synced_${_hashKey('$normalized|$userKey')}'), synced);
  }

  @override
  Future<List<String>> readRecentStationIds(String profileId) async {
    final prefs = await _prefsProvider();
    final key = _key(profileId, 'recent_stations');
    final list = readPreferenceTolerantly<List<String>>(prefs, key, () => prefs.getStringList(key));
    return list == null ? const [] : List<String>.unmodifiable(list);
  }

  @override
  Future<void> writeRecentStationIds(String profileId, List<String> stationIds) async {
    final prefs = await _prefsProvider();
    await prefs.setStringList(_key(profileId, 'recent_stations'), stationIds);
  }

  @override
  Future<String?> readLastPlayedStationId(String profileId) async {
    final prefs = await _prefsProvider();
    final value = readTolerantString(prefs, _key(profileId, 'last_station_id'));
    return value == null || value.trim().isEmpty ? null : value.trim();
  }

  @override
  Future<void> writeLastPlayedStationId(String profileId, String? stationId) async {
    final prefs = await _prefsProvider();
    final key = _key(profileId, 'last_station_id');
    if (stationId == null || stationId.trim().isEmpty) {
      await prefs.remove(key);
    } else {
      await prefs.setString(key, stationId.trim());
    }
  }

  @override
  Future<double?> readVolume(String profileId) async {
    final prefs = await _prefsProvider();
    final key = _key(profileId, 'volume');
    return readPreferenceTolerantly<double>(prefs, key, () => prefs.getDouble(key));
  }

  @override
  Future<void> writeVolume(String profileId, double volume) async {
    final prefs = await _prefsProvider();
    await prefs.setDouble(_key(profileId, 'volume'), volume);
  }
}

/// Implements 3-tier RadioDeck endpoint discovery (`manualOverride` ->
/// `domainAutoDiscovery` -> `buildDefault`) and silent Plex session exchange.
class LiveRadioDiscoveryService extends LiveRadioDiscoveryController {
  static const List<String> _autoDiscoveryHostPrefixes = ['plex.', 'jellyfin.', 'emby.', 'media.'];

  final http.Client Function()? _httpClientFactory;
  final String defaultBuildUrl;
  final String defaultPlexMachineId;
  List<LiveRadioCandidateServer> Function() _candidateServersProvider;
  String _profileId;
  final String clientName;
  final String deviceName;
  final LiveRadioPrefsStore _prefsStore;

  RadioDeckClient? _client;
  bool _isDiscovering = false;
  String? _activeBaseUrl;
  LiveRadioSourceTier? _activeTier;
  RadioAuthStatus? _authStatus;
  String? _customUrl;
  bool _hasCustomToken = false;
  String? _lastErrorCode;
  int _refreshGeneration = 0;
  bool _disposed = false;

  LiveRadioDiscoveryService({
    this._httpClientFactory,
    this.defaultBuildUrl = const String.fromEnvironment('RADIODECK_DEFAULT_URL'),
    this.defaultPlexMachineId = const String.fromEnvironment('RADIODECK_PLEX_MACHINE_ID'),
    List<LiveRadioCandidateServer> Function()? candidateServersProvider,
    this._profileId = 'default',
    this.clientName = 'Plezy TV',
    this.deviceName = 'Plezy TV',
    LiveRadioPrefsStore? prefsStore,
  }) : _candidateServersProvider = candidateServersProvider ?? _emptyCandidates,
       _prefsStore = prefsStore ?? SharedPreferencesLiveRadioPrefsStore();

  static List<LiveRadioCandidateServer> _emptyCandidates() => const [];

  String get profileId => _profileId;

  LiveRadioPrefsStore get prefsStore => _prefsStore;

  RadioDeckClient? get client => _client;

  @override
  bool get isAvailable => _client != null && _activeBaseUrl != null && (_authStatus?.canListen ?? false);

  @override
  bool get isDiscovering => _isDiscovering;

  @override
  String? get activeBaseUrl => _activeBaseUrl;

  @override
  LiveRadioSourceTier? get activeTier => _activeTier;

  @override
  RadioAuthStatus? get authStatus => _authStatus;

  @override
  Map<String, String> get authHeaders => _client?.authHeaders ?? const {};

  @override
  String? get customUrl => _customUrl;

  @override
  bool get hasCustomToken => _hasCustomToken;

  @override
  String? get lastErrorCode => _lastErrorCode;

  /// Updates the active profile scope and candidate provider, then triggers
  /// discovery if changed.
  Future<void> updateProfileScope({
    required String profileId,
    List<LiveRadioCandidateServer> Function()? candidateServersProvider,
  }) async {
    final changed = _profileId != profileId || candidateServersProvider != null;
    _profileId = profileId;
    if (candidateServersProvider != null) {
      _candidateServersProvider = candidateServersProvider;
    }
    if (changed && !_disposed) {
      await refresh();
    }
  }

  @override
  String? resolveAssetUrl(String? relativeOrAbsoluteUrl) {
    if (relativeOrAbsoluteUrl == null) return null;
    final trimmed = relativeOrAbsoluteUrl.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return trimmed;
    }
    final activeClient = _client;
    if (activeClient != null) {
      return activeClient.resolveUrl(trimmed);
    }
    final base = _activeBaseUrl;
    if (base == null || base.isEmpty) return null;
    return trimmed.startsWith('/') ? '$base$trimmed' : '$base/$trimmed';
  }

  /// Derives `scheme://radio.<parent-domain>` when [serverUrl] points at a real
  /// domain starting with `plex.`, `jellyfin.`, `emby.`, or `media.`, excluding
  /// `localhost`, raw IPv4/IPv6 literals, `.plex.direct`, and `plex.tv`.
  static String? deriveAutoDiscoveryUrl(String serverUrl) {
    final trimmed = serverUrl.trim();
    if (trimmed.isEmpty) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return null;
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'https' && scheme != 'http') return null;

    var host = uri.host.toLowerCase().trim();
    while (host.endsWith('.')) {
      host = host.substring(0, host.length - 1);
    }
    if (!_isEligibleRealDomain(host)) return null;

    for (final prefix in _autoDiscoveryHostPrefixes) {
      if (host.startsWith(prefix)) {
        final parentDomain = host.substring(prefix.length);
        if (parentDomain.isEmpty || !parentDomain.contains('.') || !_isEligibleRealDomain(parentDomain)) {
          return null;
        }
        return '$scheme://radio.$parentDomain';
      }
    }
    return null;
  }

  static bool _isEligibleRealDomain(String host) {
    if (host.isEmpty) return false;
    if (host == 'localhost' || host.endsWith('.localhost')) return false;
    if (host == 'plex.tv' || host.endsWith('.plex.tv') || host.endsWith('.plex.direct')) return false;
    // Reject IPv6 literals (`[::1]` unwraps to `::1` in Uri.host).
    if (host.contains(':')) return false;
    try {
      Uri.parseIPv6Address(host);
      return false;
    } on FormatException {
      // Not an IPv6 literal.
    }
    try {
      Uri.parseIPv4Address(host);
      return false;
    } on FormatException {
      // Not an IPv4 literal.
    }
    return true;
  }

  RadioDeckClient _buildClient({required String baseUrl, String? bearerToken}) {
    return RadioDeckClient(baseUrl: baseUrl, bearerToken: bearerToken, httpClient: _httpClientFactory?.call());
  }

  @override
  Future<void> refresh() async {
    if (_disposed) return;
    final generation = ++_refreshGeneration;
    _isDiscovering = true;
    _notifyIfAlive();

    try {
      final storedCustomUrl = await _prefsStore.readCustomUrl(_profileId);
      final storedCustomToken = await _prefsStore.readCustomToken(_profileId);
      if (_disposed || generation != _refreshGeneration) return;

      _customUrl = storedCustomUrl != null && storedCustomUrl.isNotEmpty
          ? RadioDeckClient.normalizeBaseUrl(storedCustomUrl)
          : null;
      _hasCustomToken = storedCustomToken != null && storedCustomToken.isNotEmpty;

      final candidates = _candidateServersProvider();

      // Tier 1: Manual Settings override.
      if (_customUrl != null && _customUrl!.isNotEmpty) {
        final outcome = await _probeEndpoint(
          baseUrl: _customUrl!,
          candidates: candidates,
          explicitApiToken: storedCustomToken,
          requireExactServiceName: false,
        );
        if (_disposed || generation != _refreshGeneration) {
          outcome.client?.close();
          return;
        }
        if (outcome.client != null && outcome.status != null) {
          _commitActiveEndpoint(
            client: outcome.client!,
            baseUrl: _customUrl!,
            tier: LiveRadioSourceTier.manualOverride,
            status: outcome.status!,
          );
        } else {
          outcome.client?.close();
          _clearActiveEndpoint(errorCode: outcome.errorCode ?? 'unavailable');
        }
        return;
      }

      // Tier 2: Domain auto-discovery (`radio.<parent-domain>`).
      final derivedCandidates = <({String url, LiveRadioCandidateServer origin})>[];
      final seenDerived = <String>{};
      for (final server in candidates) {
        for (final rawUrl in server.connectionUrls) {
          final derived = deriveAutoDiscoveryUrl(rawUrl);
          if (derived != null && seenDerived.add(derived)) {
            derivedCandidates.add((url: derived, origin: server));
          }
        }
      }

      String? lastProbeError;
      for (final entry in derivedCandidates) {
        final prioritizedCandidates = [entry.origin, ...candidates.where((c) => !identical(c, entry.origin))];
        final outcome = await _probeEndpoint(
          baseUrl: entry.url,
          candidates: prioritizedCandidates,
          requireExactServiceName: true,
        );
        if (_disposed || generation != _refreshGeneration) {
          outcome.client?.close();
          return;
        }
        if (outcome.client != null && outcome.status != null) {
          _commitActiveEndpoint(
            client: outcome.client!,
            baseUrl: entry.url,
            tier: LiveRadioSourceTier.domainAutoDiscovery,
            status: outcome.status!,
          );
          return;
        }
        outcome.client?.close();
        lastProbeError ??= outcome.errorCode;
      }

      // Tier 3: Build-time default (`RADIODECK_DEFAULT_URL` + `RADIODECK_PLEX_MACHINE_ID`).
      final normalizedDefaultUrl = RadioDeckClient.normalizeBaseUrl(defaultBuildUrl);
      final normalizedDefaultMachineId = defaultPlexMachineId.trim();
      if (normalizedDefaultUrl.isNotEmpty) {
        final matchingPlexServers = normalizedDefaultMachineId.isEmpty
            ? candidates
            : candidates
                  .where(
                    (c) =>
                        c.isPlex &&
                        c.machineId == normalizedDefaultMachineId &&
                        c.plexToken != null &&
                        c.plexToken!.trim().isNotEmpty,
                  )
                  .toList(growable: false);

        if (normalizedDefaultMachineId.isEmpty || matchingPlexServers.isNotEmpty) {
          final outcome = await _probeEndpoint(
            baseUrl: normalizedDefaultUrl,
            candidates: normalizedDefaultMachineId.isEmpty ? candidates : matchingPlexServers,
            requiredMachineId: normalizedDefaultMachineId.isEmpty ? null : normalizedDefaultMachineId,
            requireExactServiceName: false,
          );
          if (_disposed || generation != _refreshGeneration) {
            outcome.client?.close();
            return;
          }
          if (outcome.client != null && outcome.status != null) {
            _commitActiveEndpoint(
              client: outcome.client!,
              baseUrl: normalizedDefaultUrl,
              tier: LiveRadioSourceTier.buildDefault,
              status: outcome.status!,
            );
            return;
          }
          outcome.client?.close();
          lastProbeError ??= outcome.errorCode;
        }
      }

      _clearActiveEndpoint(errorCode: lastProbeError);
    } finally {
      if (!_disposed && generation == _refreshGeneration) {
        _isDiscovering = false;
        _notifyIfAlive();
      }
    }
  }

  Future<({RadioDeckClient? client, RadioAuthStatus? status, String? errorCode})> _probeEndpoint({
    required String baseUrl,
    required List<LiveRadioCandidateServer> candidates,
    String? explicitApiToken,
    String? requiredMachineId,
    required bool requireExactServiceName,
  }) async {
    final normalizedBaseUrl = RadioDeckClient.normalizeBaseUrl(baseUrl);
    final trimmedExplicitToken = explicitApiToken?.trim();

    bool matchesSignature(RadioAuthStatus status) =>
        requireExactServiceName ? status.service == 'radiodeck' : status.isRadioDeckSignature;

    // 1. Explicit custom API token path (Tier 1 with token).
    if (trimmedExplicitToken != null && trimmedExplicitToken.isNotEmpty) {
      final tokenClient = _buildClient(baseUrl: normalizedBaseUrl, bearerToken: trimmedExplicitToken);
      try {
        final status = await tokenClient.fetchAuthMe();
        if (!matchesSignature(status)) {
          tokenClient.close();
          return (client: null, status: null, errorCode: 'not_radiodeck');
        }
        if (!status.canListen) {
          tokenClient.close();
          return (client: null, status: null, errorCode: 'unauthorized');
        }
        return (client: tokenClient, status: status, errorCode: null);
      } on RadioDeckApiException catch (e) {
        tokenClient.close();
        return (client: null, status: null, errorCode: e.code);
      } catch (e) {
        appLogger.d('LiveRadioDiscovery: custom token probe failed for $normalizedBaseUrl', error: e);
        tokenClient.close();
        return (client: null, status: null, errorCode: 'unreachable');
      }
    }

    // 2. Try cached session token first if present.
    RadioAuthStatus? initialStatus;
    final cachedToken = await _prefsStore.readSessionToken(_profileId, normalizedBaseUrl);
    if (cachedToken != null && cachedToken.isNotEmpty) {
      final cachedClient = _buildClient(baseUrl: normalizedBaseUrl, bearerToken: cachedToken);
      try {
        final status = await cachedClient.fetchAuthMe();
        if (!matchesSignature(status)) {
          cachedClient.close();
          return (client: null, status: null, errorCode: 'not_radiodeck');
        }
        if (status.authenticated) {
          return (client: cachedClient, status: status, errorCode: null);
        }
        // Cached session was revoked or expired; clear it and reuse the
        // unauthenticated status response we just received.
        cachedClient.close();
        await _prefsStore.writeSessionToken(_profileId, normalizedBaseUrl, null);
        initialStatus = status;
      } on RadioDeckApiException catch (e) {
        cachedClient.close();
        if (e.statusCode == 401) {
          await _prefsStore.writeSessionToken(_profileId, normalizedBaseUrl, null);
        } else {
          return (client: null, status: null, errorCode: e.code);
        }
      } catch (e) {
        appLogger.d('LiveRadioDiscovery: cached probe failed for $normalizedBaseUrl', error: e);
        cachedClient.close();
        return (client: null, status: null, errorCode: 'unreachable');
      }
    }

    // 3. Unauthenticated `/api/v1/auth/me` probe if not already obtained above.
    final anonClient = _buildClient(baseUrl: normalizedBaseUrl);
    try {
      initialStatus ??= await anonClient.fetchAuthMe();
    } on RadioDeckApiException catch (e) {
      anonClient.close();
      return (client: null, status: null, errorCode: e.code);
    } catch (e) {
      appLogger.d('LiveRadioDiscovery: anonymous probe failed for $normalizedBaseUrl', error: e);
      anonClient.close();
      return (client: null, status: null, errorCode: 'unreachable');
    }

    final status = initialStatus;
    if (!matchesSignature(status)) {
      anonClient.close();
      return (client: null, status: null, errorCode: 'not_radiodeck');
    }

    // 4. Silent Plex session exchange when `plexAuthEnabled` is advertised.
    String? exchangeErrorCode;
    if (!status.authenticated && status.plexAuthEnabled) {
      final targetMachineId = status.plexServerMachineId.trim().isNotEmpty
          ? status.plexServerMachineId.trim()
          : (requiredMachineId?.trim() ?? '');
      final matchingPlex = candidates.where((c) {
        if (!c.isPlex || c.plexToken == null || c.plexToken!.trim().isEmpty) return false;
        if (targetMachineId.isNotEmpty) return c.machineId == targetMachineId;
        return true;
      });

      for (final plexServer in matchingPlex) {
        try {
          final session = await anonClient.exchangePlexSession(
            plexToken: plexServer.plexToken!.trim(),
            clientName: clientName,
            deviceName: deviceName,
          );
          if (session.token.isNotEmpty) {
            await _prefsStore.writeSessionToken(_profileId, normalizedBaseUrl, session.token);
            final authedClient = _buildClient(baseUrl: normalizedBaseUrl, bearerToken: session.token);
            try {
              final authedStatus = await authedClient.fetchAuthMe();
              anonClient.close();
              return (client: authedClient, status: authedStatus, errorCode: null);
            } catch (_) {
              authedClient.close();
            }
          }
        } on RadioDeckApiException catch (e) {
          exchangeErrorCode = e.code;
        } catch (e) {
          appLogger.d('LiveRadioDiscovery: Plex session exchange failed for $normalizedBaseUrl', error: e);
          exchangeErrorCode = 'exchange_failed';
        }
      }
    }

    if (status.canListen) {
      return (client: anonClient, status: status, errorCode: null);
    }

    anonClient.close();
    return (client: null, status: null, errorCode: exchangeErrorCode ?? 'unauthorized');
  }

  @override
  Future<RadioAuthStatus> testAndSaveCustomServer({required String baseUrl, String? apiToken}) async {
    final normalizedUrl = RadioDeckClient.normalizeBaseUrl(baseUrl);
    final parsed = Uri.tryParse(normalizedUrl);
    if (normalizedUrl.isEmpty ||
        parsed == null ||
        (parsed.scheme != 'http' && parsed.scheme != 'https') ||
        parsed.host.isEmpty) {
      throw const RadioDeckApiException(statusCode: 400, code: 'invalid_url', message: 'Invalid RadioDeck server URL');
    }

    final normalizedToken = apiToken != null && apiToken.trim().isNotEmpty ? apiToken.trim() : null;
    final probeClient = _buildClient(baseUrl: normalizedUrl, bearerToken: normalizedToken);

    RadioAuthStatus status;
    try {
      status = await probeClient.fetchAuthMe();
    } catch (_) {
      probeClient.close();
      rethrow;
    }

    if (!status.isRadioDeckSignature) {
      probeClient.close();
      throw const RadioDeckApiException(
        statusCode: 422,
        code: 'not_radiodeck',
        message: 'Server is not a RadioDeck instance',
      );
    }

    if (normalizedToken != null && !status.authenticated) {
      probeClient.close();
      throw const RadioDeckApiException(statusCode: 401, code: 'unauthorized', message: 'Invalid RadioDeck API token');
    }

    RadioDeckClient activeClient = probeClient;
    if (normalizedToken == null && !status.authenticated && status.plexAuthEnabled) {
      probeClient.close();
      final exchanged = await _probeEndpoint(
        baseUrl: normalizedUrl,
        candidates: _candidateServersProvider(),
        requireExactServiceName: false,
      );
      if (exchanged.client != null && exchanged.status != null) {
        activeClient = exchanged.client!;
        status = exchanged.status!;
      } else {
        throw RadioDeckApiException(
          statusCode: 401,
          code: exchanged.errorCode ?? 'unauthorized',
          message: 'Authentication required for RadioDeck server',
        );
      }
    } else if (!status.canListen) {
      probeClient.close();
      throw const RadioDeckApiException(
        statusCode: 401,
        code: 'unauthorized',
        message: 'Authentication required for RadioDeck server',
      );
    }

    await _prefsStore.writeCustomUrl(_profileId, normalizedUrl);
    await _prefsStore.writeCustomToken(_profileId, normalizedToken);
    _customUrl = normalizedUrl;
    _hasCustomToken = normalizedToken != null;
    _refreshGeneration++;
    _isDiscovering = false;
    _commitActiveEndpoint(
      client: activeClient,
      baseUrl: normalizedUrl,
      tier: LiveRadioSourceTier.manualOverride,
      status: status,
    );
    _notifyIfAlive();
    return status;
  }

  @override
  Future<void> clearCustomServer() async {
    await _prefsStore.writeCustomUrl(_profileId, null);
    await _prefsStore.writeCustomToken(_profileId, null);
    _customUrl = null;
    _hasCustomToken = false;
    await refresh();
  }

  /// Drops a stale/revoked cached session token after an HTTP `401` and runs
  /// a single transparent re-authentication pass, returning the refreshed
  /// [RadioDeckClient] if successful or `null` if unauthorized persists.
  Future<RadioDeckClient?> reauthenticateOnUnauthorized() async {
    final baseUrl = _activeBaseUrl;
    if (_disposed || baseUrl == null || _hasCustomToken) return null;
    await _prefsStore.writeSessionToken(_profileId, baseUrl, null);
    await refresh();
    return isAvailable ? _client : null;
  }

  void _commitActiveEndpoint({
    required RadioDeckClient client,
    required String baseUrl,
    required LiveRadioSourceTier tier,
    required RadioAuthStatus status,
  }) {
    final previous = _client;
    _client = client;
    if (previous != null && !identical(previous, client)) {
      previous.close();
    }
    _activeBaseUrl = baseUrl;
    _activeTier = tier;
    _authStatus = status;
    _lastErrorCode = null;
  }

  void _clearActiveEndpoint({String? errorCode}) {
    final previous = _client;
    _client = null;
    previous?.close();
    _activeBaseUrl = null;
    _activeTier = null;
    _authStatus = null;
    _lastErrorCode = errorCode;
  }

  void _notifyIfAlive() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _refreshGeneration++;
    final previous = _client;
    _client = null;
    previous?.close();
    super.dispose();
  }
}
