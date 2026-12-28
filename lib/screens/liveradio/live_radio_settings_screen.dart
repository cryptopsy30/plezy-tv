import 'dart:async';

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../../focus/focusable_text_field.dart';
import '../../focus/focusable_wrapper.dart';
import '../../i18n/strings.g.dart';
import '../../models/liveradio/live_radio_models.dart';
import '../../theme/mono_tokens.dart';
import '../../utils/snackbar_helper.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/settings_page.dart';
import '../../widgets/settings_section.dart';
import 'widgets/live_radio_formatters.dart';

/// Settings page for viewing RadioDeck 3-tier discovery status and configuring
/// an explicit custom RadioDeck server URL and optional API token override.
class LiveRadioSettingsScreen extends StatefulWidget {
  const LiveRadioSettingsScreen({super.key});

  @override
  State<LiveRadioSettingsScreen> createState() => _LiveRadioSettingsScreenState();
}

class _LiveRadioSettingsScreenState extends State<LiveRadioSettingsScreen> {
  final TextEditingController _urlController = TextEditingController();
  final TextEditingController _tokenController = TextEditingController();
  final FocusNode _urlFocusNode = FocusNode(debugLabel: 'live_radio_settings_url');
  final FocusNode _tokenFocusNode = FocusNode(debugLabel: 'live_radio_settings_token');
  final FocusNode _saveFocusNode = FocusNode(debugLabel: 'live_radio_settings_save');
  final FocusNode _resetFocusNode = FocusNode(debugLabel: 'live_radio_settings_reset');

