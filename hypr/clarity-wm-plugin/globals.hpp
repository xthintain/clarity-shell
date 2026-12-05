#pragma once

#include <hyprland/src/desktop/DesktopTypes.hpp>
#include <hyprland/src/helpers/math/Math.hpp>
#include <hyprland/src/helpers/signal/Signal.hpp>
#include <hyprland/src/ipc/s1/S1.hpp>
#include <hyprland/src/plugins/PluginAPI.hpp>

#include <cstdint>
#include <string>
#include <unordered_map>

struct SClarityWindowEntry {
    PHLWINDOWREF        window;
    CHyprSignalListener stateReqListener;
    CHyprSignalListener moveReqListener;
    CHyprSignalListener resizeListener;

    bool                minimized           = false;
    uint64_t            minimizedSeq        = 0;

    bool                maximized           = false;
    bool                suppressResizeReset = false;
    CBox                savedBox            = {};
    std::string         savedMonitorName;
};

inline HANDLE                                                       PHANDLE = nullptr;
inline CHyprSignalListener                                          g_pWindowOpenListener;
inline CHyprSignalListener                                          g_pWindowDestroyListener;
inline CHyprSignalListener                                          g_pWindowActiveListener;
inline SP<IPC::Socket1::SCommand>                                   g_pClarityIpcCmd;
inline std::unordered_map<Desktop::View::CWindow*, SClarityWindowEntry> g_windowEntries;
inline uint64_t                                                     g_minimizeSeq = 0;
