import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../../focus/dpad_navigator.dart';
import '../../../../i18n/strings.g.dart';
import '../../../../models/livetv_guide/live_tv_guide_models.dart';
import '../../../../utils/platform_detector.dart';
import '../../../../widgets/app_icon.dart';
import '../../../../widgets/clickable_cursor.dart';
import '../../../../widgets/tv_virtual_keyboard.dart';
import '../widgets/channel_logo_badge.dart';

/// Translucent universal channel & EPG program search overlay.
///
/// Uses direct typing on desktop and opens Plezy's [showTvVirtualKeyboard] on
/// Firestick / Android TV so remote-only users can search without a keyboard.
class LiveTvSearchOverlay extends StatefulWidget {
  final List<LiveTvSearchHit> Function(String query) onSearch;
  final double opacity;
  final bool enableBlur;
  final Color accentColor;
  final bool showChannelNumbers;
  final bool showChannelLogos;
  final ValueChanged<LiveTvSearchHit> onSelectHit;
  final VoidCallback onClose;

  const LiveTvSearchOverlay({
    super.key,
    required this.onSearch,
    required this.opacity,
    required this.enableBlur,
    required this.accentColor,
    required this.showChannelNumbers,
    required this.showChannelLogos,
    required this.onSelectHit,
    required this.onClose,
  });

  @override
  State<LiveTvSearchOverlay> createState() => _LiveTvSearchOverlayState();
}

class _LiveTvSearchOverlayState extends State<LiveTvSearchOverlay> {
  final TextEditingController _queryController = TextEditingController();
  final FocusNode _fieldFocusNode = FocusNode(debugLabel: 'live_tv_search_input');
  final FocusNode _resultsFocusNode = FocusNode(debugLabel: 'live_tv_search_results');
  TvVirtualKeyboardHandle? _tvKeyboard;

  List<LiveTvSearchHit> _results = const [];
  int _focusedIndex = 0;

