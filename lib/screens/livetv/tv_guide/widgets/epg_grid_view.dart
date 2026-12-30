import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../../focus/dpad_navigator.dart';
import '../../../../i18n/strings.g.dart';
import '../../../../models/livetv_channel.dart';
import '../../../../models/livetv_guide/live_tv_guide_models.dart';
import '../../../../models/livetv_program.dart';
import '../../../../widgets/app_icon.dart';
import 'channel_logo_badge.dart';

/// Shared 2D EPG timeline grid used in both the Preview TV Guide and the
/// full-screen Transparent Overlay Guide.
///
/// Supports smooth Firestick D-pad navigation (with focus ring + auto-scrolling)
/// as well as desktop mouse clicks and wheel scrolling.
class EpgGridView extends StatefulWidget {
  final List<LiveTvChannel> channels;
  final List<LiveTvProgram> Function(LiveTvChannel channel) programsForChannel;
  final bool Function(LiveTvChannel channel) isFavorite;
  final LiveTvChannel? playingChannel;
  final DateTime gridStart;
  final DateTime gridEnd;
  final bool isLoadingPrograms;
  final bool transparentCells;
  final LiveTvRowDensity rowDensity;
  final Color accentColor;
  final bool showChannelNumbers;
  final bool showChannelLogos;
  final bool? use24HourClock;
  final FocusNode? focusNode;
  final ValueChanged<LiveTvChannel> onSelectChannel;
  final ValueChanged<LiveTvChannel>? onLongPressChannel;
  final bool Function(LiveTvChannel channel, LiveTvProgram program)? hasReminder;
  final void Function(LiveTvChannel channel, LiveTvProgram program)? onProgramOptions;
  final void Function(LiveTvChannel channel, LiveTvProgram? program)? onFocusChanged;
  final VoidCallback? onNavigateLeftEdge;
  final VoidCallback? onNavigateTopEdge;
  final ValueChanged<int>? onShiftTimeHours;
  final VoidCallback? onJumpToNow;

  const EpgGridView({
    super.key,
    required this.channels,
    required this.programsForChannel,
    required this.isFavorite,
    required this.playingChannel,
    required this.gridStart,
    required this.gridEnd,
    required this.isLoadingPrograms,
    required this.onSelectChannel,
    this.onLongPressChannel,
    this.hasReminder,
    this.onProgramOptions,
    this.onFocusChanged,
    this.onNavigateLeftEdge,
    this.onNavigateTopEdge,
    this.onShiftTimeHours,
    this.onJumpToNow,
    this.transparentCells = false,
    this.rowDensity = LiveTvRowDensity.normal,
    this.accentColor = LiveTvGuidePalette.accent,
    this.showChannelNumbers = true,
    this.showChannelLogos = true,
    this.use24HourClock,
    this.focusNode,
  });

  /// Responsive width for the sticky left channel column so long IPTV channel
  /// titles (e.g. `CA Canada TSN 1 HD`) remain readable on Firestick/TV and
  /// desktop screens while staying compact on narrow mobile viewports.
  static double channelColumnWidthFor(double screenWidth) {
    if (screenWidth < 640) return 156.0;
    if (screenWidth < 900) return 224.0;
    return 276.0;
  }

  @override
  State<EpgGridView> createState() => _EpgGridViewState();
}

class _EpgGridViewState extends State<EpgGridView> {
  static const double _slotWidth = 200.0;
  static const double _headerHeight = 36.0;
  static const int _minutesPerSlot = 30;

  double get _rowHeight => widget.rowDensity.rowHeight;

  late final FocusNode _internalFocusNode;
  final ScrollController _headerHScroll = ScrollController();
  final ScrollController _gridHScroll = ScrollController();
  final ScrollController _channelVScroll = ScrollController();
  final ScrollController _gridVScroll = ScrollController();

  bool _syncingH = false;
  bool _syncingV = false;
  int _focusedRow = 0;
  int _focusedProgramIndex = 0;
  bool _hasFocus = false;
  bool _userMovedFocus = false;

  FocusNode get _effectiveFocusNode => widget.focusNode ?? _internalFocusNode;

