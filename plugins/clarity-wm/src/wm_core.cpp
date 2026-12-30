#include "wm_core.hpp"
#include "geom_memory.hpp"
#include "titlebar.hpp"

#include <algorithm>
#include <cmath>
#include <format>
#include <unordered_set>

namespace Clarity::WM {

    namespace {

        const std::unordered_set<std::string> kIgnoredClasses = {
            "fcitx",
            "fcitx5",
            "ibus-ui-gtk3",
            "polkit-gnome-authentication-agent-1",
            "org.kde.polkit-kde-authentication-agent-1",
            "hyprpolkitagent",
            "snipaste",
            "Snipaste",
        };

        std::string jsonEscape(const std::string& s) {
            std::string out;
            out.reserve(s.size() + 8);
            for (unsigned char c : s) {
                switch (c) {
                    case '"': out += "\\\""; break;
                    case '\\': out += "\\\\"; break;
                    case '\b': out += "\\b"; break;
                    case '\f': out += "\\f"; break;
                    case '\n': out += "\\n"; break;
                    case '\r': out += "\\r"; break;
                    case '\t': out += "\\t"; break;
                    default:
                        if (c < 0x20)
                            out += std::format("\\u{:04x}", static_cast<unsigned int>(c));
                        else
                            out.push_back(static_cast<char>(c));
                        break;
                }
            }
            return out;
        }

        void postClarityEvent(const std::string& data) {
            Compat::postSocket2Event("claritywm", data);
        }

    } // namespace

    bool isIgnoredClass(const std::string& cls) {
        return !cls.empty() && kIgnoredClasses.contains(cls);
    }

    bool isManagedWindow(const PHLWINDOW& win) {
        if (!Compat::validMappedWindow(win))
            return false;
        if (win->backend().traits().overrideRedirect)
            return false;
        const auto cls = Compat::windowClass(win);
        if (isIgnoredClass(cls))
            return false;
        // Ignore anonymous popups (empty class AND either empty title or a
        // popup/system X11 window type). Keep real Wayland and XWayland
        // application windows that omit app_id/WM_CLASS (e.g. WeChatAppEx
        // mini programs).
        if (cls.empty()) {
            if (Compat::windowTitle(win).empty())
                return false;
            if (win->backend().isX11() && Compat::isX11PopupOrSystemType(win))
                return false;
        }
        return true;
    }

    int64_t activeWorkspaceNumericId() {
        auto fs = Desktop::focusState();
        if (!fs)
            return 0;
        auto mon = fs->monitor();
        if (!mon || !mon->m_activeWorkspace)
            return 0;
        return Compat::workspaceNumericId(mon->m_activeWorkspace);
    }

    void pruneExpiredEntries() {
        std::erase_if(g_state.windows, [](const auto& kv) { return kv.second.window.expired(); });
    }

    PHLWINDOW findWindowByAddr(std::string_view token) {
        while (!token.empty() && (token.front() == ' ' || token.front() == '\t'))
            token.remove_prefix(1);
        while (!token.empty() &&
               (token.back() == ' ' || token.back() == '\t' || token.back() == '\r' || token.back() == '\n'))
            token.remove_suffix(1);
        if (token.empty())
            return nullptr;
        if (token == "active")
            return Compat::activeWindow();
        if (token.starts_with("address:"))
            token.remove_prefix(8);
        if (token.starts_with("0x") || token.starts_with("0X"))
            token.remove_prefix(2);
        if (token.empty())
            return nullptr;

        uintptr_t parsed = 0;
        for (char ch : token) {
            parsed <<= 4;
            if (ch >= '0' && ch <= '9')
                parsed |= static_cast<uintptr_t>(ch - '0');
            else if (ch >= 'a' && ch <= 'f')
                parsed |= static_cast<uintptr_t>(10 + (ch - 'a'));
            else if (ch >= 'A' && ch <= 'F')
                parsed |= static_cast<uintptr_t>(10 + (ch - 'A'));
            else
                return nullptr;
        }

        if (auto& ws = Desktop::windowState()) {
            for (const auto& w : ws->windows()) {
                if (w && reinterpret_cast<uintptr_t>(w.get()) == parsed)
                    return w;
            }
        }
        return nullptr;
    }

