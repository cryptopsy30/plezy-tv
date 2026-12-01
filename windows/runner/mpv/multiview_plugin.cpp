#include "multiview_plugin.h"

#include <cmath>
#include <vector>

void MultiviewPluginRegisterWithRegistrar(FlutterDesktopPluginRegistrarRef registrar) {
  mpv::MultiviewPlugin::RegisterWithRegistrar(
      flutter::PluginRegistrarManager::GetInstance()->GetRegistrar<flutter::PluginRegistrarWindows>(registrar));
}

namespace mpv {

namespace {
// Distinct WM_APP wakeup id (0x04D0 = video plugin, 0x04D1 = audio plugin).
constexpr UINT kMultiviewPlatformTaskMessage = WM_APP + 0x04D2;
constexpr size_t kMaxMultiviewPanes = 4;

std::optional<std::string> GetStringArg(const flutter::EncodableMap& map, const char* key) {
  const auto it = map.find(flutter::EncodableValue(key));
  if (it == map.end() || !std::holds_alternative<std::string>(it->second)) return std::nullopt;
  return std::get<std::string>(it->second);
}

std::optional<int64_t> GetIntArg(const flutter::EncodableMap& map, const char* key) {
  const auto it = map.find(flutter::EncodableValue(key));
  if (it == map.end()) return std::nullopt;
  if (std::holds_alternative<int32_t>(it->second)) return static_cast<int64_t>(std::get<int32_t>(it->second));
  if (std::holds_alternative<int64_t>(it->second)) return std::get<int64_t>(it->second);
  if (std::holds_alternative<double>(it->second)) return static_cast<int64_t>(std::llround(std::get<double>(it->second)));
  return std::nullopt;
}

std::optional<double> GetDoubleArg(const flutter::EncodableMap& map, const char* key) {
  const auto it = map.find(flutter::EncodableValue(key));
  if (it == map.end()) return std::nullopt;
  if (std::holds_alternative<double>(it->second)) return std::get<double>(it->second);
  if (std::holds_alternative<int32_t>(it->second)) return static_cast<double>(std::get<int32_t>(it->second));
  if (std::holds_alternative<int64_t>(it->second)) return static_cast<double>(std::get<int64_t>(it->second));
  return std::nullopt;
}

std::optional<bool> GetBoolArg(const flutter::EncodableMap& map, const char* key) {
  const auto it = map.find(flutter::EncodableValue(key));
  if (it == map.end() || !std::holds_alternative<bool>(it->second)) return std::nullopt;
  return std::get<bool>(it->second);
}
}  // namespace

void MultiviewPlugin::RegisterWithRegistrar(
    flutter::PluginRegistrarWindows* registrar, const std::string& channel_name) {
  auto plugin = std::make_unique<MultiviewPlugin>(registrar, channel_name);
  registrar->AddPlugin(std::move(plugin));
}

MultiviewPlugin::MultiviewPlugin(flutter::PluginRegistrarWindows* registrar, const std::string& channel_name)
    : registrar_(registrar), platform_thread_id_(::GetCurrentThreadId()) {
  method_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      registrar->messenger(), channel_name, &flutter::StandardMethodCodec::GetInstance());

  method_channel_->SetMethodCallHandler(
      [this](const auto& call, auto result) { HandleMethodCall(call, std::move(result)); });

  event_channel_ = std::make_unique<flutter::EventChannel<flutter::EncodableValue>>(
      registrar->messenger(), channel_name + "/events", &flutter::StandardMethodCodec::GetInstance());

  auto handler = std::make_unique<flutter::StreamHandlerFunctions<flutter::EncodableValue>>(
      [this](
          const flutter::EncodableValue* /*arguments*/,
          std::unique_ptr<flutter::EventSink<flutter::EncodableValue>>&& events)
          -> std::unique_ptr<flutter::StreamHandlerError<flutter::EncodableValue>> {
        event_sink_ = std::move(events);
        return nullptr;
      },
      [this](const flutter::EncodableValue* /*arguments*/)
          -> std::unique_ptr<flutter::StreamHandlerError<flutter::EncodableValue>> {
        event_sink_ = nullptr;
        return nullptr;
      });

  event_channel_->SetStreamHandler(std::move(handler));
}

MultiviewPlugin::~MultiviewPlugin() {
  DisposeAllPanes();
  DrainPlatformTasks();
  if (proc_id_) {
    registrar_->UnregisterTopLevelWindowProcDelegate(proc_id_.value());
    proc_id_ = std::nullopt;
  }
}

HWND MultiviewPlugin::GetChildWindow() { return registrar_->GetView()->GetNativeWindow(); }

HWND MultiviewPlugin::GetWindow() { return ::GetAncestor(GetChildWindow(), GA_ROOT); }

