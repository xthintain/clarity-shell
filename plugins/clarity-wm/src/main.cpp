// clarity-wm — Unified native Hyprland WM plugin for Clarity Shell.
//
// Replaces hyprbars, special:minimized, locked FSMODE_MAXIMIZED, and Lua WM
// workarounds with a clean C++23 plugin behind a single compat.hpp adapter:
//   1. Native floating-first Z-order stacking & strict workspace isolation
//   2. Hide-in-place minimize via CWindow::setHidden(bool)
//   3. Resizable geometry maximize with double-click/drag restore & CSD sync
//   4. Built-in Clarity titlebar decoration (IHyprWindowDecoration)
//   5. Aero Snap edge/corner tiling with live translucent preview overlay
//   6. XWayland _NET_WM_MOVERESIZE titlebar drag & edge resize hook
//   7. Atomic disk-backed window geometry memory
//   8. Native `hyprctl clarity` IPC + Socket2 `claritywm>>` events
#include "compat.hpp"
#include "geom_memory.hpp"
#include "ipc.hpp"
#include "snap.hpp"
#include "state.hpp"
#include "titlebar.hpp"
#include "wm_core.hpp"
#include "xwayland_drag.hpp"

#include <cmath>
#include <stdexcept>
#include <string>

using namespace Clarity;

APICALL EXPORT std::string PLUGIN_API_VERSION() {
    return HYPRLAND_API_VERSION;
}

