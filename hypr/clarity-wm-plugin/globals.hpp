#pragma once

#include <hyprland/src/desktop/DesktopTypes.hpp>
#include <hyprland/src/helpers/math/Math.hpp>
#include <hyprland/src/helpers/signal/Signal.hpp>
#include <hyprland/src/ipc/s1/S1.hpp>
#include <hyprland/src/plugins/PluginAPI.hpp>

#include <chrono>
#include <cstdint>
#include <string>
#include <unordered_map>

struct SClarityWindowEntry {
    PHLWINDOWREF        window;
    CHyprSignalListener stateReqListener;
    CHyprSignalListener resizeListener;

    bool                minimized           = false;
    uint64_t            minimizedSeq        = 0;

    bool                maximized           = false;
    bool                suppressResizeReset = false;
    CBox                savedBox            = {};
    std::string         savedMonitorName;
    std::chrono::steady_clock::time_point lastMaximizeChangeAt{};
};

inline HANDLE                                                       PHANDLE = nullptr;
inline CHyprSignalListener                                          g_pWindowOpenListener;
inline CHyprSignalListener                                          g_pWindowDestroyListener;
inline CHyprSignalListener                                          g_pWindowActiveListener;
inline CHyprSignalListener                                          g_pDragMotionListener;
inline CHyprSignalListener                                          g_pDragEndedListener;
inline SP<IPC::Socket1::SCommand>                                   g_pClarityIpcCmd;
inline std::unordered_map<Desktop::View::CWindow*, SClarityWindowEntry> g_windowEntries;
inline uint64_t                                                     g_minimizeSeq = 0;
inline bool                                                         g_inDragUnmaximize = false;
inline PHLWINDOWREF                                                 g_dragTrackWindow;
inline Vector2D                                                     g_dragStartPos{};
