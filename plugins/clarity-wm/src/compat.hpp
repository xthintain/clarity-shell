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
#include <hyprland/src/protocols/XDGDialog.hpp>
#include <hyprland/src/protocols/types/SurfaceRole.hpp>
// Expose CXDGToplevelResource::m_resource so clarity-wm can advertise
// XDG_TOPLEVEL_WM_CAPABILITIES_MINIMIZE over xdg_shell v5+ (vanilla Hyprland
// only sends MAXIMIZE + FULLSCREEN, causing Chrome/Electron/GTK4 to hide "–"),
// and CX11Backend::m_xwaylandSurface so GeomMemory can inspect X11 window
// types (_NET_WM_WINDOW_TYPE_*) and WM_WINDOW_ROLE cleanly.
#define private public
#include <hyprland/src/protocols/XDGShell.hpp>
#ifndef NO_XWAYLAND
#include <hyprland/src/desktop/view/window/X11Backend.hpp>
#endif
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

#include <algorithm>
#include <cmath>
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

    struct SWindowGeomMeta {
        bool                  isX11              = false;
        bool                  hasParent          = false;
        bool                  isModal            = false;
        bool                  isTransient        = false;
        bool                  isXdgDialog        = false;
        bool                  suggestsFloat      = false;
        bool                  noInitialFocus     = false;
        bool                  isX11NonNormalType = false;
        bool                  hasFixedSize       = false;
        bool                  hasCompactMaxSize  = false;
        std::optional<double> minW;
        std::optional<double> minH;
        std::optional<double> maxW;
        std::optional<double> maxH;
        Vector2D              reportedSize{};
        std::string           windowRole;
        std::string           initialTitle;
        pid_t                 pid = -1;
    };

    inline SWindowGeomMeta inspectWindowGeomMeta(const PHLWINDOW& win) {
        SWindowGeomMeta m;
        if (!validWindow(win))
            return m;

        const auto& backend = win->backend();
        const auto  traits  = backend.traits();
        m.isX11             = backend.isX11();
        m.hasParent         = backend.parent() != nullptr;
        m.isModal           = traits.modal;
        m.isTransient       = traits.transient;
        m.suggestsFloat     = traits.suggestsFloat || win->suggestsFloat();
        m.noInitialFocus    = traits.suggestsNoInitialFocus || traits.preventsFocus || !traits.wantsFocus;
        m.reportedSize      = backend.reportedSize();
        m.initialTitle      = win->metadata().initialTitle();
        m.pid               = backend.pid();

        auto readValidMin = [](double v) -> std::optional<double> {
            if (std::isfinite(v) && v >= 10.0 && v < 32767.0)
                return v;
            return std::nullopt;
        };
        auto readValidMax = [](double v) -> std::optional<double> {
            // Wayland xdg_toplevel defaults to {1337420, 694200}; X11 often uses 0 or >= 32767 for unlimited.
            if (std::isfinite(v) && v >= 10.0 && v < 32767.0)
                return v;
            return std::nullopt;
        };

        auto mergeHints = [&](const Desktop::View::SGeometryHints& hints) {
            if (hints.minSize.has_value()) {
                if (!m.minW)
                    m.minW = readValidMin(hints.minSize->x);
                if (!m.minH)
                    m.minH = readValidMin(hints.minSize->y);
            }
            if (hints.maxSize.has_value()) {
                if (!m.maxW)
                    m.maxW = readValidMax(hints.maxSize->x);
                if (!m.maxH)
                    m.maxH = readValidMax(hints.maxSize->y);
            }
        };

        mergeHints(backend.geometryHints(Desktop::View::eBackendState::BACKEND_STATE_CURRENT));
        mergeHints(backend.geometryHints(Desktop::View::eBackendState::BACKEND_STATE_PENDING));

        if (const auto meta = backend.metadata(); meta.tag.has_value() && !meta.tag->empty())
            m.windowRole = *meta.tag;

        if (!m.isX11) {
            if (auto surf = backend.surface(); surf && surf->m_role &&
                surf->m_role->role() == SURFACE_ROLE_XDG_SHELL) {
                auto* xdgRole = static_cast<CXDGSurfaceRole*>(surf->m_role.get());
                if (auto xdgSurf = xdgRole->m_xdgSurface.lock()) {
                    if (auto tl = xdgSurf->m_toplevel.lock(); tl && tl->good()) {
                        if (auto dlg = tl->m_dialog.lock(); dlg && dlg->modal)
                            m.isXdgDialog = true;
                        if (!tl->m_parent.expired())
                            m.hasParent = true;
                        if (m.windowRole.empty() && tl->m_toplevelTag.has_value())
                            m.windowRole = *tl->m_toplevelTag;
                        if (!m.minW)
                            m.minW = readValidMin(tl->m_current.minSize.x);
                        if (!m.minH)
                            m.minH = readValidMin(tl->m_current.minSize.y);
                        if (!m.maxW)
                            m.maxW = readValidMax(tl->m_current.maxSize.x);
                        if (!m.maxH)
                            m.maxH = readValidMax(tl->m_current.maxSize.y);
                    }
                }
            }
        }
#ifndef NO_XWAYLAND
        else {
            const auto* x11 = static_cast<const Desktop::View::CX11Backend*>(&backend);
            if (auto xsurf = x11 ? x11->m_xwaylandSurface.lock() : nullptr) {
                if (!xsurf->m_parent.expired())
                    m.hasParent = true;
                if (xsurf->m_modal)
                    m.isModal = true;
                if (xsurf->m_transient)
                    m.isTransient = true;
                if (m.windowRole.empty() && !xsurf->m_role.empty())
                    m.windowRole = xsurf->m_role;

                static const char* const kNonNormalTypeAtoms[] = {
                    "_NET_WM_WINDOW_TYPE_DIALOG",
                    "_NET_WM_WINDOW_TYPE_UTILITY",
                    "_NET_WM_WINDOW_TYPE_TOOLBAR",
                    "_NET_WM_WINDOW_TYPE_SPLASH",
                    "_NET_WM_WINDOW_TYPE_MENU",
                    "_NET_WM_WINDOW_TYPE_DROPDOWN_MENU",
                    "_NET_WM_WINDOW_TYPE_POPUP_MENU",
                    "_NET_WM_WINDOW_TYPE_TOOLTIP",
                    "_NET_WM_WINDOW_TYPE_NOTIFICATION",
                    "_NET_WM_WINDOW_TYPE_COMBO",
                    "_NET_WM_WINDOW_TYPE_DND",
                    "_NET_WM_WINDOW_TYPE_DOCK",
                    "_NET_WM_WINDOW_TYPE_DESKTOP",
                };
                for (const char* name : kNonNormalTypeAtoms) {
                    auto ait = HYPRATOMS.find(name);
                    if (ait == HYPRATOMS.end() || ait->second == 0)
                        continue;
                    if (std::find(xsurf->m_atoms.begin(), xsurf->m_atoms.end(), ait->second) != xsurf->m_atoms.end()) {
                        m.isX11NonNormalType = true;
                        break;
                    }
                }
            }
        }
#endif

        const bool fixedX = m.minW.has_value() && m.maxW.has_value() && std::abs(*m.maxW - *m.minW) <= 8.0;
        const bool fixedY = m.minH.has_value() && m.maxH.has_value() && std::abs(*m.maxH - *m.minH) <= 8.0;
        m.hasFixedSize    = fixedX || fixedY;
        m.hasCompactMaxSize = (m.maxW.has_value() && *m.maxW < 680.0) || (m.maxH.has_value() && *m.maxH < 480.0);

        return m;
    }

    inline bool isX11PopupOrSystemType(const PHLWINDOW& win) {
#ifndef NO_XWAYLAND
        if (!validWindow(win))
            return false;
        const auto& backend = win->backend();
        if (!backend.isX11())
            return false;
        const auto* x11 = static_cast<const Desktop::View::CX11Backend*>(&backend);
        auto        xsurf = x11 ? x11->m_xwaylandSurface.lock() : nullptr;
        if (!xsurf)
            return false;

        static const char* const kPopupOrSystemTypeAtoms[] = {
            "_NET_WM_WINDOW_TYPE_SPLASH",
            "_NET_WM_WINDOW_TYPE_MENU",
            "_NET_WM_WINDOW_TYPE_DROPDOWN_MENU",
            "_NET_WM_WINDOW_TYPE_POPUP_MENU",
            "_NET_WM_WINDOW_TYPE_TOOLTIP",
            "_NET_WM_WINDOW_TYPE_NOTIFICATION",
            "_NET_WM_WINDOW_TYPE_COMBO",
            "_NET_WM_WINDOW_TYPE_DND",
            "_NET_WM_WINDOW_TYPE_DOCK",
            "_NET_WM_WINDOW_TYPE_DESKTOP",
        };
        for (const char* name : kPopupOrSystemTypeAtoms) {
            auto ait = HYPRATOMS.find(name);
            if (ait == HYPRATOMS.end() || ait->second == 0)
                continue;
            if (std::find(xsurf->m_atoms.begin(), xsurf->m_atoms.end(), ait->second) != xsurf->m_atoms.end())
                return true;
        }
#else
        (void)win;
#endif
        return false;
    }

} // namespace Clarity::Compat