    CBox computeMaxBox(const PHLWINDOW& win) {
        auto mon  = Compat::windowMonitor(win);
        CBox area = Compat::monitorWorkArea(mon);
        CBox box  = area;
        if (area.width > 200.0 && area.height > 200.0) {
            box.x += kMaxMarginX;
            box.y += kMaxMarginTop;
            box.width  = std::max(320.0, area.width - 2.0 * kMaxMarginX);
            box.height = std::max(240.0, area.height - kMaxMarginTop - kMaxMarginBottom);
        }
        return box;
    }

    CBox clampBoxToMonitor(const CBox& in, const PHLWINDOW& win) {
        auto mon = Compat::windowMonitor(win);
        if (!mon)
            return in;

        CBox       area                  = Compat::monitorWorkArea(mon);
        CBox       out                   = in;
        const bool looksAlreadyMaximized = out.width >= area.width - 24.0 && out.height >= area.height - 24.0;
        if (out.width < 240.0 || out.height < 160.0 || looksAlreadyMaximized) {
            out.width  = std::max(420.0, std::floor(area.width * 0.72));
            out.height = std::max(300.0, std::floor(area.height * 0.78));
            out.x      = area.x + std::floor((area.width - out.width) * 0.5);
            out.y      = area.y + std::floor((area.height - out.height) * 0.5);
            return out;
        }

        out.width  = std::min(out.width, std::max(320.0, area.width - 2.0 * kMaxMarginX));
        out.height = std::min(out.height, std::max(240.0, area.height - kMaxMarginTop - kMaxMarginBottom));
        if (out.x < area.x - 40.0 || out.x > area.x + area.width - 80.0)
            out.x = area.x + std::floor((area.width - out.width) * 0.5);
        if (out.y < area.y - 20.0 || out.y > area.y + area.height - 80.0)
            out.y = area.y + std::floor((area.height - out.height) * 0.5);
        return out;
    }

    void ensureWindowFloating(const PHLWINDOW& win) {
        if (!isManagedWindow(win))
            return;
        if (Compat::windowFullscreenModeInt(win) != 0)
            return;
        if (auto target = win->layoutTarget(); target && !target->floating())
            target->setFloating(true);
    }

    void raiseActiveWindow(const PHLWINDOW& win) {
        if (!isManagedWindow(win))
            return;
        ensureWindowFloating(win);

        // Clear true fullscreen (2) occlusion from other windows on the same
        // workspace so switching via Dock/Switcher never traps the active window.
        if (win->m_workspace && win->m_workspace->type() != Workspace::eWorkspaceType::SPECIAL) {
            if (auto& wstate = Desktop::windowState()) {
                for (const auto& other : wstate->windows()) {
                    if (!other || other == win || other->m_workspace != win->m_workspace)
                        continue;
                    if (Compat::windowFullscreenModeInt(other) == 2)
                        Compat::unsetFullscreen(other);
                }
            }
        }

        if (auto& wstate = Desktop::windowState())
            wstate->raise(win);
    }

    bool minimize(PHLWINDOW win) {
        if (!isManagedWindow(win))
            return false;

        auto* entry = ensureEntry(win);
        if (!entry)
            return false;
        if (entry->minimized && win->isHidden())
            return true;

        Compat::unsetFullscreen(win);

        entry->minimized    = true;
        entry->minimizedSeq = ++g_state.minimizeSeq;

        const bool wasActive = Compat::isWindowActive(win);
        auto       ws        = win->m_workspace;
        const auto wsId      = Compat::workspaceNumericId(ws);

        win->setHidden(true);
        win->setSuspended(true);
        win->backend().setMinimized(true);
        Compat::damageWindowAndMonitor(win);

        if (wasActive && Desktop::focusState()) {
            PHLWINDOW nextCandidate = nullptr;
            if (auto& wstate = Desktop::windowState()) {
                const auto& wins = wstate->windows();
                for (auto it = wins.rbegin(); it != wins.rend(); ++it) {
                    const auto& cand = *it;
                    if (!cand || cand == win || cand->m_workspace != ws)
                        continue;
                    if (!isManagedWindow(cand) || cand->isHidden() || !cand->focusAvailable())
                        continue;
                    nextCandidate = cand;
                    break;
                }
            }
            if (nextCandidate)
                Desktop::focusState()->fullWindowFocus(nextCandidate, Desktop::FOCUS_REASON_OTHER);
            else
                Desktop::focusState()->resetWindowFocus();
        }

        postClarityEvent(std::format("minimize,{},{}", Compat::windowAddrHex(win), wsId));
        return true;
    }