void MultiviewPlugin::EnsureWindowProcRegistered() {
  if (proc_id_) return;
  flutter_window_ = GetWindow();
  proc_id_ = registrar_->RegisterTopLevelWindowProcDelegate(
      [this](HWND /*hwnd*/, UINT message, WPARAM /*wparam*/, LPARAM /*lparam*/) -> std::optional<LRESULT> {
        if (message == kMultiviewPlatformTaskMessage) {
          DrainPlatformTasks();
          return 0;
        }
        return std::nullopt;
      });
}

void MultiviewPlugin::PostToPlatformThread(std::function<void()> task) {
  if (::GetCurrentThreadId() == platform_thread_id_) {
    task();
    return;
  }
  bool post_wakeup = false;
  {
    std::lock_guard<std::mutex> lock(platform_tasks_mutex_);
    platform_tasks_.push(std::move(task));
    if (!wakeup_posted_ && flutter_window_) {
      wakeup_posted_ = true;
      post_wakeup = true;
    }
  }
  if (post_wakeup) {
    ::PostMessage(flutter_window_, kMultiviewPlatformTaskMessage, 0, 0);
  }
}

void MultiviewPlugin::DrainPlatformTasks() {
  std::queue<std::function<void()>> tasks;
  {
    std::lock_guard<std::mutex> lock(platform_tasks_mutex_);
    std::swap(tasks, platform_tasks_);
    wakeup_posted_ = false;
  }
  while (!tasks.empty()) {
    auto fn = std::move(tasks.front());
    tasks.pop();
    if (fn) fn();
  }
}

void MultiviewPlugin::EmitPaneEvent(
    const std::string& pane_id, uint64_t generation, const std::string& type, const std::string& message) {
  PostToPlatformThread([this, pane_id, generation, type, message]() {
    const auto it = panes_.find(pane_id);
    if (it == panes_.end() || it->second.generation != generation || !event_sink_) return;
    flutter::EncodableMap payload;
    payload[flutter::EncodableValue("paneId")] = flutter::EncodableValue(pane_id);
    payload[flutter::EncodableValue("type")] = flutter::EncodableValue(type);
    if (!message.empty()) {
      payload[flutter::EncodableValue("message")] = flutter::EncodableValue(message);
    }
    event_sink_->Success(flutter::EncodableValue(payload));
  });
}

void MultiviewPlugin::DisposeAllPanes() {
  for (auto& kv : panes_) {
    if (kv.second.player) {
      kv.second.player->Dispose();
      kv.second.player.reset();
    }
  }
  panes_.clear();
  pending_rects_.clear();
}

