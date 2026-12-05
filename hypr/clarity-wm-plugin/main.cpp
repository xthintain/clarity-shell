// clarity-wm — native Hyprland 0.57+ window-management plugin for Clarity Shell.
//
// Replaces special:minimized workarounds and geometry-locked FSMODE_MAXIMIZED:
//   1. Native in-place minimize via CWindow::setHidden(bool) — windows stay on
//      their original workspace (strict workspace isolation, zero special:minimized).
//   2. Native geometry maximize — suppresses Hyprland's locked FSMODE_MAXIMIZED
//      on client maximize requests and instead sizes the floating window to the
//      monitor's workarea (logicalBoxMinusReserved), keeping borders/corners
//      freely resizable, drag-to-unmaximize responsive, and normal Z-order intact.
//   3. Native `hyprctl clarity ...` Socket1 IPC + `claritywm>>...` Socket2 events
//      + `clarity:*` dispatchers for Quickshell Dock / Switcher / keybinds.
//
// Lifecycle safety: zero raw function hooks; every listener, dispatcher, and
// IPC command is unregistered and every hidden window is unhidden on PLUGIN_EXIT.
#define WLR_USE_UNSTABLE

#include <hyprland/src/Compositor.hpp>
#include <hyprland/src/desktop/state/FocusState.hpp>
#include <hyprland/src/desktop/state/WindowState.hpp>
#include <hyprland/src/desktop/view/window/Window.hpp>
#include <hyprland/src/desktop/view/window/WindowBackend.hpp>
#include <hyprland/src/desktop/view/window/WindowFullscreenPolicy.hpp>
#include <hyprland/src/desktop/view/window/WindowMetadata.hpp>
#include <hyprland/src/event/EventBus.hpp>
#include <hyprland/src/ipc/s1/S1.hpp>
#include <hyprland/src/ipc/s2/S2.hpp>
#include <hyprland/src/layout/target/Target.hpp>
#include <hyprland/src/managers/fullscreen/FullscreenController.hpp>
#include <hyprland/src/output/Monitor.hpp>
#include <hyprland/src/plugins/PluginAPI.hpp>
#include <hyprland/src/render/Renderer.hpp>
#include <hyprland/src/workspace/HLWorkspace.hpp>

#include "globals.hpp"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <format>
#include <sstream>
#include <stdexcept>
#include <string>
#include <string_view>
#include <vector>

namespace {

    constexpr double kMaxMarginX      = 6.0;
    constexpr double kMaxMarginTop    = 6.0;
    constexpr double kMaxMarginBottom = 4.0;

    bool isIgnoredClass(const std::string& cls) {
        return cls.empty() || cls == "fcitx" || cls == "fcitx5" || cls == "ibus-ui-gtk3";
    }

    bool isManagedWindow(const PHLWINDOW& win) {
        if (!Desktop::View::validMapped(win))
            return false;
        const auto& cls = win->metadata().appID();
        if (isIgnoredClass(cls))
            return false;
        const auto traits = win->backend().traits();
        if (traits.overrideRedirect)
            return false;
        return true;
    }

    int64_t workspaceNumericId(const PHLWORKSPACE& ws) {
        if (!ws)
            return 0;
        if (ws->type() == Workspace::eWorkspaceType::SPECIAL)
            return 0;
        auto num = ws->numberedID();
        return num.has_value() ? static_cast<int64_t>(*num) : 0;
    }

    int64_t activeWorkspaceNumericId() {
        auto fs = Desktop::focusState();
        if (!fs)
            return 0;
        auto mon = fs->monitor();
        if (!mon || !mon->m_activeWorkspace)
            return 0;
        return workspaceNumericId(mon->m_activeWorkspace);
    }