  @override
  void initState() {
    super.initState();
    _queryController.addListener(_refreshResults);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (PlatformDetector.isTV()) {
        _openTvKeyboard();
      } else {
        _fieldFocusNode.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _tvKeyboard?.close();
    _queryController.removeListener(_refreshResults);
    _queryController.dispose();
    _fieldFocusNode.dispose();
    _resultsFocusNode.dispose();
    super.dispose();
  }

  void _refreshResults() {
    final hits = widget.onSearch(_queryController.text);
    setState(() {
      _results = hits;
      _focusedIndex = hits.isEmpty ? 0 : _focusedIndex.clamp(0, hits.length - 1);
    });
  }

  void _openTvKeyboard() {
    _tvKeyboard?.close();
    _tvKeyboard = showTvVirtualKeyboard(
      context: context,
      controller: _queryController,
      hintText: t.liveTvGuide.searchHint,
      textInputAction: TextInputAction.search,
      onChanged: (_) => _refreshResults(),
      onSubmitted: (_) {
        _tvKeyboard?.close();
        if (mounted) _resultsFocusNode.requestFocus();
      },
    );
  }

  KeyEventResult _handleResultsKey(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key.isBackKey && event is KeyDownEvent) {
      widget.onClose();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown && _focusedIndex < _results.length - 1) {
      setState(() => _focusedIndex++);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      if (_focusedIndex > 0) {
        setState(() => _focusedIndex--);
      } else if (PlatformDetector.isTV()) {
        _openTvKeyboard();
      } else {
        _fieldFocusNode.requestFocus();
      }
      return KeyEventResult.handled;
    }
    if (key.isSelectKey && event is KeyDownEvent && _results.isNotEmpty) {
      widget.onSelectHit(_results[_focusedIndex.clamp(0, _results.length - 1)]);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    Widget surface = Container(
      color: LiveTvGuidePalette.scrim(widget.opacity),
      child: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      AppIcon(Symbols.search_rounded, size: 22, color: widget.accentColor),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          t.liveTvGuide.searchGuide,
                          style: const TextStyle(
                            color: LiveTvGuidePalette.textPrimary,
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      if (PlatformDetector.isTV()) ...[
                        ClickableCursor(
                          child: GestureDetector(
                            onTap: _openTvKeyboard,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                              decoration: const BoxDecoration(
                                color: LiveTvGuidePalette.surfaceElevated,
                                borderRadius: BorderRadius.all(Radius.circular(8)),
                                border: Border.fromBorderSide(BorderSide(color: LiveTvGuidePalette.borderSubtle)),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  AppIcon(Symbols.keyboard_rounded, size: 16, color: widget.accentColor),
                                  const SizedBox(width: 6),
                                  Text(
                                    t.liveTvGuide.searchGuide,
                                    style: const TextStyle(
                                      color: LiveTvGuidePalette.textPrimary,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
                      ClickableCursor(
                        child: GestureDetector(
                          onTap: widget.onClose,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            decoration: const BoxDecoration(
                              color: LiveTvGuidePalette.surfaceElevated,
                              borderRadius: BorderRadius.all(Radius.circular(8)),
                              border: Border.fromBorderSide(BorderSide(color: LiveTvGuidePalette.borderSubtle)),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const AppIcon(Symbols.close_rounded, size: 16, color: LiveTvGuidePalette.textPrimary),
                                const SizedBox(width: 5),
                                Text(
                                  t.common.close,
                                  style: const TextStyle(
                                    color: LiveTvGuidePalette.textPrimary,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _queryController,
                    focusNode: _fieldFocusNode,
                    readOnly: PlatformDetector.isTV(),
                    onTap: PlatformDetector.isTV() ? _openTvKeyboard : null,
                    onSubmitted: (_) {
                      if (_results.isNotEmpty) {
                        widget.onSelectHit(_results.first);
                      }
                    },
                    style: const TextStyle(color: LiveTvGuidePalette.textPrimary, fontSize: 15),
                    decoration: InputDecoration(
                      hintText: t.liveTvGuide.searchHint,
                      hintStyle: const TextStyle(color: LiveTvGuidePalette.textMuted),
                      filled: true,
                      fillColor: LiveTvGuidePalette.surface,
                      prefixIcon: const AppIcon(
                        Symbols.search_rounded,
                        size: 20,
                        color: LiveTvGuidePalette.textSecondary,
                      ),
                      suffixIcon: _queryController.text.isEmpty
                          ? null
                          : IconButton(
                              icon: const AppIcon(
                                Symbols.close_rounded,
                                size: 18,
                                color: LiveTvGuidePalette.textSecondary,
                              ),
                              onPressed: () {
                                _queryController.clear();
                                _refreshResults();
                              },
                            ),
                      border: OutlineInputBorder(
                        borderRadius: const BorderRadius.all(Radius.circular(10)),
                        borderSide: BorderSide(color: widget.accentColor),
                      ),
                      enabledBorder: const OutlineInputBorder(
                        borderRadius: BorderRadius.all(Radius.circular(10)),
                        borderSide: BorderSide(color: LiveTvGuidePalette.borderSubtle),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: const BorderRadius.all(Radius.circular(10)),
                        borderSide: BorderSide(color: widget.accentColor, width: 1.5),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Expanded(
                    child: Focus(
                      focusNode: _resultsFocusNode,
                      onKeyEvent: _handleResultsKey,
                      child: _queryController.text.trim().isEmpty
                          ? Center(
                              child: Text(
                                t.liveTvGuide.searchHint,
                                style: const TextStyle(color: LiveTvGuidePalette.textMuted, fontSize: 14),
                              ),
                            )
                          : _results.isEmpty
                          ? Center(
                              child: Text(
                                t.liveTvGuide.noSearchResults,
                                style: const TextStyle(color: LiveTvGuidePalette.textSecondary, fontSize: 14),
                              ),
                            )
                          : ListView.separated(
                              itemCount: _results.length,
                              separatorBuilder: (_, _) => const SizedBox(height: 6),
                              itemBuilder: (context, index) {
                                final hit = _results[index];
                                final focused = _resultsFocusNode.hasFocus && index == _focusedIndex;
                                final timeRange = formatProgramTimeRange(hit.program);
                                return ClickableCursor(
                                  child: GestureDetector(
                                    onTap: () => widget.onSelectHit(hit),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                      decoration: BoxDecoration(
                                        color: focused ? LiveTvGuidePalette.cellFocused : LiveTvGuidePalette.surface,
                                        borderRadius: const BorderRadius.all(Radius.circular(10)),
                                        border: Border.fromBorderSide(
                                          BorderSide(
                                            color: focused ? widget.accentColor : LiveTvGuidePalette.borderSubtle,
                                            width: focused ? 2 : 1,
                                          ),
                                        ),
                                      ),
                                      child: Row(
                                        children: [
                                          if (widget.showChannelLogos) ...[
                                            ChannelLogoBadge(channel: hit.channel, width: 40, height: 28),
                                            const SizedBox(width: 12),
                                          ],
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Row(
                                                  children: [
                                                    if (widget.showChannelNumbers &&
                                                        hit.channel.number != null &&
                                                        hit.channel.number!.isNotEmpty) ...[
                                                      Text(
                                                        hit.channel.number!,
                                                        style: TextStyle(
                                                          color: widget.accentColor,
                                                          fontSize: 12,
                                                          fontWeight: FontWeight.w800,
                                                        ),
                                                      ),
                                                      const SizedBox(width: 6),
                                                    ],
                                                    Flexible(
                                                      child: Text(
                                                        hit.channel.displayName,
                                                        style: const TextStyle(
                                                          color: LiveTvGuidePalette.textPrimary,
                                                          fontSize: 13,
                                                          fontWeight: FontWeight.w700,
                                                        ),
                                                        maxLines: 1,
                                                        overflow: TextOverflow.ellipsis,
                                                      ),
                                                    ),
                                                    const SizedBox(width: 8),
                                                    if (hit.isLiveMatch)
                                                      Container(
                                                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                        decoration: const BoxDecoration(
                                                          color: LiveTvGuidePalette.liveRed,
                                                          borderRadius: BorderRadius.all(Radius.circular(4)),
                                                        ),
                                                        child: Text(
                                                          t.liveTv.live,
                                                          style: const TextStyle(
                                                            color: Colors.white,
                                                            fontSize: 9,
                                                            fontWeight: FontWeight.w800,
                                                          ),
                                                        ),
                                                      )
                                                    else if (timeRange.isNotEmpty)
                                                      Text(
                                                        timeRange,
                                                        style: const TextStyle(
                                                          color: LiveTvGuidePalette.textMuted,
                                                          fontSize: 11,
                                                        ),
                                                      ),
                                                  ],
                                                ),
                                                if (hit.program != null) ...[
                                                  const SizedBox(height: 3),
                                                  Text(
                                                    hit.program!.displayTitle,
                                                    style: const TextStyle(
                                                      color: LiveTvGuidePalette.textSecondary,
                                                      fontSize: 12,
                                                    ),
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                  ),
                                                ],
                                              ],
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          AppIcon(
                                            hit.isLiveMatch ? Symbols.play_arrow_rounded : Symbols.schedule_rounded,
                                            size: 18,
                                            color: widget.accentColor,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    if (widget.enableBlur) {
      surface = ClipRect(
        child: BackdropFilter(filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14), child: surface),
      );
    }

    return surface;
  }
}
