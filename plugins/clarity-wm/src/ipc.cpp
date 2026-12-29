#include "ipc.hpp"
#include "geom_memory.hpp"
#include "snap.hpp"
#include "state.hpp"
#include "titlebar.hpp"
#include "wm_core.hpp"
#include "xwayland_drag.hpp"

#include <format>
#include <lua.hpp>
#include <sstream>
#include <string>
#include <vector>

namespace Clarity::IPCBridge {

    namespace {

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
                return {std::format("clarity-wm {}", kPluginVersion)};

            const std::string& sub = tokens[1];

            if (sub == "status") {
                return {std::format(
                    "{{\"version\":\"{}\",\"titlebar\":{},\"snap\":{},\"xwaylandDrag\":{},\"theme\":\"{}\"}}",
                    kPluginVersion,
                    g_state.titlebarEnabled ? "true" : "false",
                    g_state.snapEnabled ? "true" : "false",
                    XWaylandDrag::isHooked() ? "true" : "false",
                    g_state.theme.mode)};
            }

            if (sub == "windows")
                return {WM::buildWindowsJson()};

            if (sub == "minimize") {
                auto win = WM::findWindowByAddr(tokens.size() >= 3 ? tokens[2] : "active");
                return {WM::minimize(win) ? "ok" : "noop"};
            }

            if (sub == "unminimize") {
                if (tokens.size() < 3)
                    return {"error: missing address"};
                auto win = WM::findWindowByAddr(tokens[2]);
                return {WM::unminimize(win, true) ? "ok" : "not-found"};
            }

            if (sub == "maximize") {
                auto win = WM::findWindowByAddr(tokens.size() >= 3 ? tokens[2] : "active");
                return {WM::toggleMaximize(win) ? "ok" : "noop"};
            }

            if (sub == "focus") {
                if (tokens.size() < 3)
                    return {"error: missing address"};
                auto win = WM::findWindowByAddr(tokens[2]);
                return {WM::focusWindow(win) ? "ok" : "not-found"};
            }

            if (sub == "close") {
                if (tokens.size() < 3)
                    return {"error: missing address"};
                auto addrs = splitCommas(tokens[2]);
                int  count = 0;
                for (const auto& a : addrs) {
                    if (WM::closeWindow(WM::findWindowByAddr(a)))
                        ++count;
                }
                return {count > 0 ? "ok" : "not-found"};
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
                return {WM::restoreLastOnWs(wsId) ? "ok" : "empty"};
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
                    auto w = WM::findWindowByAddr(a);
                    if (!w || Compat::workspaceNumericId(w->m_workspace) != wsId)
                        continue;
                    if (sub == "minimize-ws") {
                        if (WM::minimize(w))
                            ++count;
                    } else {
                        if (WM::unminimize(w, false)) {
                            last = w;
                            ++count;
                        }
                    }
                }
                if (sub == "unminimize-ws" && last)
                    WM::focusWindow(last);
                return {count > 0 ? "ok" : "noop"};
            }

            if (sub == "snap") {
                if (tokens.size() < 3)
                    return {"error: usage clarity snap <left|right|top|tl|tr|bl|br|restore|enable|disable> [addr]"};
                if (tokens[2] == "enable") {
                    g_state.snapEnabled = true;
                    return {"ok"};
                }
                if (tokens[2] == "disable") {
                    g_state.snapEnabled = false;
                    Snap::clearPreview();
                    return {"ok"};
                }
                if (tokens[2] == "step") {
                    if (tokens.size() < 4)
                        return {"error: usage clarity snap step <left|right|up|down> [addr]"};
                    auto win = WM::findWindowByAddr(tokens.size() >= 5 ? tokens[4] : "active");
                    return {Snap::snapStep(win, tokens[3]) ? "ok" : "noop"};
                }
                auto            win  = WM::findWindowByAddr(tokens.size() >= 4 ? tokens[3] : "active");
                const eSnapZone zone = (tokens[2] == "restore" || tokens[2] == "none") ? eSnapZone::NONE : Snap::parseZoneName(tokens[2]);
                return {Snap::snapWindow(win, zone) ? "ok" : "noop"};
            }

