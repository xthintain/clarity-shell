#pragma once

#include "state.hpp"

namespace Clarity::GeomMemory {

    void load();
    void saveAllOpen();
    bool capture(const PHLWINDOW& win, bool flushToDisk = true);
    bool applyOnOpen(const PHLWINDOW& win);

} // namespace Clarity::GeomMemory
