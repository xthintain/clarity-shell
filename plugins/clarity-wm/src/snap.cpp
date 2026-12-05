#include "snap.hpp"
#include "wm_core.hpp"

#include <algorithm>
#include <cmath>
#include <format>

namespace Clarity::Snap {

    namespace {

        constexpr double kEdgeThreshold   = 12.0;
        constexpr double kTopThreshold    = 8.0;
        constexpr double kCornerThreshold = 40.0;
        constexpr double kGapOuterX       = 6.0;
        constexpr double kGapOuterTop     = 6.0;
        constexpr double kGapOuterBottom  = 4.0;
        constexpr double kGapInner        = 6.0;

        const char* zoneName(eSnapZone z) {
            switch (z) {
                case eSnapZone::LEFT:         return "left";
                case eSnapZone::RIGHT:        return "right";
                case eSnapZone::MAXIMIZE:     return "top";
                case eSnapZone::TOP_LEFT:     return "tl";
                case eSnapZone::TOP_RIGHT:    return "tr";
                case eSnapZone::BOTTOM_LEFT:  return "bl";
                case eSnapZone::BOTTOM_RIGHT: return "br";
                default:                      return "none";
            }
        }

        CBox paddedDamage(const CBox& b) {
            if (b.width <= 0 || b.height <= 0)
                return {};
            return CBox{b.x - 8.0, b.y - 8.0, b.width + 16.0, b.height + 16.0};
        }

    } // namespace

    eSnapZone parseZoneName(std::string_view name) {
        if (name == "left" || name == "l")
            return eSnapZone::LEFT;
        if (name == "right" || name == "r")
            return eSnapZone::RIGHT;
        if (name == "top" || name == "max" || name == "maximize")
            return eSnapZone::MAXIMIZE;
        if (name == "tl" || name == "top-left" || name == "topleft")
            return eSnapZone::TOP_LEFT;
        if (name == "tr" || name == "top-right" || name == "topright")
            return eSnapZone::TOP_RIGHT;
        if (name == "bl" || name == "bottom-left" || name == "bottomleft")
            return eSnapZone::BOTTOM_LEFT;
        if (name == "br" || name == "bottom-right" || name == "bottomright")
            return eSnapZone::BOTTOM_RIGHT;
        return eSnapZone::NONE;
    }

    CBox computeZoneBox(const PHLMONITOR& mon, eSnapZone zone) {
        const CBox area = Compat::monitorWorkArea(mon);
        if (area.width <= 200.0 || area.height <= 200.0 || zone == eSnapZone::NONE)
            return {};

        const double usableX = area.x + kGapOuterX;
        const double usableY = area.y + kGapOuterTop;
        const double usableW = std::max(320.0, area.width - 2.0 * kGapOuterX);
        const double usableH = std::max(240.0, area.height - kGapOuterTop - kGapOuterBottom);
        const double halfW   = std::floor((usableW - kGapInner) * 0.5);
        const double halfH   = std::floor((usableH - kGapInner) * 0.5);
        const double rightX  = usableX + halfW + kGapInner;
        const double rightW  = usableW - halfW - kGapInner;
        const double botY    = usableY + halfH + kGapInner;
        const double botH    = usableH - halfH - kGapInner;

        switch (zone) {
            case eSnapZone::MAXIMIZE:     return CBox{usableX, usableY, usableW, usableH};
            case eSnapZone::LEFT:         return CBox{usableX, usableY, halfW, usableH};
            case eSnapZone::RIGHT:        return CBox{rightX, usableY, rightW, usableH};
            case eSnapZone::TOP_LEFT:     return CBox{usableX, usableY, halfW, halfH};
            case eSnapZone::TOP_RIGHT:    return CBox{rightX, usableY, rightW, halfH};
            case eSnapZone::BOTTOM_LEFT:  return CBox{usableX, botY, halfW, botH};
            case eSnapZone::BOTTOM_RIGHT: return CBox{rightX, botY, rightW, botH};
            default:                      return {};
        }
    }

    eSnapZone detectZone(const PHLMONITOR& mon, const Vector2D& mousePos) {
        if (!mon)
            return eSnapZone::NONE;
        const CBox area = Compat::monitorWorkArea(mon);
        if (area.width <= 200.0 || area.height <= 200.0)
            return eSnapZone::NONE;

        const bool nearLeft   = mousePos.x <= area.x + kEdgeThreshold;
        const bool nearRight  = mousePos.x >= area.x + area.width - kEdgeThreshold;
        const bool nearTop    = mousePos.y <= area.y + kTopThreshold;
        const bool cornerLeft = mousePos.x <= area.x + kCornerThreshold;
        const bool cornerRgt  = mousePos.x >= area.x + area.width - kCornerThreshold;
        const bool cornerTop  = mousePos.y <= area.y + kCornerThreshold;
        const bool cornerBot  = mousePos.y >= area.y + area.height - kCornerThreshold;

        if ((nearLeft && cornerTop) || (nearTop && cornerLeft))
            return eSnapZone::TOP_LEFT;
        if ((nearRight && cornerTop) || (nearTop && cornerRgt))
            return eSnapZone::TOP_RIGHT;
        if (nearLeft && cornerBot)
            return eSnapZone::BOTTOM_LEFT;
        if (nearRight && cornerBot)
            return eSnapZone::BOTTOM_RIGHT;
        if (nearLeft)
            return eSnapZone::LEFT;
        if (nearRight)
            return eSnapZone::RIGHT;
        if (nearTop)
            return eSnapZone::MAXIMIZE;
        return eSnapZone::NONE;
    }

