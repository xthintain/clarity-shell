//! clarity-term — Dedicated native Wayland CSD terminal shell for Clarity Shell.
//!
//! Built on GTK4 + Libadwaita + VTE 3.91 so the entire window (titlebar,
//! traffic lights, tabs, and terminal canvas) renders atomically inside a
//! single client Wayland surface — completely eliminating Hyprland
//! decoration/blur flicker during SSH handshakes, blinking cursors, and rapid
//! title updates.

mod kitty_conf;
mod ssh_detect;
mod vte_spawn;

use std::cell::{Cell, RefCell};
use std::collections::BTreeMap;
use std::ffi::OsString;
use std::path::Path;
use std::process::ExitCode;
use std::rc::{Rc, Weak};

use clarity_common::adw;
use clarity_common::adw::prelude::AdwApplicationWindowExt;
use clarity_common::env;
use clarity_common::proc_util::spawn_detached;
use clarity_common::theme::{
    ThemeVariant, apply_adw_color_scheme, apply_app_css, is_relevant_monitor_event, parse_rgba,
    read_clarity_theme, DirWatch,
};
use clarity_common::ui::{attach_active_window_class, build_traffic_lights, safe_current_exe};
use gtk4 as gtk;
use gtk4::gdk;
use gtk4::gio;
use gtk4::glib;
use gtk4::pango;
use gtk4::prelude::*;
use vte4::prelude::*;

use kitty_conf::{KittyProfile, read_kitty_profile, resolve_default_shell};
use ssh_detect::{has_ssh_descendant, is_ssh_title};
use vte_spawn::vte_spawn_async_no_child_setup;

const APP_ID: &str = "io.clarity.Terminal";

/// Spawn flags for VTE children: `SEARCH_PATH` lets `-e <bare-cmd>` (and
/// default shells) resolve executables via `PATH`.
const TERMINAL_SPAWN_FLAGS: glib::SpawnFlags = glib::SpawnFlags::SEARCH_PATH;

const DEFAULT_ANSI_DARK: [&str; 16] = [
    "#1e2430", "#f87171", "#34d399", "#fbbf24", "#60a5fa", "#c084fc", "#22d3ee", "#e2e8f0",
    "#64748b", "#fca5a5", "#6ee7b7", "#fde68a", "#93c5fd", "#d8b4fe", "#67e8f9", "#ffffff",
];

const DEFAULT_ANSI_LIGHT: [&str; 16] = [
    "#1c1b1f", "#ba1a1a", "#3d6b2f", "#c9741a", "#1a5fb4", "#813d9c", "#0d7377", "#e8dfd2",
    "#7e7265", "#e01b24", "#2e9a59", "#d9921e", "#3584e4", "#9141ac", "#169c90", "#fff8ef",
];

fn get_child_cwd(pid: i32) -> Option<String> {
    if pid <= 0 {
        return None;
    }
    std::fs::read_link(format!("/proc/{pid}/cwd"))
        .ok()
        .map(|path| path.to_string_lossy().into_owned())
}

