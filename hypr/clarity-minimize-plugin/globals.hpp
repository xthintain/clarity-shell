#pragma once

#include <hyprland/src/plugins/PluginAPI.hpp>
#include <hyprland/src/desktop/DesktopTypes.hpp>
#include <hyprland/src/helpers/signal/Signal.hpp>

#include <unordered_map>

struct SWindowMinimizeEntry {
    PHLWINDOWREF        window;
    CHyprSignalListener stateRequest;
};

inline HANDLE PHANDLE = nullptr;
inline CHyprSignalListener g_pWindowOpenListener;
inline CHyprSignalListener g_pWindowDestroyListener;
inline std::unordered_map<Desktop::View::CWindow*, SWindowMinimizeEntry> g_windowListeners;
