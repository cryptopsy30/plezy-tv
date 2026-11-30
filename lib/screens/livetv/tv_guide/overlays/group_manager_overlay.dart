import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../../focus/dpad_navigator.dart';
import '../../../../i18n/strings.g.dart';
import '../../../../models/livetv_channel.dart';
import '../../../../models/livetv_guide/live_tv_guide_models.dart';
import '../../../../utils/platform_detector.dart';
import '../../../../widgets/app_icon.dart';
import '../../../../widgets/clickable_cursor.dart';
import '../../../../widgets/tv_virtual_keyboard.dart';
import '../controllers/live_tv_guide_controller.dart';
import '../widgets/channel_logo_badge.dart';

/// Overlay for creating/renaming/deleting custom local channel groups, assigning
/// channels to groups, hiding unwanted channels, and reordering channels.
class GroupManagerOverlay extends StatefulWidget {
  final LiveTvGuideController guide;
  final double opacity;
  final bool enableBlur;
  final Color accentColor;
  final VoidCallback onClose;

  const GroupManagerOverlay({
    super.key,
    required this.guide,
    required this.opacity,
    required this.enableBlur,
    required this.accentColor,
    required this.onClose,
  });

  @override
  State<GroupManagerOverlay> createState() => _GroupManagerOverlayState();
}

class _GroupManagerOverlayState extends State<GroupManagerOverlay> {
  int _activeTab = 0; // 0 = Custom Groups, 1 = Hide & Reorder Channels
  String? _selectedCustomGroupId;
  final TextEditingController _groupNameController = TextEditingController();
  TvVirtualKeyboardHandle? _tvKeyboard;

  @override
  void initState() {
    super.initState();
    _selectedCustomGroupId = widget.guide.customGroups.firstOrNull?.id;
  }

  @override
  void dispose() {
    _tvKeyboard?.close();
    _groupNameController.dispose();
    super.dispose();
  }

