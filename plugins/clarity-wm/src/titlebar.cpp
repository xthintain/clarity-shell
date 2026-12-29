#include "titlebar.hpp"
#include "wm_core.hpp"

#include <algorithm>
#include <cmath>
#include <linux/input-event-codes.h>

namespace Clarity {

    namespace {

        constexpr double kButtonSize    = 12.0;
        constexpr double kButtonSpacing = 8.0;
        constexpr double kButtonPadLeft = 12.0;

        CBox buttonRectGlobal(const CBox& barBox, int idx) {
            const double x = barBox.x + kButtonPadLeft + idx * (kButtonSize + kButtonSpacing);
            const double y = barBox.y + std::floor((barBox.height - kButtonSize) * 0.5);
            return CBox{x, y, kButtonSize, kButtonSize};
        }

    } // namespace

    CClarityTitlebar::CClarityTitlebar(PHLWINDOW window) : IHyprWindowDecoration(window) {}

    SDecorationPositioningInfo CClarityTitlebar::getPositioningInfo() {
        SDecorationPositioningInfo info;
        info.policy         = DECORATION_POSITION_STICKY;
        info.edges          = DECORATION_EDGE_TOP;
        info.priority       = 10;
        info.reserved       = true;
        const auto win      = owningWindow();
        const bool show     = g_state.titlebarEnabled && win && Compat::windowFullscreenModeInt(win) != 2;
        const double height = show ? static_cast<double>(g_state.theme.barHeight) : 0.0;
        info.desiredExtents = {{0.0, height}, {0.0, 0.0}};
        return info;
    }

    void CClarityTitlebar::onPositioningReply(const SDecorationPositioningReply& reply) {
        m_assignedBox = reply.assignedGeometry;
    }

    CBox CClarityTitlebar::assignedBoxGlobal(const Render::SWindowRenderPresentation* presentation) const {
        auto win = owningWindow();
        if (!Compat::validMappedWindow(win))
            return {};
        CBox box;
        if (g_pDecorationPositioner) {
            box = g_pDecorationPositioner->getWindowDecorationBox(const_cast<CClarityTitlebar*>(this));
        }
        if (box.width <= 0 || box.height <= 0) {
            const CBox surf = win->getWindowMainSurfaceBox();
            box = CBox{surf.x, surf.y - static_cast<double>(g_state.theme.barHeight), surf.width,
                       static_cast<double>(g_state.theme.barHeight)};
        }
        if (presentation)
            box.translate(presentation->workspaceOffset + presentation->floatingOffset);
        return box;
    }

    int CClarityTitlebar::hitTestButton(const Vector2D& globalCoords) const {
        const CBox barBox = assignedBoxGlobal();
        if (barBox.width <= 0 || barBox.height <= 0)
            return -1;
        for (int i = 0; i < 3; ++i) {
            CBox r = buttonRectGlobal(barBox, i);
            r.x -= 2.0;
            r.y -= 2.0;
            r.width += 4.0;
            r.height += 4.0;
            if (r.containsPoint(globalCoords))
                return i;
        }
        return -1;
    }

    void CClarityTitlebar::ensureTitleTexture(const std::string& title, bool active, float scale, int maxW) {
        if (!g_pHyprRenderer || title.empty() || maxW < 24) {
            m_titleTex.reset();
            m_cachedTitle.clear();
            return;
        }
        if (m_titleTex && m_cachedTitle == title && m_cachedActive == active &&
            m_cachedThemeMode == g_state.theme.mode && std::abs(m_cachedScale - scale) < 0.01f &&
            std::abs(m_cachedMaxW - maxW) < 8) {
            return;
        }

        const CHyprColor col = active ? g_state.theme.textActive : g_state.theme.textInact;
        const int        pt  = std::max(9, static_cast<int>(std::lround(11.0 * scale)));
        m_titleTex           = g_pHyprRenderer->renderText(title, col, pt, false, "Inter", maxW, 500);
        m_cachedTitle        = title;
        m_cachedActive       = active;
        m_cachedThemeMode    = g_state.theme.mode;
        m_cachedScale        = scale;
        m_cachedMaxW         = maxW;
    }

    void CClarityTitlebar::invalidateTitleCache() {
        m_titleTex.reset();
        m_cachedTitle.clear();
    }

