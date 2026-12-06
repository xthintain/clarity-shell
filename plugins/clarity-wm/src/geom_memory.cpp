#include "geom_memory.hpp"
#include "wm_core.hpp"

#include <algorithm>
#include <cmath>
#include <condition_variable>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <mutex>
#include <optional>
#include <sstream>
#include <string>
#include <thread>
#include <unordered_map>
#include <unordered_set>
#include <utility>

namespace Clarity::GeomMemory {

    namespace {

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
            if (title == "Picture-in-Picture" || title == "Picture in picture")
                return true;
            auto it = g_state.windows.find(win.get());
            if (it != g_state.windows.end() &&
                (it->second.maximized || it->second.snappedZone != eSnapZone::NONE))
                return true;
            return false;
        }

        std::mutex              g_writeMtx;
        std::condition_variable g_writeCv;
        std::thread             g_writeThread;
        bool                    g_writerStop = false;
        std::optional<std::pair<std::filesystem::path, std::string>> g_pendingWrite;

        std::string serializeEntries() {
            std::ostringstream out;
            for (const auto& [cls, e] : g_entries) {
                const auto safeCls = sanitizeField(cls);
                const auto safeMon = sanitizeField(e.monitor);
                if (safeCls.empty() || e.w < 120 || e.h < 80)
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

        std::string line;
        while (std::getline(in, line)) {
            if (!line.empty() && line.back() == '\r')
                line.pop_back();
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
            if (cols.size() < 3 || cols[0].empty())
                continue;
            try {
                SGeomEntry e;
                e.w = std::stoi(cols[1]);
                e.h = std::stoi(cols[2]);
                if (cols.size() >= 4 && !cols[3].empty())
                    e.x = std::stoi(cols[3]);
                if (cols.size() >= 5 && !cols[4].empty())
                    e.y = std::stoi(cols[4]);
                if (cols.size() >= 6)
                    e.monitor = cols[5];
                if (e.w >= 120 && e.h >= 80)
                    g_entries[cols[0]] = std::move(e);
            } catch (...) {
                continue;
            }
        }
    }

    bool capture(const PHLWINDOW& win, bool flushToDisk) {
        if (isExcluded(win) || !win->isFloating())
            return false;
        if (win->m_workspace && win->m_workspace->type() == Workspace::eWorkspaceType::SPECIAL)
            return false;

        const auto cls = sanitizeField(Compat::windowClass(win));
        if (cls.empty())
            return false;

        const CBox box = Compat::windowGoalBox(win);
        if (box.width < 120.0 || box.height < 80.0)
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

        auto it = g_entries.find(cls);
        if (it != g_entries.end() && it->second.w == next.w && it->second.h == next.h &&
            it->second.x == next.x && it->second.y == next.y && it->second.monitor == next.monitor)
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
                if (capture(w, false))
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
        if (ww < 240.0 || wh < 160.0)
            return false;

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

        Compat::setFloatingGeometry(win, CBox{wx, wy, ww, wh});
        win->sendWindowSize(true);
        return true;
    }

} // namespace Clarity::GeomMemory