  Future<void> _promptCreateOrRenameGroup({LiveTvCustomGroup? existing}) async {
    _groupNameController.text = existing?.name ?? '';
    if (PlatformDetector.isTV()) {
      _tvKeyboard?.close();
      _tvKeyboard = showTvVirtualKeyboard(
        context: context,
        controller: _groupNameController,
        hintText: t.liveTvGuide.groupNameHint,
        textInputAction: TextInputAction.done,
        onSubmitted: (value) async {
          _tvKeyboard?.close();
          await _commitGroupName(value, existing: existing);
        },
      );
      return;
    }

    final confirmed = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: LiveTvGuidePalette.surface,
        title: Text(
          existing == null ? t.liveTvGuide.createGroup : t.liveTvGuide.renameGroup,
          style: const TextStyle(color: LiveTvGuidePalette.textPrimary),
        ),
        content: TextField(
          controller: _groupNameController,
          autofocus: true,
          style: const TextStyle(color: LiveTvGuidePalette.textPrimary),
          decoration: InputDecoration(
            hintText: t.liveTvGuide.groupNameHint,
            hintStyle: const TextStyle(color: LiveTvGuidePalette.textMuted),
          ),
          onSubmitted: (value) => Navigator.of(dialogContext).pop(value),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: Text(t.common.cancel)),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(_groupNameController.text),
            child: Text(t.common.save),
          ),
        ],
      ),
    );
    if (confirmed != null) {
      await _commitGroupName(confirmed, existing: existing);
    }
  }

  Future<void> _commitGroupName(String raw, {LiveTvCustomGroup? existing}) async {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return;
    if (existing == null) {
      final created = await widget.guide.createCustomGroup(trimmed);
      if (mounted) setState(() => _selectedCustomGroupId = created.id);
    } else {
      await widget.guide.renameCustomGroup(existing.id, trimmed);
      if (mounted) setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final customGroups = widget.guide.customGroups;
    final allChannels = widget.guide.allChannelsIncludingHidden;
    final selectedGroup =
        customGroups.where((g) => g.id == _selectedCustomGroupId).firstOrNull ?? customGroups.firstOrNull;

    Widget surface = Container(
      color: LiveTvGuidePalette.scrim(widget.opacity),
      child: SafeArea(
        child: Focus(
          autofocus: true,
          onKeyEvent: (_, event) {
            if (event is KeyDownEvent && event.logicalKey.isBackKey) {
              widget.onClose();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Header
                Row(
                  children: [
                    AppIcon(Symbols.folder_managed_rounded, size: 22, color: widget.accentColor),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        t.liveTvGuide.manageGroupsAndChannels,
                        style: const TextStyle(
                          color: LiveTvGuidePalette.textPrimary,
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    _TabChip(
                      label: t.liveTvGuide.customGroups,
                      selected: _activeTab == 0,
                      accent: widget.accentColor,
                      onTap: () => setState(() => _activeTab = 0),
                    ),
                    const SizedBox(width: 8),
                    _TabChip(
                      label: t.liveTvGuide.channelOrderAndVisibility,
                      selected: _activeTab == 1,
                      accent: widget.accentColor,
                      onTap: () => setState(() => _activeTab = 1),
                    ),
                    const SizedBox(width: 12),
                    _TabChip(
                      label: t.common.close,
                      selected: false,
                      accent: widget.accentColor,
                      icon: Symbols.close_rounded,
                      onTap: widget.onClose,
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Expanded(
                  child: _activeTab == 0
                      ? _buildCustomGroupsTab(customGroups, selectedGroup, allChannels)
                      : _buildChannelVisibilityAndOrderTab(allChannels),
                ),
              ],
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

  Widget _buildCustomGroupsTab(
    List<LiveTvCustomGroup> customGroups,
    LiveTvCustomGroup? selectedGroup,
    List<LiveTvChannel> allChannels,
  ) {
    return Row(
      children: [
        // Left pane: Custom group list + Create button
        SizedBox(
          width: 280,
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: const BoxDecoration(
              color: LiveTvGuidePalette.surface,
              borderRadius: BorderRadius.all(Radius.circular(12)),
              border: Border.fromBorderSide(BorderSide(color: LiveTvGuidePalette.borderSubtle)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ClickableCursor(
                  child: FilledButton.icon(
                    onPressed: () => _promptCreateOrRenameGroup(),
                    icon: const AppIcon(Symbols.add_rounded, size: 18),
                    label: Text(t.liveTvGuide.createGroup),
                  ),
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: customGroups.isEmpty
                      ? Center(
                          child: Text(
                            t.liveTvGuide.noCustomGroups,
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: LiveTvGuidePalette.textMuted, fontSize: 13),
                          ),
                        )
                      : ListView.separated(
                          itemCount: customGroups.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 6),
                          itemBuilder: (context, index) {
                            final group = customGroups[index];
                            final selected = selectedGroup?.id == group.id;
                            return ClickableCursor(
                              child: GestureDetector(
                                onTap: () => setState(() => _selectedCustomGroupId = group.id),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                  decoration: BoxDecoration(
                                    color: selected
                                        ? LiveTvGuidePalette.cellFocused
                                        : LiveTvGuidePalette.surfaceElevated,
                                    borderRadius: const BorderRadius.all(Radius.circular(8)),
                                    border: Border.fromBorderSide(
                                      BorderSide(
                                        color: selected ? widget.accentColor : LiveTvGuidePalette.borderSubtle,
                                      ),
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          '${group.name} (${group.channelScopeKeys.length})',
                                          style: const TextStyle(
                                            color: LiveTvGuidePalette.textPrimary,
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      if (index > 0)
                                        IconButton(
                                          visualDensity: VisualDensity.compact,
                                          icon: const AppIcon(
                                            Symbols.arrow_upward_rounded,
                                            size: 16,
                                            color: LiveTvGuidePalette.textSecondary,
                                          ),
                                          onPressed: () => widget.guide.moveCustomGroup(index, index - 1),
                                        ),
                                      if (index < customGroups.length - 1)
                                        IconButton(
                                          visualDensity: VisualDensity.compact,
                                          icon: const AppIcon(
                                            Symbols.arrow_downward_rounded,
                                            size: 16,
                                            color: LiveTvGuidePalette.textSecondary,
                                          ),
                                          onPressed: () => widget.guide.moveCustomGroup(index, index + 1),
                                        ),
                                      IconButton(
                                        visualDensity: VisualDensity.compact,
                                        icon: const AppIcon(
                                          Symbols.edit_rounded,
                                          size: 16,
                                          color: LiveTvGuidePalette.textSecondary,
                                        ),
                                        onPressed: () => _promptCreateOrRenameGroup(existing: group),
                                      ),
                                      IconButton(
                                        visualDensity: VisualDensity.compact,
                                        icon: const AppIcon(
                                          Symbols.delete_rounded,
                                          size: 16,
                                          color: LiveTvGuidePalette.liveRed,
                                        ),
                                        onPressed: () async {
                                          await widget.guide.deleteCustomGroup(group.id);
                                          if (mounted) {
                                            setState(
                                              () => _selectedCustomGroupId = widget.guide.customGroups.firstOrNull?.id,
                                            );
                                          }
                                        },
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 16),
        // Right pane: Channel membership checklist for selected custom group
        Expanded(
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: const BoxDecoration(
              color: LiveTvGuidePalette.surface,
              borderRadius: BorderRadius.all(Radius.circular(12)),
              border: Border.fromBorderSide(BorderSide(color: LiveTvGuidePalette.borderSubtle)),
            ),
            child: selectedGroup == null
                ? Center(
                    child: Text(
                      t.liveTvGuide.selectOrCreateGroupHint,
                      style: const TextStyle(color: LiveTvGuidePalette.textMuted, fontSize: 13),
                    ),
                  )
                : ListView.separated(
                    itemCount: allChannels.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 4),
                    itemBuilder: (context, index) {
                      final ch = allChannels[index];
                      final member = selectedGroup.channelScopeKeys.contains(liveTvChannelScopeKey(ch));
                      return ClickableCursor(
                        child: GestureDetector(
                          onTap: () => widget.guide.toggleChannelInCustomGroup(selectedGroup.id, ch),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            decoration: BoxDecoration(
                              color: member ? LiveTvGuidePalette.cellFocused : LiveTvGuidePalette.cellDefault,
                              borderRadius: const BorderRadius.all(Radius.circular(8)),
                              border: Border.fromBorderSide(
                                BorderSide(color: member ? widget.accentColor : LiveTvGuidePalette.borderSubtle),
                              ),
                            ),
                            child: Row(
                              children: [
                                AppIcon(
                                  member ? Symbols.check_box_rounded : Symbols.check_box_outline_blank_rounded,
                                  size: 18,
                                  color: member ? widget.accentColor : LiveTvGuidePalette.textMuted,
                                ),
                                const SizedBox(width: 10),
                                ChannelLogoBadge(channel: ch, width: 32, height: 22),
                                const SizedBox(width: 10),
                                if (ch.number != null && ch.number!.isNotEmpty) ...[
                                  Text(
                                    ch.number!,
                                    style: TextStyle(
                                      color: widget.accentColor,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                ],
                                Expanded(
                                  child: Text(
                                    ch.displayName,
                                    style: const TextStyle(color: LiveTvGuidePalette.textPrimary, fontSize: 13),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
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
    );
  }

  Widget _buildChannelVisibilityAndOrderTab(List<LiveTvChannel> allChannels) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: const BoxDecoration(
        color: LiveTvGuidePalette.surface,
        borderRadius: BorderRadius.all(Radius.circular(12)),
        border: Border.fromBorderSide(BorderSide(color: LiveTvGuidePalette.borderSubtle)),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  t.liveTvGuide.channelOrderHint,
                  style: const TextStyle(color: LiveTvGuidePalette.textSecondary, fontSize: 12),
                ),
              ),
              TextButton.icon(
                onPressed: widget.guide.resetChannelOrder,
                icon: const AppIcon(Symbols.restart_alt_rounded, size: 16),
                label: Text(t.liveTvGuide.resetOrder),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Expanded(
            child: ListView.separated(
              itemCount: allChannels.length,
              separatorBuilder: (_, _) => const SizedBox(height: 4),
              itemBuilder: (context, index) {
                final ch = allChannels[index];
                final hidden = widget.guide.isChannelHidden(ch);
                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: hidden ? LiveTvGuidePalette.backdrop : LiveTvGuidePalette.cellDefault,
                    borderRadius: const BorderRadius.all(Radius.circular(8)),
                    border: const Border.fromBorderSide(BorderSide(color: LiveTvGuidePalette.borderSubtle)),
                  ),
                  child: Row(
                    children: [
                      ChannelLogoBadge(channel: ch, width: 32, height: 22),
                      const SizedBox(width: 10),
                      if (ch.number != null && ch.number!.isNotEmpty) ...[
                        Text(
                          ch.number!,
                          style: TextStyle(
                            color: hidden ? LiveTvGuidePalette.textMuted : widget.accentColor,
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
                      Expanded(
                        child: Text(
                          ch.displayName,
                          style: TextStyle(
                            color: hidden ? LiveTvGuidePalette.textMuted : LiveTvGuidePalette.textPrimary,
                            fontSize: 13,
                            decoration: hidden ? TextDecoration.lineThrough : null,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (index > 0)
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          icon: const AppIcon(
                            Symbols.arrow_upward_rounded,
                            size: 16,
                            color: LiveTvGuidePalette.textSecondary,
                          ),
                          onPressed: () => widget.guide.moveChannel(index, index - 1),
                        ),
                      if (index < allChannels.length - 1)
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          icon: const AppIcon(
                            Symbols.arrow_downward_rounded,
                            size: 16,
                            color: LiveTvGuidePalette.textSecondary,
                          ),
                          onPressed: () => widget.guide.moveChannel(index, index + 1),
                        ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: hidden ? t.liveTvGuide.showChannel : t.liveTvGuide.hideChannel,
                        icon: AppIcon(
                          hidden ? Symbols.visibility_off_rounded : Symbols.visibility_rounded,
                          size: 18,
                          color: hidden ? LiveTvGuidePalette.textMuted : widget.accentColor,
                        ),
                        onPressed: () => widget.guide.toggleChannelHidden(ch),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _TabChip extends StatelessWidget {
  final String label;
  final bool selected;
  final Color accent;
  final IconData? icon;
  final VoidCallback onTap;

  const _TabChip({required this.label, required this.selected, required this.accent, this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return ClickableCursor(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: selected ? LiveTvGuidePalette.cellFocused : LiveTvGuidePalette.surfaceElevated,
            borderRadius: const BorderRadius.all(Radius.circular(8)),
            border: Border.fromBorderSide(
              BorderSide(color: selected ? accent : LiveTvGuidePalette.borderSubtle, width: selected ? 1.5 : 1),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                AppIcon(icon!, size: 15, color: LiveTvGuidePalette.textPrimary),
                const SizedBox(width: 5),
              ],
              Text(
                label,
                style: TextStyle(
                  color: selected ? accent : LiveTvGuidePalette.textPrimary,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
