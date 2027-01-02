//! Main settings window: shared state, exact Clarity theme CSS, CSD header,
//! sidebar navigation, lazy page stack, live settings sync and window-level
//! shortcut controllers.

use std::cell::{Cell, OnceCell, RefCell};
use std::collections::{HashMap, HashSet};
use std::rc::{Rc, Weak};

use clarity_common::gio;
use clarity_common::glib;
use clarity_common::proc_util::{run_cmd_timeout, spawn_detached, which};
use gtk4 as gtk;
use gtk4::gdk;
use gtk4::prelude::*;
use libadwaita as adw;
use libadwaita::prelude::AdwApplicationWindowExt;
use serde_json::Value;

use crate::prefs::{
    flush_pref_queue, is_pref_in_flight_or_recent, json_bool, json_i64, read_settings,
    read_settings_result, settings_file,
};
use crate::sound::SoundState;

pub const APP_ID: &str = "io.clarity.Settings";
pub const APP_VERSION: &str = "v4.3";

pub(crate) const NAV_GROUPS: &[&[(&str, &str, &str, &str)]] = &[
    &[("about", "关于本机", "help-about-symbolic", "#0A84FF")],
    &[
        ("network", "网络", "network-wireless-symbolic", "#0A84FF"),
        ("bluetooth", "蓝牙", "bluetooth-symbolic", "#0A84FF"),
    ],
    &[
        ("appearance", "外观", "video-display-symbolic", "#1C1C1E"),
        (
            "wallpaper",
            "墙纸",
            "preferences-desktop-wallpaper-symbolic",
            "#5E5CE6",
        ),
        ("dock", "桌面与程序坞", "user-desktop-symbolic", "#30B0C7"),
        ("apps", "应用快捷方式", "view-app-grid-symbolic", "#34C759"),
        ("autostart", "启动项与服务", "system-run-symbolic", "#FF9F0A"),
        (
            "updates",
            "软件更新",
            "software-update-available-symbolic",
            "#0A84FF",
        ),
        (
            "displays",
            "显示器",
            "preferences-desktop-display-symbolic",
            "#5856D6",
        ),
        (
            "power",
            "电源与休眠",
            "preferences-system-power-symbolic",
            "#34C759",
        ),
    ],
    &[
        (
            "notifications",
            "通知",
            "preferences-system-notifications-symbolic",
            "#FF3B30",
        ),
        ("sound", "声音", "audio-volume-high-symbolic", "#FF2D55"),
    ],
    &[
        (
            "keyboard",
            "键盘",
            "preferences-desktop-keyboard-symbolic",
            "#8E8E93",
        ),
        (
            "shortcuts",
            "快捷键",
            "preferences-desktop-keyboard-shortcuts-symbolic",
            "#5856D6",
        ),
        ("touchpad", "触摸板", "input-touchpad-symbolic", "#48484A"),
        ("fonts", "字体", "font-x-generic-symbolic", "#AF52DE"),
    ],
    &[(
        "language",
        "语言与地区",
        "preferences-desktop-locale-symbolic",
        "#636366",
    )],
];

pub(crate) const APP_CATEGORIES: &[(&str, &str)] = &[
    ("Utility", "实用工具"),
    ("Development", "开发工具"),
    ("Network", "网络应用"),
    ("Graphics", "图形图像"),
    ("AudioVideo", "影音娱乐"),
    ("Office", "办公文档"),
    ("Game", "游戏"),
    ("System", "系统工具"),
];

#[allow(dead_code)]
#[derive(Clone, Copy)]
struct ThemeTokens {
    bg: &'static str,
    sidebar: &'static str,
    surface: &'static str,
    surface_alt: &'static str,
    bar_bg: &'static str,
    bar_border: &'static str,
    card_bg: &'static str,
    card_border: &'static str,
    hover: &'static str,
    sel: &'static str,
    sel_border: &'static str,
    text: &'static str,
    text_sec: &'static str,
    text_muted: &'static str,
    accent: &'static str,
    accent_soft: &'static str,
    success: &'static str,
    success_soft: &'static str,
    danger: &'static str,
    danger_soft: &'static str,
    dark_scheme: bool,
}

fn theme_tokens(name: &str) -> ThemeTokens {
    match name {
        "light" => ThemeTokens {
            bg: "#f7f9fc",
            sidebar: "#eef2f7",
            surface: "#ffffff",
            surface_alt: "#f1f5f9",
            bar_bg: "#f4f6fa",
            bar_border: "rgba(16, 24, 40, 0.10)",
            card_bg: "rgba(16, 24, 40, 0.03)",
            card_border: "rgba(16, 24, 40, 0.09)",
            hover: "rgba(16, 24, 40, 0.055)",
            sel: "rgba(47, 111, 235, 0.14)",
            sel_border: "rgba(47, 111, 235, 0.45)",
            text: "#101828",
            text_sec: "#344054",
            text_muted: "#667085",
            accent: "#2f6feb",
            accent_soft: "rgba(47, 111, 235, 0.14)",
            success: "#0e9f6e",
            success_soft: "rgba(14, 159, 110, 0.14)",
            danger: "#dc2626",
            danger_soft: "rgba(220, 38, 38, 0.12)",
            dark_scheme: false,
        },
        "warm" => ThemeTokens {
            bg: "#f7f0e4",
            sidebar: "#f1e7d6",
            surface: "#fbf5ea",
            surface_alt: "#efe4d2",
            bar_bg: "#faf3e6",
            bar_border: "rgba(42, 26, 8, 0.12)",
            card_bg: "rgba(42, 26, 8, 0.035)",
            card_border: "rgba(42, 26, 8, 0.10)",
            hover: "rgba(42, 26, 8, 0.06)",
            sel: "rgba(192, 86, 33, 0.16)",
            sel_border: "rgba(192, 86, 33, 0.45)",
            text: "#2a2118",
            text_sec: "#514236",
            text_muted: "#7e6c59",
            accent: "#c05621",
            accent_soft: "rgba(192, 86, 33, 0.16)",
            success: "#4a7c36",
            success_soft: "rgba(74, 124, 54, 0.15)",
            danger: "#b91c1c",
            danger_soft: "rgba(185, 28, 28, 0.13)",
            dark_scheme: false,
        },
        _ => ThemeTokens {
            bg: "#11151e",
            sidebar: "#151a25",
            surface: "#181d28",
            surface_alt: "#1f2634",
            bar_bg: "#181d28",
            bar_border: "rgba(255, 255, 255, 0.08)",
            card_bg: "rgba(255, 255, 255, 0.045)",
            card_border: "rgba(255, 255, 255, 0.09)",
            hover: "rgba(255, 255, 255, 0.07)",
            sel: "rgba(91, 155, 248, 0.22)",
            sel_border: "rgba(91, 155, 248, 0.55)",
            text: "#f1f5f9",
            text_sec: "#cbd5e1",
            text_muted: "#94a3b8",
            accent: "#5b9bf8",
            accent_soft: "rgba(91, 155, 248, 0.20)",
            success: "#34d399",
            success_soft: "rgba(52, 211, 153, 0.16)",
            danger: "#f87171",
            danger_soft: "rgba(248, 113, 113, 0.18)",
            dark_scheme: true,
        },
    }
}

