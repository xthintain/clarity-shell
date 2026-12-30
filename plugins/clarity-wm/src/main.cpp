// clarity-wm — Unified native Hyprland WM plugin for Clarity Shell.
//
// Replaces hyprbars, special:minimized, locked FSMODE_MAXIMIZED, and Lua WM
// workarounds with a clean C++23 plugin behind a single compat.hpp adapter:
//   1. Native floating-first Z-order stacking & strict workspace isolation
//   2. Hide-in-place minimize via CWindow::setHidden(bool)
//   3. Resizable geometry maximize with double-click/drag restore & CSD sync
//   4. Built-in Clarity titlebar decoration (IHyprWindowDecoration)
//   5. Aero Snap edge/corner tiling with live translucent preview overlay
//   6. XWayland _NET_WM_MOVERESIZE titlebar drag & edge resize hook
//   7. Atomic disk-backed window geometry memory
//   8. Native `hyprctl clarity` IPC + Socket2 `claritywm>>` events
#include "compat.hpp"
#include "geom_memory.hpp"
#include "ipc.hpp"
#include "snap.hpp"
#include "state.hpp"
#include "titlebar.hpp"
#include "wm_core.hpp"
#include "xwayland_drag.hpp"

#include <hyprland/src/debug/log/Logger.hpp>

#include <cerrno>
#include <charconv>
#include <cmath>
#include <cstdlib>
#include <ctime>
#include <fcntl.h>
#include <format>
#include <optional>
#include <sstream>
#include <stdexcept>
#include <string>
#include <string_view>
#include <sys/stat.h>
#include <unistd.h>
#include <unordered_map>
#include <unordered_set>
#include <vector>

using namespace Clarity;

namespace {

    constexpr time_t      kReloadSnapshotTtlSec = 60;
    constexpr std::size_t kMaxReloadSnapshotBytes = 4 * 1024 * 1024;

    struct SReloadWindowRecord {
        bool        minimized = false;
        uint64_t    minimizedSeq = 0;
        bool        maximized = false;
        eSnapZone   snappedZone = eSnapZone::NONE;
        CBox        savedBox{};
        std::string savedMonitorName;
    };

    struct SReloadSnapshot {
        std::string                                         themeMode = "dark";
        bool                                                snapEnabled = true;
        bool                                                titlebarEnabled = true;
        bool                                                hasTitlebarClasses = false;
        std::unordered_set<std::string>                     titlebarClasses;
        uint64_t                                            minimizeSeq = 0;
        std::unordered_map<std::string, SReloadWindowRecord> windows;
    };

    std::string reloadBasePath() {
        const char* xdg = std::getenv("XDG_RUNTIME_DIR");
        if (xdg && xdg[0] != '\0')
            return std::format("{}/clarity-wm-reload", xdg);
        return std::format("/tmp/clarity-wm-reload-{}", static_cast<unsigned long>(::getuid()));
    }

    std::string reloadMarkerPath() {
        return reloadBasePath() + ".pending";
    }

    std::string reloadSnapshotPath() {
        return reloadBasePath() + ".state.tsv";
    }

    std::string currentInstanceSignature() {
        const char* sig = std::getenv("HYPRLAND_INSTANCE_SIGNATURE");
        return sig ? std::string(sig) : std::string{};
    }

    bool isFreshStat(const struct stat& st) {
        if (!S_ISREG(st.st_mode))
            return false;
        if (st.st_uid != ::getuid())
            return false;
        if ((st.st_mode & 0022) != 0)
            return false;
        const time_t now = std::time(nullptr);
        if (now < 0)
            return false;
        const time_t age = now - st.st_mtime;
        return age >= -5 && age < kReloadSnapshotTtlSec;
    }

    bool isFreshRegularFile(const std::string& path) {
        const int fd = ::open(path.c_str(), O_RDONLY | O_NOFOLLOW | O_NONBLOCK);
        if (fd < 0)
            return false;
        struct stat st{};
        const bool  ok = (::fstat(fd, &st) == 0) && isFreshStat(st);
        ::close(fd);
        return ok;
    }

