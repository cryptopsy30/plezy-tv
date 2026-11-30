import 'dart:async';

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../i18n/strings.g.dart';
import '../../../mixins/refreshable.dart';
import '../../../mixins/tab_visibility_aware.dart';
import '../../../models/livetv_guide/live_tv_guide_models.dart';
import '../../../services/livetv/live_tv_pip_controller.dart';
import '../../../utils/video_player_navigation.dart';
import '../../../widgets/app_icon.dart';
import '../live_tv_screen.dart';
import 'live_tv_guide_shell.dart';

/// Tab entry slot hosted at `NavigationTabId.liveTv` inside [MainScreen].
///
/// Automatically launches the full-window transparent [LiveTvGuideShell] route
/// whenever the user enters the Live TV tab (or boots directly into Live TV),
/// and routes back to Plezy Home cleanly on exit so Back never traps or exits the app.
class LiveTvGuideLauncher extends StatefulWidget {
  final VoidCallback? onExitToHome;

  const LiveTvGuideLauncher({super.key, this.onExitToHome});

  @override
  State<LiveTvGuideLauncher> createState() => _LiveTvGuideLauncherState();
}

class _LiveTvGuideLauncherState extends State<LiveTvGuideLauncher>
    implements FocusableTab, ManualRefreshable, TabVisibilityAware {
  final FocusNode _openGuideFocusNode = FocusNode(debugLabel: 'live_tv_open_guide_btn');
  bool _isGuideOpen = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_openGuideShell());
    });
  }

  @override
  void dispose() {
    _openGuideFocusNode.dispose();
    super.dispose();
  }

  @override
  void onTabShown() {
    if (!mounted || _isGuideOpen) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_isGuideOpen) unawaited(_openGuideShell());
    });
  }

  @override
  void onTabHidden() {}

  @override
  void focusActiveTabIfReady() {
    if (!_isGuideOpen && mounted) {
      _openGuideFocusNode.requestFocus();
    }
  }

  @override
  void manualRefresh() {
    if (!_isGuideOpen && mounted) {
      unawaited(_openGuideShell());
    }
  }

  Future<void> _openGuideShell() async {
    if (!mounted || _isGuideOpen) return;
    setState(() => _isGuideOpen = true);
    try {
      final navigator = Navigator.of(context);
      final adopted = LiveTvPipController.instance.takeSessionForShell();
      final route = VideoPlayerRoute(
        builder: (_) => adopted == null
            ? const LiveTvGuideShell()
            : LiveTvGuideShell(
                guideController: adopted.guideController,
                playerController: adopted.playerController,
                adoptProvidedControllers: true,
                autoLoad: false,
              ),
      );
      await route.push(navigator);
    } finally {
      if (mounted) {
        setState(() => _isGuideOpen = false);
        widget.onExitToHome?.call();
      }
    }
  }

  void _openClassicLiveTv() {
    Navigator.of(context).push<void>(MaterialPageRoute<void>(builder: (_) => const LiveTvScreen()));
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: LiveTvGuidePalette.backdrop,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const AppIcon(Symbols.live_tv_rounded, size: 52, color: LiveTvGuidePalette.accent),
            const SizedBox(height: 16),
            FilledButton.icon(
              focusNode: _openGuideFocusNode,
              onPressed: _openGuideShell,
              icon: const AppIcon(Symbols.play_arrow_rounded, size: 20),
              label: Text(t.liveTvGuide.enterLiveTv),
            ),
            const SizedBox(height: 12),
            TextButton.icon(
              onPressed: _openClassicLiveTv,
              icon: const AppIcon(Symbols.fiber_manual_record_rounded, size: 16),
              label: Text(t.liveTv.recordings),
            ),
          ],
        ),
      ),
    );
  }
}
