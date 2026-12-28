import 'dart:async';

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import '../../focus/focusable_action_bar.dart';
import '../../focus/focusable_wrapper.dart';
import '../../focus/input_mode_tracker.dart';
import '../../i18n/strings.g.dart';
import '../../mixins/refreshable.dart';
import '../../mixins/tab_visibility_aware.dart';
import '../../models/liveradio/live_radio_models.dart';
import '../../theme/mono_tokens.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/bottom_sheet_header.dart';
import '../../widgets/overlay_sheet.dart';
import '../../widgets/search_input_field.dart';
import '../main_screen.dart';
import 'live_radio_settings_screen.dart';
import 'widgets/live_radio_compact_bar.dart';
import 'widgets/live_radio_filter_bar.dart';
import 'widgets/live_radio_formatters.dart';
import 'widgets/live_radio_now_playing_deck.dart';
import 'widgets/live_radio_station_tile.dart';

/// Responsive wide-desktop / Firestick TV breakpoint where the Now Playing &
/// Timeshift Deck docks permanently alongside the station catalog.
const double _kWideDeckBreakpoint = 840.0;

/// Live Radio catalog, filter strip, Now Playing SSE display, Timeshift Buffer
/// scrubber, Sleep Timer, and Track Log screen.
class LiveRadioScreen extends StatefulWidget {
  const LiveRadioScreen({super.key});

  @override
  State<LiveRadioScreen> createState() => _LiveRadioScreenState();
}

