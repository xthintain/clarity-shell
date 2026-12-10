#pragma once

#include "state.hpp"

#include <string>

namespace Clarity::GeomMemory {

    void        load();
    void        saveAllOpen();
    void        trackExisting(const PHLWINDOW& win);
    bool        onWindowOpen(const PHLWINDOW& win);
    void        onWindowResized(const PHLWINDOW& win);
    bool        capture(const PHLWINDOW& win, bool flushToDisk = true, bool fromUserDrag = false);
    bool        applyOnOpen(const PHLWINDOW& win);
    bool        forgetClass(const std::string& cls);
    std::string buildListJson();
    std::string buildInspectJson(const PHLWINDOW& win);

} // namespace Clarity::GeomMemory
