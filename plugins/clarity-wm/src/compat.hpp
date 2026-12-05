#pragma once
// compat.hpp — Single Hyprland API compatibility & C++23 concept adapter layer.
//
// Isolates upstream Hyprland internal headers and signatures so future Hyprland
// refactors only need adjustments in this file instead of across WM modules.
#define WLR_USE_UNSTABLE

#include <hyprland/src/Compositor.hpp>
#include <hyprland/src/SharedDefs.hpp>
#include <hyprland/src/desktop/state/FocusState.hpp>
#include <hyprland/src/desktop/state/WindowState.hpp>
#include <hyprland/src/desktop/view/window/Window.hpp>
#include <hyprland/src/desktop/view/window/WindowBackend.hpp>
#include <hyprland/src/desktop/view/window/WindowFullscreenPolicy.hpp>
#include <hyprland/src/desktop/view/window/WindowMetadata.hpp>
#include <hyprland/src/desktop/view/window/WindowPresentation.hpp>
#include <hyprland/src/devices/IPointer.hpp>
#include <hyprland/src/event/EventBus.hpp>
#include <hyprland/src/ipc/s1/S1.hpp>
#include <hyprland/src/ipc/s2/S2.hpp>
#include <hyprland/src/layout/LayoutManager.hpp>
#include <hyprland/src/layout/supplementary/DragController.hpp>
#include <hyprland/src/layout/target/Target.hpp>
#include <hyprland/src/managers/fullscreen/FullscreenController.hpp>
#include <hyprland/src/managers/input/InputManager.hpp>
#include <hyprland/src/output/Monitor.hpp>
#include <hyprland/src/plugins/HookSystem.hpp>
#include <hyprland/src/plugins/PluginAPI.hpp>
#include <hyprland/protocols/xdg-shell.hpp>
#include <hyprland/src/protocols/WaylandProtocol.hpp>
#include <hyprland/src/protocols/types/SurfaceRole.hpp>
// Expose CXDGToplevelResource::m_resource so clarity-wm can advertise
// XDG_TOPLEVEL_WM_CAPABILITIES_MINIMIZE over xdg_shell v5+ (vanilla Hyprland
// only sends MAXIMIZE + FULLSCREEN, causing Chrome/Electron/GTK4 to hide "–").
#define private public
#include <hyprland/src/protocols/XDGShell.hpp>
#undef private
#include <hyprland/src/protocols/core/Compositor.hpp>
#include <hyprland/src/render/Context.hpp>
#include <hyprland/src/render/Renderer.hpp>
#include <hyprland/src/render/Texture.hpp>
#include <hyprland/src/render/WindowRenderPresentation.hpp>
#include <hyprland/src/render/decorations/DecorationPositioner.hpp>
#include <hyprland/src/render/decorations/IHyprWindowDecoration.hpp>
#include <hyprland/src/render/pass/BorderPassElement.hpp>
#include <hyprland/src/render/pass/RectPassElement.hpp>
#include <hyprland/src/render/pass/TexPassElement.hpp>
#include <hyprland/src/workspace/HLWorkspace.hpp>
#include <hyprland/src/xwayland/XWayland.hpp>

#include <concepts>
#include <cstdint>
#include <format>
#include <optional>
#include <string>

namespace Clarity::Compat {

    inline bool validWindow(const PHLWINDOW& win) {
        return Desktop::View::valid(win);
    }

    inline bool validMappedWindow(const PHLWINDOW& win) {
        return Desktop::View::validMapped(win);
    }

    inline std::string windowClass(const PHLWINDOW& win) {
        if (!validWindow(win))
            return {};
        return win->metadata().appID();
    }

    inline std::string windowTitle(const PHLWINDOW& win) {
        if (!validWindow(win))
            return {};
        return win->metadata().title();
    }

    inline std::string windowAddrHex(const PHLWINDOW& win) {
        return std::format("0x{:x}", reinterpret_cast<uintptr_t>(win.get()));
    }

    inline int64_t workspaceNumericId(const PHLWORKSPACE& ws) {
        if (!ws)
            return 0;
        if (ws->type() == Workspace::eWorkspaceType::SPECIAL)
            return 0;
        auto num = ws->numberedID();
        return num.has_value() ? static_cast<int64_t>(*num) : 0;
    }

    inline PHLMONITOR windowMonitor(const PHLWINDOW& win) {
        if (win) {
            if (auto mon = win->m_monitor.lock())
                return mon;
        }
        if (auto fs = Desktop::focusState())
            return fs->monitor();
        return nullptr;
    }

    inline CBox monitorWorkArea(const PHLMONITOR& mon) {
        if (!mon)
            return CBox{0, 0, 1280, 720};
        return mon->logicalBoxMinusReserved();
    }

    inline CBox windowGoalBox(const PHLWINDOW& win) {
        if (!win)
            return {};
        if (auto target = win->layoutTarget())
            return target->position();
        return win->getWindowMainSurfaceBox();
    }

    inline void setFloatingGeometry(const PHLWINDOW& win, const CBox& box) {
        if (!win)
            return;
        if (auto target = win->layoutTarget()) {
            if (!target->floating())
                target->setFloating(true);
            if (g_layoutManager)
                g_layoutManager->setTargetGeom(box, target);
            else
                target->setPositionGlobal(box);
        }
    }

