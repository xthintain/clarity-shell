// clarity-minimize — make the CSD/XDG minimize request actually minimize.
//
// Hyprland 0.57.x receives xdg_toplevel.set_minimized and forwards it through
// IWindowBackend::m_events.stateRequest (SBackendStateRequest::minimized),
// while CWindow::onUpdateState ignores the minimized field.
//
// This plugin subscribes to Event::bus()->m_events.window.open (and attaches
// to already-open windows at PLUGIN_INIT) using plugin-owned
// CHyprSignalListener handles and weak PHLWINDOWREF captures. On PLUGIN_EXIT
// every listener is explicitly cleared before dlclose so no plugin-owned
// callbacks or hooks ever remain inside Hyprland.
#define WLR_USE_UNSTABLE

#include <hyprland/src/Compositor.hpp>
#include <hyprland/src/desktop/state/WindowState.hpp>
#include <hyprland/src/desktop/view/window/Window.hpp>
#include <hyprland/src/event/EventBus.hpp>
#include <hyprland/src/plugins/PluginAPI.hpp>

#include "globals.hpp"

#include <cstdint>
#include <format>
#include <stdexcept>
#include <string>

static void pruneExpiredListeners() {
    std::erase_if(g_windowListeners, [](const auto& kv) {
        return kv.second.window.expired();
    });
}

static void attachWindow(PHLWINDOW window) {
    if (!Desktop::View::valid(window))
        return;

    pruneExpiredListeners();

    auto* key = window.get();
    if (g_windowListeners.contains(key))
        return;

    PHLWINDOWREF weakWin = window;
    auto listener = window->backend().m_events.stateRequest.listen(
        [weakWin](const Desktop::View::SBackendStateRequest& req) {
            if (!req.minimized.value_or(false))
                return;

            auto win = weakWin.lock();
            if (!Desktop::View::validMapped(win))
                return;

            if (win->m_workspace && win->m_workspace->addressableName() == "special:minimized")
                return;

            HyprlandAPI::invokeHyprctlCommand(
                "dispatch",
                std::format("hl.dsp.window.move({{window=\"address:0x{:x}\", workspace=\"special:minimized\", follow=false}})",
                            reinterpret_cast<uintptr_t>(win.get())));
        });

    g_windowListeners.emplace(key, SWindowMinimizeEntry{weakWin, std::move(listener)});
}

APICALL EXPORT std::string PLUGIN_API_VERSION() {
    return HYPRLAND_API_VERSION;
}

APICALL EXPORT PLUGIN_DESCRIPTION_INFO PLUGIN_INIT(HANDLE handle) {
    PHANDLE = handle;

    if (std::string(__hyprland_api_get_hash()) != std::string(__hyprland_api_get_client_hash())) {
        HyprlandAPI::addNotification(PHANDLE,
            "[clarity-minimize] Version mismatch (headers vs running Hyprland)",
            CHyprColor{1.0, 0.2, 0.2, 1.0}, 5000);
        throw std::runtime_error("[clarity-minimize] Version mismatch");
    }

    g_windowListeners.clear();

    g_pWindowOpenListener = Event::bus()->m_events.window.open.listen([](PHLWINDOW window) {
        attachWindow(window);
    });

    g_pWindowDestroyListener = Event::bus()->m_events.window.destroy.listen([](PHLWINDOWREF weakWin) {
        if (auto* raw = weakWin.get())
            g_windowListeners.erase(raw);
        pruneExpiredListeners();
    });

    if (auto& ws = Desktop::windowState()) {
        for (const auto& win : ws->windows()) {
            attachWindow(win);
        }
    }

    HyprlandAPI::addNotification(PHANDLE,
        "[clarity-minimize] Loaded: XDG minimize now parks windows on special:minimized",
        CHyprColor{0.2, 1.0, 0.2, 1.0}, 3500);

    return {"clarity-minimize", "Make the CSD minimize request park the window on special:minimized", "xthintain", "0.2"};
}

APICALL EXPORT void PLUGIN_EXIT() {
    g_pWindowOpenListener.reset();
    g_pWindowDestroyListener.reset();
    g_windowListeners.clear();
}
