#include "geom_memory.hpp"
#include "wm_core.hpp"

#include <algorithm>
#include <cctype>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <cstdlib>
#include <filesystem>
#include <format>
#include <fstream>
#include <mutex>
#include <optional>
#include <sstream>
#include <string>
#include <string_view>
#include <thread>
#include <unordered_map>
#include <unordered_set>
#include <utility>
#include <vector>

namespace Clarity::GeomMemory {

    namespace {

        constexpr int    kMinSavedWidth     = 420;
        constexpr int    kMinSavedHeight    = 300;
        constexpr double kMinImplicitWidth  = 560.0;
        constexpr double kMinImplicitHeight = 380.0;
        constexpr long   kOpenSettleMs      = 450;
        constexpr double kCascadeStep       = 28.0;

        struct SGeomEntry {
            int                w = 0;
            int                h = 0;
            std::optional<int> x;
            std::optional<int> y;
            std::string        monitor;
        };

        std::unordered_map<std::string, SGeomEntry> g_entries;

        const std::unordered_set<std::string> kExcludedClasses = {
            "kitty",
            "com.mitchellh.ghostty",
            "foot",
            "Alacritty",
            "pavucontrol",
            "org.pulseaudio.pavucontrol",
            "nm-connection-editor",
            "blueman-manager",
            "xdg-desktop-portal-gtk",
            "xdg-desktop-portal-hyprland",
            "polkit-gnome-authentication-agent-1",
            "org.kde.polkit-kde-authentication-agent-1",
            "hyprpolkitagent",
        };

        std::filesystem::path stateFilePath() {
            const char* xdg = std::getenv("XDG_STATE_HOME");
            if (xdg && *xdg)
                return std::filesystem::path(xdg) / "clarity" / "window-sizes.tsv";
            const char* home = std::getenv("HOME");
            if (home && *home)
                return std::filesystem::path(home) / ".local" / "state" / "clarity" / "window-sizes.tsv";
            return {};
        }

        std::string sanitizeField(const std::string& in) {
            std::string out;
            out.reserve(in.size());
            for (char c : in) {
                if (c != '\t' && c != '\r' && c != '\n')
                    out.push_back(c);
            }
            return out;
        }

        std::string toLowerAscii(std::string_view in) {
            std::string out;
            out.reserve(in.size());
            for (unsigned char c : in)
                out.push_back(static_cast<char>(std::tolower(c)));
            return out;
        }