void MultiviewPlugin::HandleMethodCall(
    const flutter::MethodCall<flutter::EncodableValue>& method_call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const std::string& method = method_call.method_name();

  if (method == "disposeAll") {
    DisposeAllPanes();
    result->Success();
    return;
  }

  const auto* raw_args = method_call.arguments();
  if (!raw_args || !std::holds_alternative<flutter::EncodableMap>(*raw_args)) {
    result->Error("INVALID_ARGS", "Expected map argument");
    return;
  }
  const auto& map = std::get<flutter::EncodableMap>(*raw_args);
  const auto pane_id = GetStringArg(map, "paneId");
  if (!pane_id || pane_id->empty()) {
    result->Error("INVALID_ARGS", "Missing 'paneId'");
    return;
  }

  if (method == "createPane") {
    EnsureWindowProcRegistered();

    auto existing = panes_.find(*pane_id);
    if (existing != panes_.end() && existing->second.player && existing->second.player->IsInitialized()) {
      result->Success(flutter::EncodableValue(true));
      return;
    }

    if (panes_.size() >= kMaxMultiviewPanes && existing == panes_.end()) {
      result->Error("PANE_LIMIT", "Maximum 4 multiview panes reached");
      return;
    }

    if (existing != panes_.end() && existing->second.player) {
      existing->second.player->Dispose();
      panes_.erase(existing);
    }

    HWND view = GetChildWindow();
    auto player = std::make_unique<MpvPlayer>(/*audio_only=*/false);
    if (!player->Initialize(view)) {
      result->Error("INIT_FAILED", "Failed to initialize multiview MPV pane");
      return;
    }

    const uint64_t generation = next_generation_.fetch_add(1, std::memory_order_acq_rel) + 1;
    const std::string captured_id = *pane_id;
    player->SetEventCallback([this, captured_id, generation](const flutter::EncodableValue& event) {
      const auto* env = std::get_if<flutter::EncodableMap>(&event);
      if (!env) return;
      const auto name_it = env->find(flutter::EncodableValue("name"));
      if (name_it == env->end() || !std::holds_alternative<std::string>(name_it->second)) return;
      const auto& name = std::get<std::string>(name_it->second);
      if (name == "playback-restart") {
        EmitPaneEvent(captured_id, generation, "playing");
      } else if (name == "end-file") {
        const auto data_it = env->find(flutter::EncodableValue("data"));
        if (data_it != env->end() && std::holds_alternative<flutter::EncodableMap>(data_it->second)) {
          const auto& data = std::get<flutter::EncodableMap>(data_it->second);
          const auto reason_it = data.find(flutter::EncodableValue("reason"));
          const bool is_error_reason =
              reason_it != data.end() &&
              ((std::holds_alternative<int32_t>(reason_it->second) &&
                std::get<int32_t>(reason_it->second) == MPV_END_FILE_REASON_ERROR) ||
               (std::holds_alternative<std::string>(reason_it->second) &&
                std::get<std::string>(reason_it->second) == "error"));
          if (is_error_reason) {
            std::string detail = "mpv error";
            const auto msg_it = data.find(flutter::EncodableValue("message"));
            if (msg_it != data.end() && std::holds_alternative<std::string>(msg_it->second) &&
                !std::get<std::string>(msg_it->second).empty()) {
              detail = "mpv: " + std::get<std::string>(msg_it->second);
            }
            EmitPaneEvent(captured_id, generation, "error", detail);
          }
        }
      }
    });

    // Safe live defaults: muted initially until focus-follows-audio selects this pane.
    player->SetProperty("hwdec", "auto-safe");
    player->SetProperty("force-seekable", "no");
    player->SetProperty("volume-max", "300");
    player->SetProperty("mute", "yes");
    player->SetVisible(false);

    const auto pending_it = pending_rects_.find(*pane_id);
    if (pending_it != pending_rects_.end()) {
      player->SetRect(pending_it->second.rect, pending_it->second.device_pixel_ratio);
    }

    PaneEntry entry;
    entry.generation = generation;
    entry.player = std::move(player);
    panes_[*pane_id] = std::move(entry);
    result->Success(flutter::EncodableValue(true));
  } else if (method == "openPane") {
    const auto it = panes_.find(*pane_id);
    if (it == panes_.end() || !it->second.player || !it->second.player->IsInitialized()) {
      result->Error("NOT_INITIALIZED", "Multiview pane not initialized");
      return;
    }
    const auto url = GetStringArg(map, "url");
    if (!url || url->empty()) {
      result->Error("INVALID_ARGS", "Missing 'url'");
      return;
    }

    it->second.player->Command({"change-list", "http-header-fields", "clr", ""});
    const auto headers_it = map.find(flutter::EncodableValue("headers"));
    if (headers_it != map.end() && std::holds_alternative<flutter::EncodableMap>(headers_it->second)) {
      for (const auto& kv : std::get<flutter::EncodableMap>(headers_it->second)) {
        if (std::holds_alternative<std::string>(kv.first) && std::holds_alternative<std::string>(kv.second)) {
          it->second.player->Command({"change-list", "http-header-fields", "append",
                                      std::get<std::string>(kv.first) + ": " + std::get<std::string>(kv.second)});
        }
      }
    }

    it->second.player->SetProperty("force-seekable", "no");
    it->second.player->SetVisible(true);
    it->second.player->Command({"loadfile", *url, "replace"});
    result->Success();
  } else if (method == "setPaneRect") {
    const auto left = GetIntArg(map, "left");
    const auto top = GetIntArg(map, "top");
    const auto right = GetIntArg(map, "right");
    const auto bottom = GetIntArg(map, "bottom");
    const double dpr = GetDoubleArg(map, "devicePixelRatio").value_or(1.0);
    if (!left || !top || !right || !bottom) {
      result->Error("INVALID_ARGS", "Missing rect bounds");
      return;
    }

    RECT rect{
        static_cast<LONG>(*left),
        static_cast<LONG>(*top),
        static_cast<LONG>(*right),
        static_cast<LONG>(*bottom),
    };
    pending_rects_[*pane_id] = PendingPaneRect{rect, dpr};

    const auto it = panes_.find(*pane_id);
    if (it != panes_.end() && it->second.player && it->second.player->IsInitialized()) {
      it->second.player->SetRect(rect, dpr);
    }
    result->Success();
  } else if (method == "setPaneVolume") {
    const auto it = panes_.find(*pane_id);
    if (it == panes_.end() || !it->second.player || !it->second.player->IsInitialized()) {
      result->Success();
      return;
    }
    const double volume = GetDoubleArg(map, "volume").value_or(100.0);
    const bool muted = GetBoolArg(map, "muted").value_or(false);
    it->second.player->SetProperty("mute", muted ? "yes" : "no");
    it->second.player->SetProperty("volume", std::to_string(static_cast<int>(std::lround(volume))));
    result->Success();
  } else if (method == "disposePane") {
    pending_rects_.erase(*pane_id);
    const auto it = panes_.find(*pane_id);
    if (it != panes_.end()) {
      if (it->second.player) {
        it->second.player->Dispose();
      }
      panes_.erase(it);
    }
    result->Success();
  } else {
    result->NotImplemented();
  }
}

}  // namespace mpv
