#ifndef MULTIVIEW_PLUGIN_H_
#define MULTIVIEW_PLUGIN_H_

#include <flutter/encodable_value.h>
#include <flutter/event_channel.h>
#include <flutter/event_stream_handler_functions.h>
#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>
#include <flutter/standard_method_codec.h>

#include <atomic>
#include <cstdint>
#include <functional>
#include <memory>
#include <mutex>
#include <optional>
#include <queue>
#include <string>
#include <unordered_map>

#include "mpv_player.h"

void MultiviewPluginRegisterWithRegistrar(FlutterDesktopPluginRegistrarRef registrar);

namespace mpv {

/// Manages up to 4 keyed [MpvPlayer] child HWNDs inside the Flutter view for
/// Phase 4 Live TV Multiview, each with independent geometry, stream open,
/// volume/mute state, and per-pane error isolation.
class MultiviewPlugin : public flutter::Plugin {
 public:
  static void RegisterWithRegistrar(
      flutter::PluginRegistrarWindows* registrar, const std::string& channel_name = "com.plezy/multiview_mpv");

  explicit MultiviewPlugin(
      flutter::PluginRegistrarWindows* registrar, const std::string& channel_name = "com.plezy/multiview_mpv");
  virtual ~MultiviewPlugin();

 private:
  struct PendingPaneRect {
    RECT rect;
    double device_pixel_ratio;
  };

  struct PaneEntry {
    uint64_t generation = 0;
    std::unique_ptr<MpvPlayer> player;
  };

  void HandleMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& method_call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  void EnsureWindowProcRegistered();
  void PostToPlatformThread(std::function<void()> task);
  void DrainPlatformTasks();
  void EmitPaneEvent(const std::string& pane_id, uint64_t generation, const std::string& type,
                     const std::string& message = "");
  void DisposeAllPanes();

  HWND GetWindow();
  HWND GetChildWindow();

  flutter::PluginRegistrarWindows* registrar_;
  DWORD platform_thread_id_;
  HWND flutter_window_ = nullptr;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> method_channel_;
  std::unique_ptr<flutter::EventChannel<flutter::EncodableValue>> event_channel_;
  std::unique_ptr<flutter::EventSink<flutter::EncodableValue>> event_sink_;

  std::unordered_map<std::string, PaneEntry> panes_;
  std::unordered_map<std::string, PendingPaneRect> pending_rects_;
  std::atomic<uint64_t> next_generation_{0};

  std::optional<int32_t> proc_id_;
  std::mutex platform_tasks_mutex_;
  std::queue<std::function<void()>> platform_tasks_;
  bool wakeup_posted_ = false;
};

}  // namespace mpv

#endif  // MULTIVIEW_PLUGIN_H_
