import '../../../../i18n/strings.g.dart';
import '../../../../models/livetv_guide/live_tv_guide_models.dart';

/// Localized display label for a [LiveTvChannelSortOrder] preset.
String liveTvChannelSortLabel(LiveTvChannelSortOrder order) => switch (order) {
  LiveTvChannelSortOrder.custom => t.liveTvGuide.sortCustom,
  LiveTvChannelSortOrder.number => t.liveTvGuide.sortNumber,
  LiveTvChannelSortOrder.nameAsc => t.liveTvGuide.sortNameAsc,
  LiveTvChannelSortOrder.nameDesc => t.liveTvGuide.sortNameDesc,
  LiveTvChannelSortOrder.recent => t.liveTvGuide.sortRecent,
};