    void updatePreview(const PHLWINDOW& draggedWin) {
        if (!g_state.snapEnabled || !WM::isManagedWindow(draggedWin)) {
            clearPreview();
            return;
        }

        const Vector2D mouse = Compat::mousePos();
        PHLMONITOR     mon   = nullptr;
        if (auto fs = Desktop::focusState())
            mon = fs->monitor();
        if (!mon)
            mon = Compat::windowMonitor(draggedWin);

        const eSnapZone zone = detectZone(mon, mouse);
        if (zone == eSnapZone::NONE) {
            clearPreview();
            return;
        }

        const CBox box = computeZoneBox(mon, zone);
        const bool changed = (g_state.snap.zone != zone || g_state.snap.monitor.lock() != mon ||
                              g_state.snap.previewBox != box);
        if (changed) {
            if (g_state.snap.lastDamagedBox.width > 0)
                Compat::damageBox(paddedDamage(g_state.snap.lastDamagedBox));
            g_state.snap.zone           = zone;
            g_state.snap.monitor        = mon;
            g_state.snap.window         = draggedWin;
            g_state.snap.previewBox     = box;
            g_state.snap.lastDamagedBox = box;
            Compat::damageBox(paddedDamage(box));
        }
    }

    void clearPreview() {
        if (g_state.snap.zone == eSnapZone::NONE && g_state.snap.lastDamagedBox.width <= 0)
            return;
        if (g_state.snap.lastDamagedBox.width > 0)
            Compat::damageBox(paddedDamage(g_state.snap.lastDamagedBox));
        g_state.snap.zone           = eSnapZone::NONE;
        g_state.snap.previewBox     = {};
        g_state.snap.lastDamagedBox = {};
        g_state.snap.window.reset();
        g_state.snap.monitor.reset();
    }

    bool snapWindow(PHLWINDOW win, eSnapZone zone) {
        if (!WM::isManagedWindow(win))
            return false;

        if (zone == eSnapZone::NONE)
            return WM::setMaximized(win, false);
        if (zone == eSnapZone::MAXIMIZE)
            return WM::setMaximized(win, true);

        auto* entry = WM::ensureEntry(win);
        if (!entry)
            return false;

        if (entry->minimized || win->isHidden())
            WM::unminimize(win, false);

        Compat::unsetFullscreen(win);
        WM::ensureWindowFloating(win);

        if (!entry->maximized && entry->snappedZone == eSnapZone::NONE) {
            const CBox cur = Compat::windowGoalBox(win);
            if (cur.width >= 120.0 && cur.height >= 80.0) {
                entry->savedBox = cur;
                if (auto mon = Compat::windowMonitor(win))
                    entry->savedMonitorName = mon->m_name;
            }
        }

        auto       mon    = Compat::windowMonitor(win);
        const CBox target = computeZoneBox(mon, zone);
        if (target.width <= 0 || target.height <= 0)
            return false;

        entry->suppressResizeReset = true;
        entry->maximized           = false;
        entry->snappedZone         = zone;
        Compat::setFloatingGeometry(win, target);
        Compat::syncClientMaximized(win, false);
        win->sendWindowSize(true);
        entry->suppressResizeReset = false;

        Compat::focusAndRaise(win);
        Compat::damageWindowAndMonitor(win);
        Compat::postSocket2Event("claritywm", std::format("snap,{},{}", Compat::windowAddrHex(win), zoneName(zone)));
        return true;
    }

