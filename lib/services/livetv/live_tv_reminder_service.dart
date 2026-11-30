import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../models/livetv_channel.dart';
import '../../models/livetv_guide/live_tv_guide_models.dart';
import '../../models/livetv_program.dart';
import 'live_tv_history_store.dart';

/// Active alert banner surfaced by [LiveTvReminderService] when a scheduled
/// program is about to begin or counting down to auto-switch.
@immutable
class LiveTvActiveReminderAlert {
  final LiveTvProgramReminder reminder;

  /// Remaining seconds before [LiveTvProgramReminder.beginsAt] triggers an
  /// automatic channel switch, or null for non-auto-switch reminders.
  final int? autoSwitchCountdownSeconds;

  const LiveTvActiveReminderAlert({required this.reminder, this.autoSwitchCountdownSeconds});

  bool get isAutoSwitchCountdown => autoSwitchCountdownSeconds != null;
}

/// Manages local EPG program reminders and auto-switch countdowns.
///
/// Runs a single lightweight periodic ticker only while at least one reminder
/// is scheduled, so idle Live TV sessions incur zero background timer overhead.
class LiveTvReminderService extends ChangeNotifier {
  /// Standard reminder lead time before a program begins.
  static const int reminderLeadSeconds = 60;

  /// Auto-switch cancel countdown window immediately before program start.
  static const int autoSwitchCountdownWindowSeconds = 10;

  /// Grace period past start before pruning un-triggered reminders.
  static const int expiredPruneGraceSeconds = 300;

  final LiveTvHistoryStore? _historyStore;
  final DateTime Function() _now;
  final ValueChanged<LiveTvProgramReminder>? onAutoSwitch;

  final List<LiveTvProgramReminder> _reminders = [];
  LiveTvActiveReminderAlert? _activeAlert;
  Timer? _ticker;
  bool _disposed = false;

  LiveTvReminderService({LiveTvHistoryStore? historyStore, DateTime Function()? now, this.onAutoSwitch})
    : _historyStore = historyStore,
      _now = now ?? DateTime.now {
    if (historyStore != null) {
      _reminders.addAll(historyStore.reminders);
      _pruneExpired(persist: false);
      _syncTicker();
    }
  }

  List<LiveTvProgramReminder> get reminders => List<LiveTvProgramReminder>.unmodifiable(_reminders);

  LiveTvActiveReminderAlert? get activeAlert => _activeAlert;

  /// Lookup an active reminder matching [channel] and [program], or null.
  LiveTvProgramReminder? reminderFor(LiveTvChannel channel, LiveTvProgram? program) {
    if (program == null || program.beginsAt == null) return null;
    final id = LiveTvProgramReminder.keyFor(liveTvChannelScopeKey(channel), program.beginsAt!, program.displayTitle);
    for (final r in _reminders) {
      if (r.id == id) return r;
    }
    return null;
  }

  bool hasReminder(LiveTvChannel channel, LiveTvProgram? program) => reminderFor(channel, program) != null;

  /// Schedule or update a reminder for [program] on [channel].
  Future<LiveTvProgramReminder?> scheduleReminder({
    required LiveTvChannel channel,
    required LiveTvProgram program,
    bool autoSwitch = false,
  }) async {
    if (_disposed || program.beginsAt == null) return null;
    final scopeKey = liveTvChannelScopeKey(channel);
    final id = LiveTvProgramReminder.keyFor(scopeKey, program.beginsAt!, program.displayTitle);
    final reminder = LiveTvProgramReminder(
      id: id,
      channelScopeKey: scopeKey,
      channelName: channel.displayName,
      channelNumber: channel.number,
      programTitle: program.displayTitle,
      beginsAt: program.beginsAt!,
      endsAt: program.endsAt,
      autoSwitch: autoSwitch,
    );

    _reminders.removeWhere((r) => r.id == id);
    _reminders.add(reminder);
    _reminders.sort((a, b) => a.beginsAt.compareTo(b.beginsAt));
    await _persist();
    _syncTicker();
    evaluateNow();
    notifyListeners();
    return reminder;
  }