const CSS_TEMPLATE: &str = r##"
        window.clarity-settings-win {
            background-color: @BG@;
            color: @TEXT@;
            font-family: @UI_FONT_STACK@;
        }
        .cs-header {
            background-color: @BAR_BG@;
            border-bottom: 1px solid @BAR_BORDER@;
            padding: 8px 14px;
        }
        .cs-dot {
            min-width: 12px; min-height: 12px;
            padding: 0; margin: 0;
            border-radius: 999px;
            border: 1px solid rgba(0, 0, 0, 0.18);
        }
        .cs-dot-close { background-color: #ff5f57; }
        .cs-dot-min   { background-color: #febc2e; }
        .cs-dot-max   { background-color: #28c840; }
        .cs-win-title {
            font-weight: 600;
            font-size: 13px;
            color: @TEXT@;
        }
        .cs-sidebar {
            background-color: @SIDEBAR@;
        }
        .cs-paned > separator {
            background-color: @BAR_BORDER@;
            min-width: 1px;
        }
        .cs-nav-btn {
            background: transparent;
            border: 1px solid transparent;
            border-radius: 9px;
            padding: 6px 10px;
            margin: 1px 8px;
            color: @TEXT@;
        }
        .cs-nav-btn:hover {
            background-color: @HOVER@;
        }
        .cs-nav-btn.active {
            background-color: @ACCENT@;
            color: #ffffff;
        }
        .cs-nav-btn.active label {
            color: #ffffff;
            font-weight: 600;
        }
        .cs-nav-badge {
            min-width: 24px; min-height: 24px;
            border-radius: 6px;
        }
        .cs-nav-badge image {
            color: #ffffff;
        }
        .cs-page-title {
            font-size: 20px;
            font-weight: 700;
            color: @TEXT@;
        }
        .cs-section-hdr {
            font-size: 11.5px;
            font-weight: 700;
            color: @TEXT_MUTED@;
            margin-top: 4px;
            margin-bottom: 2px;
            margin-left: 4px;
        }
        .cs-card {
            background-color: @SURFACE@;
            border: 1px solid @CARD_BORDER@;
            border-radius: 12px;
        }
        .cs-row {
            padding: 10px 14px;
            min-height: 26px;
        }
        .cs-row-title {
            font-size: 13px;
            color: @TEXT@;
        }
        .cs-muted {
            font-size: 11.5px;
            color: @TEXT_MUTED@;
        }
        .cs-mono {
            font-family: @MONO_FONT_STACK@;
            font-size: 12px;
            color: @TEXT@;
        }
        .cs-preview-ui {
            font-family: @UI_FONT_STACK@;
            font-size: 14px;
            color: @TEXT@;
        }
        .cs-preview-mono {
            font-family: @MONO_FONT_STACK@;
            font-size: 13px;
            color: @TEXT_SEC@;
        }
        .cs-sep {
            background-color: @BAR_BORDER@;
            min-height: 1px;
            margin-left: 14px;
        }
        .cs-btn {
            background-color: @CARD_BG@;
            border: 1px solid @CARD_BORDER@;
            border-radius: 8px;
            padding: 5px 12px;
            color: @TEXT@;
            font-size: 12px;
        }
        .cs-btn:hover {
            background-color: @HOVER@;
        }
        .cs-btn.active {
            background-color: @ACCENT_SOFT@;
            border-color: @SEL_BORDER@;
            color: @ACCENT@;
            font-weight: 600;
        }
        .cs-btn-primary {
            background-color: @ACCENT@;
            border: 1px solid @ACCENT@;
            border-radius: 8px;
            padding: 6px 15px;
            color: #ffffff;
            font-weight: 600;
            font-size: 12.5px;
        }
        .cs-btn-success {
            background-color: @SUCCESS@;
            border: 1px solid @SUCCESS@;
            border-radius: 8px;
            padding: 6px 15px;
            color: #ffffff;
            font-weight: 600;
            font-size: 12.5px;
        }
        .cs-btn-danger {
            background-color: @DANGER_SOFT@;
            border: 1px solid @DANGER@;
            border-radius: 8px;
            padding: 5px 11px;
            color: @DANGER@;
            font-weight: 600;
            font-size: 12px;
        }
        .cs-chip {
            background-color: @CARD_BG@;
            border: 1px solid @CARD_BORDER@;
            border-radius: 999px;
            padding: 3px 11px;
            font-size: 11.5px;
            color: @TEXT_SEC@;
        }
        .cs-chip:hover {
            background-color: @HOVER@;
        }
        .cs-chip.active {
            background-color: @ACCENT@;
            border-color: @ACCENT@;
            color: #ffffff;
            font-weight: 600;
        }
        .cs-theme-tile {
            background-color: @SURFACE_ALT@;
            border: 2px solid @CARD_BORDER@;
            border-radius: 12px;
            padding: 12px;
        }
        .cs-theme-tile.active {
            border-color: @ACCENT@;
        }
        .cs-icon-box {
            background-color: @SURFACE_ALT@;
            border: 1px solid @CARD_BORDER@;
            border-radius: 14px;
        }
        .cs-cand-btn {
            background-color: @SURFACE_ALT@;
            border: 1px solid @CARD_BORDER@;
            border-radius: 9px;
            padding: 4px;
        }
        .cs-cand-btn.active {
            border: 2px solid @ACCENT@;
            background-color: @ACCENT_SOFT@;
        }
        .cs-action-bar {
            background-color: @SURFACE@;
            border: 1px solid @CARD_BORDER@;
            border-radius: 12px;
            padding: 10px 14px;
            min-height: 36px;
        }
        .cs-action-bar.success {
            background-color: @SUCCESS_SOFT@;
            border-color: @SUCCESS@;
        }
        .cs-action-bar.error {
            background-color: @DANGER_SOFT@;
            border-color: @DANGER@;
        }
        .cs-ok-text {
            color: @SUCCESS@;
            font-size: 12.5px;
            font-weight: 600;
        }
        .cs-err-text {
            color: @DANGER@;
            font-size: 12.5px;
            font-weight: 600;
        }
        .cs-pill-on {
            background-color: @SUCCESS_SOFT@;
            color: @SUCCESS@;
            border-radius: 999px;
            padding: 2px 9px;
            font-size: 11px;
            font-weight: 600;
        }
        .cs-pill-err {
            background-color: @DANGER_SOFT@;
            color: @DANGER@;
            border-radius: 999px;
            padding: 2px 9px;
            font-size: 11px;
            font-weight: 600;
        }
        .cs-pill-off {
            background-color: @CARD_BG@;
            color: @TEXT_MUTED@;
            border-radius: 999px;
            padding: 2px 9px;
            font-size: 11px;
            font-weight: 600;
        }
        .cs-keycap {
            background-color: @SURFACE_ALT@;
            color: @TEXT@;
            border: 1px solid @CARD_BORDER@;
            border-bottom-width: 2px;
            border-radius: 6px;
            padding: 2px 7px;
            font-family: @MONO_FONT_STACK@;
            font-size: 11px;
            font-weight: 600;
        }
        .cs-keycap-btn {
            background-color: transparent;
            border: 1px solid transparent;
            border-radius: 9px;
            padding: 4px 8px;
            min-height: 30px;
        }
        .cs-keycap-btn:hover {
            background-color: @HOVER@;
            border-color: @CARD_BORDER@;
        }
        .cs-keycap-btn.recording {
            background-color: @ACCENT_SOFT@;
            border: 1.5px solid @ACCENT@;
            color: @ACCENT@;
        }
        .cs-keycap-rec-lbl {
            color: @ACCENT@;
            font-size: 12px;
            font-weight: 600;
            padding: 0 4px;
        }
        .cs-badge-mod {
            background-color: rgba(255, 159, 10, 0.18);
            color: #ff9f0a;
            border-radius: 999px;
            padding: 1px 7px;
            font-size: 10.5px;
            font-weight: 600;
        }
        .cs-badge-custom {
            background-color: @ACCENT_SOFT@;
            color: @ACCENT@;
            border-radius: 999px;
            padding: 1px 7px;
            font-size: 10.5px;
            font-weight: 600;
        }
        .cs-recorder-box {
            background-color: @SURFACE_ALT@;
            border: 2px dashed @ACCENT@;
            border-radius: 12px;
            padding: 18px 14px;
        }
        progressbar.cs-audio-meter trough {
            min-height: 7px;
            border-radius: 999px;
            background-color: @CARD_BG@;
            border: 1px solid @CARD_BORDER@;
        }
        progressbar.cs-audio-meter progress {
            min-height: 7px;
            border-radius: 999px;
            background-color: @SUCCESS@;
        }
        .cs-dev-icon {
            color: @TEXT_SEC@;
        }
        entry {
            background-color: @SURFACE_ALT@;
            color: @TEXT@;
            border: 1px solid @CARD_BORDER@;
            border-radius: 8px;
            min-height: 30px;
        }
"##;

fn sanitize_css_font(raw: &str) -> String {
    raw.chars()
        .filter(|c| !c.is_control() && !matches!(c, '"' | '\'' | ';' | '{' | '}' | '\\'))
        .collect::<String>()
        .trim()
        .to_string()
}

fn format_font_stack(primary: &str, cjk: &str, generic: &str) -> String {
    let mut parts: Vec<String> = Vec::new();
    let p = sanitize_css_font(primary);
    if !p.is_empty() {
        parts.push(format!("\"{p}\""));
    }
    let c = sanitize_css_font(cjk);
    if !c.is_empty() && c != p {
        parts.push(format!("\"{c}\""));
    }
    parts.push(generic.to_string());
    parts.join(", ")
}

fn build_css(name: &str, ui_font: &str, mono_font: &str, cjk_font: &str) -> String {
    let t = theme_tokens(name);
    let ui_stack = format_font_stack(
        if ui_font.trim().is_empty() {
            "Inter"
        } else {
            ui_font
        },
        cjk_font,
        "sans-serif",
    );
    let mono_stack = format_font_stack(
        if mono_font.trim().is_empty() {
            "JetBrains Mono"
        } else {
            mono_font
        },
        cjk_font,
        "monospace",
    );
    let mut css = CSS_TEMPLATE
        .replace("@BG@", t.bg)
        .replace("@SIDEBAR@", t.sidebar)
        .replace("@SURFACE_ALT@", t.surface_alt)
        .replace("@SURFACE@", t.surface)
        .replace("@BAR_BG@", t.bar_bg)
        .replace("@BAR_BORDER@", t.bar_border)
        .replace("@CARD_BG@", t.card_bg)
        .replace("@CARD_BORDER@", t.card_border)
        .replace("@HOVER@", t.hover)
        .replace("@SEL_BORDER@", t.sel_border)
        .replace("@TEXT_MUTED@", t.text_muted)
        .replace("@TEXT_SEC@", t.text_sec)
        .replace("@TEXT@", t.text)
        .replace("@ACCENT_SOFT@", t.accent_soft)
        .replace("@ACCENT@", t.accent)
        .replace("@SUCCESS_SOFT@", t.success_soft)
        .replace("@SUCCESS@", t.success)
        .replace("@DANGER_SOFT@", t.danger_soft)
        .replace("@DANGER@", t.danger)
        .replace("@UI_FONT_STACK@", &ui_stack)
        .replace("@MONO_FONT_STACK@", &mono_stack);
    for (key, bg_hex, accent_hex) in [
        ("dark", "#11151e", "#5b9bf8"),
        ("light", "#f7f9fc", "#2f6feb"),
        ("warm", "#f7f0e4", "#c05621"),
    ] {
        css.push_str(&format!(
            ".sw-{key} {{ background: linear-gradient(135deg, {bg_hex} 65%, {accent_hex} 100%); border-radius: 8px; border: 1px solid rgba(128,128,128,0.25); }}\n"
        ));
    }
    for group in NAV_GROUPS {
        for (key, _label, _icon, badge_hex) in group.iter() {
            css.push_str(&format!(
                ".badge-{key} {{ background-color: {badge_hex}; }}\n"
            ));
        }
    }
    css
}

#[derive(Clone)]
pub(crate) struct PwrStage {
    pub label: gtk::Label,
    pub spin: gtk::SpinButton,
    pub presets: Vec<(i64, gtk::Button)>,
}

thread_local! {
    static CURRENT_WINDOW: RefCell<Weak<SettingsWindow>> = RefCell::new(Weak::new());
}

pub(crate) fn current_settings_window() -> Rc<SettingsWindow> {
    CURRENT_WINDOW.with(|slot| {
        slot.borrow()
            .upgrade()
            .expect("settings window anchor is initialized while callbacks run")
    })
}

/// Launch a detached process matching Python `_launch_detached`.
pub(crate) fn launch_detached(argv: &[String]) {
    let _ = spawn_detached(argv, None);
}

pub(crate) struct SettingsWindow {
    pub(crate) window: adw::ApplicationWindow,
    css: gtk::CssProvider,
    pub(crate) theme_name: RefCell<String>,
    pub(crate) current_page: RefCell<String>,
    pub(crate) syncing_controls: Cell<bool>,
    pub(crate) stack: gtk::Stack,
    pub(crate) side_box: gtk::Box,
    pub(crate) header_title: gtk::Label,
    pub(crate) search_entry: gtk::SearchEntry,
    pub(crate) nav_buttons: RefCell<HashMap<String, gtk::Button>>,
    pub(crate) nav_items: RefCell<Vec<(String, String, gtk::Button)>>,
    pub(crate) nav_groups_ui:
        RefCell<Vec<(Option<gtk::Separator>, Vec<(String, String, gtk::Button)>)>>,
    pub(crate) nav_empty_lbl: gtk::Label,
    pub(crate) built_pages: RefCell<HashSet<String>>,
    pub(crate) settings: RefCell<Value>,
    settings_mon: RefCell<Option<gio::FileMonitor>>,

    // About
    pub(crate) about_hypr: OnceCell<gtk::Label>,
    pub(crate) about_wm: OnceCell<gtk::Label>,

    // Network
    pub(crate) net_wifi_sw: OnceCell<gtk::Switch>,
    pub(crate) net_list_card: OnceCell<gtk::Box>,

    // Bluetooth
    pub(crate) bt_sw: OnceCell<gtk::Switch>,
    pub(crate) bt_list_card: OnceCell<gtk::Box>,

    // Appearance
    pub(crate) theme_tiles: RefCell<HashMap<String, gtk::Button>>,

    // Wallpaper
    pub(crate) wp_dir_lbl: OnceCell<gtk::Label>,
    pub(crate) wp_reset_dir_btn: OnceCell<gtk::Button>,
    pub(crate) wp_flow: OnceCell<gtk::FlowBox>,

    // Dock
    pub(crate) dock_sz_scale: OnceCell<gtk::Scale>,
    pub(crate) dock_sz_lbl: OnceCell<gtk::Label>,
    pub(crate) dock_sz_timer: RefCell<Option<(glib::SourceId, i64)>>,
    pub(crate) dock_gen: Cell<u64>,
    pub(crate) fm_dd: OnceCell<gtk::DropDown>,
    pub(crate) fm_ids: RefCell<Vec<String>>,
    pub(crate) fm_current: RefCell<String>,
    pub(crate) dock_status_bar: OnceCell<gtk::Box>,
    pub(crate) dock_status_lbl: OnceCell<gtk::Label>,

    // Desktop app creator
    pub(crate) app_src_entry: OnceCell<gtk::Entry>,
    pub(crate) app_dst_entry: OnceCell<gtk::Entry>,
    pub(crate) app_name_entry: OnceCell<gtk::Entry>,
    pub(crate) app_slug_entry: OnceCell<gtk::Entry>,
    pub(crate) app_cmt_entry: OnceCell<gtk::Entry>,
    pub(crate) app_args_entry: OnceCell<gtk::Entry>,
    pub(crate) app_wm_entry: OnceCell<gtk::Entry>,
    pub(crate) app_inspect_btn: OnceCell<gtk::Button>,
    pub(crate) app_kind_lbl: OnceCell<gtk::Label>,
    pub(crate) app_dl_flow: OnceCell<gtk::FlowBox>,
    pub(crate) app_icon_preview: OnceCell<gtk::Image>,
    pub(crate) app_icon_title: OnceCell<gtk::Label>,
    pub(crate) app_icon_path_lbl: OnceCell<gtk::Label>,
    pub(crate) app_cand_box: OnceCell<gtk::Box>,
    pub(crate) app_archive_exec_dd: OnceCell<gtk::DropDown>,
    pub(crate) app_archive_row: OnceCell<gtk::Box>,
    pub(crate) app_mode_desc_row: OnceCell<gtk::Box>,
    pub(crate) app_term_sw: OnceCell<gtk::Switch>,
    pub(crate) app_pin_sw: OnceCell<gtk::Switch>,
    pub(crate) app_action_bar: OnceCell<gtk::Box>,
    pub(crate) app_status_lbl: OnceCell<gtk::Label>,
    pub(crate) app_launch_new_btn: OnceCell<gtk::Button>,
    pub(crate) app_overwrite_btn: OnceCell<gtk::Button>,
    pub(crate) app_create_btn: OnceCell<gtk::Button>,
    pub(crate) app_managed_hdr: OnceCell<gtk::Label>,
    pub(crate) app_managed_card: OnceCell<gtk::Box>,
    pub(crate) app_selected_icon: RefCell<String>,
    pub(crate) app_selected_icon_label: RefCell<String>,
    pub(crate) app_copy_mode: RefCell<String>,
    pub(crate) app_category: RefCell<String>,
    pub(crate) app_last_entry: RefCell<Option<Value>>,
    pub(crate) app_created_timer: RefCell<Option<glib::SourceId>>,
    pub(crate) app_cat_buttons: RefCell<HashMap<String, gtk::Button>>,
    pub(crate) app_mode_buttons: RefCell<HashMap<String, gtk::Button>>,
    pub(crate) app_preset_buttons: RefCell<Vec<(String, gtk::Button)>>,
    pub(crate) app_is_archive: Cell<bool>,
    pub(crate) app_archive_execs: RefCell<Vec<String>>,

    // Autostart & systemd manager
    pub(crate) as_sess_pill: OnceCell<gtk::Label>,
    pub(crate) as_xdg_pill: OnceCell<gtk::Label>,
    pub(crate) as_summary_lbl: OnceCell<gtk::Label>,
    pub(crate) as_name_entry: OnceCell<gtk::Entry>,
    pub(crate) as_exec_entry: OnceCell<gtk::Entry>,
    pub(crate) as_delay_buttons: RefCell<HashMap<i64, gtk::Button>>,
    pub(crate) as_delay_spin: OnceCell<gtk::SpinButton>,
    pub(crate) as_delay: Cell<i64>,
    pub(crate) as_icon: RefCell<String>,
    pub(crate) as_restart_sw: OnceCell<gtk::Switch>,
    pub(crate) as_startnow_sw: OnceCell<gtk::Switch>,
    pub(crate) as_action_bar: OnceCell<gtk::Box>,
    pub(crate) as_status_lbl: OnceCell<gtk::Label>,
    pub(crate) as_add_btn: OnceCell<gtk::Button>,
    pub(crate) as_list_hdr: OnceCell<gtk::Label>,
    pub(crate) as_svc_hdr: OnceCell<gtk::Label>,
    pub(crate) as_list_card: OnceCell<gtk::Box>,
    pub(crate) as_svc_card: OnceCell<gtk::Box>,
    pub(crate) as_installed_apps: RefCell<Vec<Value>>,

    // Displays
    pub(crate) disp_card: OnceCell<gtk::Box>,
    pub(crate) disp_status_bar: OnceCell<gtk::Box>,
    pub(crate) disp_status_lbl: OnceCell<gtk::Label>,
    pub(crate) disp_reset_btn: OnceCell<gtk::Button>,
    pub(crate) disp_scale_timers: RefCell<HashMap<String, (glib::SourceId, crate::prefs::MonitorDropinEntry)>>,
    pub(crate) disp_gen: Cell<u64>,
    pub(crate) disp_monitors_cache: RefCell<Vec<crate::prefs::MonitorDropinEntry>>,

    // Power
    pub(crate) pwr_status_pill: OnceCell<gtk::Label>,
    pub(crate) pwr_profile_box: OnceCell<gtk::Box>,
    pub(crate) pwr_profile_buttons: RefCell<HashMap<String, gtk::Button>>,
    pub(crate) pwr_idle_sw: OnceCell<gtk::Switch>,
    pub(crate) pwr_ac_sw: OnceCell<gtk::Switch>,
    pub(crate) pwr_msg_lbl: OnceCell<gtk::Label>,
    pub(crate) pwr_stage_controls: RefCell<HashMap<String, PwrStage>>,

    // Notifications
    pub(crate) notif_dnd_sw: OnceCell<gtk::Switch>,
    pub(crate) notif_tc_scale: OnceCell<gtk::Scale>,
    pub(crate) notif_tc_lbl: OnceCell<gtk::Label>,
    pub(crate) notif_tc_timer: RefCell<Option<(glib::SourceId, i64)>>,

    // Sound
    pub(crate) snd_summary_lbl: OnceCell<gtk::Label>,
    pub(crate) snd_sink_card: OnceCell<gtk::Box>,
    pub(crate) snd_source_card: OnceCell<gtk::Box>,
    pub(crate) vol_lbl: OnceCell<gtk::Label>,
    pub(crate) mic_lbl: OnceCell<gtk::Label>,
    pub(crate) vol_scale: OnceCell<gtk::Scale>,
    pub(crate) mic_scale: OnceCell<gtk::Scale>,
    pub(crate) vol_mute_btn: OnceCell<gtk::Button>,
    pub(crate) mic_mute_btn: OnceCell<gtk::Button>,
    pub(crate) vol_sub_lbl: OnceCell<gtk::Label>,
    pub(crate) mic_sub_lbl: OnceCell<gtk::Label>,
    pub(crate) snd_test_btns: RefCell<Vec<gtk::Button>>,
    pub(crate) snd_test_sub_lbl: OnceCell<gtk::Label>,
    pub(crate) snd_meter: OnceCell<gtk::ProgressBar>,
    pub(crate) snd_meter_lbl: OnceCell<gtk::Label>,
    pub(crate) sound: RefCell<SoundState>,

    // Shortcuts manager
    pub(crate) kb_search_entry: OnceCell<gtk::SearchEntry>,
    pub(crate) kb_count_pill: OnceCell<gtk::Label>,
    pub(crate) kb_cat_filter: RefCell<String>,
    pub(crate) kb_mod_filter: RefCell<String>,
    pub(crate) kb_cat_buttons: RefCell<HashMap<String, gtk::Button>>,
    pub(crate) kb_mod_buttons: RefCell<HashMap<String, gtk::Button>>,
    pub(crate) kb_keycap_btns: RefCell<HashMap<String, gtk::Button>>,
    pub(crate) kb_recording_id: RefCell<String>,
    pub(crate) kb_recording_item: RefCell<Option<Value>>,
    pub(crate) kb_pending_conflict: RefCell<Option<(Value, String)>>,
    pub(crate) kb_status_bar: OnceCell<gtk::Box>,
    pub(crate) kb_status_lbl: OnceCell<gtk::Label>,
    pub(crate) kb_force_btn: OnceCell<gtk::Button>,
    pub(crate) kb_list_card: OnceCell<gtk::Box>,
    pub(crate) kb_items: RefCell<Vec<Value>>,

    // Keyboard page
    pub(crate) kb_layout_dd: OnceCell<gtk::DropDown>,
    pub(crate) kb_layouts: RefCell<Vec<String>>,
    pub(crate) kb_layout_current: RefCell<String>,
    pub(crate) kb_rate_scale: OnceCell<gtk::Scale>,
    pub(crate) kb_rate_lbl: OnceCell<gtk::Label>,
    pub(crate) kb_delay_scale: OnceCell<gtk::Scale>,
    pub(crate) kb_delay_lbl: OnceCell<gtk::Label>,
    pub(crate) kb_repeat_timer: RefCell<Option<glib::SourceId>>,
    pub(crate) kb_rate_dirty: Cell<bool>,
    pub(crate) kb_delay_dirty: Cell<bool>,
    pub(crate) kb_initialized: Cell<bool>,
    pub(crate) kb_gen: Cell<u64>,
    pub(crate) kb_page_status_bar: OnceCell<gtk::Box>,
    pub(crate) kb_page_status_lbl: OnceCell<gtk::Label>,

    // Touchpad
    pub(crate) tp_sw: OnceCell<gtk::Switch>,
    pub(crate) tp_nat_scroll_sw: OnceCell<gtk::Switch>,
    pub(crate) tp_tap_sw: OnceCell<gtk::Switch>,
    pub(crate) tp_dwt_sw: OnceCell<gtk::Switch>,
    pub(crate) tp_sens_scale: OnceCell<gtk::Scale>,
    pub(crate) tp_sens_lbl: OnceCell<gtk::Label>,
    pub(crate) tp_sens_timer: RefCell<Option<glib::SourceId>>,
    pub(crate) tp_initialized: Cell<bool>,
    pub(crate) tp_nat_dirty: Cell<bool>,
    pub(crate) tp_tap_dirty: Cell<bool>,
    pub(crate) tp_dwt_dirty: Cell<bool>,
    pub(crate) tp_sens_dirty: Cell<bool>,
    pub(crate) tp_gen: Cell<u64>,
    pub(crate) tp_status_bar: OnceCell<gtk::Box>,
    pub(crate) tp_status_lbl: OnceCell<gtk::Label>,

    // Fonts
    pub(crate) font_ui_dd: OnceCell<gtk::DropDown>,
    pub(crate) font_ui_list: RefCell<Vec<String>>,
    pub(crate) font_ui_cur: RefCell<String>,
    pub(crate) font_mono_dd: OnceCell<gtk::DropDown>,
    pub(crate) font_mono_list: RefCell<Vec<String>>,
    pub(crate) font_mono_cur: RefCell<String>,
    pub(crate) font_cjk_dd: OnceCell<gtk::DropDown>,
    pub(crate) font_cjk_list: RefCell<Vec<String>>,
    pub(crate) font_cjk_cur: RefCell<String>,
    pub(crate) font_status_bar: OnceCell<gtk::Box>,
    pub(crate) font_status_lbl: OnceCell<gtk::Label>,
    pub(crate) fonts_gen: Cell<u64>,

    // Language & Region
    pub(crate) lang_dd: OnceCell<gtk::DropDown>,
    pub(crate) lang_codes: RefCell<Vec<String>>,
    pub(crate) lang_current: RefCell<String>,
    pub(crate) tz_dd: OnceCell<gtk::DropDown>,
    pub(crate) tz_names: RefCell<Vec<String>>,
    pub(crate) tz_current: RefCell<String>,
    pub(crate) ntp_sw: OnceCell<gtk::Switch>,
    pub(crate) use24h_sw: OnceCell<gtk::Switch>,
    pub(crate) lang_status_bar: OnceCell<gtk::Box>,
    pub(crate) lang_status_lbl: OnceCell<gtk::Label>,
    pub(crate) lang_busy: Cell<bool>,
    pub(crate) lang_gen: Cell<u64>,

    // Updates
    pub(crate) upd_summary_pill: OnceCell<gtk::Label>,
    pub(crate) upd_checked_lbl: OnceCell<gtk::Label>,
    pub(crate) upd_action_bar: OnceCell<gtk::Box>,
    pub(crate) upd_status_lbl: OnceCell<gtk::Label>,
    pub(crate) upd_list_box: OnceCell<gtk::Box>,
    pub(crate) upd_check_btn: OnceCell<gtk::Button>,
    pub(crate) upd_all_btn: OnceCell<gtk::Button>,
    pub(crate) upd_busy: Cell<bool>,
    pub(crate) upd_items: RefCell<Vec<Value>>,
}

impl SettingsWindow {
    pub(crate) fn new(app: &impl IsA<gtk::Application>, initial_page: &str) -> Rc<Self> {
        let window = adw::ApplicationWindow::new(app);
        window.set_title(Some("系统设置"));
        window.add_css_class("clarity-settings-win");
        window.set_default_size(960, 680);
        window.set_size_request(760, 520);

        let css = gtk::CssProvider::new();
        if let Some(display) = gdk::Display::default() {
            gtk::style_context_add_provider_for_display(
                &display,
                &css,
                gtk::STYLE_PROVIDER_PRIORITY_APPLICATION,
            );
        }

        let settings = read_settings();
        let mut theme_name = settings
            .get("themeVariant")
            .and_then(Value::as_str)
            .unwrap_or("dark")
            .to_lowercase();
        if !matches!(theme_name.as_str(), "dark" | "light" | "warm") {
            theme_name = "dark".to_string();
        }

        let window_clone = window.clone();
        let (header_title, search_entry, stack, side_box) = Self::build_chrome(&window_clone);

        let st = Rc::new(Self {
            window,
            css,
            theme_name: RefCell::new(theme_name),
            current_page: RefCell::new(initial_page.to_string()),
            syncing_controls: Cell::new(false),
            stack,
            side_box,
            header_title,
            search_entry,
            nav_buttons: RefCell::new(HashMap::new()),
            nav_items: RefCell::new(Vec::new()),
            nav_groups_ui: RefCell::new(Vec::new()),
            nav_empty_lbl: gtk::Label::new(Some("未找到匹配的设置项")),
            built_pages: RefCell::new(HashSet::new()),
            settings: RefCell::new(settings),
            settings_mon: RefCell::new(None),
            about_hypr: OnceCell::new(),
            about_wm: OnceCell::new(),
            net_wifi_sw: OnceCell::new(),
            net_list_card: OnceCell::new(),
            bt_sw: OnceCell::new(),
            bt_list_card: OnceCell::new(),
            theme_tiles: RefCell::new(HashMap::new()),
            wp_dir_lbl: OnceCell::new(),
            wp_reset_dir_btn: OnceCell::new(),
            wp_flow: OnceCell::new(),
            dock_sz_scale: OnceCell::new(),
            dock_sz_lbl: OnceCell::new(),
            dock_sz_timer: RefCell::new(None),
            dock_gen: Cell::new(0),
            fm_dd: OnceCell::new(),
            fm_ids: RefCell::new(Vec::new()),
            fm_current: RefCell::new(String::new()),
            dock_status_bar: OnceCell::new(),
            dock_status_lbl: OnceCell::new(),
            app_src_entry: OnceCell::new(),
            app_dst_entry: OnceCell::new(),
            app_name_entry: OnceCell::new(),
            app_slug_entry: OnceCell::new(),
            app_cmt_entry: OnceCell::new(),
            app_args_entry: OnceCell::new(),
            app_wm_entry: OnceCell::new(),
            app_inspect_btn: OnceCell::new(),
            app_kind_lbl: OnceCell::new(),
            app_dl_flow: OnceCell::new(),
            app_icon_preview: OnceCell::new(),
            app_icon_title: OnceCell::new(),
            app_icon_path_lbl: OnceCell::new(),
            app_cand_box: OnceCell::new(),
            app_archive_exec_dd: OnceCell::new(),
            app_archive_row: OnceCell::new(),
            app_mode_desc_row: OnceCell::new(),
            app_term_sw: OnceCell::new(),
            app_pin_sw: OnceCell::new(),
            app_action_bar: OnceCell::new(),
            app_status_lbl: OnceCell::new(),
            app_launch_new_btn: OnceCell::new(),
            app_overwrite_btn: OnceCell::new(),
            app_create_btn: OnceCell::new(),
            app_managed_hdr: OnceCell::new(),
            app_managed_card: OnceCell::new(),
            app_selected_icon: RefCell::new(String::new()),
            app_selected_icon_label: RefCell::new(String::new()),
            app_copy_mode: RefCell::new("file".to_string()),
            app_category: RefCell::new("Utility".to_string()),
            app_last_entry: RefCell::new(None),
            app_created_timer: RefCell::new(None),
            app_cat_buttons: RefCell::new(HashMap::new()),
            app_mode_buttons: RefCell::new(HashMap::new()),
            app_preset_buttons: RefCell::new(Vec::new()),
            app_is_archive: Cell::new(false),
            app_archive_execs: RefCell::new(Vec::new()),
            as_sess_pill: OnceCell::new(),
            as_xdg_pill: OnceCell::new(),
            as_summary_lbl: OnceCell::new(),
            as_name_entry: OnceCell::new(),
            as_exec_entry: OnceCell::new(),
            as_delay_buttons: RefCell::new(HashMap::new()),
            as_delay_spin: OnceCell::new(),
            as_delay: Cell::new(0),
            as_icon: RefCell::new("system-run-symbolic".to_string()),
            as_restart_sw: OnceCell::new(),
            as_startnow_sw: OnceCell::new(),
            as_action_bar: OnceCell::new(),
            as_status_lbl: OnceCell::new(),
            as_add_btn: OnceCell::new(),
            as_list_hdr: OnceCell::new(),
            as_svc_hdr: OnceCell::new(),
            as_list_card: OnceCell::new(),
            as_svc_card: OnceCell::new(),
            as_installed_apps: RefCell::new(Vec::new()),
            disp_card: OnceCell::new(),
            disp_status_bar: OnceCell::new(),
            disp_status_lbl: OnceCell::new(),
            disp_reset_btn: OnceCell::new(),
            disp_scale_timers: RefCell::new(HashMap::new()),
            disp_gen: Cell::new(0),
            disp_monitors_cache: RefCell::new(Vec::new()),
            pwr_status_pill: OnceCell::new(),
            pwr_profile_box: OnceCell::new(),
            pwr_profile_buttons: RefCell::new(HashMap::new()),
            pwr_idle_sw: OnceCell::new(),
            pwr_ac_sw: OnceCell::new(),
            pwr_msg_lbl: OnceCell::new(),
            pwr_stage_controls: RefCell::new(HashMap::new()),
            notif_dnd_sw: OnceCell::new(),
            notif_tc_scale: OnceCell::new(),
            notif_tc_lbl: OnceCell::new(),
            notif_tc_timer: RefCell::new(None),
            snd_summary_lbl: OnceCell::new(),
            snd_sink_card: OnceCell::new(),
            snd_source_card: OnceCell::new(),
            vol_lbl: OnceCell::new(),
            mic_lbl: OnceCell::new(),
            vol_scale: OnceCell::new(),
            mic_scale: OnceCell::new(),
            vol_mute_btn: OnceCell::new(),
            mic_mute_btn: OnceCell::new(),
            vol_sub_lbl: OnceCell::new(),
            mic_sub_lbl: OnceCell::new(),
            snd_test_btns: RefCell::new(Vec::new()),
            snd_test_sub_lbl: OnceCell::new(),
            snd_meter: OnceCell::new(),
            snd_meter_lbl: OnceCell::new(),
            sound: RefCell::new(SoundState::default()),
            kb_search_entry: OnceCell::new(),
            kb_count_pill: OnceCell::new(),
            kb_cat_filter: RefCell::new("all".to_string()),
            kb_mod_filter: RefCell::new("all".to_string()),
            kb_cat_buttons: RefCell::new(HashMap::new()),
            kb_mod_buttons: RefCell::new(HashMap::new()),
            kb_keycap_btns: RefCell::new(HashMap::new()),
            kb_recording_id: RefCell::new(String::new()),
            kb_recording_item: RefCell::new(None),
            kb_pending_conflict: RefCell::new(None),
            kb_status_bar: OnceCell::new(),
            kb_status_lbl: OnceCell::new(),
            kb_force_btn: OnceCell::new(),
            kb_list_card: OnceCell::new(),
            kb_items: RefCell::new(Vec::new()),
            kb_layout_dd: OnceCell::new(),
            kb_layouts: RefCell::new(Vec::new()),
            kb_layout_current: RefCell::new(String::new()),
            kb_rate_scale: OnceCell::new(),
            kb_rate_lbl: OnceCell::new(),
            kb_delay_scale: OnceCell::new(),
            kb_delay_lbl: OnceCell::new(),
            kb_repeat_timer: RefCell::new(None),
            kb_rate_dirty: Cell::new(false),
            kb_delay_dirty: Cell::new(false),
            kb_initialized: Cell::new(false),
            kb_gen: Cell::new(0),
            kb_page_status_bar: OnceCell::new(),
            kb_page_status_lbl: OnceCell::new(),
            tp_sw: OnceCell::new(),
            tp_nat_scroll_sw: OnceCell::new(),
            tp_tap_sw: OnceCell::new(),
            tp_dwt_sw: OnceCell::new(),
            tp_sens_scale: OnceCell::new(),
            tp_sens_lbl: OnceCell::new(),
            tp_sens_timer: RefCell::new(None),
            tp_initialized: Cell::new(false),
            tp_nat_dirty: Cell::new(false),
            tp_tap_dirty: Cell::new(false),
            tp_dwt_dirty: Cell::new(false),
            tp_sens_dirty: Cell::new(false),
            tp_gen: Cell::new(0),
            tp_status_bar: OnceCell::new(),
            tp_status_lbl: OnceCell::new(),
            font_ui_dd: OnceCell::new(),
            font_ui_list: RefCell::new(Vec::new()),
            font_ui_cur: RefCell::new(String::new()),
            font_mono_dd: OnceCell::new(),
            font_mono_list: RefCell::new(Vec::new()),
            font_mono_cur: RefCell::new(String::new()),
            font_cjk_dd: OnceCell::new(),
            font_cjk_list: RefCell::new(Vec::new()),
            font_cjk_cur: RefCell::new(String::new()),
            font_status_bar: OnceCell::new(),
            font_status_lbl: OnceCell::new(),
            fonts_gen: Cell::new(0),
            lang_dd: OnceCell::new(),
            lang_codes: RefCell::new(Vec::new()),
            lang_current: RefCell::new(String::new()),
            tz_dd: OnceCell::new(),
            tz_names: RefCell::new(Vec::new()),
            tz_current: RefCell::new(String::new()),
            ntp_sw: OnceCell::new(),
            use24h_sw: OnceCell::new(),
            lang_status_bar: OnceCell::new(),
            lang_status_lbl: OnceCell::new(),
            lang_busy: Cell::new(false),
            lang_gen: Cell::new(0),
            upd_summary_pill: OnceCell::new(),
            upd_checked_lbl: OnceCell::new(),
            upd_action_bar: OnceCell::new(),
            upd_status_lbl: OnceCell::new(),
            upd_list_box: OnceCell::new(),
            upd_check_btn: OnceCell::new(),
            upd_all_btn: OnceCell::new(),
            upd_busy: Cell::new(false),
            upd_items: RefCell::new(Vec::new()),
        });

        CURRENT_WINDOW.with(|slot| {
            *slot.borrow_mut() = Rc::downgrade(&st);
        });

        st.populate_sidebar();
        st.install_shortcuts();
        let theme = st.theme_name.borrow().clone();
        st.apply_theme(&theme);
        st.watch_settings();

        let st_close = st.clone();
        st.window.connect_close_request(move |_| {
            st_close.flush_and_cancel_timers();
            st_close.sound_stop_monitors();
            glib::Propagation::Proceed
        });

        st.select_page(initial_page);
        st
    }

    fn build_chrome(
        window: &adw::ApplicationWindow,
    ) -> (gtk::Label, gtk::SearchEntry, gtk::Stack, gtk::Box) {
        let root = gtk::Box::new(gtk::Orientation::Vertical, 0);

        let handle = gtk::WindowHandle::new();
        let hbar = gtk::Box::new(gtk::Orientation::Horizontal, 10);
        hbar.add_css_class("cs-header");

        let lights = gtk::Box::new(gtk::Orientation::Horizontal, 7);
        lights.set_valign(gtk::Align::Center);

        let close_btn = gtk::Button::new();
        close_btn.add_css_class("cs-dot");
        close_btn.add_css_class("cs-dot-close");
        close_btn.set_tooltip_text(Some("关闭"));
        close_btn.set_focusable(false);
        {
            let w = window.clone();
            close_btn.connect_clicked(move |_| w.close());
        }
        lights.append(&close_btn);

        let min_btn = gtk::Button::new();
        min_btn.add_css_class("cs-dot");
        min_btn.add_css_class("cs-dot-min");
        min_btn.set_tooltip_text(Some("最小化"));
        min_btn.set_focusable(false);
        {
            let w = window.clone();
            min_btn.connect_clicked(move |_| w.minimize());
        }
        lights.append(&min_btn);

        let max_btn = gtk::Button::new();
        max_btn.add_css_class("cs-dot");
        max_btn.add_css_class("cs-dot-max");
        max_btn.set_tooltip_text(Some("最大化 / 还原"));
        max_btn.set_focusable(false);
        {
            let w = window.clone();
            max_btn.connect_clicked(move |_| toggle_maximize_window(&w));
        }
        lights.append(&max_btn);
        hbar.append(&lights);

        let header_title = gtk::Label::new(Some("系统设置"));
        header_title.add_css_class("cs-win-title");
        header_title.set_margin_start(6);
        hbar.append(&header_title);

        let spacer = gtk::Box::new(gtk::Orientation::Horizontal, 0);
        spacer.set_hexpand(true);
        hbar.append(&spacer);

        let search_entry = gtk::SearchEntry::new();
        search_entry.set_placeholder_text(Some("搜索设置项…"));
        search_entry.set_size_request(210, -1);
        hbar.append(&search_entry);

        let dbl = gtk::GestureClick::new();
        dbl.set_button(1);
        {
            let w = window.clone();
            dbl.connect_pressed(move |_g, n_press, _x, _y| {
                if n_press == 2 {
                    toggle_maximize_window(&w);
                }
            });
        }
        hbar.add_controller(dbl);

        handle.set_child(Some(&hbar));
        root.append(&handle);

        let paned = gtk::Paned::new(gtk::Orientation::Horizontal);
        paned.add_css_class("cs-paned");
        paned.set_vexpand(true);
        paned.set_position(236);
        paned.set_shrink_start_child(false);
        paned.set_shrink_end_child(false);

        let side_scroll = gtk::ScrolledWindow::new();
        side_scroll.add_css_class("cs-sidebar");
        side_scroll.set_size_request(210, -1);
        side_scroll.set_policy(gtk::PolicyType::Never, gtk::PolicyType::Automatic);

        let side_box = gtk::Box::new(gtk::Orientation::Vertical, 2);
        side_box.set_margin_top(10);
        side_box.set_margin_bottom(12);
        side_scroll.set_child(Some(&side_box));
        paned.set_start_child(Some(&side_scroll));

        let stack = gtk::Stack::new();
        stack.set_transition_type(gtk::StackTransitionType::Crossfade);
        stack.set_transition_duration(120);
        stack.set_hexpand(true);
        stack.set_vexpand(true);
        paned.set_end_child(Some(&stack));

        root.append(&paned);
        window.set_content(Some(&root));

        (header_title, search_entry, stack, side_box)
    }

    fn populate_sidebar(self: &Rc<Self>) {
        let side_box = self.side_box.clone();

        for (gi_idx, group) in NAV_GROUPS.iter().enumerate() {
            let sep = if gi_idx > 0 {
                let sep = gtk::Separator::new(gtk::Orientation::Horizontal);
                sep.set_margin_top(5);
                sep.set_margin_bottom(5);
                sep.set_margin_start(14);
                sep.set_margin_end(14);
                side_box.append(&sep);
                Some(sep)
            } else {
                None
            };
            let mut group_items = Vec::new();
            for (key, label, icon_name, badge_hex) in group.iter() {
                let btn = self.make_nav_button(key, label, icon_name, badge_hex);
                self.nav_buttons
                    .borrow_mut()
                    .insert((*key).to_string(), btn.clone());
                let entry = ((*key).to_string(), (*label).to_string(), btn.clone());
                self.nav_items.borrow_mut().push(entry.clone());
                group_items.push(entry);
                side_box.append(&btn);
            }
            self.nav_groups_ui.borrow_mut().push((sep, group_items));
        }

        self.nav_empty_lbl.set_margin_top(24);
        self.nav_empty_lbl.set_halign(gtk::Align::Center);
        self.nav_empty_lbl.set_visible(false);
        self.nav_empty_lbl.add_css_class("cs-muted");
        side_box.append(&self.nav_empty_lbl);
    }

    fn make_nav_button(
        self: &Rc<Self>,
        key: &str,
        label: &str,
        icon_name: &str,
        _badge_hex: &str,
    ) -> gtk::Button {
        let btn = gtk::Button::new();
        btn.add_css_class("cs-nav-btn");
        btn.set_has_frame(false);

        let row = gtk::Box::new(gtk::Orientation::Horizontal, 10);
        let badge = gtk::Box::new(gtk::Orientation::Vertical, 0);
        badge.add_css_class("cs-nav-badge");
        badge.add_css_class(&format!("badge-{key}"));
        badge.set_valign(gtk::Align::Center);
        badge.set_halign(gtk::Align::Center);

        let ic = gtk::Image::from_icon_name(icon_name);
        ic.set_pixel_size(14);
        ic.set_margin_start(5);
        ic.set_margin_end(5);
        ic.set_margin_top(5);
        ic.set_margin_bottom(5);
        badge.append(&ic);
        row.append(&badge);

        let lbl = gtk::Label::new(Some(label));
        lbl.set_xalign(0.0);
        lbl.set_hexpand(true);
        row.append(&lbl);

        btn.set_child(Some(&row));
        let st = self.clone();
        let key_s = key.to_string();
        btn.connect_clicked(move |_| st.select_page(&key_s));
        btn
    }

    fn watch_settings(self: &Rc<Self>) {
        let file = gio::File::for_path(settings_file());
        if let Ok(mon) = file.monitor_file(gio::FileMonitorFlags::empty(), None::<&gio::Cancellable>) {
            let st = Rc::downgrade(self);
            mon.connect_changed(move |_m, _f, _other, _ev| {
                if let Some(st) = st.upgrade() {
                    st.on_settings_file_changed();
                }
            });
            *self.settings_mon.borrow_mut() = Some(mon);
        }
    }

    fn flush_and_cancel_timers(self: &Rc<Self>) {
        let mut flushed_prefs = false;
        if let Some((id, val)) = self.dock_sz_timer.borrow_mut().take() {
            id.remove();
            crate::prefs::push_shell_pref("dockIconSize", serde_json::json!(val));
            flushed_prefs = true;
        }
        if let Some((id, val)) = self.notif_tc_timer.borrow_mut().take() {
            id.remove();
            crate::prefs::push_shell_pref("toastCount", serde_json::json!(val));
            flushed_prefs = true;
        }
        if let Some(id) = self.kb_repeat_timer.borrow_mut().take() {
            id.remove();
            self.flush_key_repeat_apply();
            flushed_prefs = true;
        }
        let had_sens_timer = if let Some(id) = self.tp_sens_timer.borrow_mut().take() {
            id.remove();
            true
        } else {
            false
        };
        let any_tp_dirty = self.tp_nat_dirty.get()
            || self.tp_tap_dirty.get()
            || self.tp_dwt_dirty.get()
            || self.tp_sens_dirty.get();
        if had_sens_timer || any_tp_dirty {
            self.flush_touchpad_on_close(had_sens_timer);
            flushed_prefs = true;
        }
        let pending_disp: Vec<(crate::prefs::MonitorDropinEntry, u64)> = self
            .disp_scale_timers
            .borrow_mut()
            .drain()
            .map(|(_, (id, entry))| {
                id.remove();
                (entry, crate::prefs::next_monitors_write_gen())
            })
            .collect();
        if !pending_disp.is_empty() {
            let snap = self.disp_monitors_cache.borrow().clone();
            let (tx, rx) = std::sync::mpsc::channel();
            std::thread::spawn(move || {
                let deadline =
                    std::time::Instant::now() + std::time::Duration::from_millis(1300);
                for (entry, write_gen) in pending_disp {
                    let Some(rem) = deadline.checked_duration_since(std::time::Instant::now())
                    else {
                        eprintln!(
                            "clarity-settings: close flush for displays exhausted 1300ms budget before {}",
                            entry.output
                        );
                        break;
                    };
                    let remaining_ms = rem.as_millis() as u64;
                    if remaining_ms == 0 {
                        eprintln!(
                            "clarity-settings: close flush for displays exhausted 1300ms budget before {}",
                            entry.output
                        );
                        break;
                    }
                    let timeout_ms = remaining_ms.clamp(100, 700);
                    match crate::prefs::apply_and_persist_monitor_dropin(
                        &entry,
                        &snap,
                        write_gen,
                        timeout_ms,
                    ) {
                        crate::prefs::MonitorApplyResult::Applied { .. }
                        | crate::prefs::MonitorApplyResult::Stale => {}
                        crate::prefs::MonitorApplyResult::HyprFailed(rc) => {
                            eprintln!(
                                "clarity-settings: close flush hyprctl eval failed for {} (code={}): {}",
                                entry.output,
                                rc.code,
                                rc.stderr.trim()
                            );
                        }
                        crate::prefs::MonitorApplyResult::SaveFailed { err } => {
                            eprintln!(
                                "clarity-settings: close flush failed to save monitors.lua for {}: {err}",
                                entry.output
                            );
                        }
                    }
                }
                let _ = tx.send(());
            });
            if rx
                .recv_timeout(std::time::Duration::from_millis(1500))
                .is_err()
            {
                eprintln!("clarity-settings: close flush for displays timed out after 1500ms");
            }
        }
        if flushed_prefs {
            flush_pref_queue(std::time::Duration::from_millis(1200));
        } else {
            flush_pref_queue(std::time::Duration::from_millis(500));
        }
    }

    fn on_settings_file_changed(self: &Rc<Self>) {
        let incoming = match read_settings_result() {
            Ok(val) => val,
            Err(reason) => {
                eprintln!("clarity-settings: ignoring settings.json reload error: {reason}");
                return;
            }
        };
        let grace = std::time::Duration::from_millis(600);
        let prev = self.settings.borrow().clone();
        let mut merged = incoming.clone();
        if let (Some(merged_obj), Some(prev_obj)) = (merged.as_object_mut(), prev.as_object()) {
            // Preserve local values for keys still in flight or recently pushed so
            // external/debounced disk snapshots cannot clobber in-progress edits.
            for (k, v) in prev_obj {
                let locally_pending = is_pref_in_flight_or_recent(k, grace)
                    || (k == "dockIconSize" && self.dock_sz_timer.borrow().is_some())
                    || (k == "toastCount" && self.notif_tc_timer.borrow().is_some())
                    || ((k == "keyRepeatRate" || k == "keyRepeatDelay")
                        && self.kb_repeat_timer.borrow().is_some())
                    || (k == "keyRepeatRate" && self.kb_rate_dirty.get())
                    || (k == "keyRepeatDelay" && self.kb_delay_dirty.get())
                    || (k == "pointerSensitivity"
                        && (self.tp_sens_timer.borrow().is_some() || self.tp_sens_dirty.get()))
                    || (k == "touchpadNaturalScroll" && self.tp_nat_dirty.get())
                    || (k == "touchpadTapToClick" && self.tp_tap_dirty.get())
                    || (k == "touchpadDisableWhileTyping" && self.tp_dwt_dirty.get());
                if locally_pending {
                    merged_obj.insert(k.clone(), v.clone());
                }
            }
        }
        *self.settings.borrow_mut() = merged.clone();
        let nxt = merged
            .get("themeVariant")
            .and_then(Value::as_str)
            .unwrap_or("dark")
            .to_lowercase();
        let theme_changed = matches!(nxt.as_str(), "dark" | "light" | "warm")
            && nxt != self.theme_name.borrow().as_str();
        let fonts_changed = prev.get("uiFont") != merged.get("uiFont")
            || prev.get("monoFont") != merged.get("monoFont")
            || prev.get("cjkFont") != merged.get("cjkFont");
        if theme_changed {
            self.apply_theme(&nxt);
        } else if fonts_changed {
            self.reload_css();
        }

        if fonts_changed {
            let ui_f = {
                let v = crate::prefs::json_str(&merged, "uiFont", "Inter");
                if v.trim().is_empty() {
                    "Inter".to_string()
                } else {
                    v
                }
            };
            let mono_f = {
                let v = crate::prefs::json_str(&merged, "monoFont", "JetBrains Mono");
                if v.trim().is_empty() {
                    "JetBrains Mono".to_string()
                } else {
                    v
                }
            };
            let cjk_f = crate::prefs::json_string_or_empty(&merged, "cjkFont")
                .trim()
                .to_string();
            *self.font_ui_cur.borrow_mut() = ui_f.clone();
            *self.font_mono_cur.borrow_mut() = mono_f.clone();
            *self.font_cjk_cur.borrow_mut() = cjk_f.clone();
            let prev_sync = self.syncing_controls.replace(true);
            if !self.font_ui_list.borrow().is_empty() {
                if let Some(dd) = self.font_ui_dd.get() {
                    Self::sync_font_dropdown_value(dd, &self.font_ui_list, &ui_f, None);
                }
            }
            if !self.font_mono_list.borrow().is_empty() {
                if let Some(dd) = self.font_mono_dd.get() {
                    Self::sync_font_dropdown_value(dd, &self.font_mono_list, &mono_f, None);
                }
            }
            if !self.font_cjk_list.borrow().is_empty() {
                if let Some(dd) = self.font_cjk_dd.get() {
                    Self::sync_font_dropdown_value(
                        dd,
                        &self.font_cjk_list,
                        &cjk_f,
                        Some("系统默认 (Fontconfig)"),
                    );
                }
            }
            self.syncing_controls.set(prev_sync);
        }

        // Sync visible-page lightweight controls on external changes.
        let page = self.current_page.borrow().clone();
        let prev_sync = self.syncing_controls.replace(true);
        match page.as_str() {
            "notifications" => {
                if let Some(sw) = self.notif_dnd_sw.get() {
                    sw.set_active(json_bool(&merged, "dndEnabled", false));
                }
                if self.notif_tc_timer.borrow().is_none() {
                    let tc = json_i64(&merged, "toastCount", 4).clamp(1, 10);
                    if let Some(sc) = self.notif_tc_scale.get() {
                        sc.set_value(tc as f64);
                    }
                    if let Some(lbl) = self.notif_tc_lbl.get() {
                        lbl.set_text(&format!("{tc} 条"));
                    }
                }
            }
            "dock" => {
                if self.dock_sz_timer.borrow().is_none() {
                    let sz = json_i64(&merged, "dockIconSize", 32).clamp(20, 48);
                    if let Some(sc) = self.dock_sz_scale.get() {
                        sc.set_value(sz as f64);
                    }
                    if let Some(lbl) = self.dock_sz_lbl.get() {
                        lbl.set_text(&format!("{sz} px"));
                    }
                }
            }
            "keyboard" => {
                if prev.get("kbLayout") != merged.get("kbLayout")
                    && !is_pref_in_flight_or_recent("kbLayout", grace)
                {
                    let raw = crate::prefs::json_string_or_empty(&merged, "kbLayout");
                    if let Some(norm) = crate::pages_core::normalize_xkb_layouts(&raw) {
                        *self.kb_layout_current.borrow_mut() = norm.clone();
                        if let Some(dd) = self.kb_layout_dd.get() {
                            let update = {
                                let mut layouts = self.kb_layouts.borrow_mut();
                                if let Some(pos) = layouts.iter().position(|l| l == &norm) {
                                    Ok(pos as u32)
                                } else {
                                    layouts.insert(0, norm);
                                    Err(layouts
                                        .iter()
                                        .map(|l| crate::pages_core::kb_layout_display_label(l))
                                        .collect::<Vec<String>>())
                                }
                            };
                            match update {
                                Ok(pos) => dd.set_selected(pos),
                                Err(labels) => {
                                    crate::widgets::set_dropdown_items(dd, &labels, Some(0));
                                }
                            }
                        }
                    }
                }
                let has_custom_repeat = json_bool(&merged, "hasCustomKeyRepeat", false);
                let prev_custom_repeat = json_bool(&prev, "hasCustomKeyRepeat", false);
                if has_custom_repeat && self.kb_repeat_timer.borrow().is_none() {
                    if (prev.get("keyRepeatRate") != merged.get("keyRepeatRate")
                        || !prev_custom_repeat)
                        && !is_pref_in_flight_or_recent("keyRepeatRate", grace)
                        && !self.kb_rate_dirty.get()
                    {
                        let rate = json_i64(&merged, "keyRepeatRate", 25).clamp(10, 80);
                        if let Some(sc) = self.kb_rate_scale.get() {
                            sc.set_value(rate as f64);
                        }
                        if let Some(lbl) = self.kb_rate_lbl.get() {
                            lbl.set_text(&format!("{rate} 次/秒"));
                        }
                    }
                    if (prev.get("keyRepeatDelay") != merged.get("keyRepeatDelay")
                        || !prev_custom_repeat)
                        && !is_pref_in_flight_or_recent("keyRepeatDelay", grace)
                        && !self.kb_delay_dirty.get()
                    {
                        let delay = json_i64(&merged, "keyRepeatDelay", 600).clamp(100, 1000);
                        if let Some(sc) = self.kb_delay_scale.get() {
                            sc.set_value(delay as f64);
                        }
                        if let Some(lbl) = self.kb_delay_lbl.get() {
                            lbl.set_text(&format!("{delay} ms"));
                        }
                    }
                }
            }
            "touchpad" => {
                let has_custom_tp = json_bool(&merged, "hasCustomTouchpad", false);
                let prev_custom_tp = json_bool(&prev, "hasCustomTouchpad", false);
                if has_custom_tp {
                    if (prev.get("touchpadNaturalScroll") != merged.get("touchpadNaturalScroll")
                        || !prev_custom_tp)
                        && !is_pref_in_flight_or_recent("touchpadNaturalScroll", grace)
                        && !self.tp_nat_dirty.get()
                    {
                        if let Some(sw) = self.tp_nat_scroll_sw.get() {
                            sw.set_active(json_bool(&merged, "touchpadNaturalScroll", true));
                        }
                    }
                    if (prev.get("touchpadTapToClick") != merged.get("touchpadTapToClick")
                        || !prev_custom_tp)
                        && !is_pref_in_flight_or_recent("touchpadTapToClick", grace)
                        && !self.tp_tap_dirty.get()
                    {
                        if let Some(sw) = self.tp_tap_sw.get() {
                            sw.set_active(json_bool(&merged, "touchpadTapToClick", true));
                        }
                    }
                    if (prev.get("touchpadDisableWhileTyping")
                        != merged.get("touchpadDisableWhileTyping")
                        || !prev_custom_tp)
                        && !is_pref_in_flight_or_recent("touchpadDisableWhileTyping", grace)
                        && !self.tp_dwt_dirty.get()
                    {
                        if let Some(sw) = self.tp_dwt_sw.get() {
                            sw.set_active(json_bool(&merged, "touchpadDisableWhileTyping", true));
                        }
                    }
                    if (prev.get("pointerSensitivity") != merged.get("pointerSensitivity")
                        || !prev_custom_tp)
                        && self.tp_sens_timer.borrow().is_none()
                        && !is_pref_in_flight_or_recent("pointerSensitivity", grace)
                        && !self.tp_sens_dirty.get()
                    {
                        let sens = crate::prefs::json_f64(&merged, "pointerSensitivity", 0.0)
                            .clamp(-1.0, 1.0);
                        let sens = (sens * 100.0).round() / 100.0;
                        let sens = if sens == 0.0 { 0.0 } else { sens };
                        if let Some(sc) = self.tp_sens_scale.get() {
                            sc.set_value(sens);
                        }
                        if let Some(lbl) = self.tp_sens_lbl.get() {
                            lbl.set_text(&format!("{sens:+.2}"));
                        }
                    }
                }
            }
            "fonts" => {
                // Font dropdowns and font_*_cur are synced above whenever fonts_changed is true.
            }
            "language" => {
                if let Some(sw) = self.use24h_sw.get() {
                    sw.set_active(json_bool(&merged, "use24h", true));
                }
            }
            "wallpaper" => {
                let wp_changed = prev.get("wallpaperDir") != merged.get("wallpaperDir")
                    || prev.get("wallpaperPath") != merged.get("wallpaperPath");
                if wp_changed {
                    self.syncing_controls.set(prev_sync);
                    self.refresh_wallpaper();
                    return;
                }
            }
            _ => {}
        }
        self.syncing_controls.set(prev_sync);
    }

    pub(crate) fn reload_css(&self) {
        let name = self.theme_name.borrow().clone();
        let settings = self.settings.borrow().clone();
        let ui_font = settings
            .get("uiFont")
            .and_then(Value::as_str)
            .unwrap_or("Inter");
        let mono_font = settings
            .get("monoFont")
            .and_then(Value::as_str)
            .unwrap_or("JetBrains Mono");
        let cjk_font = settings
            .get("cjkFont")
            .and_then(Value::as_str)
            .unwrap_or("");
        self.css
            .load_from_string(&build_css(&name, ui_font, mono_font, cjk_font));
    }

    pub(crate) fn apply_theme(&self, name: &str) {
        let name = if matches!(name, "dark" | "light" | "warm") {
            name
        } else {
            "dark"
        };
        *self.theme_name.borrow_mut() = name.to_string();
        let t = theme_tokens(name);
        let sm = adw::StyleManager::default();
        sm.set_color_scheme(if t.dark_scheme {
            adw::ColorScheme::ForceDark
        } else {
            adw::ColorScheme::ForceLight
        });
        self.reload_css();
    }

    fn install_shortcuts(self: &Rc<Self>) {
        let rec_ctrl = gtk::EventControllerKey::new();
        rec_ctrl.set_propagation_phase(gtk::PropagationPhase::Capture);
        {
            let st = self.clone();
            rec_ctrl.connect_key_pressed(move |ctrl, keyval, keycode, state| {
                st.on_kb_capture_key_pressed(ctrl, keyval, keycode, state)
            });
        }
        {
            let st = self.clone();
            rec_ctrl.connect_key_released(move |ctrl, keyval, keycode, state| {
                st.on_kb_capture_key_released(ctrl, keyval, keycode, state);
            });
        }
        self.window.add_controller(rec_ctrl);

        let ctrl = gtk::EventControllerKey::new();
        {
            let st = self.clone();
            ctrl.connect_key_pressed(move |_ctrl, keyval, _keycode, state| {
                st.on_key_pressed(keyval, state)
            });
        }
        self.window.add_controller(ctrl);

        // Search wiring once chrome exists.
        let se = self.search_entry.clone();
        {
            let st = self.clone();
            se.connect_search_changed(move |entry| st.on_search_changed(entry));
        }
        {
            let st = self.clone();
            se.connect_activate(move |_entry| st.on_search_activate());
        }
        {
            let st = self.clone();
            let focus = gtk::EventControllerFocus::new();
            focus.connect_enter(move |_c| st.kb_cancel_recording(false));
            se.add_controller(focus);
        }
    }

    pub(crate) fn on_search_changed(&self, entry: &gtk::SearchEntry) {
        let q = entry.text().trim().to_lowercase();
        let mut seen_visible_group = false;
        let mut total_visible = 0usize;
        let groups = self.nav_groups_ui.borrow().clone();
        for (sep, items) in groups {
            let mut group_has_visible = false;
            for (key, label, btn) in &items {
                let vis = q.is_empty()
                    || label.to_lowercase().contains(&q)
                    || key.to_lowercase().contains(&q);
                btn.set_visible(vis);
                if vis {
                    group_has_visible = true;
                    total_visible += 1;
                }
            }
            if let Some(sep) = sep {
                sep.set_visible(group_has_visible && seen_visible_group);
            }
            if group_has_visible {
                seen_visible_group = true;
            }
        }
        self.nav_empty_lbl.set_visible(total_visible == 0);
    }

    pub(crate) fn on_search_activate(&self) {
        let items = self.nav_items.borrow().clone();
        for (key, _label, btn) in items {
            if btn.is_visible() {
                let st = current_settings_window();
                st.select_page(&key);
                break;
            }
        }
    }

    pub(crate) fn on_key_pressed(
        &self,
        keyval: gdk::Key,
        state: gdk::ModifierType,
    ) -> glib::Propagation {
        if !self.kb_recording_id.borrow().is_empty() {
            return glib::Propagation::Stop;
        }
        if keyval == gdk::Key::Escape {
            self.window.close();
            return glib::Propagation::Stop;
        }
        if state.contains(gdk::ModifierType::CONTROL_MASK)
            && (keyval == gdk::Key::w || keyval == gdk::Key::q)
        {
            self.window.close();
            return glib::Propagation::Stop;
        }
        if state.contains(gdk::ModifierType::CONTROL_MASK) && keyval == gdk::Key::f {
            if *self.current_page.borrow() == "shortcuts" {
                if let Some(entry) = self.kb_search_entry.get() {
                    let _ = entry.grab_focus();
                }
            } else {
                let _ = self.search_entry.grab_focus();
            }
            return glib::Propagation::Stop;
        }
        glib::Propagation::Proceed
    }

    pub(crate) fn select_page(self: &Rc<Self>, key: &str) {
        let mut key = key.to_string();
        if page_title(&key).is_none() {
            key = "appearance".to_string();
        }
        if !self.kb_recording_id.borrow().is_empty() && key != "shortcuts" {
            self.kb_cancel_recording(false);
        }
        if *self.current_page.borrow() == "sound" && key != "sound" {
            self.sound_stop_monitors();
        }
        *self.current_page.borrow_mut() = key.clone();

        let buttons: Vec<(String, gtk::Button)> = self
            .nav_buttons
            .borrow()
            .iter()
            .map(|(k, b)| (k.clone(), b.clone()))
            .collect();
        for (k, b) in buttons {
            if k == key {
                b.add_css_class("active");
            } else {
                b.remove_css_class("active");
            }
        }

        let title = page_title(&key).unwrap_or(key.as_str());
        self.header_title.set_text(&format!("系统设置 — {title}"));

        if !self.built_pages.borrow().contains(&key) {
            let inner = match key.as_str() {
                "about" => self.build_about_page(),
                "network" => self.build_network_page(),
                "bluetooth" => self.build_bluetooth_page(),
                "appearance" => self.build_appearance_page(),
                "wallpaper" => self.build_wallpaper_page(),
                "dock" => self.build_dock_page(),
                "apps" => self.build_apps_page(),
                "autostart" => self.build_autostart_page(),
                "updates" => self.build_updates_page(),
                "displays" => self.build_displays_page(),
                "power" => self.build_power_page(),
                "notifications" => self.build_notifications_page(),
                "sound" => self.build_sound_page(),
                "keyboard" => self.build_keyboard_page(),
                "shortcuts" => self.build_shortcuts_page(),
                "touchpad" => self.build_touchpad_page(),
                "fonts" => self.build_fonts_page(),
                "language" => self.build_language_page(),
                _ => self.build_appearance_page(),
            };
            let scroll = gtk::ScrolledWindow::new();
            scroll.set_policy(gtk::PolicyType::Never, gtk::PolicyType::Automatic);
            scroll.set_hexpand(true);
            scroll.set_vexpand(true);

            let wrap = gtk::Box::new(gtk::Orientation::Vertical, 12);
            wrap.set_margin_top(20);
            wrap.set_margin_bottom(24);
            wrap.set_margin_start(28);
            wrap.set_margin_end(28);

            let hdr = gtk::Label::new(Some(title));
            hdr.set_xalign(0.0);
            hdr.add_css_class("cs-page-title");
            wrap.append(&hdr);
            wrap.append(&inner);

            scroll.set_child(Some(&wrap));
            self.stack.add_named(&scroll, Some(&key));
            self.built_pages.borrow_mut().insert(key.clone());
        }

        self.stack.set_visible_child_name(&key);
        if key == "sound" {
            self.sound_start_watcher();
        }
        self.run_page_refresher(&key);
    }

    fn run_page_refresher(self: &Rc<Self>, key: &str) {
        match key {
            "about" => self.refresh_about(),
            "network" => self.refresh_network(),
            "bluetooth" => self.refresh_bluetooth(),
            "appearance" => {}
            "wallpaper" => self.refresh_wallpaper(),
            "dock" => self.refresh_dock(),
            "apps" => {
                self.apps_scan_downloads();
                self.apps_refresh_managed();
            }
            "autostart" => self.as_refresh_all(),
            "updates" => self.upd_refresh_status(),
            "displays" => self.refresh_displays(),
            "power" => self.refresh_power(),
            "notifications" => self.refresh_notifications(),
            "sound" => self.refresh_sound(),
            "keyboard" => self.refresh_keyboard(),
            "shortcuts" => self.kb_refresh(),
            "touchpad" => self.refresh_touchpad(),
            "fonts" => self.refresh_fonts(),
            "language" => self.refresh_language(),
            _ => {}
        }
    }
}

pub(crate) fn page_title(key: &str) -> Option<&'static str> {
    for group in NAV_GROUPS {
        for (k, label, _icon, _hex) in group.iter() {
            if *k == key {
                return Some(label);
            }
        }
    }
    None
}

fn toggle_maximize_window(window: &adw::ApplicationWindow) {
    if std::env::var_os("HYPRLAND_INSTANCE_SIGNATURE").is_some() && which("hyprctl").is_some() {
        let res = run_cmd_timeout(&["hyprctl", "clarity", "maximize"], 2000, None);
        if res.success() {
            return;
        }
    }
    if window.is_maximized() {
        window.unmaximize();
    } else {
        window.maximize();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn build_css_replaces_theme_tokens_before_font_stacks() {
        let css = build_css("dark", "Font@BG@Name", "Mono@ACCENT@Name", "");
        assert!(
            css.contains("Font@BG@Name"),
            "literal @BG@ inside font name must not be expanded into a theme color"
        );
        assert!(
            css.contains("Mono@ACCENT@Name"),
            "literal @ACCENT@ inside font name must not be expanded into a theme color"
        );
        assert!(
            !css.contains(format!("Font{}Name", theme_tokens("dark").bg).as_str()),
            "font name must not contain expanded @BG@ color"
        );
    }

    #[test]
    fn sanitize_css_font_strips_quotes_semicolons_braces_and_control_chars() {
        assert_eq!(
            sanitize_css_font("  \"Noto' Sans; {color:red}\\ \x00\x07\x1b\n\tCJK\"  "),
            "Noto Sans color:red CJK"
        );
        assert_eq!(sanitize_css_font("\"\';{}\\\x01\x7f"), "");
        assert_eq!(sanitize_css_font("JetBrains Mono"), "JetBrains Mono");
    }
}