        std::string trimWhitespace(std::string_view in) {
            std::size_t a = 0;
            std::size_t b = in.size();
            while (a < b && std::isspace(static_cast<unsigned char>(in[a])))
                ++a;
            while (b > a && std::isspace(static_cast<unsigned char>(in[b - 1])))
                --b;
            return std::string(in.substr(a, b - a));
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

        bool isAuxiliaryRole(const std::string& rawRole) {
            if (rawRole.empty())
                return false;
            const auto role = toLowerAscii(trimWhitespace(rawRole));
            if (role.empty() || role == "browser" || role == "main" || role == "normal" || role == "window")
                return false;
            static constexpr std::string_view kAuxRoleTokens[] = {
                "pop-up",
                "popup",
                "dialog",
                "alert",
                "bubble",
                "splash",
                "login",
                "signin",
                "sign-in",
                "auth",
                "oauth",
                "about",
                "preferences",
                "settings",
                "picture-in-picture",
                "pip",
                "tooltip",
                "notification",
                "toast",
                "chooser",
                "picker",
                "filechooser",
                "file-chooser",
                "devtools",
                "inspector",
                "call",
                "quick",
                "mini",
            };
            for (const auto tok : kAuxRoleTokens) {
                if (role.find(tok) != std::string::npos)
                    return true;
            }
            return false;
        }

        bool isAuxiliaryTitle(const std::string& rawTitle) {
            const auto trimmed = trimWhitespace(rawTitle);
            if (trimmed.empty())
                return false;
            const auto lower = toLowerAscii(trimmed);

            // Always exclude Picture-in-Picture overlays regardless of formatting.
            if (lower == "picture-in-picture" || lower == "picture in picture" || trimmed == "画中画")
                return true;

            // Never misclassify document/browser page titles formatted as "Page Title - App Name".
            if (trimmed.size() > 36 || trimmed.find(" - ") != std::string::npos ||
                trimmed.find(" — ") != std::string::npos)
                return false;

            static const std::unordered_set<std::string> kExactAuxTitlesLower = {
                "login",
                "log in",
                "sign in",
                "signin",
                "authenticate",
                "authentication",
                "authorization",
                "updating",
                "updater",
                "splash",
                "confirm",
                "about",
                "properties",
                "open",
                "open file",
                "save",
                "save as",
                "select file",
                "select folder",
                "choose file",
                "image viewer",
                "picture viewer",
                "video call",
                "voice call",
            };
            if (kExactAuxTitlesLower.contains(lower))
                return true;

            static const std::unordered_set<std::string> kExactAuxTitlesUtf8 = {
                "登录",
                "登陆",
                "微信登录",
                "QQ登录",
                "扫码登录",
                "身份验证",
                "授权",
                "正在更新",
                "确认",
                "提示",
                "属性",
                "打开",
                "打开文件",
                "保存",
                "另存为",
                "选择文件",
                "选择文件夹",
                "图片查看",
                "视频通话",
                "语音通话",
            };
            return kExactAuxTitlesUtf8.contains(trimmed);
        }

        std::string classifyAuxiliary(const PHLWINDOW& win, const Compat::SWindowGeomMeta& meta) {
            if (meta.hasParent)
                return "has-parent";
            if (meta.isModal)
                return "modal";
            if (meta.isTransient)
                return "transient";
            if (meta.isXdgDialog)
                return "xdg-dialog";
            if (meta.noInitialFocus)
                return "no-initial-focus";
            if (meta.isX11NonNormalType)
                return "x11-non-normal-type";
            if (meta.hasFixedSize)
                return "fixed-size";
            if (meta.hasCompactMaxSize)
                return "compact-max-size";
            if (meta.suggestsFloat)
                return "suggests-float";
            if (isAuxiliaryRole(meta.windowRole))
                return "aux-role";
            if (isAuxiliaryTitle(Compat::windowTitle(win)) || isAuxiliaryTitle(meta.initialTitle))
                return "aux-title";
            return {};
        }

        bool isExcluded(const PHLWINDOW& win) {
            if (!WM::isManagedWindow(win))
                return true;
            if (Compat::windowFullscreenModeInt(win) != 0)
                return true;
            if (Compat::isWindowPinned(win))
                return true;
            const auto cls = sanitizeField(Compat::windowClass(win));
            if (cls.empty() || kExcludedClasses.contains(cls))
                return true;
            const auto title = Compat::windowTitle(win);
            if (title == "Picture-in-Picture" || title == "Picture in picture" || title == "画中画")
                return true;
            auto it = g_state.windows.find(win.get());
            if (it != g_state.windows.end() &&
                (it->second.maximized || it->second.snappedZone != eSnapZone::NONE))
                return true;
            return false;
        }

        bool hasOtherPrimarySameClass(const PHLWINDOW& win, double* largestOtherArea = nullptr) {
            if (largestOtherArea)
                *largestOtherArea = 0.0;
            const auto cls = sanitizeField(Compat::windowClass(win));
            if (cls.empty())
                return false;

            bool found = false;
            if (auto& ws = Desktop::windowState()) {
                for (const auto& other : ws->windows()) {
                    if (!other || other == win || !WM::isManagedWindow(other))
                        continue;
                    if (sanitizeField(Compat::windowClass(other)) != cls)
                        continue;
                    const auto ometa = Compat::inspectWindowGeomMeta(other);
                    if (!classifyAuxiliary(other, ometa).empty())
                        continue;
                    found = true;
                    if (largestOtherArea) {
                        const CBox obox = Compat::windowGoalBox(other);
                        *largestOtherArea = std::max(*largestOtherArea, obox.width * obox.height);
                    }
                }
            }
            return found;
        }

        bool overlapsVisibleSameClass(const PHLWINDOW& win, const std::string& cls, double x, double y) {
            if (auto& ws = Desktop::windowState()) {
                for (const auto& other : ws->windows()) {
                    if (!other || other == win || !WM::isManagedWindow(other))
                        continue;
                    if (other->isHidden() || !other->isFloating())
                        continue;
                    if (other->m_workspace != win->m_workspace)
                        continue;
                    if (sanitizeField(Compat::windowClass(other)) != cls)
                        continue;
                    const CBox obox = Compat::windowGoalBox(other);
                    if (std::abs(obox.x - x) <= 12.0 && std::abs(obox.y - y) <= 12.0)
                        return true;
                }
            }
            return false;
        }

        std::mutex                                                   g_writeMtx;
        std::condition_variable                                      g_writeCv;
        std::thread                                                  g_writeThread;
        bool                                                         g_writerStop = false;
        std::optional<std::pair<std::filesystem::path, std::string>> g_pendingWrite;

        std::string serializeEntries() {
            std::ostringstream out;
            for (const auto& [cls, e] : g_entries) {
                const auto safeCls = sanitizeField(cls);
                const auto safeMon = sanitizeField(e.monitor);
                if (safeCls.empty() || kExcludedClasses.contains(safeCls))
                    continue;
                if (e.w < kMinSavedWidth || e.h < kMinSavedHeight)
                    continue;
                out << safeCls << '\t' << e.w << '\t' << e.h << '\t';
                if (e.x.has_value())
                    out << *e.x;
                out << '\t';
                if (e.y.has_value())
                    out << *e.y;
                out << '\t' << safeMon << '\n';
            }
            return out.str();
        }

        void writePayloadSync(const std::filesystem::path& path, const std::string& payload) {
            if (path.empty())
                return;

            std::error_code ec;
            std::filesystem::create_directories(path.parent_path(), ec);
            if (ec)
                return;

            auto          tmp = path;
            tmp += ".tmp";
            std::ofstream out(tmp, std::ios::trunc);
            if (!out.is_open())
                return;

            out.write(payload.data(), static_cast<std::streamsize>(payload.size()));
            out.flush();
            out.close();
            if (!out)
                return;

            std::filesystem::rename(tmp, path, ec);
        }

        void writerLoop() {
            for (;;) {
                std::pair<std::filesystem::path, std::string> job;
                {
                    std::unique_lock<std::mutex> lk(g_writeMtx);
                    g_writeCv.wait(lk, []() { return g_writerStop || g_pendingWrite.has_value(); });
                    if (!g_pendingWrite.has_value()) {
                        if (g_writerStop)
                            break;
                        continue;
                    }
                    job = std::move(*g_pendingWrite);
                    g_pendingWrite.reset();
                }
                writePayloadSync(job.first, job.second);
            }
        }

        void writeDiskAsync() {
            const auto path = stateFilePath();
            if (path.empty())
                return;
            auto payload = serializeEntries();
            {
                std::lock_guard<std::mutex> lk(g_writeMtx);
                g_pendingWrite = std::make_pair(path, std::move(payload));
                if (!g_writeThread.joinable()) {
                    g_writerStop  = false;
                    g_writeThread = std::thread(writerLoop);
                }
            }
            g_writeCv.notify_one();
        }

        void stopWriterSync() {
            std::thread worker;
            {
                std::lock_guard<std::mutex> lk(g_writeMtx);
                g_writerStop = true;
                worker       = std::move(g_writeThread);
            }
            g_writeCv.notify_all();
            if (worker.joinable())
                worker.join();

            std::optional<std::pair<std::filesystem::path, std::string>> leftover;
            {
                std::lock_guard<std::mutex> lk(g_writeMtx);
                if (g_pendingWrite.has_value()) {
                    leftover = std::move(*g_pendingWrite);
                    g_pendingWrite.reset();
                }
            }
            if (leftover.has_value())
                writePayloadSync(leftover->first, leftover->second);
        }

    } // namespace

