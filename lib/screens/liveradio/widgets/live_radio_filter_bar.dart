import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../focus/focusable_wrapper.dart';
import '../../../i18n/strings.g.dart';
import '../../../models/liveradio/live_radio_models.dart';
import '../../../theme/mono_tokens.dart';
import '../../../widgets/app_icon.dart';
import '../../../widgets/bottom_sheet_header.dart';
import '../../../widgets/focusable_list_tile.dart';
import '../../../widgets/overlay_sheet.dart';

/// Focusable filter strip for slicing the RadioDeck station catalog by
/// All Stations, Favorites, Recently Played, Region, or Tag.
class LiveRadioFilterBar extends StatelessWidget {
  final LiveRadioPlaybackController playback;
  final FocusNode? firstChipFocusNode;
  final VoidCallback? onNavigateSidebar;
  final VoidCallback? onNavigateDeck;
  final VoidCallback? onNavigateUp;
  final VoidCallback? onNavigateDown;

  const LiveRadioFilterBar({
    super.key,
    required this.playback,
    this.firstChipFocusNode,
    this.onNavigateSidebar,
    this.onNavigateDeck,
    this.onNavigateUp,
    this.onNavigateDown,
  });

  void _openRegionPicker(BuildContext context) {
    final tk = tokens(context);
    OverlaySheetController.showAdaptive<void>(
      context,
      backgroundColor: tk.surface,
      showDragHandle: true,
      builder: (sheetContext) {
        final regions = playback.regions;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            BottomSheetHeader(title: t.liveRadio.selectRegion, icon: Symbols.public_rounded),
            Flexible(
              child: ListView.builder(
                itemCount: regions.length + 1,
                itemBuilder: (itemContext, index) {
                  if (index == 0) {
                    final isAll = playback.filterKind != LiveRadioFilterKind.region || playback.selectedRegion == null;
                    return FocusableListTile(
                      leading: const AppIcon(Symbols.clear_all_rounded, fill: 1),
                      title: Text(t.liveRadio.allRegions),
                      subtitle: Text(t.liveRadio.clearFilter),
                      trailing: isAll ? AppIcon(Symbols.check_rounded, fill: 1, color: tk.accent) : null,
                      onTap: () {
                        playback.setFilter(LiveRadioFilterKind.all);
                        OverlaySheetController.closeAdaptive(sheetContext);
                      },
                    );
                  }
                  final entry = regions[index - 1];
                  final isSelected =
                      playback.filterKind == LiveRadioFilterKind.region && playback.selectedRegion == entry.region;
                  return FocusableListTile(
                    leading: const AppIcon(Symbols.location_on_rounded, fill: 1),
                    title: Text(entry.region),
                    subtitle: Text(t.liveRadio.stationCount(count: entry.stationCount)),
                    trailing: isSelected ? AppIcon(Symbols.check_rounded, fill: 1, color: tk.accent) : null,
                    onTap: () {
                      playback.setFilter(LiveRadioFilterKind.region, region: entry.region);
                      OverlaySheetController.closeAdaptive(sheetContext);
                    },
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }

  void _openTagPicker(BuildContext context) {
    final tk = tokens(context);
    OverlaySheetController.showAdaptive<void>(
      context,
      backgroundColor: tk.surface,
      showDragHandle: true,
      builder: (sheetContext) {
        final tags = playback.tags;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            BottomSheetHeader(title: t.liveRadio.selectTag, icon: Symbols.sell_rounded),
            Flexible(
              child: ListView.builder(
                itemCount: tags.length + 1,
                itemBuilder: (itemContext, index) {
                  if (index == 0) {
                    final isAll = playback.filterKind != LiveRadioFilterKind.tag || playback.selectedTag == null;
                    return FocusableListTile(
                      leading: const AppIcon(Symbols.clear_all_rounded, fill: 1),
                      title: Text(t.liveRadio.allTags),
                      subtitle: Text(t.liveRadio.clearFilter),
                      trailing: isAll ? AppIcon(Symbols.check_rounded, fill: 1, color: tk.accent) : null,
                      onTap: () {
                        playback.setFilter(LiveRadioFilterKind.all);
                        OverlaySheetController.closeAdaptive(sheetContext);
                      },
                    );
                  }
                  final entry = tags[index - 1];
                  final isSelected =
                      playback.filterKind == LiveRadioFilterKind.tag && playback.selectedTag == entry.tag;
                  return FocusableListTile(
                    leading: const AppIcon(Symbols.sell_rounded, fill: 1),
                    title: Text(entry.tag),
                    subtitle: Text(t.liveRadio.stationCount(count: entry.stationCount)),
                    trailing: isSelected ? AppIcon(Symbols.check_rounded, fill: 1, color: tk.accent) : null,
                    onTap: () {
                      playback.setFilter(LiveRadioFilterKind.tag, tag: entry.tag);
                      OverlaySheetController.closeAdaptive(sheetContext);
                    },
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final favCount = playback.favoriteStationIds.length;
    final favLabel = favCount > 0 ? t.liveRadio.filterFavoritesCount(count: favCount) : t.liveRadio.filterFavorites;
    final regionLabel = (playback.filterKind == LiveRadioFilterKind.region && playback.selectedRegion != null)
        ? t.liveRadio.filterRegionSelected(region: playback.selectedRegion!)
        : t.liveRadio.filterRegion;
    final tagLabel = (playback.filterKind == LiveRadioFilterKind.tag && playback.selectedTag != null)
        ? t.liveRadio.filterTagSelected(tag: playback.selectedTag!)
        : t.liveRadio.filterTag;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          _RadioFilterPill(
            focusNode: firstChipFocusNode,
            icon: Symbols.radio_rounded,
            label: t.liveRadio.filterAll,
            selected: playback.filterKind == LiveRadioFilterKind.all,
            onSelect: () => playback.setFilter(LiveRadioFilterKind.all),
            onNavigateLeft: onNavigateSidebar,
            onNavigateUp: onNavigateUp,
            onNavigateDown: onNavigateDown,
          ),
          _RadioFilterPill(
            icon: Symbols.star_rounded,
            label: favLabel,
            selected: playback.filterKind == LiveRadioFilterKind.favorites,
            onSelect: () => playback.setFilter(LiveRadioFilterKind.favorites),
            onNavigateUp: onNavigateUp,
            onNavigateDown: onNavigateDown,
          ),
          _RadioFilterPill(
            icon: Symbols.history_rounded,
            label: t.liveRadio.filterRecent,
            selected: playback.filterKind == LiveRadioFilterKind.recent,
            onSelect: () => playback.setFilter(LiveRadioFilterKind.recent),
            onNavigateUp: onNavigateUp,
            onNavigateDown: onNavigateDown,
          ),
          _RadioFilterPill(
            icon: Symbols.public_rounded,
            label: regionLabel,
            selected: playback.filterKind == LiveRadioFilterKind.region,
            showDropdownChevron: true,
            onSelect: () => _openRegionPicker(context),
            onNavigateUp: onNavigateUp,
            onNavigateDown: onNavigateDown,
          ),
          _RadioFilterPill(
            icon: Symbols.sell_rounded,
            label: tagLabel,
            selected: playback.filterKind == LiveRadioFilterKind.tag,
            showDropdownChevron: true,
            onSelect: () => _openTagPicker(context),
            onNavigateRight: onNavigateDeck,
            onNavigateUp: onNavigateUp,
            onNavigateDown: onNavigateDown,
          ),
        ],
      ),
    );
  }
}

class _RadioFilterPill extends StatelessWidget {
  final FocusNode? focusNode;
  final IconData icon;
  final String label;
  final bool selected;
  final bool showDropdownChevron;
  final VoidCallback onSelect;
  final VoidCallback? onNavigateLeft;
  final VoidCallback? onNavigateRight;
  final VoidCallback? onNavigateUp;
  final VoidCallback? onNavigateDown;

  const _RadioFilterPill({
    this.focusNode,
    required this.icon,
    required this.label,
    required this.selected,
    this.showDropdownChevron = false,
    required this.onSelect,
    this.onNavigateLeft,
    this.onNavigateRight,
    this.onNavigateUp,
    this.onNavigateDown,
  });

  @override
  Widget build(BuildContext context) {
    final tk = tokens(context);
    const pillRadius = BorderRadius.all(Radius.circular(MonoTokens.radiusFull));
    final bgColor = selected ? tk.text.withValues(alpha: 0.16) : tk.surface;
    final fgColor = selected ? tk.text : tk.textMuted;
    final borderColor = selected ? tk.accent : tk.outline;

    return FocusableWrapper(
      focusNode: focusNode,
      onSelect: onSelect,
      onNavigateLeft: onNavigateLeft,
      onNavigateRight: onNavigateRight,
      onNavigateUp: onNavigateUp,
      onNavigateDown: onNavigateDown,
      borderRadius: MonoTokens.radiusFull,
      disableScale: true,
      descendantsAreFocusable: false,
      semanticLabel: label,
      checked: selected,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onSelect,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: pillRadius,
            border: Border.fromBorderSide(BorderSide(color: borderColor)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppIcon(icon, size: 16, fill: selected ? 1.0 : 0.0, color: fgColor),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  color: fgColor,
                ),
              ),
              if (showDropdownChevron) ...[
                const SizedBox(width: 4),
                AppIcon(Symbols.expand_more_rounded, size: 16, color: fgColor),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