    template <typename T>
    bool parseIntExact(std::string_view sv, T& out) {
        if (sv.empty())
            return false;
        const char* first    = sv.data();
        const char* last     = first + sv.size();
        const auto [ptr, ec] = std::from_chars(first, last, out);
        return ec == std::errc{} && ptr == last;
    }

    bool parseDoubleExact(std::string_view sv, double& out) {
        if (sv.empty())
            return false;
        const char* first    = sv.data();
        const char* last     = first + sv.size();
        const auto [ptr, ec] = std::from_chars(first, last, out);
        return ec == std::errc{} && ptr == last && std::isfinite(out);
    }

    std::string tsvEscape(const std::string& s) {
        std::string out;
        out.reserve(s.size());
        for (char c : s) {
            switch (c) {
                case '\\': out += "\\\\"; break;
                case '\t': out += "\\t"; break;
                case '\n': out += "\\n"; break;
                case '\r': out += "\\r"; break;
                default:   out.push_back(c); break;
            }
        }
        return out;
    }

    std::string tsvUnescape(const std::string& s) {
        std::string out;
        out.reserve(s.size());
        for (std::size_t i = 0; i < s.size(); ++i) {
            if (s[i] == '\\' && i + 1 < s.size()) {
                switch (s[i + 1]) {
                    case '\\': out.push_back('\\'); ++i; continue;
                    case 't':  out.push_back('\t'); ++i; continue;
                    case 'n':  out.push_back('\n'); ++i; continue;
                    case 'r':  out.push_back('\r'); ++i; continue;
                    default:   break;
                }
            }
            out.push_back(s[i]);
        }
        return out;
    }

    std::vector<std::string> splitTab(const std::string& line) {
        std::vector<std::string> parts;
        std::size_t              start = 0;
        while (start <= line.size()) {
            const auto pos = line.find('\t', start);
            if (pos == std::string::npos) {
                parts.push_back(line.substr(start));
                break;
            }
            parts.push_back(line.substr(start, pos - start));
            start = pos + 1;
        }
        return parts;
    }

    bool writeAllFd(int fd, const std::string& data) {
        std::size_t off = 0;
        while (off < data.size()) {
            const ssize_t n = ::write(fd, data.data() + off, data.size() - off);
            if (n < 0) {
                if (errno == EINTR)
                    continue;
                return false;
            }
            off += static_cast<std::size_t>(n);
        }
        return true;
    }

    bool writeReloadSnapshot() {
        const std::string path = reloadSnapshotPath();
        std::string       tmpl = path + ".tmp.XXXXXX";

        const int fd = ::mkstemp(tmpl.data());
        if (fd < 0)
            return false;

        if (::fchmod(fd, 0600) != 0) {
            ::close(fd);
            ::unlink(tmpl.c_str());
            return false;
        }

        std::string payload;
        payload.reserve(4096);
        payload += "version\t1\n";
        payload += std::format("signature\t{}\n", tsvEscape(currentInstanceSignature()));
        payload += std::format("pid\t{}\n", static_cast<long long>(::getpid()));
        payload += std::format("theme\t{}\n", tsvEscape(g_state.theme.mode));
        payload += std::format("snapEnabled\t{}\n", g_state.snapEnabled ? 1 : 0);
        payload += std::format("titlebarEnabled\t{}\n", g_state.titlebarEnabled ? 1 : 0);
        payload += "titlebarClassesPresent\t1\n";
        for (const auto& cls : g_state.titlebarClasses)
            payload += std::format("titlebarClass\t{}\n", tsvEscape(cls));
        payload += std::format("minimizeSeq\t{}\n", g_state.minimizeSeq);

        for (const auto& [raw, entry] : g_state.windows) {
            auto win = entry.window.lock();
            if (!Compat::validWindow(win))
                continue;
            payload += std::format(
                "window\t{}\t{}\t{}\t{}\t{}\t{:.17g}\t{:.17g}\t{:.17g}\t{:.17g}\t{}\n",
                Compat::windowAddrHex(win),
                (entry.minimized || win->isHidden()) ? 1 : 0,
                entry.minimizedSeq,
                entry.maximized ? 1 : 0,
                static_cast<unsigned int>(entry.snappedZone),
                entry.savedBox.x,
                entry.savedBox.y,
                entry.savedBox.width,
                entry.savedBox.height,
                tsvEscape(entry.savedMonitorName));
        }

        const bool writeOk = writeAllFd(fd, payload);
        const int  closeRc = ::close(fd);
        if (!writeOk || closeRc != 0) {
            ::unlink(tmpl.c_str());
            return false;
        }
        if (::rename(tmpl.c_str(), path.c_str()) != 0) {
            ::unlink(tmpl.c_str());
            return false;
        }
        return true;
    }