            if (sub == "theme") {
                if (tokens.size() < 3)
                    return {g_state.theme.mode};
                Titlebar::setTheme(tokens[2]);
                return {"ok"};
            }

            if (sub == "titlebar") {
                if (tokens.size() < 3 || tokens[2] == "list") {
                    std::string out;
                    for (const auto& c : g_state.titlebarClasses) {
                        if (!out.empty())
                            out += ",";
                        out += c;
                    }
                    return {out};
                }
                if (tokens[2] == "enable") {
                    g_state.titlebarEnabled = true;
                    Titlebar::syncAll();
                    return {"ok"};
                }
                if (tokens[2] == "disable") {
                    g_state.titlebarEnabled = false;
                    Titlebar::syncAll();
                    return {"ok"};
                }
                if (tokens[2] == "add" && tokens.size() >= 4) {
                    g_state.titlebarClasses.insert(tokens[3]);
                    Titlebar::syncAll();
                    return {"ok"};
                }
                if (tokens[2] == "remove" && tokens.size() >= 4) {
                    g_state.titlebarClasses.erase(tokens[3]);
                    Titlebar::syncAll();
                    return {"ok"};
                }
                return {"error: usage clarity titlebar <list|enable|disable|add <class>|remove <class>>"};
            }

            if (sub == "geom") {
                if (tokens.size() < 3 || tokens[2] == "list")
                    return {GeomMemory::buildListJson()};
                if (tokens[2] == "inspect") {
                    auto win = WM::findWindowByAddr(tokens.size() >= 4 ? tokens[3] : "active");
                    return {GeomMemory::buildInspectJson(win)};
                }
                if (tokens[2] == "forget" && tokens.size() >= 4)
                    return {GeomMemory::forgetClass(tokens[3]) ? "ok" : "not-found"};
                return {"error: usage clarity geom <list|inspect [addr|active]|forget <class|*>>"};
            }