    void CClarityTitlebar::draw(Render::CRenderContext& ctx, PHLMONITOR mon, float const& a,
                                const Render::SWindowRenderPresentation& presentation) {
        auto win = owningWindow();
        if (!Compat::validMappedWindow(win) || !mon || !g_state.titlebarEnabled)
            return;
        if (Compat::windowFullscreenModeInt(win) == 2 || win->isHidden())
            return;

        const CBox barGlobal = assignedBoxGlobal(&presentation);
        if (barGlobal.width <= 1.0 || barGlobal.height <= 1.0)
            return;

        const float scale    = mon->m_scale;
        const bool  active   = Compat::isWindowActive(win);
        // Use workspace/fade alpha instead of window opacity `a` (e.g. kitty's
        // 0.88 opacity rule) so the titlebar stays cleanly opaque while open
        // and never triggers Hyprland's semi-transparent blur/stencil flicker
        // on partial damage frames, while still fading smoothly on open/close.
        const float barAlpha = std::clamp(presentation.fadeAlpha * presentation.workspaceAlpha, 0.0f, 1.0f);

        CBox barLocal = barGlobal;
        barLocal.translate(-mon->m_position).scale(scale).round();

        // Solid macOS-style titlebar kept strictly inside `barLocal` (never
        // extending into the client surface's boundingBox). Top rect provides
        // rounded top corners; bottom half rect squares off the lower corners
        // so the join with the terminal surface is seamless with zero notch.
        const int    roundPx = std::min(static_cast<int>(std::lround(win->presentation().rounding() * scale)),
                                        std::max(0, static_cast<int>(std::floor(barLocal.height * 0.5))));
        const double halfH   = std::floor(barLocal.height * 0.5);

        CRectPassElement::SRectData bgData;
        bgData.box                   = barLocal;
        bgData.color                 = active ? g_state.theme.bgActive : g_state.theme.bgInactive;
        bgData.color.a              *= barAlpha;
        bgData.blur                  = false;
        bgData.round                 = roundPx;
        bgData.roundingPower         = win->presentation().roundingPower();
        bgData.workspacePresentation = presentation;
        Render::IHyprRenderer::addPassElement(ctx, makeUnique<CRectPassElement>(bgData));

        if (roundPx > 0 && barLocal.height > halfH) {
            CRectPassElement::SRectData lowerBg;
            lowerBg.box                   = CBox{barLocal.x, barLocal.y + halfH, barLocal.width, barLocal.height - halfH};
            lowerBg.color                 = bgData.color;
            lowerBg.blur                  = false;
            lowerBg.round                 = 0;
            lowerBg.workspacePresentation = presentation;
            Render::IHyprRenderer::addPassElement(ctx, makeUnique<CRectPassElement>(lowerBg));
        }

        // Subtle bottom hairline separator between titlebar and client surface
        const double sepH             = std::max(1.0, std::floor(static_cast<double>(scale)));
        CRectPassElement::SRectData sepData;
        sepData.box                   = CBox{barLocal.x, barLocal.y + barLocal.height - sepH, barLocal.width, sepH};
        sepData.color                 = g_state.theme.borderLine;
        sepData.color.a              *= barAlpha;
        sepData.workspacePresentation = presentation;
        Render::IHyprRenderer::addPassElement(ctx, makeUnique<CRectPassElement>(sepData));

        // macOS-style traffic light buttons (Close / Minimize / Maximize)
        const CHyprColor colors[3] = {
            g_state.theme.btnClose,
            g_state.theme.btnMin,
            g_state.theme.btnMax,
        };
        for (int i = 0; i < 3; ++i) {
            CBox btn = buttonRectGlobal(barGlobal, i);
            btn.translate(-mon->m_position).scale(scale).round();

            CRectPassElement::SRectData dot;
            dot.box   = btn;
            dot.color = (active || m_hoveredBtn >= 0) ? colors[i] : g_state.theme.btnInactive;
            if (m_hoveredBtn == i) {
                dot.color.r = std::min(1.0, dot.color.r + 0.10);
                dot.color.g = std::min(1.0, dot.color.g + 0.10);
                dot.color.b = std::min(1.0, dot.color.b + 0.10);
            }
            dot.color.a              *= barAlpha;
            dot.round                 = std::max(2, static_cast<int>(std::lround(btn.height * 0.5)));
            dot.roundingPower         = 2.0f;
            dot.workspacePresentation = presentation;
            Render::IHyprRenderer::addPassElement(ctx, makeUnique<CRectPassElement>(dot));
        }

        // Centered window title text
        const int buttonsClearance = static_cast<int>(std::lround((kButtonPadLeft + 3 * (kButtonSize + kButtonSpacing) + 12.0) * scale));
        const int maxTitleW        = static_cast<int>(barLocal.width) - 2 * buttonsClearance;
        ensureTitleTexture(Compat::windowTitle(win), active, scale, maxTitleW);
        if (m_titleTex && m_titleTex->ok()) {
            const double tw = std::min(m_titleTex->m_size.x, static_cast<double>(std::max(1, maxTitleW)));
            const double th = m_titleTex->m_size.y;
            const double tx = barLocal.x + std::floor((barLocal.width - tw) * 0.5);
            const double ty = barLocal.y + std::floor((barLocal.height - th) * 0.5);

            CTexPassElement::SRenderData texData;
            texData.tex                   = m_titleTex;
            texData.box                   = CBox{tx, ty, tw, th};
            texData.a                     = barAlpha;
            texData.workspacePresentation = presentation;
            Render::IHyprRenderer::addPassElement(ctx, makeUnique<CTexPassElement>(std::move(texData)));
        }
    }