    std::optional<SReloadSnapshot> consumeReloadSnapshot() {
        const std::string markerPath = reloadMarkerPath();
        const std::string snapPath   = reloadSnapshotPath();

        std::string rawContent;
        bool        readOk = false;
        const int   fd     = ::open(snapPath.c_str(), O_RDONLY | O_NOFOLLOW | O_NONBLOCK);
        if (fd >= 0) {
            struct stat st{};
            if (::fstat(fd, &st) == 0 && isFreshStat(st) && st.st_size >= 0 &&
                static_cast<std::size_t>(st.st_size) <= kMaxReloadSnapshotBytes) {
                char buf[4096];
                readOk = true;
                for (;;) {
                    const ssize_t n = ::read(fd, buf, sizeof(buf));
                    if (n > 0) {
                        rawContent.append(buf, static_cast<std::size_t>(n));
                        if (rawContent.size() > kMaxReloadSnapshotBytes) {
                            readOk = false;
                            break;
                        }
                    } else if (n == 0) {
                        break;
                    } else if (errno != EINTR) {
                        readOk = false;
                        break;
                    }
                }
            }
            ::close(fd);
        }

        ::unlink(snapPath.c_str());
        ::unlink(markerPath.c_str());

        if (!readOk || rawContent.empty())
            return std::nullopt;

        const std::string expectedSig = currentInstanceSignature();
        const long long   expectedPid = static_cast<long long>(::getpid());

        bool            versionOk = false;
        bool            sigMatch  = false;
        bool            pidMatch  = false;
        SReloadSnapshot snap;

        std::istringstream iss(rawContent);
        std::string        line;
        while (std::getline(iss, line)) {
            if (!line.empty() && line.back() == '\r')
                line.pop_back();
            if (line.empty())
                continue;

            const auto cols = splitTab(line);
            if (cols.empty())
                continue;

            const auto& key = cols[0];
            if (key == "version" && cols.size() == 2) {
                versionOk = (cols[1] == "1");
            } else if (key == "signature" && cols.size() == 2) {
                sigMatch = (tsvUnescape(cols[1]) == expectedSig);
            } else if (key == "pid" && cols.size() == 2) {
                long long parsedPid = 0;
                pidMatch = parseIntExact(cols[1], parsedPid) && (parsedPid == expectedPid);
            } else if (key == "theme" && cols.size() == 2) {
                const auto mode = tsvUnescape(cols[1]);
                if (mode == "dark" || mode == "light" || mode == "warm")
                    snap.themeMode = mode;
            } else if (key == "snapEnabled" && cols.size() == 2) {
                snap.snapEnabled = (cols[1] == "1");
            } else if (key == "titlebarEnabled" && cols.size() == 2) {
                snap.titlebarEnabled = (cols[1] == "1");
            } else if (key == "titlebarClassesPresent" && cols.size() == 2) {
                if (cols[1] == "1") {
                    snap.hasTitlebarClasses = true;
                    snap.titlebarClasses.clear();
                }
            } else if (key == "titlebarClass" && cols.size() == 2) {
                snap.hasTitlebarClasses = true;
                const auto cls          = tsvUnescape(cols[1]);
                if (!cls.empty())
                    snap.titlebarClasses.insert(cls);
            } else if (key == "minimizeSeq" && cols.size() == 2) {
                uint64_t seq = 0;
                if (parseIntExact(cols[1], seq))
                    snap.minimizeSeq = seq;
            } else if (key == "window" && cols.size() >= 11) {
                uint64_t      mseq = 0;
                unsigned long zone = 0;
                double        bx = 0.0, by = 0.0, bw = 0.0, bh = 0.0;
                if (!parseIntExact(cols[3], mseq) || !parseIntExact(cols[5], zone) ||
                    !parseDoubleExact(cols[6], bx) || !parseDoubleExact(cols[7], by) ||
                    !parseDoubleExact(cols[8], bw) || !parseDoubleExact(cols[9], bh))
                    continue;
                SReloadWindowRecord rec;
                rec.minimized    = (cols[2] == "1");
                rec.minimizedSeq = mseq;
                rec.maximized    = (cols[4] == "1");
                if (zone <= static_cast<unsigned long>(eSnapZone::BOTTOM_RIGHT))
                    rec.snappedZone = static_cast<eSnapZone>(zone);
                rec.savedBox         = CBox{bx, by, bw, bh};
                rec.savedMonitorName = tsvUnescape(cols[10]);
                snap.windows[cols[1]] = std::move(rec);
            }
        }

        if (!versionOk || !sigMatch || !pidMatch)
            return std::nullopt;
        return snap;
    }

} // namespace