            return {"error: unknown clarity subcommand"};
        }

    } // namespace

    void registerAll() {
        g_state.ipcCmd = HyprlandAPI::registerHyprCtlCommand(
            g_state.handle,
            IPC::Socket1::SCommand{
                .name    = "clarity",
                .match   = IPC::Socket1::COMMAND_MATCH_PREFIX,
                .handler = handleClarityIPC,
            });

        HyprlandAPI::addDispatcherV2(g_state.handle, "clarity:minimize", [](std::string arg) -> SDispatchResult {
            WM::minimize(WM::findWindowByAddr(arg.empty() ? "active" : arg));
            return {};
        });

        HyprlandAPI::addDispatcherV2(g_state.handle, "clarity:unminimize", [](std::string arg) -> SDispatchResult {
            WM::unminimize(WM::findWindowByAddr(arg), true);
            return {};
        });

        HyprlandAPI::addDispatcherV2(g_state.handle, "clarity:restore-last", [](std::string arg) -> SDispatchResult {
            int64_t wsId = 0;
            if (!arg.empty()) {
                try {
                    wsId = std::stoll(arg);
                } catch (...) {
                    wsId = 0;
                }
            }
            WM::restoreLastOnWs(wsId);
            return {};
        });

        HyprlandAPI::addDispatcherV2(g_state.handle, "clarity:maximize", [](std::string arg) -> SDispatchResult {
            WM::toggleMaximize(WM::findWindowByAddr(arg.empty() ? "active" : arg));
            return {};
        });

        HyprlandAPI::addDispatcherV2(g_state.handle, "clarity:snap", [](std::string arg) -> SDispatchResult {
            auto tokens = splitWhitespace(arg);
            if (tokens.empty())
                return {};
            if (tokens[0] == "step" && tokens.size() >= 2) {
                auto win = WM::findWindowByAddr(tokens.size() >= 3 ? tokens[2] : "active");
                Snap::snapStep(win, tokens[1]);
                return {};
            }
            auto            win  = WM::findWindowByAddr(tokens.size() >= 2 ? tokens[1] : "active");
            const eSnapZone zone = (tokens[0] == "restore" || tokens[0] == "none") ? eSnapZone::NONE : Snap::parseZoneName(tokens[0]);
            Snap::snapWindow(win, zone);
            return {};
        });

        HyprlandAPI::addDispatcherV2(g_state.handle, "clarity:snap-step", [](std::string arg) -> SDispatchResult {
            auto tokens = splitWhitespace(arg);
            if (tokens.empty())
                return {};
            auto win = WM::findWindowByAddr(tokens.size() >= 2 ? tokens[1] : "active");
            Snap::snapStep(win, tokens[0]);
            return {};
        });

        HyprlandAPI::addLuaFunction(g_state.handle, "clarity", "minimize", [](lua_State* L) -> int {
            lua_pushboolean(L, WM::minimize(Compat::activeWindow()) ? 1 : 0);
            return 1;
        });

        HyprlandAPI::addLuaFunction(g_state.handle, "clarity", "restore_last", [](lua_State* L) -> int {
            lua_pushboolean(L, WM::restoreLastOnWs(0) ? 1 : 0);
            return 1;
        });

        HyprlandAPI::addLuaFunction(g_state.handle, "clarity", "maximize", [](lua_State* L) -> int {
            lua_pushboolean(L, WM::toggleMaximize(Compat::activeWindow()) ? 1 : 0);
            return 1;
        });

        HyprlandAPI::addLuaFunction(g_state.handle, "clarity", "snap_left", [](lua_State* L) -> int {
            lua_pushboolean(L, Snap::snapStep(Compat::activeWindow(), "left") ? 1 : 0);
            return 1;
        });

        HyprlandAPI::addLuaFunction(g_state.handle, "clarity", "snap_right", [](lua_State* L) -> int {
            lua_pushboolean(L, Snap::snapStep(Compat::activeWindow(), "right") ? 1 : 0);
            return 1;
        });

        HyprlandAPI::addLuaFunction(g_state.handle, "clarity", "snap_up", [](lua_State* L) -> int {
            lua_pushboolean(L, Snap::snapStep(Compat::activeWindow(), "up") ? 1 : 0);
            return 1;
        });

        HyprlandAPI::addLuaFunction(g_state.handle, "clarity", "snap_down", [](lua_State* L) -> int {
            lua_pushboolean(L, Snap::snapStep(Compat::activeWindow(), "down") ? 1 : 0);
            return 1;
        });
    }

    void unregisterAll() {
        if (g_state.ipcCmd) {
            HyprlandAPI::unregisterHyprCtlCommand(g_state.handle, g_state.ipcCmd);
            g_state.ipcCmd.reset();
        }

        HyprlandAPI::removeDispatcher(g_state.handle, "clarity:minimize");
        HyprlandAPI::removeDispatcher(g_state.handle, "clarity:unminimize");
        HyprlandAPI::removeDispatcher(g_state.handle, "clarity:restore-last");
        HyprlandAPI::removeDispatcher(g_state.handle, "clarity:maximize");
        HyprlandAPI::removeDispatcher(g_state.handle, "clarity:snap");
        HyprlandAPI::removeDispatcher(g_state.handle, "clarity:snap-step");

        HyprlandAPI::removeLuaFunction(g_state.handle, "clarity", "minimize");
        HyprlandAPI::removeLuaFunction(g_state.handle, "clarity", "restore_last");
        HyprlandAPI::removeLuaFunction(g_state.handle, "clarity", "maximize");
        HyprlandAPI::removeLuaFunction(g_state.handle, "clarity", "snap_left");
        HyprlandAPI::removeLuaFunction(g_state.handle, "clarity", "snap_right");
        HyprlandAPI::removeLuaFunction(g_state.handle, "clarity", "snap_up");
        HyprlandAPI::removeLuaFunction(g_state.handle, "clarity", "snap_down");
    }

} // namespace Clarity::IPCBridge