  @override
  void initState() {
    super.initState();
    _internalFocusNode = FocusNode(debugLabel: 'epg_grid_view');
    _syncInitialFocusToPlaying();
    _headerHScroll.addListener(_onHeaderHScroll);
    _gridHScroll.addListener(_onGridHScroll);
    _channelVScroll.addListener(_onChannelVScroll);
    _gridVScroll.addListener(_onGridVScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _scrollToNow();
        _scrollRowIntoView(_focusedRow);
        _notifyFocus();
      }
    });
  }

  @override
  void didUpdateWidget(covariant EpgGridView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final channelsPopulated = oldWidget.channels.isEmpty && widget.channels.isNotEmpty;
    if (channelsPopulated) {
      _focusedRow = 0;
      _syncInitialFocusToPlaying();
      _focusedProgramIndex = _currentProgramIndexForRow(_focusedRow);
    } else if (widget.channels.isNotEmpty && _focusedRow >= widget.channels.length) {
      _focusedRow = widget.channels.length - 1;
      _focusedProgramIndex = 0;
    }
    final shouldSyncPlaying =
        !_userMovedFocus &&
        ((oldWidget.playingChannel == null && widget.playingChannel != null) ||
            (channelsPopulated && widget.playingChannel != null));
    if (shouldSyncPlaying) {
      _syncInitialFocusToPlaying();
      _focusedProgramIndex = _currentProgramIndexForRow(_focusedRow);
    }
    if (channelsPopulated || shouldSyncPlaying || oldWidget.gridStart != widget.gridStart) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (channelsPopulated || oldWidget.gridStart != widget.gridStart) {
          _scrollToNow();
        }
        if (shouldSyncPlaying) {
          _scrollRowIntoView(_focusedRow);
        }
        if (channelsPopulated || shouldSyncPlaying) {
          _notifyFocus();
        }
      });
    }
  }

  @override
  void dispose() {
    _headerHScroll.removeListener(_onHeaderHScroll);
    _gridHScroll.removeListener(_onGridHScroll);
    _channelVScroll.removeListener(_onChannelVScroll);
    _gridVScroll.removeListener(_onGridVScroll);
    _headerHScroll.dispose();
    _gridHScroll.dispose();
    _channelVScroll.dispose();
    _gridVScroll.dispose();
    _internalFocusNode.dispose();
    super.dispose();
  }

  void _syncInitialFocusToPlaying() {
    final playing = widget.playingChannel;
    if (playing == null || widget.channels.isEmpty) return;
    final playingKey = liveTvChannelScopeKey(playing);
    final idx = widget.channels.indexWhere((c) => liveTvChannelScopeKey(c) == playingKey);
    if (idx >= 0) {
      _focusedRow = idx;
      _focusedProgramIndex = _currentProgramIndexForRow(idx);
    }
  }

  void _onHeaderHScroll() {
    if (_syncingH || !_gridHScroll.hasClients) return;
    _syncingH = true;
    _gridHScroll.jumpTo(_headerHScroll.offset.clamp(0.0, _gridHScroll.position.maxScrollExtent));
    _syncingH = false;
  }

  void _onGridHScroll() {
    if (_syncingH || !_headerHScroll.hasClients) return;
    _syncingH = true;
    _headerHScroll.jumpTo(_gridHScroll.offset.clamp(0.0, _headerHScroll.position.maxScrollExtent));
    _syncingH = false;
  }

  void _onChannelVScroll() {
    if (_syncingV || !_gridVScroll.hasClients) return;
    _syncingV = true;
    _gridVScroll.jumpTo(_channelVScroll.offset.clamp(0.0, _gridVScroll.position.maxScrollExtent));
    _syncingV = false;
  }

  void _onGridVScroll() {
    if (_syncingV || !_channelVScroll.hasClients) return;
    _syncingV = true;
    _channelVScroll.jumpTo(_gridVScroll.offset.clamp(0.0, _channelVScroll.position.maxScrollExtent));
    _syncingV = false;
  }

  int get _slotCount => math.max(1, widget.gridEnd.difference(widget.gridStart).inMinutes ~/ _minutesPerSlot);
  double get _totalGridWidth => _slotCount * _slotWidth;
  double get _pixelsPerMinute => _slotWidth / _minutesPerSlot;

  void _scrollToNow() {
    if (!_gridHScroll.hasClients) return;
    final nowMinutes = DateTime.now().difference(widget.gridStart).inMinutes;
    if (nowMinutes < 0) return;
    final target = (nowMinutes * _pixelsPerMinute - 48).clamp(0.0, _gridHScroll.position.maxScrollExtent);
    _gridHScroll.jumpTo(target);
  }

  void _scrollRowIntoView(int row) {
    if (!_gridVScroll.hasClients) return;
    final top = row * _rowHeight;
    final bottom = top + _rowHeight;
    final offset = _gridVScroll.offset;
    final viewport = _gridVScroll.position.viewportDimension;
    if (top < offset) {
      _gridVScroll.jumpTo(top.clamp(0.0, _gridVScroll.position.maxScrollExtent));
    } else if (bottom > offset + viewport) {
      _gridVScroll.jumpTo((bottom - viewport).clamp(0.0, _gridVScroll.position.maxScrollExtent));
    }
  }

  void _scrollProgramIntoView(LiveTvProgram program) {
    if (!_gridHScroll.hasClients || program.beginsAt == null) return;
    final start = DateTime.fromMillisecondsSinceEpoch(program.beginsAt! * 1000);
    final left = math.max(0.0, start.difference(widget.gridStart).inMinutes * _pixelsPerMinute);
    final offset = _gridHScroll.offset;
    final viewport = _gridHScroll.position.viewportDimension;
    if (left < offset) {
      _gridHScroll.jumpTo(math.max(0.0, left - 24).clamp(0.0, _gridHScroll.position.maxScrollExtent));
    } else if (left > offset + viewport - 140) {
      _gridHScroll.jumpTo((left - viewport + 200).clamp(0.0, _gridHScroll.position.maxScrollExtent));
    }
  }

  List<LiveTvProgram> _visibleProgramsFor(LiveTvChannel channel) {
    final startEpoch = widget.gridStart.millisecondsSinceEpoch ~/ 1000;
    final endEpoch = widget.gridEnd.millisecondsSinceEpoch ~/ 1000;
    return widget
        .programsForChannel(channel)
        .where((p) {
          final b = p.beginsAt ?? 0;
          final e = p.endsAt ?? (b + 1800);
          return e > startEpoch && b < endEpoch;
        })
        .toList(growable: false);
  }

  void _notifyFocus() {
    if (widget.channels.isEmpty) return;
    final row = _focusedRow.clamp(0, widget.channels.length - 1);
    final channel = widget.channels[row];
    final programs = _visibleProgramsFor(channel);
    final program = programs.isEmpty ? null : programs[_focusedProgramIndex.clamp(0, programs.length - 1)];
    widget.onFocusChanged?.call(channel, program);
  }

  KeyEventResult _handleKeyEvent(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    if (widget.channels.isEmpty) return KeyEventResult.ignored;

    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowDown) {
      _userMovedFocus = true;
      if (_focusedRow < widget.channels.length - 1) {
        setState(() {
          _focusedRow++;
          _focusedProgramIndex = _currentProgramIndexForRow(_focusedRow);
        });
        _scrollRowIntoView(_focusedRow);
        _notifyFocus();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      _userMovedFocus = true;
      if (_focusedRow > 0) {
        setState(() {
          _focusedRow--;
          _focusedProgramIndex = _currentProgramIndexForRow(_focusedRow);
        });
        _scrollRowIntoView(_focusedRow);
        _notifyFocus();
      } else if (widget.onNavigateTopEdge != null) {
        widget.onNavigateTopEdge!();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _userMovedFocus = true;
      final channel = widget.channels[_focusedRow];
      final programs = _visibleProgramsFor(channel);
      if (programs.isNotEmpty && _focusedProgramIndex < programs.length - 1) {
        setState(() => _focusedProgramIndex++);
        _scrollProgramIntoView(programs[_focusedProgramIndex]);
        _notifyFocus();
      } else {
        widget.onShiftTimeHours?.call(2);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      if (_focusedProgramIndex > 0) {
        _userMovedFocus = true;
        final channel = widget.channels[_focusedRow];
        final programs = _visibleProgramsFor(channel);
        setState(() => _focusedProgramIndex--);
        if (programs.isNotEmpty) {
          _scrollProgramIntoView(programs[_focusedProgramIndex.clamp(0, programs.length - 1)]);
        }
        _notifyFocus();
        return KeyEventResult.handled;
      }
      if (widget.onNavigateLeftEdge != null) {
        widget.onNavigateLeftEdge!();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (key.isSelectKey && event is KeyDownEvent) {
      final channel = widget.channels[_focusedRow];
      final programs = _visibleProgramsFor(channel);
      final program = programs.isEmpty ? null : programs[_focusedProgramIndex.clamp(0, programs.length - 1)];
      final isFuture =
          program != null &&
          program.beginsAt != null &&
          program.beginsAt! * 1000 > DateTime.now().millisecondsSinceEpoch;
      if (isFuture && widget.onProgramOptions != null) {
        widget.onProgramOptions!(channel, program);
      } else {
        widget.onSelectChannel(channel);
      }
      return KeyEventResult.handled;
    }
    if ((key == LogicalKeyboardKey.contextMenu || key == LogicalKeyboardKey.keyI) && event is KeyDownEvent) {
      final channel = widget.channels[_focusedRow];
      final programs = _visibleProgramsFor(channel);
      final program = programs.isEmpty ? null : programs[_focusedProgramIndex.clamp(0, programs.length - 1)];
      if (program != null && widget.onProgramOptions != null) {
        widget.onProgramOptions!(channel, program);
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  int _currentProgramIndexForRow(int row) {
    final programs = _visibleProgramsFor(widget.channels[row]);
    if (programs.isEmpty) return 0;
    final nowEpoch = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    for (var i = 0; i < programs.length; i++) {
      final b = programs[i].beginsAt ?? 0;
      final e = programs[i].endsAt ?? (b + 1800);
      if (b <= nowEpoch && nowEpoch < e) return i;
    }
    return 0;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.channels.isEmpty) {
      return Center(
        child: Text(t.liveTv.noChannels, style: const TextStyle(color: LiveTvGuidePalette.textSecondary, fontSize: 16)),
      );
    }

    final use24h = widget.use24HourClock ?? MediaQuery.alwaysUse24HourFormatOf(context);
    final timeFmt = use24h ? DateFormat.Hm() : DateFormat.jm();
    final channelColWidth = EpgGridView.channelColumnWidthFor(MediaQuery.sizeOf(context).width);
    final now = DateTime.now();
    final nowOffsetPx = now.difference(widget.gridStart).inMinutes * _pixelsPerMinute;
    final showNowLine = nowOffsetPx >= 0 && nowOffsetPx <= _totalGridWidth;

    return Focus(
      focusNode: _effectiveFocusNode,
      onFocusChange: (focused) {
        if (_hasFocus != focused) {
          setState(() => _hasFocus = focused);
        }
      },
      onKeyEvent: _handleKeyEvent,
      child: Column(
        children: [
          // Sticky Time Header Row
          SizedBox(
            height: _headerHeight,
            child: Row(
              children: [
                Container(
                  width: channelColWidth,
                  height: _headerHeight,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: const BoxDecoration(
                    border: Border(
                      right: BorderSide(color: LiveTvGuidePalette.borderSubtle),
                      bottom: BorderSide(color: LiveTvGuidePalette.borderSubtle),
                    ),
                  ),
                  child: Row(
                    children: [
                      if (widget.onShiftTimeHours != null)
                        _TimeNavChip(icon: Symbols.chevron_left_rounded, onTap: () => widget.onShiftTimeHours!(-2)),
                      const SizedBox(width: 4),
                      Expanded(
                        child: GestureDetector(
                          onTap: widget.onJumpToNow,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            decoration: const BoxDecoration(
                              color: Color(0x24FFFFFF),
                              borderRadius: BorderRadius.all(Radius.circular(6)),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              t.liveTv.now,
                              style: const TextStyle(
                                color: LiveTvGuidePalette.accent,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      if (widget.onShiftTimeHours != null)
                        _TimeNavChip(icon: Symbols.chevron_right_rounded, onTap: () => widget.onShiftTimeHours!(2)),
                    ],
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    controller: _headerHScroll,
                    scrollDirection: Axis.horizontal,
                    child: SizedBox(
                      width: _totalGridWidth,
                      height: _headerHeight,
                      child: Row(
                        children: [
                          for (var i = 0; i < _slotCount; i++)
                            Container(
                              width: _slotWidth,
                              height: _headerHeight,
                              padding: const EdgeInsets.only(left: 10),
                              alignment: Alignment.centerLeft,
                              decoration: const BoxDecoration(
                                border: Border(
                                  right: BorderSide(color: LiveTvGuidePalette.borderSubtle),
                                  bottom: BorderSide(color: LiveTvGuidePalette.borderSubtle),
                                ),
                              ),
                              child: Text(
                                timeFmt.format(widget.gridStart.add(Duration(minutes: i * _minutesPerSlot))),
                                style: const TextStyle(
                                  color: LiveTvGuidePalette.textSecondary,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          if (widget.isLoadingPrograms)
            const LinearProgressIndicator(
              minHeight: 2,
              backgroundColor: Colors.transparent,
              color: LiveTvGuidePalette.accent,
            ),

          // Scrollable Channel Column + EPG Cells Grid
          Expanded(
            child: Row(
              children: [
                // Sticky Channel Column
                SizedBox(
                  width: channelColWidth,
                  child: ListView.builder(
                    controller: _channelVScroll,
                    itemExtent: _rowHeight,
                    itemCount: widget.channels.length,
                    itemBuilder: (context, index) => _buildChannelCell(widget.channels[index], index),
                  ),
                ),
                // Program Timeline Grid
                Expanded(
                  child: SingleChildScrollView(
                    controller: _gridHScroll,
                    scrollDirection: Axis.horizontal,
                    child: SizedBox(
                      width: _totalGridWidth,
                      child: Stack(
                        children: [
                          ListView.builder(
                            controller: _gridVScroll,
                            itemExtent: _rowHeight,
                            itemCount: widget.channels.length,
                            itemBuilder: (context, index) => _buildProgramRow(widget.channels[index], index, now),
                          ),
                          if (showNowLine)
                            Positioned(
                              left: nowOffsetPx,
                              top: 0,
                              bottom: 0,
                              child: IgnorePointer(child: Container(width: 2, color: LiveTvGuidePalette.liveRed)),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildChannelCell(LiveTvChannel channel, int rowIndex) {
    final isFocusedRow = _hasFocus && rowIndex == _focusedRow;
    final isPlaying =
        widget.playingChannel != null &&
        liveTvChannelScopeKey(widget.playingChannel!) == liveTvChannelScopeKey(channel);
    final isFav = widget.isFavorite(channel);

    final bg = isFocusedRow
        ? LiveTvGuidePalette.cellFocused.withValues(alpha: widget.transparentCells ? 0.85 : 1.0)
        : isPlaying
        ? LiveTvGuidePalette.cellCurrent.withValues(alpha: widget.transparentCells ? 0.72 : 1.0)
        : LiveTvGuidePalette.surface.withValues(alpha: widget.transparentCells ? 0.55 : 0.92);

    return GestureDetector(
      onTap: () {
        setState(() {
          _userMovedFocus = true;
          _focusedRow = rowIndex;
          _focusedProgramIndex = _currentProgramIndexForRow(rowIndex);
        });
        _notifyFocus();
        widget.onSelectChannel(channel);
      },
      onLongPress: widget.onLongPressChannel == null ? null : () => widget.onLongPressChannel!(channel),
      child: Container(
        height: _rowHeight,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: bg,
          border: Border(
            left: BorderSide(color: isPlaying ? widget.accentColor : Colors.transparent, width: 3),
            right: const BorderSide(color: LiveTvGuidePalette.borderSubtle),
            bottom: const BorderSide(color: LiveTvGuidePalette.borderSubtle),
          ),
        ),
        child: Row(
          children: [
            if (widget.showChannelNumbers && channel.number != null && channel.number!.isNotEmpty) ...[
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 28, maxWidth: 42),
                child: Text(
                  channel.number!,
                  style: TextStyle(
                    color: isFocusedRow ? widget.accentColor : LiveTvGuidePalette.textSecondary,
                    fontSize: widget.rowDensity.subtitleFontSize + 1,
                    fontWeight: FontWeight.w700,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 6),
            ],
            if (widget.showChannelLogos) ...[
              ChannelLogoBadge(channel: channel, width: 30, height: 22),
              const SizedBox(width: 6),
            ],
            Expanded(
              child: Text(
                channel.displayName,
                style: TextStyle(
                  color: LiveTvGuidePalette.textPrimary,
                  fontSize: widget.rowDensity.titleFontSize,
                  height: 1.15,
                  fontWeight: isPlaying || isFocusedRow ? FontWeight.w700 : FontWeight.w500,
                ),
                maxLines: 2,
                softWrap: true,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (isFav) ...[
              const SizedBox(width: 4),
              const AppIcon(Symbols.star_rounded, size: 14, color: Color(0xFFFACC15)),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildProgramRow(LiveTvChannel channel, int rowIndex, DateTime now) {
    final programs = _visibleProgramsFor(channel);
    final isFocusedRow = _hasFocus && rowIndex == _focusedRow;

    if (programs.isEmpty) {
      return GestureDetector(
        onTap: () {
          setState(() {
            _userMovedFocus = true;
            _focusedRow = rowIndex;
            _focusedProgramIndex = 0;
          });
          _notifyFocus();
          widget.onSelectChannel(channel);
        },
        child: Container(
          height: _rowHeight,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.centerLeft,
          decoration: BoxDecoration(
            color: isFocusedRow
                ? LiveTvGuidePalette.cellFocused.withValues(alpha: widget.transparentCells ? 0.72 : 0.95)
                : LiveTvGuidePalette.cellDefault.withValues(alpha: widget.transparentCells ? 0.42 : 0.85),
            border: Border(
              bottom: const BorderSide(color: LiveTvGuidePalette.borderSubtle),
              top: isFocusedRow ? const BorderSide(color: LiveTvGuidePalette.accent, width: 1.5) : BorderSide.none,
            ),
          ),
          child: Text(t.liveTv.noPrograms, style: const TextStyle(color: LiveTvGuidePalette.textMuted, fontSize: 13)),
        ),
      );
    }

    final startEpoch = widget.gridStart.millisecondsSinceEpoch / 1000.0;
    final endEpoch = widget.gridEnd.millisecondsSinceEpoch / 1000.0;

    return SizedBox(
      height: _rowHeight,
      width: _totalGridWidth,
      child: ListenableBuilder(
        listenable: _gridHScroll,
        builder: (context, _) {
          final scrollOffset = _gridHScroll.hasClients ? _gridHScroll.offset : 0.0;
          return Stack(
            children: [
              for (var i = 0; i < programs.length; i++)
                _buildProgramCell(
                  channel: channel,
                  program: programs[i],
                  rowIndex: rowIndex,
                  programIndex: i,
                  isFocusedCell: isFocusedRow && i == _focusedProgramIndex.clamp(0, programs.length - 1),
                  startEpoch: startEpoch,
                  endEpoch: endEpoch,
                  scrollOffset: scrollOffset,
                  now: now,
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildProgramCell({
    required LiveTvChannel channel,
    required LiveTvProgram program,
    required int rowIndex,
    required int programIndex,
    required bool isFocusedCell,
    required double startEpoch,
    required double endEpoch,
    required double scrollOffset,
    required DateTime now,
  }) {
    final pStart = (program.beginsAt?.toDouble() ?? startEpoch).clamp(startEpoch, endEpoch);
    final pEnd = (program.endsAt?.toDouble() ?? (pStart + 1800)).clamp(pStart, endEpoch);
    final left = ((pStart - startEpoch) / 60.0) * _pixelsPerMinute;
    final width = math.max(6.0, ((pEnd - pStart) / 60.0) * _pixelsPerMinute);
    final progress = programProgress(program, now: now);

    // Shift cell contents right by the portion of the cell scrolled behind the
    // sticky channel column so currently airing programs keep their title and
    // progress bar squeezed cleanly inside whatever remains of the timebar.
    final borderH = isFocusedCell ? 4.0 : 1.0;
    final innerWidth = math.max(0.0, width - 1.0 - borderH);
    final basePadH = innerWidth >= 32.0 ? 10.0 : math.min(4.0, innerWidth / 2.0);
    final maxStickyShift = math.max(0.0, innerWidth - basePadH * 2.0 - 12.0);
    final stickyShift = math.max(0.0, scrollOffset - left).clamp(0.0, maxStickyShift);
    final leftPad = basePadH + stickyShift;
    final contentWidth = math.max(0.0, innerWidth - leftPad - basePadH);
    final showContent = contentWidth >= 12.0;
    final showBadges = contentWidth >= 48.0;
    final showBadgeLabels = contentWidth >= 140.0;

    final bg = isFocusedCell
        ? LiveTvGuidePalette.cellFocused.withValues(alpha: widget.transparentCells ? 0.88 : 1.0)
        : progress != null
        ? LiveTvGuidePalette.cellCurrent.withValues(alpha: widget.transparentCells ? 0.58 : 0.94)
        : LiveTvGuidePalette.cellDefault.withValues(alpha: widget.transparentCells ? 0.42 : 0.86);

    final isRecording = program.recordingRuleKey != null;
    final isSeriesRule = (program.grandparentSubscriptionId?.trim().isNotEmpty ?? false);
    final isReminded = widget.hasReminder?.call(channel, program) ?? false;
    final isFuture = program.beginsAt != null && program.beginsAt! * 1000 > now.millisecondsSinceEpoch;

    return Positioned(
      left: left,
      top: 0,
      width: width,
      height: _rowHeight,
      child: GestureDetector(
        onTap: () {
          setState(() {
            _userMovedFocus = true;
            _focusedRow = rowIndex;
            _focusedProgramIndex = programIndex;
          });
          _notifyFocus();
          if (isFuture && widget.onProgramOptions != null) {
            widget.onProgramOptions!(channel, program);
          } else {
            widget.onSelectChannel(channel);
          }
        },
        onLongPress: widget.onProgramOptions == null
            ? null
            : () {
                setState(() {
                  _userMovedFocus = true;
                  _focusedRow = rowIndex;
                  _focusedProgramIndex = programIndex;
                });
                _notifyFocus();
                widget.onProgramOptions!(channel, program);
              },
        onSecondaryTap: widget.onProgramOptions == null
            ? null
            : () {
                setState(() {
                  _userMovedFocus = true;
                  _focusedRow = rowIndex;
                  _focusedProgramIndex = programIndex;
                });
                _notifyFocus();
                widget.onProgramOptions!(channel, program);
              },
        child: Container(
          margin: const EdgeInsets.only(right: 1, bottom: 1),
          padding: EdgeInsets.fromLTRB(leftPad, 6, basePadH, 6),
          decoration: BoxDecoration(
            color: bg,
            border: isFocusedCell
                ? Border.fromBorderSide(BorderSide(color: widget.accentColor, width: 2))
                : const Border(
                    right: BorderSide(color: LiveTvGuidePalette.borderSubtle),
                    bottom: BorderSide(color: LiveTvGuidePalette.borderSubtle),
                  ),
          ),
          child: showContent
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            program.displayTitle,
                            style: TextStyle(
                              color: LiveTvGuidePalette.textPrimary,
                              fontSize: widget.rowDensity.titleFontSize,
                              fontWeight: isFocusedCell || progress != null ? FontWeight.w700 : FontWeight.w500,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (showBadges && isRecording) ...[
                          const SizedBox(width: 4),
                          _ProgramCellBadge(
                            icon: isSeriesRule ? Symbols.video_library_rounded : Symbols.fiber_manual_record_rounded,
                            label: showBadgeLabels ? t.liveTvGuide.recordingScheduledBadge : null,
                            color: LiveTvGuidePalette.liveRed,
                          ),
                        ],
                        if (showBadges && isReminded) ...[
                          const SizedBox(width: 4),
                          _ProgramCellBadge(
                            icon: Symbols.notifications_active_rounded,
                            label: showBadgeLabels ? t.liveTvGuide.reminderBadge : null,
                            color: const Color(0xFFF59E0B),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 4),
                    if (progress != null)
                      ClipRRect(
                        borderRadius: const BorderRadius.all(Radius.circular(2)),
                        child: LinearProgressIndicator(
                          value: progress,
                          minHeight: 3,
                          backgroundColor: const Color(0x33FFFFFF),
                          color: widget.accentColor,
                        ),
                      )
                    else
                      Text(
                        formatProgramTimeRange(program),
                        style: TextStyle(
                          color: LiveTvGuidePalette.textMuted,
                          fontSize: widget.rowDensity.subtitleFontSize,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                  ],
                )
              : const SizedBox.shrink(),
        ),
      ),
    );
  }
}

class _ProgramCellBadge extends StatelessWidget {
  final IconData icon;
  final String? label;
  final Color color;

  const _ProgramCellBadge({required this.icon, this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: label != null ? 4 : 2, vertical: 1),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.2),
        borderRadius: const BorderRadius.all(Radius.circular(4)),
        border: Border.fromBorderSide(BorderSide(color: color.withValues(alpha: 0.65))),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppIcon(icon, size: 10, color: color),
          if (label != null) ...[
            const SizedBox(width: 2),
            Text(
              label!,
              style: TextStyle(color: color, fontSize: 9, fontWeight: FontWeight.w800),
            ),
          ],
        ],
      ),
    );
  }
}

class _TimeNavChip extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;

  const _TimeNavChip({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 26,
        height: 26,
        decoration: const BoxDecoration(color: Color(0x26FFFFFF), borderRadius: BorderRadius.all(Radius.circular(6))),
        alignment: Alignment.center,
        child: AppIcon(icon, size: 16, color: LiveTvGuidePalette.textPrimary),
      ),
    );
  }
}