    void load() {
        g_entries.clear();
        const auto path = stateFilePath();
        if (path.empty())
            return;
        std::ifstream in(path);
        if (!in.is_open())
            return;

        bool        pruned = false;
        std::string line;
        while (std::getline(in, line)) {
            if (!line.empty() && line.back() == '\r')
                line.pop_back();
            if (line.empty())
                continue;
            std::vector<std::string> cols;
            std::size_t              start = 0;
            while (start <= line.size()) {
                const auto pos = line.find('\t', start);
                if (pos == std::string::npos) {
                    cols.push_back(line.substr(start));
                    break;
                }
                cols.push_back(line.substr(start, pos - start));
                start = pos + 1;
            }
            if (cols.size() < 3 || cols[0].empty()) {
                pruned = true;
                continue;
            }
            const auto cls = sanitizeField(cols[0]);
            if (cls.empty() || kExcludedClasses.contains(cls)) {
                pruned = true;
                continue;
            }
            try {
                SGeomEntry e;
                e.w = std::stoi(cols[1]);
                e.h = std::stoi(cols[2]);
                if (cols.size() >= 4 && !cols[3].empty())
                    e.x = std::stoi(cols[3]);
                if (cols.size() >= 5 && !cols[4].empty())
                    e.y = std::stoi(cols[4]);
                if (cols.size() >= 6)
                    e.monitor = sanitizeField(cols[5]);
                if (e.w >= kMinSavedWidth && e.h >= kMinSavedHeight)
                    g_entries[cls] = std::move(e);
                else
                    pruned = true;
            } catch (...) {
                pruned = true;
                continue;
            }
        }

        // Automatically self-heal stale/polluted legacy entries (e.g. tiny dialogs,
        // login windows, or excluded classes) on upgrade.
        if (pruned)
            writeDiskAsync();
    }