  LiveRadioDiscoveryController? _boundDiscovery;
  bool _isSaving = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final discovery = context.read<LiveRadioDiscoveryController?>();
    if (discovery != _boundDiscovery) {
      _boundDiscovery = discovery;
      final existingCustomUrl = discovery?.customUrl;
      if (existingCustomUrl != null && existingCustomUrl.isNotEmpty && _urlController.text.isEmpty) {
        _urlController.text = existingCustomUrl;
      }
    }
  }

  @override
  void dispose() {
    _urlController.dispose();
    _tokenController.dispose();
    _urlFocusNode.dispose();
    _tokenFocusNode.dispose();
    _saveFocusNode.dispose();
    _resetFocusNode.dispose();
    super.dispose();
  }

  bool _isValidHttpUrl(String raw) {
    final uri = Uri.tryParse(raw);
    if (uri == null || !uri.hasAuthority || uri.host.isEmpty) return false;
    return uri.scheme == 'http' || uri.scheme == 'https';
  }

  Future<void> _handleTestAndSave(LiveRadioDiscoveryController? discovery) async {
    if (discovery == null || _isSaving) return;
    final trimmedUrl = _urlController.text.trim();
    if (!_isValidHttpUrl(trimmedUrl)) {
      showErrorSnackBar(context, t.liveRadio.errorInvalidUrl);
      return;
    }

    final trimmedToken = _tokenController.text.trim();
    final playback = context.read<LiveRadioPlaybackController?>();

    setState(() => _isSaving = true);
    try {
      await discovery.testAndSaveCustomServer(
        baseUrl: trimmedUrl,
        apiToken: trimmedToken.isEmpty ? null : trimmedToken,
      );
      if (!mounted) return;
      _tokenController.clear();
      if (playback != null) {
        unawaited(playback.loadCatalog(forceRefresh: true));
      }
      showSuccessSnackBar(context, t.liveRadio.savedCustomServer);
    } catch (_) {
      if (!mounted) return;
      showErrorSnackBar(context, localizedLiveRadioError(discovery.lastErrorCode ?? 'connection_failed'));
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  Future<void> _handleResetToAutomatic(LiveRadioDiscoveryController? discovery) async {
    if (discovery == null || _isSaving) return;
    final playback = context.read<LiveRadioPlaybackController?>();

    setState(() => _isSaving = true);
    try {
      await discovery.clearCustomServer();
      if (!mounted) return;
      _urlController.clear();
      _tokenController.clear();
      if (playback != null) {
        unawaited(playback.loadCatalog(forceRefresh: true));
      }
      showSuccessSnackBar(context, t.liveRadio.resetCustomServerSuccess);
    } catch (_) {
      if (!mounted) return;
      showErrorSnackBar(context, localizedLiveRadioError(discovery.lastErrorCode ?? 'connection_failed'));
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  String _tierTitle(LiveRadioDiscoveryController? discovery) {
    if (discovery == null || !discovery.isAvailable) {
      return t.liveRadio.sourceTierDisconnected;
    }
    return switch (discovery.activeTier) {
      LiveRadioSourceTier.manualOverride => t.liveRadio.sourceTierManual,
      LiveRadioSourceTier.domainAutoDiscovery => t.liveRadio.sourceTierDomain,
      LiveRadioSourceTier.buildDefault => t.liveRadio.sourceTierBuildDefault,
      null => t.liveRadio.sourceTierDisconnected,
    };
  }

  String _authSummary(RadioAuthStatus? authStatus) {
    if (authStatus == null) return t.liveRadio.authUnauthenticated;
    if (authStatus.authenticated) {
      return t.liveRadio.authAuthenticated(role: authStatus.role);
    }
    if (authStatus.canListen) {
      return t.liveRadio.authPublicAccess;
    }
    return t.liveRadio.authUnauthenticated;
  }

  @override
  Widget build(BuildContext context) {
    final tk = tokens(context);
    final discovery = context.watch<LiveRadioDiscoveryController?>();
    final activeUrl = discovery?.activeBaseUrl;
    final isConnected = discovery != null && discovery.isAvailable;
    final hasCustomToken = discovery?.hasCustomToken ?? false;

    return SettingsPage(
      title: Text(t.liveRadio.settingsTitle),
      children: [
        SettingsGroup(
          title: t.liveRadio.connectionStatusSection,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AppIcon(
                    isConnected ? Symbols.check_circle_rounded : Symbols.radio_rounded,
                    size: 24,
                    fill: isConnected ? 1 : 0,
                    color: isConnected ? tk.accent : tk.textMuted,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _tierTitle(discovery),
                          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: tk.text),
                        ),
                        if (activeUrl != null && activeUrl.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            t.liveRadio.activeServerUrl(url: activeUrl),
                            style: TextStyle(fontSize: 13, color: tk.textMuted),
                          ),
                        ],
                        const SizedBox(height: 4),
                        Text(_authSummary(discovery?.authStatus), style: TextStyle(fontSize: 13, color: tk.textMuted)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        SettingsGroup(
          title: t.liveRadio.customServerSection,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  FocusableTextField(
                    controller: _urlController,
                    focusNode: _urlFocusNode,
                    tvTextInputAutoOpenBehavior: deferredUrlFieldAutoOpen,
                    keyboardType: TextInputType.url,
                    textInputAction: TextInputAction.next,
                    autocorrect: false,
                    enableSuggestions: false,
                    enabled: !_isSaving,
                    onNavigateDown: _tokenFocusNode.requestFocus,
                    onSubmitted: (_) => _tokenFocusNode.requestFocus(),
                    decoration: InputDecoration(
                      labelText: t.liveRadio.serverUrlLabel,
                      hintText: t.liveRadio.serverUrlHint,
                      prefixIcon: const AppIcon(Symbols.dns_rounded, fill: 1),
                      border: const OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(12))),
                    ),
                  ),
                  const SizedBox(height: 14),
                  FocusableTextField(
                    controller: _tokenController,
                    focusNode: _tokenFocusNode,
                    tvTextInputAutoOpenBehavior: deferredUrlFieldAutoOpen,
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    enabled: !_isSaving,
                    textInputAction: TextInputAction.done,
                    onNavigateUp: _urlFocusNode.requestFocus,
                    onNavigateDown: _saveFocusNode.requestFocus,
                    onSubmitted: (_) => unawaited(_handleTestAndSave(discovery)),
                    decoration: InputDecoration(
                      labelText: t.liveRadio.apiTokenLabel,
                      hintText: hasCustomToken ? t.liveRadio.apiTokenSavedHint : t.liveRadio.apiTokenHint,
                      prefixIcon: const AppIcon(Symbols.lock_rounded, fill: 1),
                      border: const OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(12))),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Wrap(
                    spacing: 12,
                    runSpacing: 10,
                    children: [
                      _SettingsActionPill(
                        focusNode: _saveFocusNode,
                        icon: Symbols.check_rounded,
                        label: _isSaving ? t.liveRadio.testingConnection : t.liveRadio.testAndSave,
                        isPrimary: true,
                        enabled: !_isSaving && discovery != null,
                        onNavigateUp: _tokenFocusNode.requestFocus,
                        onNavigateRight: _resetFocusNode.requestFocus,
                        onPressed: () => unawaited(_handleTestAndSave(discovery)),
                      ),
                      _SettingsActionPill(
                        focusNode: _resetFocusNode,
                        icon: Symbols.restart_alt_rounded,
                        label: t.liveRadio.resetToAutomatic,
                        isPrimary: false,
                        enabled: !_isSaving && discovery != null,
                        onNavigateUp: _tokenFocusNode.requestFocus,
                        onNavigateLeft: _saveFocusNode.requestFocus,
                        onPressed: () => unawaited(_handleResetToAutomatic(discovery)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 24),
      ],
    );
  }
}

class _SettingsActionPill extends StatelessWidget {
  final FocusNode focusNode;
  final IconData icon;
  final String label;
  final bool isPrimary;
  final bool enabled;
  final VoidCallback onPressed;
  final VoidCallback? onNavigateUp;
  final VoidCallback? onNavigateLeft;
  final VoidCallback? onNavigateRight;

  const _SettingsActionPill({
    required this.focusNode,
    required this.icon,
    required this.label,
    required this.isPrimary,
    required this.enabled,
    required this.onPressed,
    this.onNavigateUp,
    this.onNavigateLeft,
    this.onNavigateRight,
  });

  @override
  Widget build(BuildContext context) {
    final tk = tokens(context);
    const radius = BorderRadius.all(Radius.circular(MonoTokens.radiusFull));
    final bgColor = isPrimary ? tk.accent : tk.text.withValues(alpha: 0.08);
    final fgColor = isPrimary ? tk.bg : tk.text;

    return FocusableWrapper(
      focusNode: focusNode,
      canRequestFocus: enabled,
      onSelect: enabled ? onPressed : null,
      onNavigateUp: onNavigateUp,
      onNavigateLeft: onNavigateLeft,
      onNavigateRight: onNavigateRight,
      borderRadius: MonoTokens.radiusFull,
      disableScale: true,
      descendantsAreFocusable: false,
      semanticLabel: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? onPressed : null,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
          decoration: BoxDecoration(
            color: enabled ? bgColor : bgColor.withValues(alpha: 0.4),
            borderRadius: radius,
            border: isPrimary ? null : Border.fromBorderSide(BorderSide(color: tk.outline)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppIcon(icon, size: 18, color: fgColor),
              const SizedBox(width: 8),
              Text(
                label,
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: fgColor),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