    // Windows 11-style directional Aero Snap state machine (Win + Arrow):
    //   left:  RIGHT/TR/BR -> restore; NONE/MAX/TL/BL/LEFT -> LEFT
    //   right: LEFT/TL/BL  -> restore; NONE/MAX/TR/BR/RIGHT -> RIGHT
    //   up:    LEFT->TL, RIGHT->TR, BL->LEFT, BR->RIGHT, NONE/TL/TR/MAX->MAX
    //   down:  MAX->restore, TL->LEFT, TR->RIGHT, LEFT->BL, RIGHT->BR,
    //          BL/BR->restore, NONE->minimize
    bool snapStep(PHLWINDOW win, std::string_view dir) {
        if (!WM::isManagedWindow(win))
            return false;
        auto* entry = WM::ensureEntry(win);
        if (!entry)
            return false;

        const eSnapZone cur = entry->maximized ? eSnapZone::MAXIMIZE : entry->snappedZone;

        if (dir == "left" || dir == "l") {
            switch (cur) {
                case eSnapZone::RIGHT:
                case eSnapZone::TOP_RIGHT:
                case eSnapZone::BOTTOM_RIGHT:
                    return snapWindow(win, eSnapZone::NONE);
                default:
                    return snapWindow(win, eSnapZone::LEFT);
            }
        }

        if (dir == "right" || dir == "r") {
            switch (cur) {
                case eSnapZone::LEFT:
                case eSnapZone::TOP_LEFT:
                case eSnapZone::BOTTOM_LEFT:
                    return snapWindow(win, eSnapZone::NONE);
                default:
                    return snapWindow(win, eSnapZone::RIGHT);
            }
        }

        if (dir == "up" || dir == "u") {
            switch (cur) {
                case eSnapZone::LEFT:         return snapWindow(win, eSnapZone::TOP_LEFT);
                case eSnapZone::RIGHT:        return snapWindow(win, eSnapZone::TOP_RIGHT);
                case eSnapZone::BOTTOM_LEFT:  return snapWindow(win, eSnapZone::LEFT);
                case eSnapZone::BOTTOM_RIGHT: return snapWindow(win, eSnapZone::RIGHT);
                default:                      return snapWindow(win, eSnapZone::MAXIMIZE);
            }
        }

        if (dir == "down" || dir == "d") {
            switch (cur) {
                case eSnapZone::MAXIMIZE:     return snapWindow(win, eSnapZone::NONE);
                case eSnapZone::TOP_LEFT:     return snapWindow(win, eSnapZone::LEFT);
                case eSnapZone::TOP_RIGHT:    return snapWindow(win, eSnapZone::RIGHT);
                case eSnapZone::LEFT:         return snapWindow(win, eSnapZone::BOTTOM_LEFT);
                case eSnapZone::RIGHT:        return snapWindow(win, eSnapZone::BOTTOM_RIGHT);
                case eSnapZone::BOTTOM_LEFT:
                case eSnapZone::BOTTOM_RIGHT: return snapWindow(win, eSnapZone::NONE);
                case eSnapZone::NONE:
                default:                      return WM::minimize(win);
            }
        }

        return false;
    }

    void commitPreviewOnDragEnd() {
        const eSnapZone zone = g_state.snap.zone;
        auto            win  = g_state.snap.window.lock();
        clearPreview();

        if (zone != eSnapZone::NONE && WM::isManagedWindow(win))
            snapWindow(win, zone);
    }

    void renderPreview(const Event::SRenderStageEvent& ev) {
        if (ev.stage != RENDER_POST_WINDOWS || !ev.context.has_value())
            return;
        if (g_state.snap.zone == eSnapZone::NONE)
            return;
        auto mon = g_state.snap.monitor.lock();
        if (!mon || ev.monitor != mon)
            return;
        if (g_state.snap.previewBox.width <= 0 || g_state.snap.previewBox.height <= 0)
            return;

        CBox localBox = g_state.snap.previewBox;
        localBox.translate(-mon->m_position).scale(mon->m_scale).round();

        const int roundPx = static_cast<int>(std::lround(14.0 * mon->m_scale));

        const bool isLight = (g_state.theme.mode == "light");
        const bool isWarm  = (g_state.theme.mode == "warm");

        CRectPassElement::SRectData rectData;
        rectData.box           = localBox;
        rectData.color         = isWarm  ? CHyprColor{0xc0 / 255.0, 0x56 / 255.0, 0x21 / 255.0, 0.22}
                                 : isLight ? CHyprColor{0x3b / 255.0, 0x82 / 255.0, 0xf6 / 255.0, 0.22}
                                           : CHyprColor{0x5b / 255.0, 0x9b / 255.0, 0xf8 / 255.0, 0.24};
        rectData.round         = roundPx;
        rectData.roundingPower = 3.0f;
        rectData.blur          = true;

        auto& ctx = ev.context->get();
        Render::IHyprRenderer::addPassElement(ctx, makeUnique<CRectPassElement>(rectData));

        CBorderPassElement::SBorderData borderData;
        borderData.box           = localBox;
        borderData.grad1         = Config::CGradientValueData(
            isWarm  ? CHyprColor{0xc0 / 255.0, 0x56 / 255.0, 0x21 / 255.0, 0.88}
            : isLight ? CHyprColor{0x25 / 255.0, 0x63 / 255.0, 0xeb / 255.0, 0.85}
                      : CHyprColor{0x74 / 255.0, 0xb0 / 255.0, 0xff / 255.0, 0.88});
        borderData.borderSize    = std::max(2, static_cast<int>(std::lround(2.0 * mon->m_scale)));
        borderData.round         = roundPx;
        borderData.roundingPower = 3.0f;
        borderData.a             = 1.0f;
        Render::IHyprRenderer::addPassElement(ctx, makeUnique<CBorderPassElement>(borderData));
    }

} // namespace Clarity::Snap