    void trackExisting(const PHLWINDOW& win) {
        if (!WM::isManagedWindow(win))
            return;
        auto* entry = WM::ensureEntry(win);
        if (!entry)
            return;
        const auto meta          = Compat::inspectWindowGeomMeta(win);
        entry->openedAt          = std::chrono::steady_clock::now() - std::chrono::seconds(5);
        entry->openedAsAuxiliary = !classifyAuxiliary(win, meta).empty();
        entry->hadSameClassOpen  = false;
        entry->geomRestored      = false;
        entry->userResized       = false;
        entry->userMoved         = false;
        entry->initialBox        = Compat::windowGoalBox(win);
    }

    bool onWindowOpen(const PHLWINDOW& win) {
        if (!Compat::validWindow(win))
            return false;
        auto* entry = WM::ensureEntry(win);
        if (!entry)
            return false;

        const auto meta          = Compat::inspectWindowGeomMeta(win);
        entry->openedAt          = std::chrono::steady_clock::now();
        entry->openedAsAuxiliary = !classifyAuxiliary(win, meta).empty();
        entry->hadSameClassOpen  = hasOtherPrimarySameClass(win);
        entry->userResized       = false;
        entry->userMoved         = false;
        entry->geomRestored      = false;

        bool applied = false;
        if (!entry->openedAsAuxiliary)
            applied = applyOnOpen(win);

        entry->geomRestored = applied;
        entry->initialBox   = Compat::windowGoalBox(win);
        return applied;
    }

    void onWindowResized(const PHLWINDOW& win) {
        if (!WM::isManagedWindow(win))
            return;
        auto it = g_state.windows.find(win.get());
        if (it == g_state.windows.end() || it->second.suppressResizeReset)
            return;

        auto& entry = it->second;
        if (entry.userResized || g_state.activeDragWindow.lock() == win)
            return;

        // During the brief startup settle window, clients (e.g. Qt/Electron/XWayland
        // login or splash windows) may self-adjust their initial geometry or attach
        // size constraints right after mapping. Treat that as the baseline rather
        // than a user resize.
        const auto elapsedMs =
            std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now() - entry.openedAt)
                .count();
        if (elapsedMs < kOpenSettleMs) {
            entry.initialBox = Compat::windowGoalBox(win);
            const auto meta  = Compat::inspectWindowGeomMeta(win);
            if (!classifyAuxiliary(win, meta).empty())
                entry.openedAsAuxiliary = true;
        }
    }