    eDecorationType CClarityTitlebar::getDecorationType() {
        return DECORATION_CUSTOM;
    }

    void CClarityTitlebar::updateWindow(PHLWINDOW window) {
        if (g_pDecorationPositioner)
            g_pDecorationPositioner->repositionDeco(this);
        damageEntire();
    }

    void CClarityTitlebar::damageEntire() {
        const CBox b = assignedBoxGlobal();
        if (b.width > 0 && b.height > 0)
            Compat::damageBox(CBox{b.x - 4.0, b.y - 4.0, b.width + 8.0, b.height + 8.0});
    }

    bool CClarityTitlebar::onInputOnDeco(const eInputType type, const Vector2D& coords, std::any data) {
        auto win = owningWindow();
        if (!WM::isManagedWindow(win) || !g_state.titlebarEnabled)
            return false;

        if (type == INPUT_TYPE_MOTION) {
            const int hit = hitTestButton(coords);
            if (hit != m_hoveredBtn) {
                m_hoveredBtn = hit;
                damageEntire();
            }
            return true;
        }

        if (type == INPUT_TYPE_DRAG_START) {
            if (m_pressedBtn >= 0)
                return true;
            if (auto target = win->layoutTarget(); target && g_layoutManager) {
                WM::raiseActiveWindow(win);
                g_layoutManager->beginDragTarget(target, MBIND_MOVE, std::nullopt, true);
            }
            return true;
        }

        if (type == INPUT_TYPE_BUTTON) {
            IPointer::SButtonEvent ev{};
            try {
                ev = std::any_cast<IPointer::SButtonEvent>(data);
            } catch (...) {
                return false;
            }
            if (ev.button != BTN_LEFT)
                return false;

            const int hit = hitTestButton(coords);

            if (ev.state == WL_POINTER_BUTTON_STATE_PRESSED) {
                m_pressedBtn = hit;
                if (!Compat::isWindowActive(win))
                    WM::focusWindow(win);

                if (hit < 0) {
                    const auto now  = std::chrono::steady_clock::now();
                    const auto dtMs = std::chrono::duration_cast<std::chrono::milliseconds>(now - m_lastClickAt).count();
                    const double dist = std::hypot(coords.x - m_lastClickPos.x, coords.y - m_lastClickPos.y);
                    if (dtMs > 0 && dtMs <= 360 && dist <= 8.0) {
                        m_lastClickAt = {};
                        WM::toggleMaximize(win);
                        return true;
                    }
                    m_lastClickAt  = now;
                    m_lastClickPos = coords;
                }
                return true;
            }

            if (ev.state == WL_POINTER_BUTTON_STATE_RELEASED) {
                const int releasedOn = (hit >= 0 && hit == m_pressedBtn) ? hit : -1;
                m_pressedBtn         = -1;
                if (releasedOn == 0) {
                    win->sendClose();
                } else if (releasedOn == 1) {
                    WM::minimize(win);
                } else if (releasedOn == 2) {
                    WM::toggleMaximize(win);
                }
                return true;
            }
        }

        return false;
    }

    eDecorationLayer CClarityTitlebar::getDecorationLayer() {
        return DECORATION_LAYER_UNDER;
    }

    uint64_t CClarityTitlebar::getDecorationFlags() {
        return DECORATION_ALLOWS_MOUSE_INPUT | DECORATION_PART_OF_MAIN_WINDOW;
    }

    std::string CClarityTitlebar::getDisplayName() {
        return "ClarityTitlebar";
    }

    namespace Titlebar {

        bool shouldAttach(const PHLWINDOW& win) {
            if (!g_state.titlebarEnabled || !WM::isManagedWindow(win))
                return false;
            return g_state.titlebarClasses.contains(Compat::windowClass(win));
        }

        void syncForWindow(const PHLWINDOW& win) {
            if (!Compat::validWindow(win))
                return;
            auto it = g_state.windows.find(win.get());
            if (it == g_state.windows.end())
                return;

            const bool want = shouldAttach(win);
            auto       cur  = it->second.titlebarDeco.lock();

            if (want && !cur) {
                auto deco               = makeShared<CClarityTitlebar>(win);
                it->second.titlebarDeco = deco;
                HyprlandAPI::addWindowDecoration(g_state.handle, win, std::move(deco));
                if (g_pDecorationPositioner)
                    g_pDecorationPositioner->onWindowUpdate(win);
                Compat::damageWindowAndMonitor(win);
            } else if (!want && cur) {
                HyprlandAPI::removeWindowDecoration(g_state.handle, cur.get());
                it->second.titlebarDeco.reset();
                if (g_pDecorationPositioner)
                    g_pDecorationPositioner->onWindowUpdate(win);
                Compat::damageWindowAndMonitor(win);
            }
        }