APICALL EXPORT PLUGIN_DESCRIPTION_INFO PLUGIN_INIT(HANDLE handle) {
    g_state.handle = handle;

    if (std::string(__hyprland_api_get_hash()) != std::string(__hyprland_api_get_client_hash())) {
        HyprlandAPI::addNotification(handle,
            "[clarity-wm] Version mismatch (rebuild required for running Hyprland)",
            CHyprColor{1.0, 0.2, 0.2, 1.0}, 5000);
        throw std::runtime_error("[clarity-wm] Version mismatch");
    }

    g_state.windows.clear();
    g_state.minimizeSeq      = 0;
    g_state.inDragUnmaximize = false;
    g_state.dragTrackWindow.reset();
    g_state.activeDragWindow.reset();
    g_state.activeDragMode = MBIND_INVALID;
    Snap::clearPreview();

    GeomMemory::load();

    g_state.evWindowOpen = Event::bus()->m_events.window.open.listen([](PHLWINDOW window) {
        if (!Compat::validWindow(window))
            return;
        WM::ensureEntry(window);
        WM::ensureWindowFloating(window);
        GeomMemory::onWindowOpen(window);
        WM::raiseActiveWindow(window);
    });

    g_state.evWindowClose = Event::bus()->m_events.window.close.listen([](PHLWINDOW window) {
        GeomMemory::capture(window, true);
    });

    g_state.evWindowDestroy = Event::bus()->m_events.window.destroy.listen([](PHLWINDOWREF weakWin) {
        if (auto win = weakWin.lock())
            GeomMemory::capture(win, true);
        if (auto* raw = weakWin.get())
            g_state.windows.erase(raw);
        WM::pruneExpiredEntries();
    });

    g_state.evWindowActive = Event::bus()->m_events.window.active.listen(
        [](PHLWINDOW window, Desktop::eFocusReason /*reason*/) {
            if (!Compat::validMappedWindow(window))
                return;
            auto it = g_state.windows.find(window.get());
            if (it != g_state.windows.end() && (it->second.minimized || window->isHidden()))
                WM::unminimize(window, false);
            WM::raiseActiveWindow(window);
            if (it != g_state.windows.end()) {
                if (auto cur = it->second.titlebarDeco.lock())
                    cur->damageEntire();
            }
        });

    g_state.evWindowFullscreen = Event::bus()->m_events.window.fullscreen.listen([](PHLWINDOW window) {
        if (!Compat::validMappedWindow(window))
            return;
        if (Compat::windowFullscreenModeInt(window) == 0)
            WM::ensureWindowFloating(window);
        if (auto it = g_state.windows.find(window.get()); it != g_state.windows.end()) {
            if (auto cur = it->second.titlebarDeco.lock())
                cur->updateWindow(window);
        }
    });

    g_state.evWindowTitle = Event::bus()->m_events.window.title.listen([](PHLWINDOW window) {
        Titlebar::onWindowTitleChanged(window);
    });

    if (g_layoutManager && g_layoutManager->dragController()) {
        g_state.evDragMotion = g_layoutManager->dragController()->m_events.motion.listen([]() {
            if (g_state.inDragUnmaximize || !g_layoutManager || !g_layoutManager->dragController())
                return;
            auto& dc     = g_layoutManager->dragController();
            auto  target = dc->target();
            if (!target)
                return;
            auto w = target->window();
            if (!WM::isManagedWindow(w))
                return;

            auto it = g_state.windows.find(w.get());
            g_state.activeDragWindow = w;
            g_state.activeDragMode   = dc->mode();
            if (dc->mode() == MBIND_MOVE) {
                if (it != g_state.windows.end() &&
                    (it->second.maximized || it->second.snappedZone != eSnapZone::NONE)) {
                    const Vector2D pos = Compat::mousePos();
                    if (g_state.dragTrackWindow.lock() != w) {
                        g_state.dragTrackWindow = w;
                        g_state.dragStartPos    = pos;
                        return;
                    }
                    if (std::hypot(pos.x - g_state.dragStartPos.x, pos.y - g_state.dragStartPos.y) < 8.0)
                        return;
                    g_state.dragTrackWindow.reset();
                    WM::restoreForDrag(w);
                    return;
                }
                Snap::updatePreview(w);
            } else if (dc->mode() == MBIND_RESIZE || dc->mode() == MBIND_RESIZE_BLOCK_RATIO ||
                       dc->mode() == MBIND_RESIZE_FORCE_RATIO) {
                Snap::clearPreview();
                g_state.dragTrackWindow.reset();
                if (it != g_state.windows.end() &&
                    (it->second.maximized || it->second.snappedZone != eSnapZone::NONE)) {
                    const bool wasMax      = it->second.maximized;
                    it->second.maximized   = false;
                    it->second.snappedZone = eSnapZone::NONE;
                    Compat::syncClientMaximized(w, false);
                    if (wasMax)
                        Compat::postSocket2Event("claritywm", std::format("maximize,{},0", Compat::windowAddrHex(w)));
                }
            }
        });

        g_state.evDragEnded = g_layoutManager->dragController()->m_events.ended.listen([]() {
            g_state.dragTrackWindow.reset();
            auto                 dragWin  = g_state.activeDragWindow.lock();
            const eMouseBindMode dragMode = g_state.activeDragMode;
            g_state.activeDragWindow.reset();
            g_state.activeDragMode = MBIND_INVALID;

            auto snappedWin = g_state.snap.window.lock();
            Snap::commitPreviewOnDragEnd();

            auto targetWin = dragWin ? dragWin : (snappedWin ? snappedWin : Compat::activeWindow());
            if (targetWin && WM::isManagedWindow(targetWin)) {
                auto* entry = WM::ensureEntry(targetWin);
                if (entry && !entry->maximized && entry->snappedZone == eSnapZone::NONE) {
                    if (dragMode == MBIND_RESIZE || dragMode == MBIND_RESIZE_BLOCK_RATIO ||
                        dragMode == MBIND_RESIZE_FORCE_RATIO)
                        entry->userResized = true;
                    else if (dragMode == MBIND_MOVE)
                        entry->userMoved = true;
                }
                GeomMemory::capture(targetWin, true, true);
            }
        });
    }

    g_state.evRenderStage = Event::bus()->m_events.render.stage.listen([](const Event::SRenderStageEvent& ev) {
        Snap::renderPreview(ev);
    });

    // Attach to all already-open windows and normalize any tiled window to floating
    if (auto& ws = Desktop::windowState()) {
        for (const auto& win : ws->windows()) {
            WM::ensureEntry(win);
            WM::ensureWindowFloating(win);
            GeomMemory::trackExisting(win);
        }
    }
    if (auto act = Compat::activeWindow())
        WM::raiseActiveWindow(act);

    XWaylandDrag::installHook();
    IPCBridge::registerAll();

    HyprlandAPI::addNotification(handle,
        std::format("[clarity-wm {}] Loaded: floating WM, titlebars, Aero Snap, XWayland drag", kPluginVersion),
        CHyprColor{0.2, 0.9, 0.4, 1.0}, 3000);

    return {"clarity-wm",
            "Unified floating-first WM, native titlebars, Aero Snap, XWayland drag, and Clarity IPC",
            "xthintain",
            kPluginVersion};
}

APICALL EXPORT void PLUGIN_EXIT() {
    GeomMemory::saveAllOpen();
    Snap::clearPreview();
    XWaylandDrag::uninstallHook();
    IPCBridge::unregisterAll();
    Titlebar::removeAll();

    for (auto& [raw, entry] : g_state.windows) {
        if (auto win = entry.window.lock(); Compat::validWindow(win)) {
            if (entry.minimized || win->isHidden()) {
                win->setHidden(false);
                win->setSuspended(false);
                win->backend().setMinimized(false);
                Compat::damageWindowAndMonitor(win);
            }
            win->fullscreenPolicy().setRequestSuppression({});
        }
    }

    g_state.evRenderStage.reset();
    g_state.evDragEnded.reset();
    g_state.evDragMotion.reset();
    g_state.evWindowTitle.reset();
    g_state.evWindowFullscreen.reset();
    g_state.evWindowActive.reset();
    g_state.evWindowDestroy.reset();
    g_state.evWindowClose.reset();
    g_state.evWindowOpen.reset();
    g_state.dragTrackWindow.reset();
    g_state.activeDragWindow.reset();
    g_state.activeDragMode = MBIND_INVALID;
    g_state.windows.clear();
    g_state.inDragUnmaximize = false;
    g_state.handle           = nullptr;
}