APICALL EXPORT std::string PLUGIN_API_VERSION() {
    return HYPRLAND_API_VERSION;
}

APICALL EXPORT PLUGIN_DESCRIPTION_INFO PLUGIN_INIT(HANDLE handle) {
    if (std::string(__hyprland_api_get_hash()) != std::string(__hyprland_api_get_client_hash())) {
        HyprlandAPI::addNotification(handle,
            "[clarity-wm] Version mismatch (rebuild required for running Hyprland)",
            CHyprColor{1.0, 0.2, 0.2, 1.0}, 5000);
        throw std::runtime_error("[clarity-wm] Version mismatch");
    }

    g_state.handle = handle;

    g_state.windows.clear();
    g_state.minimizeSeq      = 0;
    g_state.inDragUnmaximize = false;
    g_state.dragTrackWindow.reset();
    g_state.activeDragWindow.reset();
    g_state.activeDragMode = MBIND_INVALID;
    Snap::clearPreview();

    const auto reloadSnap = consumeReloadSnapshot();
    if (reloadSnap.has_value()) {
        g_state.snapEnabled     = reloadSnap->snapEnabled;
        g_state.titlebarEnabled = reloadSnap->titlebarEnabled;
        if (reloadSnap->hasTitlebarClasses)
            g_state.titlebarClasses = reloadSnap->titlebarClasses;
        Titlebar::setTheme(reloadSnap->themeMode);
        g_state.minimizeSeq = reloadSnap->minimizeSeq;
    }

    GeomMemory::load();

    g_state.evWindowOpen = Event::bus()->m_events.window.open.listen([](PHLWINDOW window) {
        if (!Compat::validWindow(window))
            return;
        WM::ensureEntry(window);
        WM::ensureWindowFloating(window);
        GeomMemory::onWindowOpen(window);
        WM::raiseActiveWindow(window);
    });

    g_state.evWindowOpenLate = Event::bus()->m_events.window.openLate.listen([](PHLWINDOW window) {
        if (!Compat::validMappedWindow(window) || !WM::isManagedWindow(window))
            return;
        if (!g_state.windows.contains(window.get()))
            WM::ensureEntry(window);
        WM::ensureWindowFloating(window);
    });

    g_state.evWindowClose = Event::bus()->m_events.window.close.listen([](PHLWINDOW window) {
        GeomMemory::capture(window, true);
    });

    g_state.evWindowDestroy = Event::bus()->m_events.window.destroy.listen([](PHLWINDOWREF weakWin) {
        if (auto win = weakWin.lock())
            GeomMemory::capture(win, true);
        if (auto* raw = weakWin.get())
            g_state.windows.erase(raw);
        WM::pruneExpiredEntries();
    });

    g_state.evWindowActive = Event::bus()->m_events.window.active.listen(
        [](PHLWINDOW window, Desktop::eFocusReason /*reason*/) {
            if (!Compat::validMappedWindow(window))
                return;
            auto it = g_state.windows.find(window.get());
            if (it != g_state.windows.end() && (it->second.minimized || window->isHidden()))
                WM::unminimize(window, false);
            WM::raiseActiveWindow(window);
            if (it != g_state.windows.end()) {
                if (auto cur = it->second.titlebarDeco.lock())
                    cur->damageEntire();
            }
        });

    g_state.evWindowFullscreen = Event::bus()->m_events.window.fullscreen.listen([](PHLWINDOW window) {
        if (!Compat::validMappedWindow(window))
            return;
        if (Compat::windowFullscreenModeInt(window) == 0)
            WM::ensureWindowFloating(window);
        if (auto it = g_state.windows.find(window.get()); it != g_state.windows.end()) {
            if (auto cur = it->second.titlebarDeco.lock())
                cur->updateWindow(window);
        }
    });

    g_state.evWindowTitle = Event::bus()->m_events.window.title.listen([](PHLWINDOW window) {
        if (Compat::validMappedWindow(window) && WM::isManagedWindow(window)) {
            if (!g_state.windows.contains(window.get()))
                WM::ensureEntry(window);
            WM::ensureWindowFloating(window);
        }
        Titlebar::onWindowTitleChanged(window);
    });

    g_state.evWindowClass = Event::bus()->m_events.window.class_.listen([](PHLWINDOW window) {
        if (Compat::validMappedWindow(window) && WM::isManagedWindow(window)) {
            if (!g_state.windows.contains(window.get()))
                WM::ensureEntry(window);
            WM::ensureWindowFloating(window);
        }
        Titlebar::syncForWindow(window);
    });

    if (g_layoutManager && g_layoutManager->dragController()) {
        g_state.evDragMotion = g_layoutManager->dragController()->m_events.motion.listen([]() {
            if (g_state.inDragUnmaximize || !g_layoutManager || !g_layoutManager->dragController())
                return;
            auto& dc     = g_layoutManager->dragController();
            auto  target = dc->target();
            if (!target)
                return;
            auto w = target->window();
            if (!WM::isManagedWindow(w))
                return;

            auto it = g_state.windows.find(w.get());
            g_state.activeDragWindow = w;
            g_state.activeDragMode   = dc->mode();
            if (dc->mode() == MBIND_MOVE) {
                if (it != g_state.windows.end() &&
                    (it->second.maximized || it->second.snappedZone != eSnapZone::NONE)) {
                    const Vector2D pos = Compat::mousePos();
                    if (g_state.dragTrackWindow.lock() != w) {
                        g_state.dragTrackWindow = w;
                        g_state.dragStartPos    = pos;
                        return;
                    }
                    if (std::hypot(pos.x - g_state.dragStartPos.x, pos.y - g_state.dragStartPos.y) < 8.0)
                        return;
                    g_state.dragTrackWindow.reset();
                    WM::restoreForDrag(w);
                    return;
                }
                Snap::updatePreview(w);
            } else if (dc->mode() == MBIND_RESIZE || dc->mode() == MBIND_RESIZE_BLOCK_RATIO ||
                       dc->mode() == MBIND_RESIZE_FORCE_RATIO) {
                Snap::clearPreview();
                g_state.dragTrackWindow.reset();
                if (it != g_state.windows.end() &&
                    (it->second.maximized || it->second.snappedZone != eSnapZone::NONE)) {
                    const bool wasMax      = it->second.maximized;
                    it->second.maximized   = false;
                    it->second.snappedZone = eSnapZone::NONE;
                    Compat::syncClientMaximized(w, false);
                    if (wasMax)
                        Compat::postSocket2Event("claritywm", std::format("maximize,{},0", Compat::windowAddrHex(w)));
                }
            }
        });

        g_state.evDragEnded = g_layoutManager->dragController()->m_events.ended.listen([]() {
            g_state.dragTrackWindow.reset();
            auto                 dragWin  = g_state.activeDragWindow.lock();
            const eMouseBindMode dragMode = g_state.activeDragMode;
            g_state.activeDragWindow.reset();
            g_state.activeDragMode = MBIND_INVALID;

            auto snappedWin = g_state.snap.window.lock();
            Snap::commitPreviewOnDragEnd();

            auto targetWin = dragWin ? dragWin : (snappedWin ? snappedWin : Compat::activeWindow());
            if (targetWin && WM::isManagedWindow(targetWin)) {
                auto* entry = WM::ensureEntry(targetWin);
                if (entry && !entry->maximized && entry->snappedZone == eSnapZone::NONE) {
                    if (dragMode == MBIND_RESIZE || dragMode == MBIND_RESIZE_BLOCK_RATIO ||
                        dragMode == MBIND_RESIZE_FORCE_RATIO)
                        entry->userResized = true;
                    else if (dragMode == MBIND_MOVE)
                        entry->userMoved = true;
                }
                GeomMemory::capture(targetWin, true, true);
            }
        });
    }

    g_state.evRenderStage = Event::bus()->m_events.render.stage.listen([](const Event::SRenderStageEvent& ev) {
        Snap::renderPreview(ev);
    });

    // Seed active drag state if a move/resize is already in progress across hot-reload
    if (g_layoutManager && g_layoutManager->dragController()) {
        auto& dc     = g_layoutManager->dragController();
        auto  target = dc->target();
        if (target) {
            auto w = target->window();
            if (WM::isManagedWindow(w)) {
                g_state.activeDragWindow = w;
                g_state.activeDragMode   = dc->mode();
            }
        }
    }

    // Attach to managed already-open windows and normalize any tiled window to floating
    if (auto& ws = Desktop::windowState()) {
        for (const auto& win : ws->windows()) {
            if (!WM::isManagedWindow(win))
                continue;
            auto* entry = WM::ensureEntry(win);
            WM::ensureWindowFloating(win);
            GeomMemory::trackExisting(win);

            bool restoredFromSnapshot = false;
            if (reloadSnap.has_value() && entry) {
                const auto addrHex = Compat::windowAddrHex(win);
                if (auto it = reloadSnap->windows.find(addrHex); it != reloadSnap->windows.end()) {
                    restoredFromSnapshot    = true;
                    const auto& rec         = it->second;
                    entry->minimized        = rec.minimized || win->isHidden();
                    entry->minimizedSeq     = rec.minimizedSeq;
                    entry->maximized        = rec.maximized;
                    entry->snappedZone      = rec.snappedZone;
                    entry->savedBox         = rec.savedBox;
                    entry->savedMonitorName = rec.savedMonitorName;
                    if (rec.minimizedSeq > g_state.minimizeSeq)
                        g_state.minimizeSeq = rec.minimizedSeq;
                    if (entry->minimized && !win->isHidden()) {
                        win->setHidden(true);
                        win->setSuspended(true);
                        win->backend().setMinimized(true);
                        Compat::damageWindowAndMonitor(win);
                    }
                    Compat::syncClientMaximized(win, entry->maximized);
                }
            }
            if (entry && !restoredFromSnapshot && !entry->minimized && !win->isHidden() &&
                Compat::windowFullscreenModeInt(win) == 0) {
                const CBox goalBox = Compat::windowGoalBox(win);
                const CBox maxBox  = WM::computeMaxBox(win);
                if (maxBox.width > 0.0 && maxBox.height > 0.0 &&
                    std::abs(goalBox.x - maxBox.x) <= 8.0 &&
                    std::abs(goalBox.y - maxBox.y) <= 8.0 &&
                    std::abs(goalBox.width - maxBox.width) <= 8.0 &&
                    std::abs(goalBox.height - maxBox.height) <= 8.0) {
                    entry->maximized = true;
                    Compat::syncClientMaximized(win, true);
                }
            }
        }
    }
    Titlebar::syncAll();

    if (auto dw = g_state.activeDragWindow.lock(); dw && g_state.activeDragMode == MBIND_MOVE) {
        if (auto it = g_state.windows.find(dw.get()); it != g_state.windows.end()) {
            if (!it->second.maximized && it->second.snappedZone == eSnapZone::NONE) {
                Snap::updatePreview(dw);
            } else {
                g_state.dragTrackWindow = dw;
                g_state.dragStartPos    = Compat::mousePos();
            }
        }
    }

    if (auto act = Compat::activeWindow(); act && !act->isHidden())
        WM::raiseActiveWindow(act);

    if (!XWaylandDrag::installHook()) {
        if (Log::logger)
            Log::logger->log(Log::WARN, "clarity-wm",
                "Failed to install CXWM::handleClientMessage hook; XWayland drag/resize disabled");
        HyprlandAPI::addNotification(handle,
            "[clarity-wm] Warning: XWayland drag hook failed to install",
            CHyprColor{0.95, 0.72, 0.20, 1.0}, 5000);
    }
    IPCBridge::registerAll();
    Compat::postSocket2Event("claritywm", "ready");

    HyprlandAPI::addNotification(handle,
        std::format("[clarity-wm {}] Loaded: floating WM, titlebars, Aero Snap, XWayland drag", kPluginVersion),
        CHyprColor{0.2, 0.9, 0.4, 1.0}, 3000);

    return {"clarity-wm",
            "Unified floating-first WM, native titlebars, Aero Snap, XWayland drag, and Clarity IPC",
            "xthintain",
            kPluginVersion};
}