    bool unminimize(PHLWINDOW win, bool focusAndRaise) {
        if (!Compat::validMappedWindow(win))
            return false;

        auto* entry = ensureEntry(win);
        if (entry) {
            entry->minimized    = false;
            entry->minimizedSeq = 0;
        }

        const bool wasHidden = win->isHidden();
        win->setHidden(false);
        win->setSuspended(false);
        win->backend().setMinimized(false);
        Compat::damageWindowAndMonitor(win);

        if (focusAndRaise)
            Compat::focusAndRaise(win);

        if (wasHidden || entry)
            postClarityEvent(
                std::format("unminimize,{},{}", Compat::windowAddrHex(win), Compat::workspaceNumericId(win->m_workspace)));
        return true;
    }

    bool restoreLastOnWs(int64_t wsId) {
        if (wsId <= 0)
            wsId = activeWorkspaceNumericId();
        if (wsId <= 0)
            return false;

        PHLWINDOW best    = nullptr;
        uint64_t  bestSeq = 0;

        pruneExpiredEntries();
        for (const auto& [raw, entry] : g_state.windows) {
            auto win = entry.window.lock();
            if (!Compat::validMappedWindow(win))
                continue;
            if (!entry.minimized && !win->isHidden())
                continue;
            if (Compat::workspaceNumericId(win->m_workspace) != wsId)
                continue;
            if (!best || entry.minimizedSeq > bestSeq) {
                best    = win;
                bestSeq = entry.minimizedSeq;
            }
        }
        if (!best)
            return false;
        return unminimize(best, true);
    }

    bool setMaximized(PHLWINDOW win, bool wantMax) {
        if (!isManagedWindow(win))
            return false;

        auto* entry = ensureEntry(win);
        if (!entry)
            return false;

        if (wantMax) {
            if (entry->minimized || win->isHidden())
                unminimize(win, false);

            Compat::unsetFullscreen(win);
            ensureWindowFloating(win);

            if (!entry->maximized && entry->snappedZone == eSnapZone::NONE) {
                CBox cur = Compat::windowGoalBox(win);
                if (cur.width >= 120.0 && cur.height >= 80.0) {
                    entry->savedBox = cur;
                    if (auto mon = Compat::windowMonitor(win))
                        entry->savedMonitorName = mon->m_name;
                }
            }

            const CBox maxBox           = computeMaxBox(win);
            entry->suppressResizeReset  = true;
            entry->maximized            = true;
            entry->snappedZone          = eSnapZone::NONE;
            entry->lastMaximizeChangeAt = std::chrono::steady_clock::now();
            Compat::setFloatingGeometry(win, maxBox);
            Compat::syncClientMaximized(win, true);
            win->sendWindowSize(true);
            entry->suppressResizeReset  = false;

            Compat::focusAndRaise(win);
            Compat::damageWindowAndMonitor(win);

            postClarityEvent(std::format("maximize,{},1", Compat::windowAddrHex(win)));
            return true;
        }

        // Unmaximize
        if (!entry->maximized && entry->snappedZone == eSnapZone::NONE) {
            if (Compat::windowFullscreenModeInt(win) == 1)
                Compat::unsetFullscreen(win);
            Compat::syncClientMaximized(win, false);
            return true;
        }

        const CBox restoreBox       = clampBoxToMonitor(entry->savedBox, win);
        entry->suppressResizeReset  = true;
        entry->maximized            = false;
        entry->snappedZone          = eSnapZone::NONE;
        entry->lastMaximizeChangeAt = std::chrono::steady_clock::now();
        Compat::setFloatingGeometry(win, restoreBox);
        Compat::syncClientMaximized(win, false);
        win->sendWindowSize(true);
        entry->suppressResizeReset  = false;

        Compat::damageWindowAndMonitor(win);
        postClarityEvent(std::format("maximize,{},0", Compat::windowAddrHex(win)));
        return true;
    }

    bool toggleMaximize(PHLWINDOW win) {
        if (!isManagedWindow(win))
            return false;
        auto* entry = ensureEntry(win);
        if (!entry)
            return false;
        return setMaximized(win, !entry->maximized);
    }

