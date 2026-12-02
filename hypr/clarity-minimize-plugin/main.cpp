// clarity-minimize — make the CSD/XDG minimize request actually minimize.
//
// Hyprland 0.57.x receives xdg_toplevel.set_minimized (GTK and Electron apps
// send it; verified with WAYLAND_DEBUG) but only flags the state and drops it.
// This plugin hooks the CXDGToplevelResource constructor and replaces the
// set_minimized callback, parking the window on the special workspace that the
// Clarity shell and hyprbars already use (special:minimized). The dock's
// restore chips then pick the window up as usual.
#define WLR_USE_UNSTABLE

#include <hyprland/src/Compositor.hpp>
#include <hyprland/src/plugins/PluginAPI.hpp>

#include "globals.hpp"

#include <format>
#include <stdexcept>

static void hkCXDGToplevelResConstructor(CXDGToplevelResource* thisptr, SP<CXdgToplevel> resource, SP<CXDGSurfaceResource> owner) {
    (*(origCXDGToplevelResConstructor)g_pCXDGToplevelResConstructor->m_original)(thisptr, resource, owner);

    resource->setSetMinimized([thisptr](CXdgToplevel* t) {
        // Keep Hyprland's own bookkeeping (taskbars listen to stateChanged).
        thisptr->m_state.requestsMinimize = true;
        thisptr->m_events.stateChanged.emit();
        thisptr->m_state.requestsMinimize.reset();

        if (auto window = thisptr->m_window.lock()) {
            HyprlandAPI::invokeHyprctlCommand("dispatch",
                std::format("hl.dsp.window.move({{window=\"address:0x{:x}\", workspace=\"special:minimized\", follow=false}})",
                            (uintptr_t)window.get()));
        }
    });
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

    const auto FNS = HyprlandAPI::findFunctionsByName(PHANDLE, "CXDGToplevelResource");
    for (const auto& fn : FNS) {
        if (!fn.demangled.contains("CXDGToplevelResource::CXDGToplevelResource"))
            continue;
        g_pCXDGToplevelResConstructor = HyprlandAPI::createFunctionHook(PHANDLE, fn.address, (void*)::hkCXDGToplevelResConstructor);
        break;
    }

    if (!g_pCXDGToplevelResConstructor) {
        HyprlandAPI::addNotification(PHANDLE,
            "[clarity-minimize] CXDGToplevelResource constructor not found",
            CHyprColor{1.0, 0.2, 0.2, 1.0}, 5000);
        throw std::runtime_error("[clarity-minimize] Hook target not found");
    }

    g_pCXDGToplevelResConstructor->hook();

    HyprlandAPI::addNotification(PHANDLE,
        "[clarity-minimize] Loaded: XDG minimize now parks windows on special:minimized",
        CHyprColor{0.2, 1.0, 0.2, 1.0}, 3500);

    return {"clarity-minimize", "Make the CSD minimize request park the window on special:minimized", "xthintain", "0.1"};
}

APICALL EXPORT void PLUGIN_EXIT() {
    ;
}