    std::string addrHex(const PHLWINDOW& win) {
        return std::format("0x{:x}", reinterpret_cast<uintptr_t>(win.get()));
    }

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
        if (auto& s2 = IPC::Socket2::sock())
            s2->postEvent(IPC::Socket2::SEvent{"claritywm", data});
    }

    void damageWindowAndMonitor(const PHLWINDOW& win) {
        if (!g_pHyprRenderer || !win)
            return;
        g_pHyprRenderer->damageWindow(win, true);
        if (auto mon = win->m_monitor.lock())
            g_pHyprRenderer->damageMonitor(mon);
    }

    void pruneExpiredEntries() {
        std::erase_if(g_windowEntries, [](const auto& kv) { return kv.second.window.expired(); });
    }

    PHLWINDOW findWindowByAddr(std::string_view token) {
        while (!token.empty() && (token.front() == ' ' || token.front() == '\t'))
            token.remove_prefix(1);
        while (!token.empty() && (token.back() == ' ' || token.back() == '\t' || token.back() == '\r' || token.back() == '\n'))
            token.remove_suffix(1);
        if (token.empty())
            return nullptr;
        if (token == "active") {
            auto fs = Desktop::focusState();
            return fs ? fs->window() : nullptr;
        }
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
        auto mon = win->m_monitor.lock();
        if (!mon) {
            auto fs = Desktop::focusState();
            mon     = fs ? fs->monitor() : nullptr;
        }
        if (!mon)
            return CBox{0, 0, 1280, 720};

        CBox area = mon->logicalBoxMinusReserved();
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
        auto mon = win->m_monitor.lock();
        if (!mon) {
            auto fs = Desktop::focusState();
            mon     = fs ? fs->monitor() : nullptr;
        }
        if (!mon)
            return in;

        CBox area = mon->logicalBoxMinusReserved();
        CBox out  = in;
        const bool looksAlreadyMaximized =
            out.width >= area.width - 24.0 && out.height >= area.height - 24.0;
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

    SClarityWindowEntry* ensureEntry(PHLWINDOW win);

    bool clarityMinimize(PHLWINDOW win) {
        if (!isManagedWindow(win))
            return false;

        auto* entry = ensureEntry(win);
        if (!entry)
            return false;
        if (entry->minimized && win->isHidden())
            return true;

        if (auto& fc = Fullscreen::controller(); fc && fc->isFullscreen(win))
            fc->setFullscreenMode(win, Fullscreen::FSMODE_NONE, Fullscreen::FSMODE_NONE);

        entry->minimized    = true;
        entry->minimizedSeq = ++g_minimizeSeq;

        const bool wasActive = Desktop::focusState() && Desktop::focusState()->isWindowActive(win);
        auto       ws        = win->m_workspace;
        const auto wsId      = workspaceNumericId(ws);

        win->setHidden(true);
        win->backend().setMinimized(true);
        damageWindowAndMonitor(win);

        if (wasActive && Desktop::focusState()) {
            PHLWINDOW nextCandidate = nullptr;
            if (auto& wstate = Desktop::windowState()) {
                // Iterate from top of Z-order stack (back to front) to pick the
                // topmost remaining visible window on the same workspace.
                const auto& wins = wstate->windows();
                for (auto it = wins.rbegin(); it != wins.rend(); ++it) {
                    const auto& cand = *it;
                    if (!cand || cand == win)
                        continue;
                    if (cand->m_workspace != ws)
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

        postClarityEvent(std::format("minimize,{},{}", addrHex(win), wsId));
        return true;
    }

    bool clarityUnminimize(PHLWINDOW win, bool focusAndRaise = true) {
        if (!Desktop::View::validMapped(win))
            return false;

        auto* entry = ensureEntry(win);
        if (entry) {
            entry->minimized    = false;
            entry->minimizedSeq = 0;
        }

        const bool wasHidden = win->isHidden();
        win->setHidden(false);
        win->backend().setMinimized(false);
        damageWindowAndMonitor(win);

        if (focusAndRaise) {
            if (auto& wstate = Desktop::windowState())
                wstate->raise(win);
            if (auto fs = Desktop::focusState())
                fs->fullWindowFocus(win, Desktop::FOCUS_REASON_OTHER);
        }

        if (wasHidden || entry)
            postClarityEvent(std::format("unminimize,{},{}", addrHex(win), workspaceNumericId(win->m_workspace)));
        return true;
    }

    bool claritySetMaximized(PHLWINDOW win, bool wantMax) {
        if (!isManagedWindow(win))
            return false;

        auto* entry = ensureEntry(win);
        if (!entry)
            return false;

        if (wantMax) {
            if (entry->minimized || win->isHidden())
                clarityUnminimize(win, false);

            if (auto& fc = Fullscreen::controller(); fc && fc->isFullscreen(win))
                fc->setFullscreenMode(win, Fullscreen::FSMODE_NONE, Fullscreen::FSMODE_NONE);

            if (auto target = win->layoutTarget(); target && !target->floating())
                target->setFloating(true);

            if (!entry->maximized) {
                CBox cur = win->getWindowMainSurfaceBox();
                if (cur.width >= 120.0 && cur.height >= 80.0) {
                    entry->savedBox = cur;
                    if (auto mon = win->m_monitor.lock())
                        entry->savedMonitorName = mon->m_name;
                }
            }

            const CBox maxBox          = computeMaxBox(win);
            entry->suppressResizeReset = true;
            entry->maximized           = true;
            if (auto target = win->layoutTarget())
                target->setPositionGlobal(maxBox);
            win->sendWindowSize(true);
            win->backend().setMaximized(true);
            entry->suppressResizeReset = false;

            if (auto& wstate = Desktop::windowState())
                wstate->raise(win);
            if (auto fs = Desktop::focusState(); fs && !fs->isWindowActive(win))
                fs->fullWindowFocus(win, Desktop::FOCUS_REASON_OTHER);
            damageWindowAndMonitor(win);

            postClarityEvent(std::format("maximize,{},1", addrHex(win)));
            return true;
        }

        // Unmaximize
        if (!entry->maximized) {
            if (auto& fc = Fullscreen::controller(); fc && fc->isFullscreen(win, Fullscreen::FSMODE_MAXIMIZED))
                fc->setFullscreenMode(win, Fullscreen::FSMODE_NONE, Fullscreen::FSMODE_NONE);
            win->backend().setMaximized(false);
            return true;
        }

        const CBox restoreBox      = clampBoxToMonitor(entry->savedBox, win);
        entry->suppressResizeReset = true;
        entry->maximized           = false;
        if (auto target = win->layoutTarget())
            target->setPositionGlobal(restoreBox);
        win->sendWindowSize(true);
        win->backend().setMaximized(false);
        entry->suppressResizeReset = false;

        damageWindowAndMonitor(win);
        postClarityEvent(std::format("maximize,{},0", addrHex(win)));
        return true;
    }

    bool clarityToggleMaximize(PHLWINDOW win) {
        if (!isManagedWindow(win))
            return false;
        auto* entry = ensureEntry(win);
        if (!entry)
            return false;
        return claritySetMaximized(win, !entry->maximized);
    }

    bool clarityFocusWindow(PHLWINDOW win) {
        if (!Desktop::View::validMapped(win))
            return false;
        auto* entry = ensureEntry(win);
        if (win->isHidden() || (entry && entry->minimized))
            return clarityUnminimize(win, true);
        if (auto& wstate = Desktop::windowState())
            wstate->raise(win);
        if (auto fs = Desktop::focusState())
            fs->fullWindowFocus(win, Desktop::FOCUS_REASON_OTHER);
        damageWindowAndMonitor(win);
        return true;
    }

    bool clarityRestoreLastOnWs(int64_t wsId) {
        if (wsId <= 0)
            wsId = activeWorkspaceNumericId();
        if (wsId <= 0)
            return false;

        PHLWINDOW best    = nullptr;
        uint64_t  bestSeq = 0;

        pruneExpiredEntries();
        for (const auto& [raw, entry] : g_windowEntries) {
            auto win = entry.window.lock();
            if (!Desktop::View::validMapped(win))
                continue;
            if (!entry.minimized && !win->isHidden())
                continue;
            if (workspaceNumericId(win->m_workspace) != wsId)
                continue;
            if (!best || entry.minimizedSeq > bestSeq) {
                best    = win;
                bestSeq = entry.minimizedSeq;
            }
        }
        if (!best)
            return false;
        return clarityUnminimize(best, true);
    }

    SClarityWindowEntry* ensureEntry(PHLWINDOW win) {
        if (!Desktop::View::valid(win))
            return nullptr;

        pruneExpiredEntries();

        auto* key = win.get();
        if (auto it = g_windowEntries.find(key); it != g_windowEntries.end())
            return &it->second;

        // Suppress Hyprland's built-in FSMODE_MAXIMIZED hijack on managed windows
        // so CSD maximize requests flow cleanly into our geometry-maximize handler.
        if (!isIgnoredClass(win->metadata().appID()) && !win->backend().traits().overrideRedirect)
            win->fullscreenPolicy().setRequestSuppression({.fullscreen = false, .maximize = true, .fullscreenOutput = false});

        PHLWINDOWREF weakWin = win;

        auto stateReqListener = win->backend().m_events.stateRequest.listen(
            [weakWin](const Desktop::View::SBackendStateRequest& req) {
                auto w = weakWin.lock();
                if (!isManagedWindow(w))
                    return;
                if (req.minimized.value_or(false)) {
                    clarityMinimize(w);
                    return;
                }
                if (req.maximized.has_value()) {
                    claritySetMaximized(w, *req.maximized);
                }
            });

        // Dragging the titlebar of a maximized window restores its saved size
        // cleanly, matching Windows/macOS drag-to-unmaximize behavior.
        auto moveReqListener = win->backend().m_events.moveRequest.listen([weakWin]() {
            auto w = weakWin.lock();
            if (!isManagedWindow(w))
                return;
            auto it = g_windowEntries.find(w.get());
            if (it == g_windowEntries.end() || !it->second.maximized)
                return;
            claritySetMaximized(w, false);
        });

        // Resizing any border/corner of a maximized window automatically clears
        // the maximized flag so the window scales freely and updates CSD icons.
        // Compare against layoutTarget()->position() (goal geometry) rather than
        // getWindowMainSurfaceBox() (mid-animation frame) so the maximize spring
        // animation itself never falsely resets maximized.
        auto resizeListener = win->m_events.resize.listen([weakWin]() {
            auto w = weakWin.lock();
            if (!isManagedWindow(w))
                return;
            auto it = g_windowEntries.find(w.get());
            if (it == g_windowEntries.end() || !it->second.maximized || it->second.suppressResizeReset)
                return;
            auto target    = w->layoutTarget();
            const CBox cur = target ? target->position() : w->getWindowMainSurfaceBox();
            const CBox max = computeMaxBox(w);
            if (std::abs(cur.width - max.width) > 24.0 || std::abs(cur.height - max.height) > 24.0) {
                it->second.maximized = false;
                w->backend().setMaximized(false);
                postClarityEvent(std::format("maximize,{},0", addrHex(w)));
            }
        });

        auto [it, _] = g_windowEntries.emplace(
            key,
            SClarityWindowEntry{
                .window              = weakWin,
                .stateReqListener    = std::move(stateReqListener),
                .moveReqListener     = std::move(moveReqListener),
                .resizeListener      = std::move(resizeListener),
                .minimized           = win->isHidden(),
                .minimizedSeq        = 0,
                .maximized           = false,
                .suppressResizeReset = false,
                .savedBox            = {},
                .savedMonitorName    = {},
            });
        return &it->second;
    }

    std::string buildWindowsJson() {
        pruneExpiredEntries();
        std::string out = "[";
        bool        first = true;

        auto fs        = Desktop::focusState();
        auto activeWin = fs ? fs->window() : nullptr;

        if (auto& wstate = Desktop::windowState()) {
            for (const auto& w : wstate->windows()) {
                if (!isManagedWindow(w))
                    continue;

                auto* entry      = ensureEntry(w);
                const bool isMin = w->isHidden() || (entry && entry->minimized);
                const bool isMax = entry && entry->maximized;
                const auto ws    = w->m_workspace;
                const auto wsId  = workspaceNumericId(ws);
                const auto wsName = ws ? ws->addressableName() : std::string{};
                auto       mon   = w->m_monitor.lock();
                const auto monName = mon ? mon->m_name : std::string{};

                int fsMode = 0;
                if (auto& fc = Fullscreen::controller()) {
                    const auto modes = fc->getFullscreenModes(w);
                    if (modes.internal == Fullscreen::FSMODE_FULLSCREEN)
                        fsMode = 2;
                    else if (modes.internal == Fullscreen::FSMODE_MAXIMIZED)
                        fsMode = 1;
                }

                if (!first)
                    out += ",";
                first = false;

                out += std::format(
                    "{{\"address\":\"{}\",\"class\":\"{}\",\"title\":\"{}\","
                    "\"workspaceId\":{},\"workspaceName\":\"{}\",\"monitor\":\"{}\","
                    "\"minimized\":{},\"maximized\":{},\"active\":{},\"floating\":{},"
                    "\"fullscreen\":{},\"minimizedSeq\":{}}}",
                    addrHex(w),
                    jsonEscape(w->metadata().appID()),
                    jsonEscape(w->metadata().title()),
                    wsId,
                    jsonEscape(wsName),
                    jsonEscape(monName),
                    isMin ? "true" : "false",
                    isMax ? "true" : "false",
                    (activeWin && activeWin == w && !isMin) ? "true" : "false",
                    w->isFloating() ? "true" : "false",
                    fsMode,
                    entry ? entry->minimizedSeq : 0ULL);
            }
        }
        out += "]";
        return out;
    }

    std::vector<std::string> splitWhitespace(const std::string& s) {
        std::vector<std::string> tokens;
        std::istringstream       iss(s);
        std::string              tok;
        while (iss >> tok)
            tokens.push_back(std::move(tok));
        return tokens;
    }

    std::vector<std::string> splitCommas(const std::string& s) {
        std::vector<std::string> parts;
        std::size_t              start = 0;
        while (start <= s.size()) {
            const auto pos = s.find(',', start);
            if (pos == std::string::npos) {
                if (start < s.size())
                    parts.push_back(s.substr(start));
                break;
            }
            if (pos > start)
                parts.push_back(s.substr(start, pos - start));
            start = pos + 1;
        }
        return parts;
    }

    IPC::Socket1::SResponse handleClarityIPC(const IPC::Socket1::SRequest& req) {
        auto tokens = splitWhitespace(req.command);
        if (tokens.empty() || tokens[0] != "clarity")
            return {"error: unknown command"};
        if (tokens.size() == 1 || tokens[1] == "ping")
            return {"clarity-wm 0.3"};

        const std::string& sub = tokens[1];

        if (sub == "windows")
            return {buildWindowsJson()};

        if (sub == "minimize") {
            auto win = findWindowByAddr(tokens.size() >= 3 ? tokens[2] : "active");
            return {clarityMinimize(win) ? "ok" : "noop"};
        }

        if (sub == "unminimize") {
            if (tokens.size() < 3)
                return {"error: missing address"};
            auto win = findWindowByAddr(tokens[2]);
            return {clarityUnminimize(win, true) ? "ok" : "not-found"};
        }

        if (sub == "maximize") {
            auto win = findWindowByAddr(tokens.size() >= 3 ? tokens[2] : "active");
            return {clarityToggleMaximize(win) ? "ok" : "noop"};
        }

        if (sub == "focus") {
            if (tokens.size() < 3)
                return {"error: missing address"};
            auto win = findWindowByAddr(tokens[2]);
            return {clarityFocusWindow(win) ? "ok" : "not-found"};
        }

        if (sub == "restore-last") {
            int64_t wsId = 0;
            if (tokens.size() >= 3) {
                try {
                    wsId = std::stoll(tokens[2]);
                } catch (...) {
                    wsId = 0;
                }
            }
            return {clarityRestoreLastOnWs(wsId) ? "ok" : "empty"};
        }

        if (sub == "minimize-ws" || sub == "unminimize-ws") {
            if (tokens.size() < 4)
                return {"error: usage clarity (un)minimize-ws <wsId> <addr1,addr2,...>"};
            int64_t wsId = 0;
            try {
                wsId = std::stoll(tokens[2]);
            } catch (...) {
                return {"error: invalid wsId"};
            }
            if (wsId <= 0)
                return {"error: wsId must be positive"};

            auto      addrs = splitCommas(tokens[3]);
            PHLWINDOW last  = nullptr;
            int       count = 0;

            for (const auto& a : addrs) {
                auto w = findWindowByAddr(a);
                if (!w || workspaceNumericId(w->m_workspace) != wsId)
                    continue;
                if (sub == "minimize-ws") {
                    if (clarityMinimize(w))
                        ++count;
                } else {
                    if (clarityUnminimize(w, false)) {
                        last = w;
                        ++count;
                    }
                }
            }
            if (sub == "unminimize-ws" && last)
                clarityFocusWindow(last);
            return {count > 0 ? "ok" : "noop"};
        }

        return {"error: unknown clarity subcommand"};
    }

} // namespace

APICALL EXPORT std::string PLUGIN_API_VERSION() {
    return HYPRLAND_API_VERSION;
}

APICALL EXPORT PLUGIN_DESCRIPTION_INFO PLUGIN_INIT(HANDLE handle) {
    PHANDLE = handle;

    if (std::string(__hyprland_api_get_hash()) != std::string(__hyprland_api_get_client_hash())) {
        HyprlandAPI::addNotification(PHANDLE,
            "[clarity-wm] Version mismatch (headers vs running Hyprland)",
            CHyprColor{1.0, 0.2, 0.2, 1.0}, 5000);
        throw std::runtime_error("[clarity-wm] Version mismatch");
    }

    g_windowEntries.clear();
    g_minimizeSeq = 0;

    g_pWindowOpenListener = Event::bus()->m_events.window.open.listen([](PHLWINDOW window) {
        ensureEntry(window);
    });

    g_pWindowDestroyListener = Event::bus()->m_events.window.destroy.listen([](PHLWINDOWREF weakWin) {
        if (auto* raw = weakWin.get())
            g_windowEntries.erase(raw);
        pruneExpiredEntries();
    });

    // If an external activator focuses a hidden window, unhide it cleanly.
    g_pWindowActiveListener = Event::bus()->m_events.window.active.listen(
        [](PHLWINDOW window, Desktop::eFocusReason /*reason*/) {
            if (!Desktop::View::validMapped(window))
                return;
            auto it = g_windowEntries.find(window.get());
            if (it != g_windowEntries.end() && (it->second.minimized || window->isHidden()))
                clarityUnminimize(window, false);
        });

    if (auto& ws = Desktop::windowState()) {
        for (const auto& win : ws->windows())
            ensureEntry(win);
    }

    g_pClarityIpcCmd = HyprlandAPI::registerHyprCtlCommand(
        PHANDLE,
        IPC::Socket1::SCommand{
            .name    = "clarity",
            .match   = IPC::Socket1::COMMAND_MATCH_PREFIX,
            .handler = handleClarityIPC,
        });

    HyprlandAPI::addDispatcherV2(PHANDLE, "clarity:minimize", [](std::string arg) -> SDispatchResult {
        auto win = findWindowByAddr(arg.empty() ? "active" : arg);
        clarityMinimize(win);
        return {};
    });

    HyprlandAPI::addDispatcherV2(PHANDLE, "clarity:unminimize", [](std::string arg) -> SDispatchResult {
        auto win = findWindowByAddr(arg);
        clarityUnminimize(win, true);
        return {};
    });

    HyprlandAPI::addDispatcherV2(PHANDLE, "clarity:restore-last", [](std::string arg) -> SDispatchResult {
        int64_t wsId = 0;
        if (!arg.empty()) {
            try {
                wsId = std::stoll(arg);
            } catch (...) {
                wsId = 0;
            }
        }
        clarityRestoreLastOnWs(wsId);
        return {};
    });

    HyprlandAPI::addDispatcherV2(PHANDLE, "clarity:maximize", [](std::string arg) -> SDispatchResult {
        auto win = findWindowByAddr(arg.empty() ? "active" : arg);
        clarityToggleMaximize(win);
        return {};
    });

    HyprlandAPI::addLuaFunction(PHANDLE, "clarity", "minimize", [](lua_State*) -> int {
        auto fs = Desktop::focusState();
        clarityMinimize(fs ? fs->window() : nullptr);
        return 0;
    });

    HyprlandAPI::addLuaFunction(PHANDLE, "clarity", "restore_last", [](lua_State*) -> int {
        clarityRestoreLastOnWs(0);
        return 0;
    });

    HyprlandAPI::addLuaFunction(PHANDLE, "clarity", "maximize", [](lua_State*) -> int {
        auto fs = Desktop::focusState();
        clarityToggleMaximize(fs ? fs->window() : nullptr);
        return 0;
    });

    HyprlandAPI::addNotification(PHANDLE,
        "[clarity-wm] Loaded: native hide-in-place minimize & resizable geometry maximize",
        CHyprColor{0.2, 1.0, 0.2, 1.0}, 3000);

    return {"clarity-wm", "Native hide-in-place minimize, resizable geometry maximize, and Clarity IPC", "xthintain", "0.3"};
}

APICALL EXPORT void PLUGIN_EXIT() {
    // Unhide every minimized window and clear maximize suppression so unloading
    // never leaves invisible zombie windows or stale policy flags.
    for (auto& [raw, entry] : g_windowEntries) {
        if (auto win = entry.window.lock(); Desktop::View::valid(win)) {
            if (entry.minimized || win->isHidden()) {
                win->setHidden(false);
                win->backend().setMinimized(false);
                damageWindowAndMonitor(win);
            }
            win->fullscreenPolicy().setRequestSuppression({});
        }
    }

    if (g_pClarityIpcCmd) {
        HyprlandAPI::unregisterHyprCtlCommand(PHANDLE, g_pClarityIpcCmd);
        g_pClarityIpcCmd.reset();
    }

    HyprlandAPI::removeDispatcher(PHANDLE, "clarity:minimize");
    HyprlandAPI::removeDispatcher(PHANDLE, "clarity:unminimize");
    HyprlandAPI::removeDispatcher(PHANDLE, "clarity:restore-last");
    HyprlandAPI::removeDispatcher(PHANDLE, "clarity:maximize");

    HyprlandAPI::removeLuaFunction(PHANDLE, "clarity", "minimize");
    HyprlandAPI::removeLuaFunction(PHANDLE, "clarity", "restore_last");
    HyprlandAPI::removeLuaFunction(PHANDLE, "clarity", "maximize");

    g_pWindowOpenListener.reset();
    g_pWindowDestroyListener.reset();
    g_pWindowActiveListener.reset();
    g_windowEntries.clear();
}