  /// Cancel an existing reminder by [reminderId].
  Future<void> cancelReminder(String reminderId) async {
    if (_disposed) return;
    final removedCount = _reminders.length;
    _reminders.removeWhere((r) => r.id == reminderId);
    final clearedAlert = _activeAlert?.reminder.id == reminderId;
    if (clearedAlert) {
      _activeAlert = null;
    }
    if (_reminders.length != removedCount || clearedAlert) {
      await _persist();
      _syncTicker();
      notifyListeners();
    }
  }

  /// Dismiss the currently displayed reminder banner and remove its alarm.
  Future<void> dismissActiveAlert() async {
    final current = _activeAlert;
    if (current == null) return;
    await cancelReminder(current.reminder.id);
  }

  /// Re-evaluate due reminders against [_now]. Exposed for deterministic tests.
  void evaluateNow() {
    if (_disposed) return;
    final nowEpoch = _now().millisecondsSinceEpoch ~/ 1000;
    final pruned = _pruneExpired(persist: true);

    LiveTvActiveReminderAlert? nextAlert;
    LiveTvProgramReminder? dueAutoSwitch;

    for (final reminder in List<LiveTvProgramReminder>.of(_reminders)) {
      final secondsRemaining = reminder.beginsAt - nowEpoch;
      if (reminder.autoSwitch) {
        if (secondsRemaining <= 0) {
          dueAutoSwitch = reminder;
          break;
        }
        if (secondsRemaining <= autoSwitchCountdownWindowSeconds) {
          nextAlert = LiveTvActiveReminderAlert(
            reminder: reminder,
            autoSwitchCountdownSeconds: secondsRemaining.clamp(1, autoSwitchCountdownWindowSeconds),
          );
          break;
        }
      } else {
        if (secondsRemaining <= reminderLeadSeconds && secondsRemaining >= -120) {
          nextAlert = LiveTvActiveReminderAlert(reminder: reminder);
          break;
        }
      }
    }

    if (dueAutoSwitch != null) {
      final triggered = dueAutoSwitch;
      _reminders.removeWhere((r) => r.id == triggered.id);
      if (_activeAlert?.reminder.id == triggered.id) {
        _activeAlert = null;
      }
      unawaited(_persist());
      _syncTicker();
      notifyListeners();
      onAutoSwitch?.call(triggered);
      return;
    }

    final changed =
        pruned ||
        _activeAlert?.reminder.id != nextAlert?.reminder.id ||
        _activeAlert?.autoSwitchCountdownSeconds != nextAlert?.autoSwitchCountdownSeconds;
    _activeAlert = nextAlert;
    if (changed) {
      notifyListeners();
    }
  }

  bool _pruneExpired({required bool persist}) {
    final nowEpoch = _now().millisecondsSinceEpoch ~/ 1000;
    final before = _reminders.length;
    _reminders.removeWhere((r) => nowEpoch > r.beginsAt + expiredPruneGraceSeconds);
    if (_activeAlert != null && !_reminders.any((r) => r.id == _activeAlert!.reminder.id)) {
      _activeAlert = null;
    }
    final changed = _reminders.length != before;
    if (changed && persist) {
      unawaited(_persist());
      _syncTicker();
    }
    return changed;
  }

  void _syncTicker() {
    if (_disposed || _reminders.isEmpty) {
      _ticker?.cancel();
      _ticker = null;
      return;
    }
    _ticker ??= Timer.periodic(const Duration(seconds: 1), (_) => evaluateNow());
  }

  Future<void> _persist() async {
    final store = _historyStore;
    if (store == null) return;
    await store.setReminders(_reminders);
  }

  @override
  void dispose() {
    _disposed = true;
    _ticker?.cancel();
    _ticker = null;
    super.dispose();
  }
}