APICALL EXPORT void PLUGIN_EXIT() {
    g_state.evRenderStage.reset();
    g_state.evDragEnded.reset();
    g_state.evDragMotion.reset();
    g_state.evWindowClass.reset();
    g_state.evWindowTitle.reset();
    g_state.evWindowFullscreen.reset();
    g_state.evWindowActive.reset();
    g_state.evWindowDestroy.reset();
    g_state.evWindowClose.reset();
    g_state.evWindowOpenLate.reset();
    g_state.evWindowOpen.reset();

    GeomMemory::saveAllOpen();
    Snap::clearPreview();
    XWaylandDrag::uninstallHook();
    IPCBridge::unregisterAll();

    const bool preservingReloadState = isFreshRegularFile(reloadMarkerPath()) && writeReloadSnapshot();

    Titlebar::removeAll();

    for (auto& [raw, entry] : g_state.windows) {
        if (auto win = entry.window.lock(); Compat::validWindow(win)) {
            if (!preservingReloadState && (entry.minimized || win->isHidden())) {
                win->setHidden(false);
                win->setSuspended(false);
                win->backend().setMinimized(false);
                Compat::damageWindowAndMonitor(win);
            }
            win->fullscreenPolicy().setRequestSuppression({});
        }
    }

    g_state.dragTrackWindow.reset();
    g_state.activeDragWindow.reset();
    g_state.activeDragMode = MBIND_INVALID;
    g_state.windows.clear();
    g_state.inDragUnmaximize = false;
    g_state.handle           = nullptr;
}