    bool restoreForDrag(PHLWINDOW win) {
        if (g_state.inDragUnmaximize || !isManagedWindow(win))
            return false;

        auto it = g_state.windows.find(win.get());
        if (it == g_state.windows.end())
            return false;
        if (!it->second.maximized && it->second.snappedZone == eSnapZone::NONE)
            return false;

        auto target = win->layoutTarget();
        if (!target)
            return setMaximized(win, false);

        g_state.inDragUnmaximize = true;

        CBox           restoreBox = clampBoxToMonitor(it->second.savedBox, win);
        const Vector2D mouse      = Compat::mousePos();
        const CBox     curBox     = target->position();
        double         ratioX     = 0.5;
        if (curBox.width > 1.0)
            ratioX = std::clamp((mouse.x - curBox.x) / curBox.width, 0.08, 0.92);
        const double offsetY = std::clamp(mouse.y - curBox.y, 10.0, 36.0);

        restoreBox.x = std::floor(mouse.x - ratioX * restoreBox.width);
        restoreBox.y = std::floor(mouse.y - offsetY);

        if (auto mon = Compat::windowMonitor(win)) {
            const CBox area = Compat::monitorWorkArea(mon);
            restoreBox.y    = std::max(area.y, std::min(restoreBox.y, area.y + area.height - 48.0));
            restoreBox.x    = std::max(area.x - restoreBox.width + 80.0,
                                       std::min(restoreBox.x, area.x + area.width - 80.0));
        }

        bool wasDragging  = false;
        bool wasExclusive = false;
        if (g_layoutManager && g_layoutManager->dragController()) {
            auto& dc = g_layoutManager->dragController();
            if (dc->target() == target && dc->mode() == MBIND_MOVE) {
                wasDragging  = true;
                wasExclusive = dc->exclusiveDeviceGrab();
                g_layoutManager->endDragTarget();
            }
        }

        const bool wasMaximized         = it->second.maximized;
        it->second.suppressResizeReset  = true;
        it->second.maximized            = false;
        it->second.snappedZone          = eSnapZone::NONE;
        it->second.lastMaximizeChangeAt = std::chrono::steady_clock::now();
        Compat::setFloatingGeometry(win, restoreBox);
        Compat::syncClientMaximized(win, false);
        win->sendWindowSize(true);
        it->second.suppressResizeReset  = false;

        if (wasDragging && g_layoutManager)
            g_layoutManager->beginDragTarget(target, MBIND_MOVE, std::nullopt, wasExclusive);

        Compat::damageWindowAndMonitor(win);
        if (wasMaximized)
            postClarityEvent(std::format("maximize,{},0", Compat::windowAddrHex(win)));
        else
            postClarityEvent(std::format("snap,{},none", Compat::windowAddrHex(win)));

        g_state.inDragUnmaximize = false;
        return true;
    }

    bool focusWindow(PHLWINDOW win) {
        if (!Compat::validMappedWindow(win))
            return false;
        auto* entry = ensureEntry(win);
        if (win->isHidden() || (entry && entry->minimized))
            return unminimize(win, true);
        raiseActiveWindow(win);
        Compat::focusAndRaise(win);
        Compat::damageWindowAndMonitor(win);
        return true;
    }

    bool closeWindow(PHLWINDOW win) {
        if (!Compat::validMappedWindow(win))
            return false;
        win->sendClose();
        return true;
    }

