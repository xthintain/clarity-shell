#pragma once

#include "state.hpp"

#include <string>
#include <string_view>

namespace Clarity::WM {

    constexpr double kMaxMarginX      = 6.0;
    constexpr double kMaxMarginTop    = 6.0;
    constexpr double kMaxMarginBottom = 4.0;

    bool                 isIgnoredClass(const std::string& cls);
    bool                 isManagedWindow(const PHLWINDOW& win);
    int64_t              activeWorkspaceNumericId();
    PHLWINDOW            findWindowByAddr(std::string_view token);
    void                 pruneExpiredEntries();

    CBox                 computeMaxBox(const PHLWINDOW& win);
    CBox                 clampBoxToMonitor(const CBox& in, const PHLWINDOW& win);

    SClarityWindowEntry* ensureEntry(PHLWINDOW win);
    void                 ensureWindowFloating(const PHLWINDOW& win);
    void                 raiseActiveWindow(const PHLWINDOW& win);

    bool                 minimize(PHLWINDOW win);
    bool                 unminimize(PHLWINDOW win, bool focusAndRaise = true);
    bool                 restoreLastOnWs(int64_t wsId);

    bool                 setMaximized(PHLWINDOW win, bool wantMax);
    bool                 toggleMaximize(PHLWINDOW win);
    bool                 restoreForDrag(PHLWINDOW win);
    bool                 focusWindow(PHLWINDOW win);
    bool                 closeWindow(PHLWINDOW win);

    std::string          buildWindowsJson();

} // namespace Clarity::WM
