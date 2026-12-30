#pragma once

#include "compat.hpp"

#include <chrono>
#include <cstdint>
#include <string>
#include <unordered_map>
#include <unordered_set>

namespace Clarity {

    inline constexpr const char* kPluginVersion = "0.4.0-alpha";

    class CClarityTitlebar;

    enum class eSnapZone : uint8_t {
        NONE = 0,
        LEFT,
        RIGHT,
        MAXIMIZE,
        TOP_LEFT,
        TOP_RIGHT,
        BOTTOM_LEFT,
        BOTTOM_RIGHT,
    };

    struct STitlebarTheme {
        std::string mode        = "dark"; // "dark" | "light" | "warm"
        int         barHeight   = 28;
        CHyprColor  bgActive    = CHyprColor{0x18 / 255.0, 0x1d / 255.0, 0x28 / 255.0, 1.0};
        CHyprColor  bgInactive  = CHyprColor{0x15 / 255.0, 0x19 / 255.0, 0x23 / 255.0, 0.96};
        CHyprColor textActive  = CHyprColor{0xe8 / 255.0, 0xee / 255.0, 0xf7 / 255.0, 0.96};
        CHyprColor textInact   = CHyprColor{0x9a / 255.0, 0xa4 / 255.0, 0xb2 / 255.0, 0.72};
        CHyprColor borderLine  = CHyprColor{1.0, 1.0, 1.0, 0.08};
        CHyprColor btnInactive = CHyprColor{0x6c / 255.0, 0x73 / 255.0, 0x80 / 255.0, 0.75};
        CHyprColor btnClose    = CHyprColor{0xff / 255.0, 0x5f / 255.0, 0x57 / 255.0, 1.0};
        CHyprColor btnMin      = CHyprColor{0xfe / 255.0, 0xbc / 255.0, 0x2e / 255.0, 1.0};
        CHyprColor btnMax      = CHyprColor{0x28 / 255.0, 0xc8 / 255.0, 0x40 / 255.0, 1.0};
    };

    struct SClarityWindowEntry {
        PHLWINDOWREF                          window;
        CHyprSignalListener                   stateReqListener;
        CHyprSignalListener                   resizeListener;
        WP<IHyprWindowDecoration>             titlebarDeco;

        bool                                  minimized           = false;
        uint64_t                              minimizedSeq        = 0;

        bool                                  maximized           = false;
        eSnapZone                             snappedZone         = eSnapZone::NONE;
        bool                                  suppressResizeReset = false;
        CBox                                  savedBox            = {};
        std::string                           savedMonitorName;
        std::chrono::steady_clock::time_point lastMaximizeChangeAt{};

        // Geometry memory lifecycle & user-intent tracking
        std::chrono::steady_clock::time_point openedAt{};
        CBox                                  initialBox{};
        bool                                  openedAsAuxiliary = false;
        bool                                  geomRestored      = false;
        bool                                  userResized       = false;
        bool                                  userMoved         = false;
        bool                                  hadSameClassOpen  = false;
    };

    struct SSnapPreviewState {
        eSnapZone     zone = eSnapZone::NONE;
        PHLMONITORREF monitor;
        PHLWINDOWREF  window;
        CBox          previewBox{};
        CBox          lastDamagedBox{};
    };

    struct SPluginState {
        HANDLE                                                             handle = nullptr;
        std::unordered_map<Desktop::View::CWindow*, SClarityWindowEntry>   windows;
        uint64_t                                                           minimizeSeq      = 0;
        bool                                                               inDragUnmaximize = false;

        // Drag tracking for >= 8px threshold before drag-to-unmaximize / unsnap
        PHLWINDOWREF                                                       dragTrackWindow;
        Vector2D                                                           dragStartPos{};
        PHLWINDOWREF                                                       activeDragWindow;
        eMouseBindMode                                                     activeDragMode = MBIND_INVALID;

        // Aero Snap preview state
        SSnapPreviewState                                                  snap;
        bool                                                               snapEnabled = true;

        // Native titlebar config & theme
        STitlebarTheme                                                     theme;
        bool                                                               titlebarEnabled = true;
        std::unordered_set<std::string>                                    titlebarClasses = {
            "kitty",
            "foot",
            "Alacritty",
            "com.mitchellh.ghostty",
        };

        // Global event listeners & registrations
        CHyprSignalListener                                                evWindowOpen;
        CHyprSignalListener                                                evWindowOpenLate;
        CHyprSignalListener                                                evWindowClose;
        CHyprSignalListener                                                evWindowDestroy;
        CHyprSignalListener                                                evWindowActive;
        CHyprSignalListener                                                evWindowFullscreen;
        CHyprSignalListener                                                evWindowTitle;
        CHyprSignalListener                                                evWindowClass;
        CHyprSignalListener                                                evDragMotion;
        CHyprSignalListener                                                evDragEnded;
        CHyprSignalListener                                                evRenderStage;

        SP<IPC::Socket1::SCommand>                                         ipcCmd;
        CFunctionHook*                                                     xwmClientMsgHook = nullptr;
    };

    inline SPluginState g_state;

} // namespace Clarity