fn build_theme_css(variant: ThemeVariant, kitty_cfg: &KittyProfile) -> String {
    let pal = variant.palette();
    let bg_canvas = kitty_cfg
        .background
        .as_deref()
        .filter(|s| !s.is_empty())
        .unwrap_or(pal.term_bg);
    let template = r#"
window.clarity-window {
    background-color: @BG_CANVAS@;
    color: @TEXT@;
}
.clarity-titlebar {
    background-color: @BAR_BG@;
    border-bottom: 1px solid @BAR_BORDER@;
    padding: 0 12px;
}
window.clarity-inactive .clarity-titlebar {
    background-color: @BAR_BG_INACTIVE@;
}
.clarity-lights {
    padding: 0 4px 0 2px;
}
button.clarity-dot {
    min-width: 12px;
    min-height: 12px;
    padding: 0;
    margin: 0;
    border-radius: 999px;
    border: none;
    box-shadow: none;
}
button.clarity-dot-close { background-color: #ff5f57; }
button.clarity-dot-min   { background-color: #febc2e; }
button.clarity-dot-max   { background-color: #28c840; }
button.clarity-dot-close:hover { background-color: #ff736c; }
button.clarity-dot-min:hover   { background-color: #ffca4d; }
button.clarity-dot-max:hover   { background-color: #42db58; }
window.clarity-inactive button.clarity-dot {
    background-color: @DOT_INACTIVE@;
}
window.clarity-inactive .clarity-lights:hover button.clarity-dot-close { background-color: #ff5f57; }
window.clarity-inactive .clarity-lights:hover button.clarity-dot-min   { background-color: #febc2e; }
window.clarity-inactive .clarity-lights:hover button.clarity-dot-max   { background-color: #28c840; }

label.clarity-title {
    color: @TEXT@;
    font-size: 12px;
    font-weight: 500;
}
window.clarity-inactive label.clarity-title {
    color: @TEXT_MUTED@;
}
label.clarity-ssh-badge {
    background-color: @ACCENT_SOFT@;
    color: @ACCENT@;
    border-radius: 5px;
    padding: 1px 6px;
    font-size: 10px;
    font-weight: 700;
}
.clarity-tab-pill {
    background-color: @TAB_BG@;
    border-radius: 7px;
    padding: 2px 6px 2px 10px;
    min-height: 22px;
}
.clarity-tab-pill.active {
    background-color: @TAB_ACTIVE_BG@;
}
label.clarity-tab-label {
    color: @TEXT_MUTED@;
    font-size: 11.5px;
    font-weight: 500;
}
.clarity-tab-pill.active label.clarity-tab-label {
    color: @TEXT@;
    font-weight: 600;
}
button.clarity-tab-close {
    min-width: 16px;
    min-height: 16px;
    padding: 0;
    border: none;
    box-shadow: none;
    background: transparent;
    color: @TEXT_MUTED@;
    border-radius: 4px;
    font-size: 12px;
}
button.clarity-tab-close:hover {
    background-color: @BTN_HOVER@;
    color: @TEXT@;
}
button.clarity-new-tab {
    min-width: 24px;
    min-height: 24px;
    padding: 0;
    border: none;
    box-shadow: none;
    background: transparent;
    color: @TEXT_MUTED@;
    border-radius: 6px;
    font-size: 15px;
    font-weight: 500;
}
button.clarity-new-tab:hover {
    background-color: @BTN_HOVER@;
    color: @TEXT@;
}
.clarity-term-canvas {
    background-color: @BG_CANVAS@;
}
.clarity-scroller, .clarity-scroller viewport, .clarity-vte {
    background-color: transparent;
}
.clarity-vte {
    padding: 6px 10px 8px 10px;
}
"#;
    template
        .replace("@BG_CANVAS@", bg_canvas)
        .replace("@BAR_BG_INACTIVE@", pal.bar_bg_inactive)
        .replace("@BAR_BG@", pal.bar_bg)
        .replace("@BAR_BORDER@", pal.bar_border)
        .replace("@TEXT_MUTED@", pal.text_muted)
        .replace("@TEXT@", pal.text)
        .replace("@ACCENT_SOFT@", pal.accent_soft)
        .replace("@ACCENT@", pal.accent)
        .replace("@TAB_ACTIVE_BG@", pal.tab_active_bg)
        .replace("@TAB_BG@", pal.tab_bg)
        .replace("@BTN_HOVER@", pal.btn_hover)
        .replace("@DOT_INACTIVE@", pal.dot_inactive)
}

struct TerminalTab {
    window: Weak<TermWindow>,
    child_pid: Rc<Cell<i32>>,
    title: RefCell<String>,
    zoom_scale: Cell<f64>,
    term: vte4::Terminal,
    bg_picture: gtk::Picture,
    overlay: gtk::Overlay,
    pill: gtk::Box,
    pill_label: gtk::Label,
}

impl TerminalTab {
    fn new(
        window: Weak<TermWindow>,
        theme_name: ThemeVariant,
        kitty_cfg: KittyProfile,
        cwd: String,
        command: Option<Vec<String>>,
    ) -> Rc<Self> {
        let term = vte4::Terminal::new();
        term.set_hexpand(true);
        term.set_vexpand(true);
        term.set_scrollback_lines(10000);
        term.set_audible_bell(false);
        term.set_mouse_autohide(false);
        term.set_allow_hyperlink(true);
        term.set_enable_sixel(true);
        term.set_cursor_shape(vte4::CursorShape::Ibeam);
        term.set_cursor_blink_mode(vte4::CursorBlinkMode::System);
        term.add_css_class("clarity-vte");

        // Wrap in ScrolledWindow so trackpad/wheel scrolling stays smooth.
        let scroller = gtk::ScrolledWindow::new();
        scroller.set_policy(gtk::PolicyType::Never, gtk::PolicyType::Automatic);
        scroller.set_child(Some(&term));
        scroller.set_hexpand(true);
        scroller.set_vexpand(true);
        scroller.add_css_class("clarity-scroller");

        // Overlay: base background + optional wallpaper behind transparent VTE.
        let bg_picture = gtk::Picture::new();
        bg_picture.set_content_fit(gtk::ContentFit::Cover);
        bg_picture.set_can_shrink(true);
        bg_picture.set_hexpand(true);
        bg_picture.set_vexpand(true);
        bg_picture.set_visible(false);

        let overlay = gtk::Overlay::new();
        overlay.set_hexpand(true);
        overlay.set_vexpand(true);
        overlay.add_css_class("clarity-term-canvas");
        overlay.set_child(Some(&bg_picture));
        overlay.add_overlay(&scroller);

        // Tab pill button (shown when >1 tab).
        let pill = gtk::Box::new(gtk::Orientation::Horizontal, 6);
        pill.add_css_class("clarity-tab-pill");
        pill.set_valign(gtk::Align::Center);

        let pill_label = gtk::Label::new(Some("~"));
        pill_label.set_ellipsize(pango::EllipsizeMode::End);
        pill_label.set_max_width_chars(22);
        pill_label.add_css_class("clarity-tab-label");
        pill.append(&pill_label);

        let close_btn = gtk::Button::with_label("×");
        close_btn.add_css_class("clarity-tab-close");
        close_btn.set_focusable(false);
        pill.append(&close_btn);

        let tab = Rc::new(TerminalTab {
            window,
            child_pid: Rc::new(Cell::new(-1)),
            title: RefCell::new("~".to_string()),
            zoom_scale: Cell::new(1.0),
            term,
            bg_picture,
            overlay,
            pill,
            pill_label,
        });

        tab.connect_signals(&close_btn);
        tab.apply_style(theme_name, &kitty_cfg);
        tab.spawn(cwd, command, &kitty_cfg);
        tab
    }

    fn connect_signals(self: &Rc<Self>, close_btn: &gtk::Button) {
        // Keyboard shortcuts on the terminal canvas (capture phase so VTE does
        // not swallow Ctrl+Shift+C/V/T/W or Super+C/V mapped Ctrl/Shift+Insert).
        let key_ctrl = gtk::EventControllerKey::new();
        key_ctrl.set_propagation_phase(gtk::PropagationPhase::Capture);
        {
            let weak = Rc::downgrade(self);
            key_ctrl.connect_key_pressed(move |_ctrl, keyval, _keycode, state| {
                let Some(tab) = weak.upgrade() else {
                    return glib::Propagation::Proceed;
                };
                if tab.handle_key_pressed(keyval, state) {
                    glib::Propagation::Stop
                } else {
                    glib::Propagation::Proceed
                }
            });
        }
        self.term.add_controller(key_ctrl);

        // Right-click context menu.
        let right_click = gtk::GestureClick::new();
        right_click.set_button(3);
        {
            let term = self.term.clone();
            right_click.connect_pressed(move |_gesture, _n, x, y| {
                let menu = gio::Menu::new();
                menu.append(Some("复制"), Some("win.copy"));
                menu.append(Some("粘贴"), Some("win.paste"));
                menu.append(Some("新建标签页"), Some("win.new-tab"));
                menu.append(Some("清屏"), Some("win.clear"));
                menu.append(Some("重置缩放"), Some("win.zoom-reset"));

                let pop = gtk::PopoverMenu::from_model(Some(&menu));
                pop.set_parent(&term);
                let rect = gdk::Rectangle::new(x as i32, y as i32, 1, 1);
                pop.set_pointing_to(Some(&rect));
                pop.connect_closed(|p| p.unparent());
                pop.popup();
            });
        }
        self.term.add_controller(right_click);

        // Ctrl+click hyperlink open.
        let left_click = gtk::GestureClick::new();
        left_click.set_button(1);
        {
            let term = self.term.clone();
            left_click.connect_pressed(move |gesture, _n, x, y| {
                term.grab_focus();
                let state = gesture.current_event_state();
                if state.contains(gdk::ModifierType::CONTROL_MASK) {
                    if let Some(url) = term.check_hyperlink_at(x, y) {
                        let _ = spawn_detached(&["xdg-open", url.as_str()], None);
                    }
                }
            });
        }
        self.term.add_controller(left_click);

        // Title & child-exit signals.
        {
            let weak = Rc::downgrade(self);
            let term = self.term.clone();
            self.term.connect_window_title_changed(move |_term| {
                let Some(tab) = weak.upgrade() else {
                    return;
                };
                let raw = term
                    .window_title()
                    .map(|t| t.trim().to_string())
                    .unwrap_or_default();
                let title = if raw.is_empty() {
                    "~".to_string()
                } else {
                    raw
                };
                *tab.title.borrow_mut() = title.clone();
                tab.pill_label.set_text(&title);
                if let Some(window) = tab.window.upgrade() {
                    window.refresh_titlebar();
                }
            });
        }
        {
            let weak = Rc::downgrade(self);
            self.term.connect_child_exited(move |_term, _status| {
                if let Some(tab) = weak.upgrade() {
                    if let Some(window) = tab.window.upgrade() {
                        window.close_tab(&tab);
                    }
                }
            });
        }

        // Tab pill close button & click.
        {
            let weak = Rc::downgrade(self);
            close_btn.connect_clicked(move |_btn| {
                if let Some(tab) = weak.upgrade() {
                    if let Some(window) = tab.window.upgrade() {
                        window.close_tab(&tab);
                    }
                }
            });
        }
        let pill_click = gtk::GestureClick::new();
        pill_click.set_button(1);
        {
            let weak = Rc::downgrade(self);
            pill_click.connect_pressed(move |_gesture, _n, _x, _y| {
                if let Some(tab) = weak.upgrade() {
                    if let Some(window) = tab.window.upgrade() {
                        window.select_tab(&tab);
                    }
                }
            });
        }
        self.pill.add_controller(pill_click);
    }

    fn spawn(self: &Rc<Self>, cwd: String, command: Option<Vec<String>>, kitty_cfg: &KittyProfile) {
        let argv: Vec<String> = match command {
            Some(cmd) if !cmd.is_empty() => cmd,
            _ => resolve_default_shell(kitty_cfg),
        };

        let mut env_map: BTreeMap<String, String> = std::env::vars_os()
            .map(|(k, v)| {
                (
                    k.to_string_lossy().into_owned(),
                    v.to_string_lossy().into_owned(),
                )
            })
            .collect();
        env_map.insert("TERM".to_string(), "xterm-256color".to_string());
        env_map.insert("COLORTERM".to_string(), "truecolor".to_string());
        env_map
            .entry("TERM_PROGRAM".to_string())
            .or_insert_with(|| "clarity-term".to_string());
        let envv: Vec<String> = env_map
            .into_iter()
            .map(|(k, v)| format!("{k}={v}"))
            .collect();

        let workdir = if !cwd.is_empty() && Path::new(&cwd).is_dir() {
            cwd
        } else {
            env::home_dir().to_string_lossy().into_owned()
        };

        let argv_refs: Vec<&str> = argv.iter().map(String::as_str).collect();
        let envv_refs: Vec<&str> = envv.iter().map(String::as_str).collect();
        let child_pid = self.child_pid.clone();
        let term = self.term.clone();

        vte_spawn_async_no_child_setup(
            &self.term,
            vte4::PtyFlags::DEFAULT,
            Some(workdir.as_str()),
            &argv_refs,
            Some(envv_refs.as_slice()),
            TERMINAL_SPAWN_FLAGS,
            -1,
            None::<&gio::Cancellable>,
            move |result| match result {
                Ok(pid) => child_pid.set(pid.0),
                Err(err) => {
                    let msg = format!(
                        "\r\n[clarity-term] Failed to launch shell: {}\r\n",
                        err.message()
                    );
                    term.feed(msg.as_bytes());
                }
            },
        );
    }

    fn current_cwd(&self) -> String {
        // Prefer OSC 7 URI if shell reported it, else read /proc/<pid>/cwd.
        if let Some(uri) = self.term.current_directory_uri() {
            if let Ok((path, _host)) = glib::filename_from_uri(uri.as_str()) {
                if !path.as_os_str().is_empty() && path.is_dir() {
                    return path.to_string_lossy().into_owned();
                }
            }
        }
        if let Some(proc_cwd) = get_child_cwd(self.child_pid.get()) {
            if Path::new(&proc_cwd).is_dir() {
                return proc_cwd;
            }
        }
        env::home_dir().to_string_lossy().into_owned()
    }

    fn apply_style(&self, theme_name: ThemeVariant, kitty_cfg: &KittyProfile) {
        let pal = theme_name.palette();
        let is_dark = pal.dark_scheme;

        // Font (inherit kitty.conf or default JetBrains Mono -> Noto Sans Mono -> monospace).
        let family = kitty_cfg
            .font_family
            .as_deref()
            .filter(|s| !s.is_empty())
            .unwrap_or("JetBrains Mono, Noto Sans Mono, monospace");
        let size = kitty_cfg
            .font_size
            .filter(|s| *s != 0.0)
            .unwrap_or(11.0);
        let mut desc = pango::FontDescription::new();
        desc.set_family(family);
        desc.set_size((size * pango::SCALE as f64).round() as i32);
        self.term.set_font(Some(&desc));
        self.term.set_font_scale(self.zoom_scale.get());

        // Colors: inherit kitty.conf palette if present, else Clarity theme.
        let fg_hex = kitty_cfg
            .foreground
            .as_deref()
            .filter(|s| !s.is_empty())
            .unwrap_or(pal.term_fg);
        let bg_hex = kitty_cfg
            .background
            .as_deref()
            .filter(|s| !s.is_empty())
            .unwrap_or(pal.term_bg);
        let cur_hex = kitty_cfg
            .cursor
            .as_deref()
            .filter(|s| !s.is_empty())
            .unwrap_or(pal.term_cursor);
        let sel_bg_hex = kitty_cfg
            .selection_background
            .as_deref()
            .filter(|s| !s.is_empty())
            .unwrap_or(pal.term_sel_bg);
        let sel_fg_hex = kitty_cfg
            .selection_foreground
            .as_deref()
            .filter(|s| !s.is_empty())
            .unwrap_or(pal.term_sel_fg);

        let base_ansi = if is_dark {
            DEFAULT_ANSI_DARK
        } else {
            DEFAULT_ANSI_LIGHT
        };
        let mut ansi: Vec<String> = base_ansi.iter().map(|s| s.to_string()).collect();
        for (idx, hex_col) in &kitty_cfg.colors {
            if (*idx as usize) < ansi.len() {
                ansi[*idx as usize] = hex_col.clone();
            }
        }

        let fg_rgba = parse_rgba(fg_hex, pal.term_fg);
        let mut bg_rgba = parse_rgba(bg_hex, pal.term_bg);
        let palette: Vec<gdk::RGBA> = ansi
            .iter()
            .map(|c| parse_rgba(c, "#000000"))
            .collect();
        let palette_refs: Vec<&gdk::RGBA> = palette.iter().collect();

        let has_bg_image = kitty_cfg
            .background_image
            .as_deref()
            .filter(|p| !p.is_empty() && Path::new(p).is_file());
        if let Some(bg_img) = has_bg_image {
            self.bg_picture.set_filename(Some(bg_img));
            self.bg_picture.set_visible(true);
            // Transparent VTE fill lets the wallpaper + CSS base background show
            // cleanly with zero compositor blur flicker.
            bg_rgba = bg_rgba.with_alpha(0.0);
        } else {
            self.bg_picture.set_visible(false);
            bg_rgba = bg_rgba.with_alpha(1.0);
        }

        self.term
            .set_colors(Some(&fg_rgba), Some(&bg_rgba), &palette_refs);
        self.term
            .set_color_cursor(Some(&parse_rgba(cur_hex, pal.term_cursor)));
        self.term
            .set_color_highlight(Some(&parse_rgba(sel_bg_hex, pal.term_sel_bg)));
        self.term
            .set_color_highlight_foreground(Some(&parse_rgba(sel_fg_hex, pal.term_sel_fg)));
    }

    fn handle_key_pressed(
        self: &Rc<Self>,
        keyval: gdk::Key,
        state: gdk::ModifierType,
    ) -> bool {
        let mods = state & gtk::accelerator_get_default_mod_mask();
        let ctrl = mods.contains(gdk::ModifierType::CONTROL_MASK);
        let shift = mods.contains(gdk::ModifierType::SHIFT_MASK);
        let alt = mods.contains(gdk::ModifierType::ALT_MASK);

        // Terminal-safe copy/paste (matches Hyprland Super+C -> Ctrl+Insert,
        // Super+V -> Shift+Insert, plus standard Linux Ctrl+Shift+C/V).
        if (ctrl && !shift && keyval == gdk::Key::Insert)
            || (ctrl && shift && (keyval == gdk::Key::C || keyval == gdk::Key::c))
        {
            if self.term.has_selection() {
                self.term.copy_clipboard_format(vte4::Format::Text);
                return true;
            }
            // When nothing is selected, only intercept Ctrl+Shift+C (not Ctrl+C).
            return shift;
        }

        if (shift && !ctrl && keyval == gdk::Key::Insert)
            || (ctrl && shift && (keyval == gdk::Key::V || keyval == gdk::Key::v))
        {
            self.term.paste_clipboard();
            return true;
        }

        // Tab management.
        if ctrl && shift && (keyval == gdk::Key::T || keyval == gdk::Key::t) {
            if let Some(window) = self.window.upgrade() {
                window.add_tab(self.current_cwd(), None);
            }
            return true;
        }
        if ctrl && shift && (keyval == gdk::Key::W || keyval == gdk::Key::w) {
            if let Some(window) = self.window.upgrade() {
                window.close_tab(self);
            }
            return true;
        }
        if ctrl && shift && (keyval == gdk::Key::N || keyval == gdk::Key::n) {
            if let Some(window) = self.window.upgrade() {
                window.open_new_window(self.current_cwd());
            }
            return true;
        }
        if ctrl && keyval == gdk::Key::Tab {
            if let Some(window) = self.window.upgrade() {
                window.cycle_tab(1);
            }
            return true;
        }
        if ctrl && keyval == gdk::Key::ISO_Left_Tab {
            if let Some(window) = self.window.upgrade() {
                window.cycle_tab(-1);
            }
            return true;
        }
        if alt {
            const DIGITS: [gdk::Key; 9] = [
                gdk::Key::_1,
                gdk::Key::_2,
                gdk::Key::_3,
                gdk::Key::_4,
                gdk::Key::_5,
                gdk::Key::_6,
                gdk::Key::_7,
                gdk::Key::_8,
                gdk::Key::_9,
            ];
            for (idx, key) in DIGITS.iter().enumerate() {
                if keyval == *key {
                    if let Some(window) = self.window.upgrade() {
                        window.select_tab_index(idx);
                    }
                    return true;
                }
            }
        }

        // Font zoom.
        if ctrl
            && (keyval == gdk::Key::plus
                || keyval == gdk::Key::equal
                || keyval == gdk::Key::KP_Add)
        {
            self.adjust_zoom(0.1);
            return true;
        }
        if ctrl && (keyval == gdk::Key::minus || keyval == gdk::Key::KP_Subtract) {
            self.adjust_zoom(-0.1);
            return true;
        }
        if ctrl && (keyval == gdk::Key::_0 || keyval == gdk::Key::KP_0) {
            self.reset_zoom();
            return true;
        }

        false
    }

    fn adjust_zoom(&self, delta: f64) {
        let next = ((self.zoom_scale.get() + delta) * 100.0).round() / 100.0;
        let clamped = next.clamp(0.6, 2.4);
        self.zoom_scale.set(clamped);
        self.term.set_font_scale(clamped);
    }

    fn reset_zoom(&self) {
        self.zoom_scale.set(1.0);
        self.term.set_font_scale(1.0);
    }
}

struct TermWindow {
    window: adw::ApplicationWindow,
    self_weak: Weak<TermWindow>,
    theme_name: Cell<ThemeVariant>,
    kitty_cfg: RefCell<KittyProfile>,
    tabs: RefCell<Vec<Rc<TerminalTab>>>,
    active_tab: RefCell<Option<Rc<TerminalTab>>>,
    stack: gtk::Stack,
    tab_strip: gtk::Box,
    title_label: gtk::Label,
    ssh_badge: gtk::Label,
    css_provider: gtk::CssProvider,
    monitors: RefCell<Vec<DirWatch>>,
}

impl TermWindow {
    fn build(
        app: &adw::Application,
        cwd: String,
        command: Option<Vec<String>>,
        registry: &Rc<RefCell<Vec<Rc<TermWindow>>>>,
    ) -> Rc<Self> {
        let window = adw::ApplicationWindow::builder()
            .application(app)
            .build();
        window.set_title(Some("Clarity Terminal"));
        window.set_default_size(1020, 620);
        window.set_resizable(true);
        window.add_css_class("clarity-window");

        let theme_name = read_clarity_theme();
        let kitty_cfg = read_kitty_profile();
        let css_provider = gtk::CssProvider::new();

        // ---- Root layout -------------------------------------------------
        let root_box = gtk::Box::new(gtk::Orientation::Vertical, 0);
        root_box.add_css_class("clarity-root");

        // Native Wayland WindowHandle titlebar (provides atomic drag +
        // double-click maximize/restore).
        let handle = gtk::WindowHandle::new();
        handle.add_css_class("clarity-titlebar");
        handle.set_size_request(-1, 34);

        let bar_box = gtk::CenterBox::new();
        bar_box.set_hexpand(true);
        bar_box.add_css_class("clarity-titlebar-inner");

        // Left: macOS traffic lights.
        let lights = build_traffic_lights(window.upcast_ref::<gtk::Window>());
        bar_box.set_start_widget(Some(&lights));

        // Center: single-tab title (+ SSH badge) OR multi-tab strip.
        let center_box = gtk::Box::new(gtk::Orientation::Horizontal, 8);
        center_box.set_valign(gtk::Align::Center);

        let ssh_badge = gtk::Label::new(Some("SSH"));
        ssh_badge.add_css_class("clarity-ssh-badge");
        ssh_badge.set_visible(false);
        center_box.append(&ssh_badge);

        let title_label = gtk::Label::new(Some("~"));
        title_label.set_ellipsize(pango::EllipsizeMode::Middle);
        title_label.set_max_width_chars(56);
        title_label.add_css_class("clarity-title");
        center_box.append(&title_label);

        let tab_strip = gtk::Box::new(gtk::Orientation::Horizontal, 6);
        tab_strip.set_valign(gtk::Align::Center);
        tab_strip.set_visible(false);
        center_box.append(&tab_strip);

        bar_box.set_center_widget(Some(&center_box));

        // Right: "+" new tab button.
        let right_box = gtk::Box::new(gtk::Orientation::Horizontal, 4);
        right_box.set_valign(gtk::Align::Center);
        right_box.add_css_class("clarity-bar-right");

        let btn_new = gtk::Button::with_label("+");
        btn_new.set_focusable(false);
        btn_new.set_tooltip_text(Some("新建标签页 (Ctrl+Shift+T)"));
        btn_new.add_css_class("clarity-new-tab");
        right_box.append(&btn_new);
        bar_box.set_end_widget(Some(&right_box));

        handle.set_child(Some(&bar_box));
        root_box.append(&handle);

        // Stack holding terminal tabs.
        let stack = gtk::Stack::new();
        stack.set_transition_type(gtk::StackTransitionType::None);
        stack.set_hexpand(true);
        stack.set_vexpand(true);
        root_box.append(&stack);

        window.set_content(Some(&root_box));

        let state = Rc::new_cyclic(|weak| TermWindow {
            window,
            self_weak: weak.clone(),
            theme_name: Cell::new(theme_name),
            kitty_cfg: RefCell::new(kitty_cfg),
            tabs: RefCell::new(Vec::new()),
            active_tab: RefCell::new(None),
            stack,
            tab_strip,
            title_label,
            ssh_badge,
            css_provider,
            monitors: RefCell::new(Vec::new()),
        });

        // "+" new tab button.
        {
            let weak = Rc::downgrade(&state);
            btn_new.connect_clicked(move |_btn| {
                if let Some(st) = weak.upgrade() {
                    let cwd = st.active_cwd();
                    st.add_tab(cwd, None);
                }
            });
        }

        state.setup(registry);
        state.add_tab(cwd, command);
        state
    }

    fn setup(self: &Rc<Self>, registry: &Rc<RefCell<Vec<Rc<TermWindow>>>>) {
        // Window actions for right-click popover.
        {
            let weak = Rc::downgrade(self);
            self.register_action("copy", move || {
                if let Some(st) = weak.upgrade() {
                    st.act_copy();
                }
            });
        }
        {
            let weak = Rc::downgrade(self);
            self.register_action("paste", move || {
                if let Some(st) = weak.upgrade() {
                    st.act_paste();
                }
            });
        }
        {
            let weak = Rc::downgrade(self);
            self.register_action("new-tab", move || {
                if let Some(st) = weak.upgrade() {
                    let cwd = st.active_cwd();
                    st.add_tab(cwd, None);
                }
            });
        }
        {
            let weak = Rc::downgrade(self);
            self.register_action("clear", move || {
                if let Some(st) = weak.upgrade() {
                    st.act_clear();
                }
            });
        }
        {
            let weak = Rc::downgrade(self);
            self.register_action("zoom-reset", move || {
                if let Some(st) = weak.upgrade() {
                    st.act_zoom_reset();
                }
            });
        }

        // Per-window active focus class for subtle inactive dimming.
        attach_active_window_class(self.window.upcast_ref::<gtk::Window>());
        {
            let weak = Rc::downgrade(self);
            self.window.connect_is_active_notify(move |win| {
                if let Some(st) = weak.upgrade() {
                    if win.is_active() {
                        if let Some(tab) = st.active_tab.borrow().as_ref() {
                            let _ = tab.term.grab_focus();
                        }
                    }
                }
            });
        }

        // CSS provider for dynamic Clarity theme sync.
        apply_app_css(&self.css_provider);
        self.apply_theme();

        // Watch Clarity Shell settings.json & kitty.conf for live reload.
        let watches = [
            (env::settings_dir(), "settings.json"),
            (env::config_dir().join("kitty"), "kitty.conf"),
        ];
        for (dir, file_name) in watches {
            if !dir.is_dir() {
                continue;
            }
            let watch = DirWatch::directory(&dir);
            let weak = Rc::downgrade(self);
            let connected = watch
                .connect_path(move |event, path| {
                    let Some(path) = path else {
                        return;
                    };
                    if path.file_name().and_then(|n| n.to_str()) != Some(file_name) {
                        return;
                    }
                    if !is_relevant_monitor_event(event) {
                        return;
                    }
                    let weak = weak.clone();
                    glib::idle_add_local_once(move || {
                        if let Some(st) = weak.upgrade() {
                            st.reload_theme();
                        }
                    });
                })
                .is_some();
            if connected {
                self.monitors.borrow_mut().push(watch);
            }
        }

        // Break the registry's strong reference when the window closes.
        {
            let weak = Rc::downgrade(self);
            let registry = registry.clone();
            self.window.connect_close_request(move |_win| {
                if let Some(st) = weak.upgrade() {
                    st.teardown();
                    let ptr = Rc::as_ptr(&st);
                    registry
                        .borrow_mut()
                        .retain(|entry| Rc::as_ptr(entry) != ptr);
                }
                glib::Propagation::Proceed
            });
        }
    }

    fn register_action<F>(&self, name: &str, callback: F)
    where
        F: Fn() + 'static,
    {
        let action = gio::SimpleAction::new(name, None);
        action.connect_activate(move |_action, _param| callback());
        self.window.add_action(&action);
    }

    fn act_copy(&self) {
        if let Some(tab) = self.active_tab.borrow().as_ref() {
            if tab.term.has_selection() {
                tab.term.copy_clipboard_format(vte4::Format::Text);
            }
        }
    }

    fn act_paste(&self) {
        if let Some(tab) = self.active_tab.borrow().as_ref() {
            tab.term.paste_clipboard();
        }
    }

    fn act_clear(&self) {
        if let Some(tab) = self.active_tab.borrow().as_ref() {
            tab.term.reset(true, true);
        }
    }

    fn act_zoom_reset(&self) {
        if let Some(tab) = self.active_tab.borrow().as_ref() {
            tab.reset_zoom();
        }
    }

    fn active_cwd(&self) -> String {
        if let Some(tab) = self.active_tab.borrow().as_ref() {
            return tab.current_cwd();
        }
        env::home_dir().to_string_lossy().into_owned()
    }

    fn add_tab(&self, cwd: String, command: Option<Vec<String>>) {
        let theme_name = self.theme_name.get();
        let kitty_cfg = self.kitty_cfg.borrow().clone();
        let tab = TerminalTab::new(self.self_weak.clone(), theme_name, kitty_cfg, cwd, command);
        self.tabs.borrow_mut().push(tab.clone());
        self.stack.add_child(&tab.overlay);
        self.tab_strip.append(&tab.pill);
        self.select_tab(&tab);
    }

    fn select_tab(&self, tab: &Rc<TerminalTab>) {
        let present = self
            .tabs
            .borrow()
            .iter()
            .any(|existing| Rc::ptr_eq(existing, tab));
        if !present {
            return;
        }
        self.active_tab.replace(Some(tab.clone()));
        self.stack.set_visible_child(&tab.overlay);
        for t in self.tabs.borrow().iter() {
            if Rc::ptr_eq(t, tab) {
                t.pill.add_css_class("active");
            } else {
                t.pill.remove_css_class("active");
            }
        }
        self.refresh_titlebar();
        let term = tab.term.clone();
        glib::idle_add_local_once(move || {
            let _ = term.grab_focus();
        });
    }

    fn select_tab_index(&self, idx: usize) {
        let tab = self.tabs.borrow().get(idx).cloned();
        if let Some(tab) = tab {
            self.select_tab(&tab);
        }
    }

    fn cycle_tab(&self, delta: i32) {
        let tabs = self.tabs.borrow();
        if tabs.len() < 2 {
            return;
        }
        let Some(active) = self.active_tab.borrow().as_ref().cloned() else {
            return;
        };
        let Some(pos) = tabs
            .iter()
            .position(|t| Rc::ptr_eq(t, &active))
        else {
            return;
        };
        let len = tabs.len() as i32;
        let next = (pos as i32 + delta).rem_euclid(len) as usize;
        let next_tab = tabs[next].clone();
        drop(tabs);
        self.select_tab(&next_tab);
    }

    fn close_tab(&self, tab: &Rc<TerminalTab>) {
        let idx = {
            let mut tabs = self.tabs.borrow_mut();
            let Some(idx) = tabs.iter().position(|t| Rc::ptr_eq(t, tab)) else {
                return;
            };
            tabs.remove(idx);
            idx
        };
        self.stack.remove(&tab.overlay);
        self.tab_strip.remove(&tab.pill);
        let next = {
            let tabs = self.tabs.borrow();
            if tabs.is_empty() {
                None
            } else {
                let next_idx = idx.min(tabs.len() - 1);
                Some(tabs[next_idx].clone())
            }
        };
        match next {
            Some(next_tab) => self.select_tab(&next_tab),
            None => self.window.close(),
        }
    }

    fn refresh_titlebar(&self) {
        let multi = self.tabs.borrow().len() > 1;
        self.tab_strip.set_visible(multi);
        self.title_label.set_visible(!multi);
        let active = self.active_tab.borrow().as_ref().cloned();
        let active_title = active
            .as_ref()
            .map(|tab| tab.title.borrow().clone())
            .unwrap_or_else(|| "~".to_string());
        self.title_label.set_text(&active_title);
        self.window.set_title(Some(&active_title));
        let is_ssh = match &active {
            Some(tab) => {
                has_ssh_descendant(tab.child_pid.get()) || is_ssh_title(&active_title)
            }
            None => false,
        };
        self.ssh_badge.set_visible(is_ssh);
    }

    fn open_new_window(&self, cwd: String) {
        let exe = safe_current_exe("clarity-term");
        let argv: Vec<OsString> = vec![
            exe.into_os_string(),
            OsString::from("--working-directory"),
            OsString::from(cwd),
        ];
        let _ = spawn_detached(&argv, None);
    }

    fn teardown(&self) {
        self.tabs.borrow_mut().clear();
        self.active_tab.replace(None);
        self.monitors.borrow_mut().clear();
    }

    fn reload_theme(&self) {
        self.theme_name.set(read_clarity_theme());
        let kitty_cfg = read_kitty_profile();
        *self.kitty_cfg.borrow_mut() = kitty_cfg.clone();
        self.apply_theme();
        let theme_name = self.theme_name.get();
        let tabs = self.tabs.borrow().clone();
        for tab in tabs {
            tab.apply_style(theme_name, &kitty_cfg);
        }
    }

    fn apply_theme(&self) {
        let variant = self.theme_name.get();
        apply_adw_color_scheme(variant);
        let css = build_theme_css(variant, &self.kitty_cfg.borrow());
        self.css_provider.load_from_string(&css);
    }
}

#[derive(Debug, PartialEq, Eq)]
struct CliArgs {
    working_directory: String,
    command: Option<Vec<String>>,
}

#[derive(Debug, PartialEq, Eq)]
enum CliOutcome {
    Run(CliArgs),
    Help(String),
    Error(String),
}

fn help_text() -> String {
    concat!(
        "usage: clarity-term [-h] [-d WORKING_DIRECTORY] [-e ...]\n\n",
        "Clarity Shell native terminal\n\n",
        "options:\n",
        "  -h, --help            show this help message and exit\n",
        "  -d WORKING_DIRECTORY, --working-directory WORKING_DIRECTORY\n",
        "                        Initial working directory\n",
        "  -e ..., --command ...\n",
        "                        Command to run\n",
    )
    .to_string()
}

fn parse_cli_with_default(args: &[String], default_cwd: String) -> CliOutcome {
    let mut cwd = default_cwd;
    let mut command: Option<Vec<String>> = None;
    let mut i = 0usize;

    while i < args.len() {
        let arg = &args[i];
        if arg == "-h" || arg == "--help" {
            return CliOutcome::Help(help_text());
        }
        if arg == "-d" || arg == "--working-directory" {
            let Some(val) = args.get(i + 1) else {
                return CliOutcome::Error(format!(
                    "argument {arg}: expected one argument"
                ));
            };
            cwd = val.clone();
            i += 2;
            continue;
        }
        if let Some(val) = arg.strip_prefix("--working-directory=") {
            cwd = val.to_string();
            i += 1;
            continue;
        }
        if let Some(val) = arg.strip_prefix("-d") {
            if !val.is_empty() {
                cwd = val.to_string();
                i += 1;
                continue;
            }
        }
        if arg == "-e" || arg == "--command" {
            let rest = args[i + 1..].to_vec();
            command = if rest.is_empty() { None } else { Some(rest) };
            break;
        }
        if let Some(val) = arg.strip_prefix("-e") {
            if !val.is_empty() {
                let mut rest = vec![val.to_string()];
                rest.extend_from_slice(&args[i + 1..]);
                command = Some(rest);
                break;
            }
        }
        if let Some(val) = arg.strip_prefix("--command=") {
            let mut rest = Vec::new();
            if !val.is_empty() {
                rest.push(val.to_string());
            }
            rest.extend_from_slice(&args[i + 1..]);
            command = if rest.is_empty() { None } else { Some(rest) };
            break;
        }
        if arg == "--" {
            if i + 1 < args.len() {
                return CliOutcome::Error(format!(
                    "unrecognized arguments: {}",
                    args[i + 1..].join(" ")
                ));
            }
            break;
        }
        return CliOutcome::Error(format!("unrecognized arguments: {arg}"));
    }

    CliOutcome::Run(CliArgs {
        working_directory: cwd,
        command,
    })
}

fn parse_cli(args: &[String]) -> CliOutcome {
    let default_cwd = std::env::current_dir()
        .map(|p| p.to_string_lossy().into_owned())
        .unwrap_or_else(|_| env::home_dir().to_string_lossy().into_owned());
    parse_cli_with_default(args, default_cwd)
}

fn main() -> ExitCode {
    clarity_common::init_env();

    let args: Vec<String> = std::env::args().skip(1).collect();
    let cli = match parse_cli(&args) {
        CliOutcome::Help(text) => {
            print!("{text}");
            return ExitCode::SUCCESS;
        }
        CliOutcome::Error(message) => {
            eprintln!("clarity-term: error: {message}");
            eprintln!("{}", help_text());
            return ExitCode::from(2);
        }
        CliOutcome::Run(cli) => cli,
    };

    let registry: Rc<RefCell<Vec<Rc<TermWindow>>>> = Rc::new(RefCell::new(Vec::new()));
    let app = adw::Application::builder()
        .application_id(APP_ID)
        .flags(gio::ApplicationFlags::NON_UNIQUE)
        .build();

    let initial_cwd = cli.working_directory;
    let initial_command = cli.command;
    app.connect_activate(move |app| {
        let state = TermWindow::build(app, initial_cwd.clone(), initial_command.clone(), &registry);
        registry.borrow_mut().push(state.clone());
        state.window.present();
    });

    let argv0 = std::env::args_os()
        .next()
        .unwrap_or_else(|| OsString::from("clarity-term"));
    app.run_with_args_os(&[argv0]).into()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn s(items: &[&str]) -> Vec<String> {
        items.iter().map(|s| s.to_string()).collect()
    }

    #[test]
    fn cli_parses_working_directory_and_greedy_command() {
        let out = parse_cli_with_default(
            &s(&["-d", "/tmp/work", "-e", "ssh", "-p", "22", "host"]),
            "/fallback".into(),
        );
        assert_eq!(
            out,
            CliOutcome::Run(CliArgs {
                working_directory: "/tmp/work".into(),
                command: Some(s(&["ssh", "-p", "22", "host"])),
            })
        );
    }

    #[test]
    fn cli_preserves_trailing_flags_verbatim() {
        let out = parse_cli_with_default(
            &s(&[
                "-e",
                "echo",
                "-n",
                "--working-directory",
                "/should/not/parse",
                "--",
                "-T",
            ]),
            "/fallback".into(),
        );
        assert_eq!(
            out,
            CliOutcome::Run(CliArgs {
                working_directory: "/fallback".into(),
                command: Some(s(&[
                    "echo",
                    "-n",
                    "--working-directory",
                    "/should/not/parse",
                    "--",
                    "-T",
                ])),
            })
        );

        let out = parse_cli_with_default(&s(&["-e", "echo", "-n", "ok"]), "/fallback".into());
        match out {
            CliOutcome::Run(cli) => {
                assert_eq!(cli.working_directory, "/fallback");
                assert_eq!(cli.command, Some(s(&["echo", "-n", "ok"])));
            }
            other => panic!("unexpected outcome: {other:?}"),
        }
    }

    #[test]
    fn cli_supports_equals_attached_and_defaults() {
        let out = parse_cli_with_default(
            &s(&[
                "--working-directory=/var/data",
                "--command=sh",
                "-c",
                "true",
            ]),
            "/fallback".into(),
        );
        assert_eq!(
            out,
            CliOutcome::Run(CliArgs {
                working_directory: "/var/data".into(),
                command: Some(s(&["sh", "-c", "true"])),
            })
        );

        let out = parse_cli_with_default(&s(&["-d/opt/app"]), "/fallback".into());
        assert_eq!(
            out,
            CliOutcome::Run(CliArgs {
                working_directory: "/opt/app".into(),
                command: None,
            })
        );

        let out = parse_cli_with_default(&[], "/fallback".into());
        assert_eq!(
            out,
            CliOutcome::Run(CliArgs {
                working_directory: "/fallback".into(),
                command: None,
            })
        );

        let out = parse_cli_with_default(&s(&["-e"]), "/fallback".into());
        assert_eq!(
            out,
            CliOutcome::Run(CliArgs {
                working_directory: "/fallback".into(),
                command: None,
            })
        );
    }

    #[test]
    fn terminal_spawn_flags_search_path_for_bare_commands() {
        assert_eq!(TERMINAL_SPAWN_FLAGS, glib::SpawnFlags::SEARCH_PATH);
        assert!(TERMINAL_SPAWN_FLAGS.contains(glib::SpawnFlags::SEARCH_PATH));
    }

    #[test]
    fn cli_reports_help_and_unknown_args() {
        assert!(matches!(
            parse_cli_with_default(&s(&["-h"]), "/fallback".into()),
            CliOutcome::Help(_)
        ));
        assert!(matches!(
            parse_cli_with_default(&s(&["--bogus"]), "/fallback".into()),
            CliOutcome::Error(_)
        ));
        assert!(matches!(
            parse_cli_with_default(&s(&["-d"]), "/fallback".into()),
            CliOutcome::Error(_)
        ));
    }
}