    SClarityWindowEntry* ensureEntry(PHLWINDOW win) {
        if (!Compat::validWindow(win))
            return nullptr;

        pruneExpiredEntries();

        auto* key = win.get();
        if (auto it = g_state.windows.find(key); it != g_state.windows.end()) {
            const bool wantTitlebar = Titlebar::shouldAttach(win);
            const bool hasTitlebar  = !it->second.titlebarDeco.expired();
            if (wantTitlebar != hasTitlebar)
                Titlebar::syncForWindow(win);
            return &it->second;
        }

        if (isManagedWindow(win))
            win->fullscreenPolicy().setRequestSuppression({.fullscreen = false, .maximize = true, .fullscreenOutput = false});

        PHLWINDOWREF weakWin = win;

        auto stateReqListener = win->backend().m_events.stateRequest.listen(
            [weakWin](const Desktop::View::SBackendStateRequest& req) {
                auto w = weakWin.lock();
                if (!isManagedWindow(w))
                    return;
                if (req.minimized.value_or(false)) {
                    minimize(w);
                    return;
                }
                if (req.maximized.has_value()) {
                    auto*      cur       = ensureEntry(w);
                    bool       want      = *req.maximized;
                    const auto now       = std::chrono::steady_clock::now();
                    const auto elapsedMs = cur
                        ? std::chrono::duration_cast<std::chrono::milliseconds>(now - cur->lastMaximizeChangeAt).count()
                        : 1000LL;
                    if (want && cur && cur->maximized) {
                        if (elapsedMs < 180)
                            return;
                        want = false;
                    } else if (!want && cur && !cur->maximized) {
                        const CBox box = Compat::windowGoalBox(w);
                        const CBox max = computeMaxBox(w);
                        if (std::abs(box.width - max.width) <= 32.0 && std::abs(box.height - max.height) <= 32.0)
                            cur->maximized = true;
                    }
                    setMaximized(w, want);
                }
            });

        auto resizeListener = win->m_events.resize.listen([weakWin]() {
            auto w = weakWin.lock();
            if (!isManagedWindow(w))
                return;
            auto it = g_state.windows.find(w.get());
            if (it == g_state.windows.end() || it->second.suppressResizeReset)
                return;
            GeomMemory::onWindowResized(w);
            if (!it->second.maximized && it->second.snappedZone == eSnapZone::NONE)
                return;
            if (it->second.maximized) {
                const CBox cur = Compat::windowGoalBox(w);
                const CBox max = computeMaxBox(w);
                if (std::abs(cur.width - max.width) > 24.0 || std::abs(cur.height - max.height) > 24.0) {
                    it->second.maximized = false;
                    Compat::syncClientMaximized(w, false);
                    postClarityEvent(std::format("maximize,{},0", Compat::windowAddrHex(w)));
                }
            }
        });

        auto [it, _] = g_state.windows.emplace(
            key,
            SClarityWindowEntry{
                .window               = weakWin,
                .stateReqListener     = std::move(stateReqListener),
                .resizeListener       = std::move(resizeListener),
                .titlebarDeco         = {},
                .minimized            = win->isHidden(),
                .minimizedSeq         = 0,
                .maximized            = false,
                .snappedZone          = eSnapZone::NONE,
                .suppressResizeReset  = false,
                .savedBox             = {},
                .savedMonitorName     = {},
                .lastMaximizeChangeAt = {},
                .openedAt             = std::chrono::steady_clock::now(),
                .initialBox           = {},
                .openedAsAuxiliary    = false,
                .geomRestored         = false,
                .userResized          = false,
                .userMoved            = false,
                .hadSameClassOpen     = false,
            });

        Compat::advertiseWmCapabilities(win);
        Titlebar::syncForWindow(win);
        return &it->second;
    }

    std::string buildWindowsJson() {
        pruneExpiredEntries();
        std::string out   = "[";
        bool        first = true;
        auto        act   = Compat::activeWindow();

        if (auto& wstate = Desktop::windowState()) {
            for (const auto& w : wstate->windows()) {
                if (!isManagedWindow(w))
                    continue;

                auto*      entry   = ensureEntry(w);
                const bool isMin   = w->isHidden() || (entry && entry->minimized);
                const bool isMax   = entry && entry->maximized;
                const auto ws      = w->m_workspace;
                const auto wsId    = Compat::workspaceNumericId(ws);
                const auto wsName  = ws ? ws->addressableName() : std::string{};
                auto       mon     = w->m_monitor.lock();
                const auto monName = mon ? mon->m_name : std::string{};
                const int  fsMode  = Compat::windowFullscreenModeInt(w);
                CBox       box     = w->getWindowMainSurfaceBox();
                if (box.width <= 1.0 || box.height <= 1.0)
                    box = Compat::windowGoalBox(w);

                if (!first)
                    out += ",";
                first = false;

                out += std::format(
                    "{{\"address\":\"{}\",\"class\":\"{}\",\"title\":\"{}\","
                    "\"workspaceId\":{},\"workspaceName\":\"{}\",\"monitor\":\"{}\","
                    "\"x\":{},\"y\":{},\"width\":{},\"height\":{},"
                    "\"minimized\":{},\"maximized\":{},\"active\":{},\"floating\":{},"
                    "\"fullscreen\":{},\"minimizedSeq\":{}}}",
                    Compat::windowAddrHex(w),
                    jsonEscape(Compat::windowClass(w)),
                    jsonEscape(Compat::windowTitle(w)),
                    wsId,
                    jsonEscape(wsName),
                    jsonEscape(monName),
                    static_cast<int>(std::lround(box.x)),
                    static_cast<int>(std::lround(box.y)),
                    static_cast<int>(std::lround(box.width)),
                    static_cast<int>(std::lround(box.height)),
                    isMin ? "true" : "false",
                    isMax ? "true" : "false",
                    (act && act == w && !isMin) ? "true" : "false",
                    w->isFloating() ? "true" : "false",
                    fsMode,
                    entry ? entry->minimizedSeq : 0ULL);
            }
        }
        out += "]";
        return out;
    }

} // namespace Clarity::WM
