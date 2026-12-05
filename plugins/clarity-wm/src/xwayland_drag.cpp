#include "xwayland_drag.hpp"
#include "state.hpp"
#include "wm_core.hpp"

#include <cstdint>
#include <optional>
#include <xcb/xcb.h>

namespace Clarity::XWaylandDrag {

    namespace {

        using OrigHandleClientMessageFn = void (*)(void*, xcb_client_message_event_t*);

        // EWMH _NET_WM_MOVERESIZE direction values
        constexpr uint32_t kMoveResizeSizeTopLeft     = 0;
        constexpr uint32_t kMoveResizeSizeTop         = 1;
        constexpr uint32_t kMoveResizeSizeTopRight    = 2;
        constexpr uint32_t kMoveResizeSizeRight       = 3;
        constexpr uint32_t kMoveResizeSizeBottomRight = 4;
        constexpr uint32_t kMoveResizeSizeBottom      = 5;
        constexpr uint32_t kMoveResizeSizeBottomLeft  = 6;
        constexpr uint32_t kMoveResizeSizeLeft        = 7;
        constexpr uint32_t kMoveResizeMove            = 8;
        constexpr uint32_t kMoveResizeCancel          = 11;

        PHLWINDOW findX11WindowByXID(xcb_window_t xid) {
            if (xid == 0)
                return nullptr;
            if (auto& wstate = Desktop::windowState()) {
                for (const auto& w : wstate->windows()) {
                    if (!Compat::validMappedWindow(w))
                        continue;
                    if (w->backend().isX11() && w->backend().clientID().id == static_cast<uint64_t>(xid))
                        return w;
                }
            }
            return nullptr;
        }

        std::optional<Layout::eRectCorner> directionToCorner(uint32_t dir) {
            switch (dir) {
                case kMoveResizeSizeTopLeft:     return Layout::CORNER_TOPLEFT;
                case kMoveResizeSizeTop:         return Layout::CORNER_TOP;
                case kMoveResizeSizeTopRight:    return Layout::CORNER_TOPRIGHT;
                case kMoveResizeSizeRight:       return Layout::CORNER_RIGHT;
                case kMoveResizeSizeBottomRight: return Layout::CORNER_BOTTOMRIGHT;
                case kMoveResizeSizeBottom:      return Layout::CORNER_BOTTOM;
                case kMoveResizeSizeBottomLeft:  return Layout::CORNER_BOTTOMLEFT;
                case kMoveResizeSizeLeft:        return Layout::CORNER_LEFT;
                default:                         return std::nullopt;
            }
        }

        void hkHandleClientMessage(void* thisptr, xcb_client_message_event_t* e) {
            if (e && g_layoutManager) {
                auto atomIt = HYPRATOMS.find("_NET_WM_MOVERESIZE");
                if (atomIt != HYPRATOMS.end() && atomIt->second != 0 && e->type == atomIt->second) {
                    const uint32_t dir = e->data.data32[2];
                    if (dir == kMoveResizeCancel) {
                        g_layoutManager->endDragTarget();
                        return;
                    }
                    if (auto win = findX11WindowByXID(e->window); WM::isManagedWindow(win)) {
                        if (auto target = win->layoutTarget()) {
                            WM::ensureWindowFloating(win);
                            WM::raiseActiveWindow(win);
                            if (dir == kMoveResizeMove) {
                                g_layoutManager->beginDragTarget(target, MBIND_MOVE, std::nullopt, true);
                                return;
                            }
                            if (auto corner = directionToCorner(dir); corner.has_value()) {
                                g_layoutManager->beginDragTarget(target, MBIND_RESIZE, corner, true);
                                return;
                            }
                        }
                    }
                }
            }

            if (g_state.xwmClientMsgHook && g_state.xwmClientMsgHook->m_original) {
                reinterpret_cast<OrigHandleClientMessageFn>(g_state.xwmClientMsgHook->m_original)(thisptr, e);
            }
        }

    } // namespace

    bool installHook() {
        if (g_state.xwmClientMsgHook)
            return true;
        if (!g_state.handle)
            return false;

        const auto matches = HyprlandAPI::findFunctionsByName(g_state.handle, "handleClientMessage");
        void*      target  = nullptr;
        for (const auto& m : matches) {
            if (m.demangled.find("CXWM::handleClientMessage(") != std::string::npos) {
                target = m.address;
                break;
            }
        }
        if (!target)
            return false;

        g_state.xwmClientMsgHook =
            HyprlandAPI::createFunctionHook(g_state.handle, target, reinterpret_cast<void*>(&hkHandleClientMessage));
        if (!g_state.xwmClientMsgHook)
            return false;

        if (!g_state.xwmClientMsgHook->hook()) {
            HyprlandAPI::removeFunctionHook(g_state.handle, g_state.xwmClientMsgHook);
            g_state.xwmClientMsgHook = nullptr;
            return false;
        }
        return true;
    }

    void uninstallHook() {
        if (g_state.xwmClientMsgHook && g_state.handle) {
            g_state.xwmClientMsgHook->unhook();
            HyprlandAPI::removeFunctionHook(g_state.handle, g_state.xwmClientMsgHook);
            g_state.xwmClientMsgHook = nullptr;
        }
    }

    bool isHooked() {
        return g_state.xwmClientMsgHook != nullptr;
    }

} // namespace Clarity::XWaylandDrag