    bool capture(const PHLWINDOW& win, bool flushToDisk, bool fromUserDrag) {
        if (isExcluded(win) || !win->isFloating())
            return false;
        if (win->m_workspace && win->m_workspace->type() == Workspace::eWorkspaceType::SPECIAL)
            return false;

        const auto cls = sanitizeField(Compat::windowClass(win));
        if (cls.empty())
            return false;

        const auto meta = Compat::inspectWindowGeomMeta(win);
        if (!classifyAuxiliary(win, meta).empty())
            return false;

        const CBox box = Compat::windowGoalBox(win);
        if (box.width < static_cast<double>(kMinSavedWidth) || box.height < static_cast<double>(kMinSavedHeight))
            return false;

        SGeomEntry next;
        next.w = static_cast<int>(std::lround(box.width));
        next.h = static_cast<int>(std::lround(box.height));

        if (auto mon = Compat::windowMonitor(win)) {
            const CBox area = Compat::monitorWorkArea(mon);
            if (box.width >= area.width - 24.0 && box.height >= area.height - 24.0)
                return false;
            next.monitor = sanitizeField(mon->m_name);
            next.x       = static_cast<int>(std::lround(box.x));
            next.y       = static_cast<int>(std::lround(box.y));
        }

        const auto   entryIt   = g_state.windows.find(win.get());
        const bool   hasEntry  = (entryIt != g_state.windows.end());
        const double nextArea  = static_cast<double>(next.w) * static_cast<double>(next.h);
        const auto   savedIt   = g_entries.find(cls);
        const double savedArea = (savedIt != g_entries.end())
            ? (static_cast<double>(savedIt->second.w) * static_cast<double>(savedIt->second.h))
            : 0.0;

        double     otherPrimaryArea = 0.0;
        const bool otherPrimaryOpen = hasOtherPrimarySameClass(win, &otherPrimaryArea);

        if (hasEntry) {
            const auto& entry = entryIt->second;

            // A window that opened as auxiliary (e.g. fixed-size login/dialog) may only
            // ever save geometry if it later unlocked into a normal resizable window AND
            // the user explicitly dragged to resize it.
            if (entry.openedAsAuxiliary && !entry.userResized)
                return false;

            const bool sizeChangedFromInitial =
                (entry.initialBox.width > 1.0 && entry.initialBox.height > 1.0) &&
                (std::abs(box.width - entry.initialBox.width) > 8.0 ||
                 std::abs(box.height - entry.initialBox.height) > 8.0);

            if (!fromUserDrag && entry.hadSameClassOpen && otherPrimaryOpen) {
                // Closing a secondary window while the primary window of the same app is
                // still open must never overwrite the primary window's remembered size.
                return false;
            }

            if (entry.userResized) {
                // If resizing a noticeably smaller secondary window while the main window
                // of the same app is still open, preserve the main window's saved size.
                if (entry.hadSameClassOpen && otherPrimaryOpen) {
                    const double refArea = std::max(savedArea, otherPrimaryArea);
                    if (refArea > 0.0 && nextArea < refArea * 0.65)
                        return false;
                }
            } else if (entry.userMoved) {
                // Moving a smaller secondary/sub-window must never overwrite a larger main size.
                if (entry.hadSameClassOpen && otherPrimaryOpen)
                    return false;
                if (savedArea > 0.0 && nextArea < savedArea * 0.65)
                    return false;
            } else {
                // Never capture an untouched window on close/unload (eliminates login/splash/
                // default-size pollution). Allow implicit capture only for genuine post-open
                // primary resizes (e.g. keyboard resize / resizewindowpixel).
                if (!sizeChangedFromInitial)
                    return false;
                if (box.width < kMinImplicitWidth || box.height < kMinImplicitHeight)
                    return false;
                if (entry.hadSameClassOpen || otherPrimaryOpen)
                    return false;
                if (savedArea > 0.0 && nextArea < savedArea * 0.60)
                    return false;
            }
        } else if (!fromUserDrag) {
            return false;
        }

        if (savedIt != g_entries.end() && savedIt->second.w == next.w && savedIt->second.h == next.h &&
            savedIt->second.x == next.x && savedIt->second.y == next.y && savedIt->second.monitor == next.monitor)
            return false;

        g_entries[cls] = std::move(next);
        if (flushToDisk)
            writeDiskAsync();
        return true;
    }

    void saveAllOpen() {
        bool dirty = false;
        if (auto& ws = Desktop::windowState()) {
            for (const auto& w : ws->windows()) {
                if (capture(w, false, false))
                    dirty = true;
            }
        }
        if (dirty) {
            const auto path = stateFilePath();
            if (!path.empty()) {
                auto payload = serializeEntries();
                {
                    std::lock_guard<std::mutex> lk(g_writeMtx);
                    g_pendingWrite = std::make_pair(path, std::move(payload));
                }
            }
        }
        // Drain any pending write and join the worker thread safely before
        // PLUGIN_EXIT returns and the .so is unloaded.
        stopWriterSync();
    }

