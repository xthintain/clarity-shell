#pragma once

#include "state.hpp"

#include <string_view>

namespace Clarity::Snap {

    CBox      computeZoneBox(const PHLMONITOR& mon, eSnapZone zone);
    eSnapZone detectZone(const PHLMONITOR& mon, const Vector2D& mousePos);

    void      updatePreview(const PHLWINDOW& draggedWin);
    void      commitPreviewOnDragEnd();
    void      clearPreview();
    void      renderPreview(const Event::SRenderStageEvent& ev);

    bool      snapWindow(PHLWINDOW win, eSnapZone zone);
    bool      snapStep(PHLWINDOW win, std::string_view dir);
    eSnapZone parseZoneName(std::string_view name);

} // namespace Clarity::Snap