class _LiveRadioScreenState extends State<LiveRadioScreen>
    with FocusableTab, ManualRefreshable, Refreshable, FullRefreshable, TabVisibilityAware {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode(debugLabel: 'live_radio_search');
  final FocusNode _firstFilterFocusNode = FocusNode(debugLabel: 'live_radio_filter_all');
  final FocusNode _resumeBannerFocusNode = FocusNode(debugLabel: 'live_radio_quick_resume');
  final FocusNode _firstStationFocusNode = FocusNode(debugLabel: 'live_radio_first_station');
  final GlobalKey<FocusableActionBarState> _headerActionsKey = GlobalKey<FocusableActionBarState>();
  final GlobalKey<FocusableActionBarState> _deckActionsKey = GlobalKey<FocusableActionBarState>();

  LiveRadioPlaybackController? _boundPlayback;
  bool _initialLoadTriggered = false;
  bool _syncingSearchFromController = false;
  bool _isTabVisible = true;

  @override
  void initState() {
    super.initState();
    _searchController.addListener(_handleSearchTextChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final playback = context.read<LiveRadioPlaybackController?>();
    if (playback != _boundPlayback) {
      _boundPlayback = playback;
      _initialLoadTriggered = false;
    }
    if (playback != null && !_initialLoadTriggered) {
      _initialLoadTriggered = true;
      if (_searchController.text != playback.searchQuery) {
        _syncingSearchFromController = true;
        _searchController.text = playback.searchQuery;
        _syncingSearchFromController = false;
      }
      // Browse-first contract: load the station catalog without auto-starting audio.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(playback.loadCatalog());
        }
      });
    }
  }

  @override
  void dispose() {
    _searchController.removeListener(_handleSearchTextChanged);
    _searchController.dispose();
    _searchFocusNode.dispose();
    _firstFilterFocusNode.dispose();
    _resumeBannerFocusNode.dispose();
    _firstStationFocusNode.dispose();
    super.dispose();
  }

  void _handleSearchTextChanged() {
    if (_syncingSearchFromController) return;
    final playback = _boundPlayback;
    if (playback == null) return;
    if (playback.searchQuery != _searchController.text) {
      playback.setSearchQuery(_searchController.text);
    }
  }

  void _focusSidebar() {
    MainScreenFocusScope.focusSidebarOf(context);
  }

  void _focusStationList() {
    if (_firstStationFocusNode.context?.mounted ?? false) {
      _firstStationFocusNode.requestFocus();
    } else if (_firstFilterFocusNode.context?.mounted ?? false) {
      _firstFilterFocusNode.requestFocus();
    }
  }

  void _focusDeck() {
    final actionNode = _deckActionsKey.currentState?.firstEnabledFocusNode;
    if (actionNode != null && (actionNode.context?.mounted ?? false)) {
      actionNode.requestFocus();
    }
  }

  @override
  void focusActiveTabIfReady() {
    if (!InputModeTracker.isKeyboardMode(context, listen: false)) return;
    if (_firstStationFocusNode.context?.mounted ?? false) {
      _firstStationFocusNode.requestFocus();
    } else if (_firstFilterFocusNode.context?.mounted ?? false) {
      _firstFilterFocusNode.requestFocus();
    }
  }

  @override
  void manualRefresh() {
    final discovery = context.read<LiveRadioDiscoveryController?>();
    final playback = context.read<LiveRadioPlaybackController?>();
    if (discovery != null && !discovery.isAvailable) {
      unawaited(discovery.refresh());
    }
    if (playback != null) {
      unawaited(playback.loadCatalog(forceRefresh: true));
    }
  }

  @override
  void refresh() => manualRefresh();

  @override
  void fullRefresh() => manualRefresh();

  @override
  void primeRefresh() {
    if (!_initialLoadTriggered) {
      manualRefresh();
    }
  }

  @override
  void onTabShown() {
    if (!_isTabVisible && mounted) {
      setState(() => _isTabVisible = true);
    }
  }

  @override
  void onTabHidden() {
    if (_isTabVisible && mounted) {
      setState(() => _isTabVisible = false);
    }
  }

  void _openRadioSettings(BuildContext context) {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const LiveRadioSettingsScreen()));
  }

  void _openNowPlayingSheet(
    BuildContext context,
    LiveRadioPlaybackController playback,
    LiveRadioDiscoveryController? discovery,
  ) {
    final tk = tokens(context);
    OverlaySheetController.showAdaptive<void>(
      context,
      backgroundColor: tk.surface,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) {
        return SizedBox(
          height: MediaQuery.sizeOf(sheetContext).height * 0.78,
          child: Column(
            children: [
              BottomSheetHeader(title: t.liveRadio.nowPlaying, icon: Symbols.radio_rounded),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: ListenableBuilder(
                    listenable: playback,
                    builder: (context, _) => LiveRadioNowPlayingDeck(playback: playback, discovery: discovery),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final tk = tokens(context);
    final discovery = context.watch<LiveRadioDiscoveryController?>();
    final playback = context.watch<LiveRadioPlaybackController?>();

    return Scaffold(
      backgroundColor: tk.bg,
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeader(context, tk, playback),
            Expanded(
              child: playback == null || (discovery != null && !discovery.isAvailable && playback.stations.isEmpty)
                  ? _buildUnavailableState(context, tk)
                  : LayoutBuilder(
                      builder: (context, constraints) {
                        final isWide = constraints.maxWidth >= _kWideDeckBreakpoint;
                        if (isWide) {
                          return Padding(
                            padding: const EdgeInsets.fromLTRB(0, 0, 16, 16),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Expanded(
                                  flex: 6,
                                  child: _buildBrowseColumn(context, tk, discovery, playback, isWide: true),
                                ),
                                const SizedBox(width: 16),
                                SizedBox(
                                  width: 390,
                                  child: LiveRadioNowPlayingDeck(
                                    playback: playback,
                                    discovery: discovery,
                                    actionBarKey: _deckActionsKey,
                                    onNavigateList: _focusStationList,
                                  ),
                                ),
                              ],
                            ),
                          );
                        }

                        return Column(
                          children: [
                            Expanded(child: _buildBrowseColumn(context, tk, discovery, playback, isWide: false)),
                            LiveRadioCompactBar(
                              playback: playback,
                              discovery: discovery,
                              onNavigateLeft: _focusSidebar,
                              onExpand: () => _openNowPlayingSheet(context, playback, discovery),
                            ),
                          ],
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context, MonoTokens tk, LiveRadioPlaybackController? playback) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
      child: Row(
        children: [
          AppIcon(Symbols.radio_rounded, size: 24, color: tk.accent),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              t.liveRadio.title,
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: tk.text),
            ),
          ),
          FocusableActionBar(
            key: _headerActionsKey,
            onNavigateLeft: _focusSidebar,
            onNavigateDown: () => _searchFocusNode.requestFocus(),
            actions: [
              if (playback != null)
                FocusableAction(
                  debugLabel: 'live_radio_refresh',
                  icon: Symbols.refresh_rounded,
                  iconColor: tk.textMuted,
                  tooltip: t.liveRadio.refreshCatalog,
                  onPressed: manualRefresh,
                ),
              FocusableAction(
                debugLabel: 'live_radio_settings',
                icon: Symbols.tune_rounded,
                iconColor: tk.textMuted,
                tooltip: t.liveRadio.openSettings,
                onPressed: () => _openRadioSettings(context),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildUnavailableState(BuildContext context, MonoTokens tk) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppIcon(Symbols.radio_rounded, size: 48, color: tk.textMuted),
            const SizedBox(height: 16),
            Text(
              t.liveRadio.unavailableTitle,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: tk.text),
            ),
            const SizedBox(height: 8),
            Text(
              t.liveRadio.unavailableDescription,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 14, color: tk.textMuted),
            ),
            const SizedBox(height: 20),
            FocusableWrapper(
              onSelect: () => _openRadioSettings(context),
              onNavigateLeft: _focusSidebar,
              borderRadius: MonoTokens.radiusFull,
              disableScale: true,
              descendantsAreFocusable: false,
              child: Material(
                color: tk.text.withValues(alpha: 0.14),
                borderRadius: const BorderRadius.all(Radius.circular(MonoTokens.radiusFull)),
                child: InkWell(
                  canRequestFocus: false,
                  borderRadius: const BorderRadius.all(Radius.circular(MonoTokens.radiusFull)),
                  onTap: () => _openRadioSettings(context),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        AppIcon(Symbols.tune_rounded, size: 18, color: tk.text),
                        const SizedBox(width: 8),
                        Text(
                          t.liveRadio.openSettings,
                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: tk.text),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBrowseColumn(
    BuildContext context,
    MonoTokens tk,
    LiveRadioDiscoveryController? discovery,
    LiveRadioPlaybackController playback, {
    required bool isWide,
  }) {
    final stations = playback.filteredStations;
    final showQuickResume = !playback.hasActiveSession && playback.lastPlayedStation != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SearchInputField(
          controller: _searchController,
          focusNode: _searchFocusNode,
          hintText: t.liveRadio.searchPlaceholder,
          debugLabel: 'live_radio_search',
          onNavigateLeft: _focusSidebar,
          onNavigateDown: () => _firstFilterFocusNode.requestFocus(),
        ),
        LiveRadioFilterBar(
          playback: playback,
          firstChipFocusNode: _firstFilterFocusNode,
          onNavigateSidebar: _focusSidebar,
          onNavigateDeck: isWide ? _focusDeck : null,
          onNavigateUp: () => _searchFocusNode.requestFocus(),
          onNavigateDown: () {
            if (showQuickResume && (_resumeBannerFocusNode.context?.mounted ?? false)) {
              _resumeBannerFocusNode.requestFocus();
            } else if (_firstStationFocusNode.context?.mounted ?? false) {
              _firstStationFocusNode.requestFocus();
            }
          },
        ),
        const SizedBox(height: 12),
        if (showQuickResume)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: _buildQuickResumeBanner(tk, playback, playback.lastPlayedStation!, isWide: isWide),
          ),
        if (playback.catalogErrorCode != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: _buildCatalogErrorBanner(tk, localizedLiveRadioError(playback.catalogErrorCode)),
          ),
        Expanded(
          child: playback.isLoadingCatalog && stations.isEmpty
              ? Center(child: CircularProgressIndicator(color: tk.accent))
              : stations.isEmpty
              ? _buildEmptyStationsState(tk)
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  itemCount: stations.length,
                  separatorBuilder: (context, index) => SizedBox(height: tk.groupGap + 4),
                  itemBuilder: (context, index) {
                    final station = stations[index];
                    final isActive = playback.hasActiveSession && playback.currentStation?.id == station.id;
                    return LiveRadioStationTile(
                      key: ValueKey('radio_station_${station.id}'),
                      focusNode: index == 0 ? _firstStationFocusNode : null,
                      station: station,
                      discovery: discovery,
                      isActive: isActive,
                      isPlaying: isActive && playback.isPlaying && _isTabVisible,
                      isAtLiveEdge: playback.isAtLiveEdge,
                      isFavorite: playback.isFavorite(station.id),
                      activeNowPlaying: isActive ? playback.currentNowPlaying : null,
                      borderRadius: BorderRadius.all(Radius.circular(tk.radiusMd)),
                      onTune: () => unawaited(playback.tuneStation(station)),
                      onToggleFavorite: () => unawaited(playback.toggleFavorite(station.id)),
                      onNavigateSidebar: _focusSidebar,
                      onNavigateDeck: isWide ? _focusDeck : null,
                      onNavigateUp: index == 0
                          ? () {
                              if (showQuickResume && (_resumeBannerFocusNode.context?.mounted ?? false)) {
                                _resumeBannerFocusNode.requestFocus();
                              } else {
                                _firstFilterFocusNode.requestFocus();
                              }
                            }
                          : null,
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildQuickResumeBanner(
    MonoTokens tk,
    LiveRadioPlaybackController playback,
    RadioStation lastStation, {
    required bool isWide,
  }) {
    final radius = BorderRadius.all(Radius.circular(tk.radiusMd));
    return FocusableWrapper(
      focusNode: _resumeBannerFocusNode,
      onSelect: () => unawaited(playback.tuneStation(lastStation)),
      onNavigateLeft: _focusSidebar,
      onNavigateRight: isWide ? _focusDeck : null,
      onNavigateUp: () => _firstFilterFocusNode.requestFocus(),
      onNavigateDown: () {
        if (_firstStationFocusNode.context?.mounted ?? false) {
          _firstStationFocusNode.requestFocus();
        }
      },
      borderRadii: radius,
      useBackgroundFocus: true,
      disableScale: true,
      descendantsAreFocusable: false,
      child: Material(
        color: tk.surface,
        borderRadius: radius,
        child: InkWell(
          canRequestFocus: false,
          borderRadius: radius,
          onTap: () => unawaited(playback.tuneStation(lastStation)),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: radius,
              border: Border.fromBorderSide(BorderSide(color: tk.outline)),
            ),
            child: Row(
              children: [
                AppIcon(Symbols.play_circle_rounded, size: 24, fill: 1, color: tk.accent),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        t.liveRadio.resumeStation(station: lastStation.name),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: tk.text),
                      ),
                      Text(
                        t.liveRadio.resumeLastPlayed,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: tk.textMuted),
                      ),
                    ],
                  ),
                ),
                AppIcon(Symbols.chevron_right_rounded, size: 20, color: tk.textMuted),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCatalogErrorBanner(MonoTokens tk, String message) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: kLiveRadioBroadcastRed.withValues(alpha: 0.14),
        borderRadius: BorderRadius.all(Radius.circular(tk.radiusSm)),
        border: const Border.fromBorderSide(BorderSide(color: kLiveRadioBroadcastRed)),
      ),
      child: Row(
        children: [
          const AppIcon(Symbols.error_rounded, size: 18, color: kLiveRadioBroadcastRed),
          const SizedBox(width: 10),
          Expanded(
            child: Text(message, style: TextStyle(fontSize: 13, color: tk.text)),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyStationsState(MonoTokens tk) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppIcon(Symbols.radio_rounded, size: 40, color: tk.textMuted),
            const SizedBox(height: 12),
            Text(
              t.liveRadio.noStationsTitle,
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: tk.text),
            ),
            const SizedBox(height: 6),
            Text(
              t.liveRadio.noStationsDescription,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: tk.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}