        void syncAll() {
            WM::pruneExpiredEntries();
            for (auto& [raw, entry] : g_state.windows) {
                if (auto win = entry.window.lock())
                    syncForWindow(win);
            }
        }

        void removeAll() {
            for (auto& [raw, entry] : g_state.windows) {
                if (auto cur = entry.titlebarDeco.lock()) {
                    HyprlandAPI::removeWindowDecoration(g_state.handle, cur.get());
                    entry.titlebarDeco.reset();
                    if (auto win = entry.window.lock(); Compat::validWindow(win)) {
                        if (g_pDecorationPositioner)
                            g_pDecorationPositioner->onWindowUpdate(win);
                        Compat::damageWindowAndMonitor(win);
                    }
                }
            }
        }

        void setTheme(const std::string& mode) {
            if (mode == "light") {
                g_state.theme.mode        = "light";
                g_state.theme.bgActive    = CHyprColor{0xf4 / 255.0, 0xf6 / 255.0, 0xfa / 255.0, 1.0};
                g_state.theme.bgInactive  = CHyprColor{0xeb / 255.0, 0xee / 255.0, 0xf4 / 255.0, 0.96};
                g_state.theme.textActive  = CHyprColor{0x18 / 255.0, 0x1e / 255.0, 0x29 / 255.0, 0.95};
                g_state.theme.textInact   = CHyprColor{0x5a / 255.0, 0x64 / 255.0, 0x73 / 255.0, 0.72};
                g_state.theme.borderLine  = CHyprColor{0.0, 0.0, 0.0, 0.08};
                g_state.theme.btnInactive = CHyprColor{0xb0 / 255.0, 0xb8 / 255.0, 0xc4 / 255.0, 0.85};
            } else if (mode == "warm") {
                g_state.theme.mode        = "warm";
                g_state.theme.bgActive    = CHyprColor{0xfa / 255.0, 0xf3 / 255.0, 0xe6 / 255.0, 1.0};
                g_state.theme.bgInactive  = CHyprColor{0xf2 / 255.0, 0xe8 / 255.0, 0xd8 / 255.0, 0.96};
                g_state.theme.textActive  = CHyprColor{0x2a / 255.0, 0x21 / 255.0, 0x18 / 255.0, 0.96};
                g_state.theme.textInact   = CHyprColor{0x7e / 255.0, 0x6c / 255.0, 0x59 / 255.0, 0.76};
                g_state.theme.borderLine  = CHyprColor{0x2a / 255.0, 0x1a / 255.0, 0x08 / 255.0, 0.12};
                g_state.theme.btnInactive = CHyprColor{0xc4 / 255.0, 0xb4 / 255.0, 0x9e / 255.0, 0.85};
            } else {
                g_state.theme.mode        = "dark";
                g_state.theme.bgActive    = CHyprColor{0x18 / 255.0, 0x1d / 255.0, 0x28 / 255.0, 1.0};
                g_state.theme.bgInactive  = CHyprColor{0x15 / 255.0, 0x19 / 255.0, 0x23 / 255.0, 0.96};
                g_state.theme.textActive  = CHyprColor{0xe8 / 255.0, 0xee / 255.0, 0xf7 / 255.0, 0.96};
                g_state.theme.textInact   = CHyprColor{0x9a / 255.0, 0xa4 / 255.0, 0xb2 / 255.0, 0.72};
                g_state.theme.borderLine  = CHyprColor{1.0, 1.0, 1.0, 0.08};
                g_state.theme.btnInactive = CHyprColor{0x6c / 255.0, 0x73 / 255.0, 0x80 / 255.0, 0.75};
            }

            for (auto& [raw, entry] : g_state.windows) {
                if (auto cur = entry.titlebarDeco.lock()) {
                    static_cast<CClarityTitlebar*>(cur.get())->invalidateTitleCache();
                    cur->damageEntire();
                }
            }
        }

        void onWindowTitleChanged(const PHLWINDOW& win) {
            if (!Compat::validWindow(win))
                return;
            auto it = g_state.windows.find(win.get());
            if (it == g_state.windows.end())
                return;
            if (auto cur = it->second.titlebarDeco.lock()) {
                static_cast<CClarityTitlebar*>(cur.get())->invalidateTitleCache();
                cur->damageEntire();
            }
        }

    } // namespace Titlebar

} // namespace Clarity