    bool applyOnOpen(const PHLWINDOW& win) {
        if (isExcluded(win))
            return false;

        const auto meta = Compat::inspectWindowGeomMeta(win);
        if (!classifyAuxiliary(win, meta).empty())
            return false;

        const auto cls = sanitizeField(Compat::windowClass(win));
        auto       it  = g_entries.find(cls);
        if (it == g_entries.end())
            return false;

        auto mon = Compat::windowMonitor(win);
        if (!mon)
            return false;

        const CBox area = Compat::monitorWorkArea(mon);
        double     ww   = std::min(static_cast<double>(it->second.w), std::max(320.0, area.width - 24.0));
        double     wh   = std::min(static_cast<double>(it->second.h), std::max(240.0, area.height - 20.0));
        if (ww < static_cast<double>(kMinSavedWidth) || wh < static_cast<double>(kMinSavedHeight))
            return false;

        // Respect client min/max size hints: if the saved geometry is incompatible with
        // this window's declared constraints, it belongs to a different window type of
        // the same class — leave the window at its natural size instead of distorting it.
        if ((meta.maxW && ww > *meta.maxW + 16.0) || (meta.maxH && wh > *meta.maxH + 16.0))
            return false;
        if ((meta.minW && ww < *meta.minW - 16.0) || (meta.minH && wh < *meta.minH - 16.0))
            return false;
        if (meta.minW)
            ww = std::max(ww, *meta.minW);
        if (meta.minH)
            wh = std::max(wh, *meta.minH);
        if (meta.maxW)
            ww = std::min(ww, *meta.maxW);
        if (meta.maxH)
            wh = std::min(wh, *meta.maxH);

        // If the client explicitly committed a tiny buffer despite default rules, do not
        // stretch a compact popup/login surface into a giant main window.
        if (meta.reportedSize.x >= 40.0 && meta.reportedSize.y >= 40.0) {
            const double repArea = meta.reportedSize.x * meta.reportedSize.y;
            if ((meta.reportedSize.x < static_cast<double>(kMinSavedWidth) ||
                 meta.reportedSize.y < static_cast<double>(kMinSavedHeight)) &&
                (ww * wh > repArea * 2.5))
                return false;
        }

        double wx = area.x + std::floor((area.width - ww) * 0.5);
        double wy = area.y + std::floor((area.height - wh) * 0.5);

        if (it->second.x.has_value() && it->second.y.has_value() && !it->second.monitor.empty() &&
            it->second.monitor == mon->m_name &&
            !(win->m_workspace && win->m_workspace->type() == Workspace::eWorkspaceType::SPECIAL)) {
            const double cx = static_cast<double>(*it->second.x);
            const double cy = static_cast<double>(*it->second.y);
            if (cx >= area.x - 40.0 && cy >= area.y - 20.0 &&
                cx <= area.x + area.width - 80.0 && cy <= area.y + area.height - 80.0) {
                wx = cx;
                wy = cy;
            }
        }

        // Cascade cleanly when opening an additional normal window of the same class
        // so it does not stack pixel-for-pixel on top of an already-visible window.
        for (int step = 0; step < 6; ++step) {
            if (!overlapsVisibleSameClass(win, cls, wx, wy))
                break;
            double nx = wx + kCascadeStep;
            double ny = wy + kCascadeStep;
            if (nx + ww > area.x + area.width - 8.0)
                nx = area.x + 16.0;
            if (ny + wh > area.y + area.height - 8.0)
                ny = area.y + 16.0;
            wx = nx;
            wy = ny;
        }

        Compat::setFloatingGeometry(win, CBox{wx, wy, ww, wh});
        win->sendWindowSize(true);
        return true;
    }

    bool forgetClass(const std::string& cls) {
        if (cls == "*") {
            if (g_entries.empty())
                return false;
            g_entries.clear();
            writeDiskAsync();
            return true;
        }
        const auto safe = sanitizeField(cls);
        if (safe.empty())
            return false;
        const auto erased = g_entries.erase(safe);
        if (erased > 0)
            writeDiskAsync();
        return erased > 0;
    }