    // Hyprland 0.57's CWaylandBackend::setMaximized() is a no-op; sync XDG
    // toplevel maximized state directly so Wayland CSD □/❐ icons stay accurate
    // while keeping the window in normal resizable floating mode (fullscreen=0).
    inline void syncClientMaximized(const PHLWINDOW& win, bool maximized) {
        if (!win)
            return;
        win->backend().setMaximized(maximized);
        if (auto surf = win->backend().surface(); surf && surf->m_role &&
            surf->m_role->role() == SURFACE_ROLE_XDG_SHELL) {
            auto* xdgRole = static_cast<CXDGSurfaceRole*>(surf->m_role.get());
            if (auto xdgSurf = xdgRole->m_xdgSurface.lock()) {
                if (auto toplevel = xdgSurf->m_toplevel.lock(); toplevel && toplevel->good())
                    toplevel->setMaximized(maximized);
            }
        }
    }

    inline void damageWindowAndMonitor(const PHLWINDOW& win) {
        if (!g_pHyprRenderer || !win)
            return;
        g_pHyprRenderer->damageWindow(win, true);
        if (auto mon = win->m_monitor.lock())
            g_pHyprRenderer->damageMonitor(mon);
    }

    inline void damageBox(const CBox& box) {
        if (!g_pHyprRenderer || box.width <= 0 || box.height <= 0)
            return;
        g_pHyprRenderer->damageBox(box);
    }

    inline void postSocket2Event(const std::string& type, const std::string& data) {
        if (auto& s2 = IPC::Socket2::sock())
            s2->postEvent(IPC::Socket2::SEvent{type, data});
    }

    inline Vector2D mousePos() {
        if (g_pInputManager)
            return g_pInputManager->getMouseCoordsInternal();
        return {};
    }

    inline bool isWindowActive(const PHLWINDOW& win) {
        auto fs = Desktop::focusState();
        return fs && win && fs->isWindowActive(win);
    }

    inline PHLWINDOW activeWindow() {
        auto fs = Desktop::focusState();
        return fs ? fs->window() : nullptr;
    }

    inline void focusAndRaise(const PHLWINDOW& win) {
        if (!validMappedWindow(win))
            return;
        if (auto& wstate = Desktop::windowState())
            wstate->raise(win);
        if (auto fs = Desktop::focusState())
            fs->fullWindowFocus(win, Desktop::FOCUS_REASON_OTHER);
    }

    template <typename WinPtr>
    inline bool isWindowPinned(const WinPtr& win) {
        if (!validWindow(win))
            return false;
        if constexpr (requires(const WinPtr& w) { w->isPinned(); })
            return win->isPinned();
        else if constexpr (requires(const WinPtr& w) { w->pinned(); })
            return win->pinned();
        else if constexpr (requires(const WinPtr& w) { w->m_pinned; })
            return win->m_pinned;
        else
            return false;
    }

    inline int windowFullscreenModeInt(const PHLWINDOW& win) {
        if (!win)
            return 0;
        if (auto& fc = Fullscreen::controller()) {
            const auto modes = fc->getFullscreenModes(win);
            if (modes.internal == Fullscreen::FSMODE_FULLSCREEN)
                return 2;
            if (modes.internal == Fullscreen::FSMODE_MAXIMIZED)
                return 1;
        }
        return 0;
    }

    inline void unsetFullscreen(const PHLWINDOW& win) {
        if (!win)
            return;
        if (auto& fc = Fullscreen::controller(); fc && fc->isFullscreen(win))
            fc->setFullscreenMode(win, Fullscreen::FSMODE_NONE, Fullscreen::FSMODE_NONE);
    }

    // Advertise full desktop wm_capabilities (including MINIMIZE) to Wayland
    // xdg_shell v5+ clients so Chrome/Electron/Firefox/GTK4 render "– □ ×".
    inline void advertiseWmCapabilities(const PHLWINDOW& win) {
        if (!validWindow(win))
            return;
        auto surf = win->backend().surface();
        if (!surf || !surf->m_role || surf->m_role->role() != SURFACE_ROLE_XDG_SHELL)
            return;
        auto* xdgRole = static_cast<CXDGSurfaceRole*>(surf->m_role.get());
        auto  xdgSurf = xdgRole->m_xdgSurface.lock();
        if (!xdgSurf)
            return;
        auto tl = xdgSurf->m_toplevel.lock();
        if (!tl || !tl->good() || !tl->m_resource || !tl->m_resource->resource())
            return;
        if (tl->m_resource->version() < 5)
            return;

        wl_array caps;
        wl_array_init(&caps);
        auto push = [&caps](uint32_t cap) {
            if (auto* p = static_cast<uint32_t*>(wl_array_add(&caps, sizeof(uint32_t))))
                *p = cap;
        };
        push(XDG_TOPLEVEL_WM_CAPABILITIES_WINDOW_MENU);
        push(XDG_TOPLEVEL_WM_CAPABILITIES_MAXIMIZE);
        push(XDG_TOPLEVEL_WM_CAPABILITIES_FULLSCREEN);
        push(XDG_TOPLEVEL_WM_CAPABILITIES_MINIMIZE);
        tl->m_resource->sendWmCapabilities(&caps);
        wl_array_release(&caps);

        // Schedule a configure so already-mapped clients apply the updated
        // capabilities immediately without requiring an app restart.
        tl->setActive(isWindowActive(win));
    }

} // namespace Clarity::Compat
