import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Native playback lifecycle event reported for one Multiview pane.
@immutable
class MultiviewPaneNativeEvent {
  final String paneId;
  final String type; // 'playing' | 'buffering' | 'error'
  final String? message;

  const MultiviewPaneNativeEvent({required this.paneId, required this.type, this.message});
}

/// Platform-neutral native bridge driving keyed hardware video surfaces for
/// Phase 4 Multiview:
/// - Windows: `com.plezy/multiview_mpv` (up to 4 keyed `MpvPlayer` child HWNDs)
/// - Android / Firestick: `com.plezy/multiview_exo` (up to 4 keyed `ExoPlayer` + `SurfaceView` panes)
abstract class LiveTvMultiviewBridge {
  bool get isSupported;

  Stream<MultiviewPaneNativeEvent> get events;

  Future<bool> createPane(String paneId);

  Future<void> openPane({required String paneId, required String url, Map<String, String>? headers});

  Future<void> setPaneRect({
    required String paneId,
    required int left,
    required int top,
    required int right,
    required int bottom,
    required double devicePixelRatio,
  });

  Future<void> setPaneVolume({required String paneId, required double volume, required bool muted});

  Future<void> disposePane(String paneId);

  Future<void> disposeAll();

  void dispose();
}

/// Default method/event-channel implementation backed by Windows `MultiviewPlugin`
/// and Android `MultiviewPlugin.kt`.
class PlatformMultiviewBridge implements LiveTvMultiviewBridge {
  static const String windowsChannelName = 'com.plezy/multiview_mpv';
  static const String androidChannelName = 'com.plezy/multiview_exo';

  final MethodChannel? _methodChannel;
  final EventChannel? _eventChannel;
  final StreamController<MultiviewPaneNativeEvent> _eventController =
      StreamController<MultiviewPaneNativeEvent>.broadcast();
  StreamSubscription<dynamic>? _eventSub;

  PlatformMultiviewBridge._(this._methodChannel, this._eventChannel) {
    if (_eventChannel != null) {
      _eventSub = _eventChannel.receiveBroadcastStream().listen(
        (raw) {
          if (raw is! Map) return;
          final paneId = raw['paneId']?.toString();
          final type = raw['type']?.toString();
          if (paneId == null || paneId.isEmpty || type == null || type.isEmpty) return;
          if (!_eventController.isClosed) {
            _eventController.add(
              MultiviewPaneNativeEvent(paneId: paneId, type: type, message: raw['message']?.toString()),
            );
          }
        },
        onError: (Object _) {
          // Ignore missing-plugin errors on platforms without native multiview.
        },
      );
    }
  }

  factory PlatformMultiviewBridge.forCurrentPlatform() {
    if (!kIsWeb && Platform.isWindows) {
      return PlatformMultiviewBridge._(
        const MethodChannel(windowsChannelName),
        const EventChannel('$windowsChannelName/events'),
      );
    }
    if (!kIsWeb && Platform.isAndroid) {
      return PlatformMultiviewBridge._(
        const MethodChannel(androidChannelName),
        const EventChannel('$androidChannelName/events'),
      );
    }
    return PlatformMultiviewBridge._(null, null);
  }

  @override
  bool get isSupported => _methodChannel != null;

  @override
  Stream<MultiviewPaneNativeEvent> get events => _eventController.stream;

  @override
  Future<bool> createPane(String paneId) async {
    final ch = _methodChannel;
    if (ch == null) return false;
    final ok = await ch.invokeMethod<bool>('createPane', {'paneId': paneId});
    return ok ?? false;
  }

  @override
  Future<void> openPane({required String paneId, required String url, Map<String, String>? headers}) async {
    final ch = _methodChannel;
    if (ch == null) return;
    await ch.invokeMethod<void>('openPane', {
      'paneId': paneId,
      'url': url,
      if (headers != null && headers.isNotEmpty) 'headers': headers,
    });
  }

  @override
  Future<void> setPaneRect({
    required String paneId,
    required int left,
    required int top,
    required int right,
    required int bottom,
    required double devicePixelRatio,
  }) async {
    final ch = _methodChannel;
    if (ch == null) return;
    await ch.invokeMethod<void>('setPaneRect', {
      'paneId': paneId,
      'left': left,
      'top': top,
      'right': right,
      'bottom': bottom,
      'devicePixelRatio': devicePixelRatio,
    });
  }

  @override
  Future<void> setPaneVolume({required String paneId, required double volume, required bool muted}) async {
    final ch = _methodChannel;
    if (ch == null) return;
    await ch.invokeMethod<void>('setPaneVolume', {
      'paneId': paneId,
      'volume': volume.clamp(0.0, 100.0),
      'muted': muted,
    });
  }

  @override
  Future<void> disposePane(String paneId) async {
    final ch = _methodChannel;
    if (ch == null) return;
    try {
      await ch.invokeMethod<void>('disposePane', {'paneId': paneId});
    } catch (_) {}
  }

  @override
  Future<void> disposeAll() async {
    final ch = _methodChannel;
    if (ch == null) return;
    try {
      await ch.invokeMethod<void>('disposeAll');
    } catch (_) {}
  }

  @override
  void dispose() {
    unawaited(_eventSub?.cancel());
    _eventSub = null;
    if (!_eventController.isClosed) {
      unawaited(_eventController.close());
    }
  }
}