    std::string buildListJson() {
        std::string out   = "[";
        bool        first = true;
        for (const auto& [cls, e] : g_entries) {
            if (!first)
                out += ",";
            first = false;
            out += std::format(
                "{{\"class\":\"{}\",\"width\":{},\"height\":{},\"x\":{},\"y\":{},\"monitor\":\"{}\"}}",
                jsonEscape(cls),
                e.w,
                e.h,
                e.x.has_value() ? std::to_string(*e.x) : "null",
                e.y.has_value() ? std::to_string(*e.y) : "null",
                jsonEscape(e.monitor));
        }
        out += "]";
        return out;
    }

    std::string buildInspectJson(const PHLWINDOW& win) {
        if (!Compat::validWindow(win))
            return "{\"error\":\"not-found\"}";

        const auto meta      = Compat::inspectWindowGeomMeta(win);
        const auto auxReason = classifyAuxiliary(win, meta);
        const auto box       = Compat::windowGoalBox(win);
        const auto entryIt   = g_state.windows.find(win.get());
        const bool hasEntry  = (entryIt != g_state.windows.end());
        const auto cls       = sanitizeField(Compat::windowClass(win));
        const bool hasSaved  = g_entries.contains(cls);

        return std::format(
            "{{\"address\":\"{}\",\"class\":\"{}\",\"title\":\"{}\",\"initialTitle\":\"{}\","
            "\"isX11\":{},\"auxiliary\":{},\"auxiliaryReason\":\"{}\","
            "\"hasParent\":{},\"modal\":{},\"transient\":{},\"xdgDialog\":{},"
            "\"suggestsFloat\":{},\"x11NonNormalType\":{},\"fixedSize\":{},\"compactMaxSize\":{},"
            "\"role\":\"{}\",\"minW\":{},\"minH\":{},\"maxW\":{},\"maxH\":{},"
            "\"reportedW\":{},\"reportedH\":{},\"boxW\":{},\"boxH\":{},"
            "\"openedAsAuxiliary\":{},\"geomRestored\":{},\"userResized\":{},\"userMoved\":{},"
            "\"hadSameClassOpen\":{},\"hasSavedEntry\":{}}}",
            Compat::windowAddrHex(win),
            jsonEscape(cls),
            jsonEscape(Compat::windowTitle(win)),
            jsonEscape(meta.initialTitle),
            meta.isX11 ? "true" : "false",
            auxReason.empty() ? "false" : "true",
            jsonEscape(auxReason),
            meta.hasParent ? "true" : "false",
            meta.isModal ? "true" : "false",
            meta.isTransient ? "true" : "false",
            meta.isXdgDialog ? "true" : "false",
            meta.suggestsFloat ? "true" : "false",
            meta.isX11NonNormalType ? "true" : "false",
            meta.hasFixedSize ? "true" : "false",
            meta.hasCompactMaxSize ? "true" : "false",
            jsonEscape(meta.windowRole),
            meta.minW ? std::to_string(static_cast<int>(std::lround(*meta.minW))) : "null",
            meta.minH ? std::to_string(static_cast<int>(std::lround(*meta.minH))) : "null",
            meta.maxW ? std::to_string(static_cast<int>(std::lround(*meta.maxW))) : "null",
            meta.maxH ? std::to_string(static_cast<int>(std::lround(*meta.maxH))) : "null",
            static_cast<int>(std::lround(meta.reportedSize.x)),
            static_cast<int>(std::lround(meta.reportedSize.y)),
            static_cast<int>(std::lround(box.width)),
            static_cast<int>(std::lround(box.height)),
            (hasEntry && entryIt->second.openedAsAuxiliary) ? "true" : "false",
            (hasEntry && entryIt->second.geomRestored) ? "true" : "false",
            (hasEntry && entryIt->second.userResized) ? "true" : "false",
            (hasEntry && entryIt->second.userMoved) ? "true" : "false",
            (hasEntry && entryIt->second.hadSameClassOpen) ? "true" : "false",
            hasSaved ? "true" : "false");
    }

} // namespace Clarity::GeomMemory
