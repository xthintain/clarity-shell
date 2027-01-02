//! Core settings pages: About, Network, Bluetooth, Appearance, Wallpaper,
//! Dock, Displays, Power, Notifications, Keyboard, Touchpad, Fonts, Language.

use std::collections::{BTreeSet, HashSet};
use std::path::{Path, PathBuf};
use std::rc::Rc;
use std::time::Duration;

use clarity_common::gio::{self, prelude::AppInfoExt};
use clarity_common::glib;
use clarity_common::proc_util::{run_cmd_timeout, which, CmdResult};
use gtk4::prelude::*;
use gtk4::{self as gtk, pango};
use serde_json::{json, Value};

use crate::async_util::{spawn_async, spawn_bg};
use crate::prefs::{
    apply_and_persist_monitor_dropin, default_wallpaper_dir, json_bool, json_f64, json_i64,
    json_str, json_string_or_empty, monitors_dropin_file, next_monitors_write_gen, push_shell_pref,
    push_touchpad_prefs_batch, read_monitors_dropin_vrr, read_settings, read_user_locale_env,
    reset_and_remove_monitors_dropin, settings_file, str_args, sync_file_manager_dbus_service,
    touchpad_script, touchpad_state, wallpaper_dir, write_cjk_fontconfig, write_user_locale_env,
    MonitorApplyResult, MonitorDropinEntry, MonitorResetResult,
};
use crate::widgets::{
    add_divider, clear_box, clear_flow, make_card, make_row, make_row_full, make_row_w,
    make_searchable_dropdown, make_section_label, make_status_bar, set_dropdown_items,
    set_status_bar,
};
use crate::window::{launch_detached, PwrStage, SettingsWindow, APP_VERSION};

fn system_os_name() -> String {
    let mut name = match std::env::consts::OS {
        "linux" => "Linux",
        "macos" => "Darwin",
        "windows" => "Windows",
        other => other,
    }
    .to_string();
    if let Ok(text) = std::fs::read_to_string("/etc/os-release") {
        for line in text.lines() {
            if let Some(rest) = line.strip_prefix("PRETTY_NAME=") {
                let val = rest.trim().trim_matches('"');
                if !val.is_empty() {
                    name = val.to_string();
                }
                break;
            }
        }
    }
    name
}

fn kernel_release() -> String {
    std::fs::read_to_string("/proc/sys/kernel/osrelease")
        .map(|s| s.trim().to_string())
        .ok()
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| "Linux".to_string())
}

fn format_g(value: f64) -> String {
    if !value.is_finite() {
        return format!("{value}");
    }
    if value == 0.0 {
        return "0".to_string();
    }
    // Match Python's f"{value:g}" (6 significant digits, no trailing zeros,
    // fixed notation for exponents in [-4, 6) and scientific otherwise).
    let sci = format!("{value:.5e}");
    let Some((mantissa, exp_str)) = sci.split_once('e') else {
        return format!("{value}");
    };
    let Ok(exp) = exp_str.parse::<i32>() else {
        return format!("{value}");
    };
    let mantissa = mantissa.trim_end_matches('0').trim_end_matches('.');
    if (-4..6).contains(&exp) {
        let decimals = (5 - exp).max(0) as usize;
        let mut s = format!("{value:.decimals$}");
        if s.contains('.') {
            s = s.trim_end_matches('0').trim_end_matches('.').to_string();
        }
        s
    } else if exp < 0 {
        format!("{mantissa}e-{:02}", -exp)
    } else {
        format!("{mantissa}e+{:02}", exp)
    }
}

fn format_timeout_label(seconds: i64) -> String {
    let s = seconds.max(0);
    if s == 0 {
        return "从不".to_string();
    }
    if s < 60 {
        return format!("{s} 秒");
    }
    let mins = s as f64 / 60.0;
    if mins >= 60.0 && s % 3600 == 0 {
        return format!("{} 小时", s / 3600);
    }
    if s % 60 == 0 {
        return format!("{} 分钟", s / 60);
    }
    format!("{mins:.1} 分钟")
}

fn parse_bluetooth_device_line(line: &str) -> Option<(String, String)> {
    let rest = line.trim().strip_prefix("Device ")?;
    let mut parts = rest.splitn(2, char::is_whitespace);
    let mac = parts.next()?;
    let name = parts.next()?.trim().to_string();
    let bytes = mac.as_bytes();
    let valid_mac = bytes.len() == 17
        && bytes.iter().enumerate().all(|(i, b)| {
            if i % 3 == 2 {
                *b == b':'
            } else {
                b.is_ascii_hexdigit()
            }
        });
    if valid_mac {
        Some((mac.to_string(), name))
    } else {
        None
    }
}

struct PowerRefresh {
    live_idle: Value,
    bat_pct: Option<i64>,
    on_bat: bool,
    cur_prof: String,
    avail_profs: Vec<String>,
    disk: Value,
}

struct LanguageRefresh {
    locales: Vec<String>,
    cur_locale: String,
    timezones: Vec<String>,
    cur_tz: String,
    ntp_enabled: bool,
    use24h: bool,
}

struct FontsRefresh {
    all_fonts: Vec<String>,
    mono_fonts: Vec<String>,
    cjk_fonts: Vec<String>,
    ui_font: String,
    mono_font: String,
    cjk_font: String,
}

struct KeyboardRefresh {
    layouts: Vec<String>,
    cur_layout: String,
    repeat_rate: i64,
    repeat_delay: i64,
}

struct TouchpadRefresh {
    enabled: bool,
    natural_scroll: bool,
    tap_to_click: bool,
    disable_while_typing: bool,
    sensitivity: f64,
}

fn summarize_cmd_err(res: &CmdResult, fallback: &str) -> String {
    if res.timed_out {
        return "操作超时（如需管理员认证，请及时完成授权）".to_string();
    }
    let raw = if !res.stderr.trim().is_empty() {
        res.stderr.trim()
    } else if !res.stdout.trim().is_empty() {
        res.stdout.trim()
    } else {
        return fallback.to_string();
    };
    let lower = raw.to_lowercase();
    if lower.contains("dismissed")
        || lower.contains("not authorized")
        || lower.contains("authentication failed")
        || lower.contains("interactive authentication required")
        || lower.contains("access denied")
    {
        return "权限认证已取消或未获授权".to_string();
    }
    raw.lines()
        .find(|line| !line.trim().is_empty())
        .map(|l| l.trim().to_string())
        .unwrap_or_else(|| fallback.to_string())
}

pub(crate) fn parse_localectl_lang(status_stdout: &str) -> Option<String> {
    let mut in_locale = false;
    for raw in status_stdout.lines() {
        let trimmed = raw.trim();
        let rest = if let Some(after) = trimmed.strip_prefix("System Locale:") {
            in_locale = true;
            after.trim()
        } else if in_locale && raw.starts_with(char::is_whitespace) && !trimmed.contains(':') {
            trimmed
        } else {
            in_locale = false;
            continue;
        };
        for tok in rest.split_whitespace() {
            if let Some(val) = tok.strip_prefix("LANG=") {
                let cleaned = val.trim().trim_matches('"').trim_matches('\'');
                if !cleaned.is_empty() && cleaned != "n/a" {
                    return Some(cleaned.to_string());
                }
            }
        }
    }
    None
}

fn normalize_locale_name(raw: &str) -> Option<String> {
    let s = raw.trim();
    if s.is_empty() || s.eq_ignore_ascii_case("POSIX") || s == "C" {
        return None;
    }
    let normalized = if let Some(stem) = s.strip_suffix(".utf8") {
        format!("{stem}.UTF-8")
    } else if let Some(stem) = s.strip_suffix(".UTF8") {
        format!("{stem}.UTF-8")
    } else if s.contains(".utf8@") {
        s.replacen(".utf8@", ".UTF-8@", 1)
    } else if s.contains(".UTF8@") {
        s.replacen(".UTF8@", ".UTF-8@", 1)
    } else {
        s.to_string()
    };
    if normalized
        .chars()
        .all(|c| c.is_ascii_alphanumeric() || matches!(c, '_' | '-' | '.' | '@'))
    {
        Some(normalized)
    } else {
        None
    }
}

pub(crate) fn parse_locales(
    localectl_stdout: &str,
    locale_a_stdout: &str,
    current: &str,
) -> Vec<String> {
    let mut set: BTreeSet<String> = BTreeSet::new();
    for line in localectl_stdout.lines() {
        if let Some(norm) = normalize_locale_name(line) {
            set.insert(norm);
        }
    }
    if set.is_empty() {
        for line in locale_a_stdout.lines() {
            if let Some(norm) = normalize_locale_name(line) {
                if norm.ends_with(".UTF-8") || norm.contains(".UTF-8@") {
                    set.insert(norm);
                }
            }
        }
    }
    if let Some(cur) = normalize_locale_name(current) {
        set.insert(cur);
    } else if !current.trim().is_empty() {
        set.insert(current.trim().to_string());
    }
    if set.is_empty() {
        set.insert("en_US.UTF-8".to_string());
        set.insert("zh_CN.UTF-8".to_string());
    }
    set.into_iter().collect()
}

pub(crate) fn locale_display_label(code: &str) -> String {
    let hint = match code {
        "zh_CN.UTF-8" => Some("简体中文 (中国)"),
        "zh_TW.UTF-8" => Some("繁體中文 (台灣)"),
        "zh_HK.UTF-8" => Some("繁體中文 (香港)"),
        "zh_SG.UTF-8" => Some("简体中文 (新加坡)"),
        "en_US.UTF-8" => Some("English (United States)"),
        "en_GB.UTF-8" => Some("English (United Kingdom)"),
        "en_AU.UTF-8" => Some("English (Australia)"),
        "en_CA.UTF-8" => Some("English (Canada)"),
        "en_SG.UTF-8" => Some("English (Singapore)"),
        "en_HK.UTF-8" => Some("English (Hong Kong)"),
        "ja_JP.UTF-8" => Some("日本語"),
        "ko_KR.UTF-8" => Some("한국어"),
        "de_DE.UTF-8" => Some("Deutsch"),
        "fr_FR.UTF-8" => Some("Français"),
        "es_ES.UTF-8" => Some("Español"),
        "it_IT.UTF-8" => Some("Italiano"),
        "pt_BR.UTF-8" => Some("Português (Brasil)"),
        "ru_RU.UTF-8" => Some("Русский"),
        "C.UTF-8" => Some("POSIX UTF-8"),
        _ => None,
    };
    match hint {
        Some(h) => format!("{code} · {h}"),
        None => code.to_string(),
    }
}

pub(crate) fn is_valid_timezone(tz: &str) -> bool {
    !tz.is_empty()
        && !tz.starts_with('-')
        && !tz.starts_with('/')
        && !tz.contains("..")
        && !tz.chars().any(|c| c.is_whitespace() || c.is_control())
        && tz
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '/' | '_' | '-' | '+' | '.'))
}

pub(crate) fn is_valid_power_profile(key: &str) -> bool {
    !key.is_empty()
        && !key.starts_with('-')
        && key
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '-' | '_'))
}

pub(crate) fn is_valid_desktop_id(id: &str) -> bool {
    !id.is_empty()
        && !id.starts_with('-')
        && !id.contains('/')
        && !id.chars().any(|c| c.is_whitespace() || c.is_control())
}

pub(crate) fn parse_timezones(stdout: &str, current: &str) -> Vec<String> {
    let mut set: BTreeSet<String> = BTreeSet::new();
    for line in stdout.lines() {
        let tz = line.trim();
        if is_valid_timezone(tz) {
            set.insert(tz.to_string());
        }
    }
    let cur = current.trim();
    if is_valid_timezone(cur) && cur != "—" {
        set.insert(cur.to_string());
    }
    if set.is_empty() {
        set.insert("UTC".to_string());
    }
    set.into_iter().collect()
}

fn scan_zoneinfo_dir(root: &Path, max_depth: usize) -> Vec<String> {
    fn walk(root: &Path, dir: &Path, depth: usize, max_depth: usize, out: &mut BTreeSet<String>) {
        if depth > max_depth {
            return;
        }
        let Ok(rd) = std::fs::read_dir(dir) else {
            return;
        };
        for entry in rd.flatten() {
            let Ok(ft) = entry.file_type() else {
                continue;
            };
            let p = entry.path();
            let name = entry.file_name();
            let name_s = name.to_string_lossy();
            if name_s.starts_with('.')
                || matches!(
                    name_s.as_ref(),
                    "posix" | "right" | "Etc" | "leap-seconds.list" | "tzdata.zi"
                )
                || name_s.ends_with(".tab")
                || name_s.ends_with(".list")
            {
                continue;
            }
            if ft.is_dir() {
                if depth < max_depth {
                    walk(root, &p, depth + 1, max_depth, out);
                }
            } else if ft.is_file() || (ft.is_symlink() && p.is_file()) {
                if let Ok(rel) = p.strip_prefix(root) {
                    let s = rel.to_string_lossy().into_owned();
                    if (s.contains('/') || s == "UTC") && is_valid_timezone(&s) {
                        out.insert(s);
                    }
                }
            }
        }
    }
    let mut set = BTreeSet::new();
    if root.is_dir() {
        walk(root, root, 0, max_depth, &mut set);
    }
    set.insert("UTC".to_string());
    set.into_iter().collect()
}

fn scan_zoneinfo_fallback() -> Vec<String> {
    scan_zoneinfo_dir(Path::new("/usr/share/zoneinfo"), 4)
}

fn current_timezone_fallback() -> String {
    if let Ok(target) = std::fs::read_link("/etc/localtime") {
        let s = target.to_string_lossy();
        if let Some(idx) = s.find("zoneinfo/") {
            let tz = &s[idx + "zoneinfo/".len()..];
            if !tz.is_empty() {
                return tz.to_string();
            }
        }
    }
    if let Ok(text) = std::fs::read_to_string("/etc/timezone") {
        let t = text.trim();
        if !t.is_empty() {
            return t.to_string();
        }
    }
    "UTC".to_string()
}

pub(crate) fn parse_power_profiles(stdout: &str) -> Vec<String> {
    let mut found: Vec<String> = Vec::new();
    for line in stdout.lines() {
        let trimmed = line.trim();
        if !trimmed.ends_with(':') {
            continue;
        }
        // Top-level profile headers start with "* " or "  " (not 4-space property lines).
        let indent = line.chars().take_while(|c| *c == ' ' || *c == '*').count();
        if indent > 3 {
            continue;
        }
        let key = trimmed
            .trim_start_matches('*')
            .trim()
            .trim_end_matches(':')
            .trim();
        if is_valid_power_profile(key) && !found.iter().any(|k| k == key) {
            found.push(key.to_string());
        }
    }
    let canonical = ["power-saver", "balanced", "performance"];
    let mut ordered: Vec<String> = Vec::new();
    for c in canonical {
        if found.iter().any(|k| k == c) {
            ordered.push(c.to_string());
        }
    }
    for k in found {
        if !ordered.iter().any(|x| x == &k) {
            ordered.push(k);
        }
    }
    ordered
}

pub(crate) fn power_profile_label(key: &str) -> &str {
    match key {
        "power-saver" => "省电",
        "balanced" => "平衡",
        "performance" => "性能",
        other => other,
    }
}

pub(crate) fn parse_fc_list_families(stdout: &str) -> Vec<String> {
    let mut seen: HashSet<String> = HashSet::new();
    let mut out: Vec<String> = Vec::new();
    for line in stdout.lines() {
        for part in line.split(',') {
            let fam = part.trim().replace("\\-", "-");
            if fam.is_empty() {
                continue;
            }
            let key = fam.to_lowercase();
            if seen.insert(key) {
                out.push(fam);
            }
        }
    }
    out.sort_by_key(|s| s.to_lowercase());
    out
}

pub(crate) fn normalize_xkb_layouts(raw: &str) -> Option<String> {
    let mut parts: Vec<&str> = Vec::new();
    for seg in raw.split(',') {
        let s = seg.trim();
        if s.is_empty() {
            continue;
        }
        if !s
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '_' | '+' | '-'))
        {
            return None;
        }
        parts.push(s);
    }
    if parts.is_empty() {
        None
    } else {
        Some(parts.join(","))
    }
}

pub(crate) fn parse_x11_layouts(stdout: &str, current: &str) -> Vec<String> {
    let mut set: BTreeSet<String> = BTreeSet::new();
    for line in stdout.lines() {
        if let Some(norm) = normalize_xkb_layouts(line) {
            set.insert(norm);
        }
    }
    if let Some(cur) = normalize_xkb_layouts(current) {
        set.insert(cur);
    }
    if set.is_empty() {
        for fallback in ["us", "cn", "gb", "de", "fr", "jp", "kr", "ru", "es"] {
            set.insert(fallback.to_string());
        }
    }
    set.into_iter().collect()
}

pub(crate) fn kb_layout_display_label(code: &str) -> String {
    let hint = match code {
        "us" => Some("美式英语 (US)"),
        "cn" => Some("中文 (CN)"),
        "gb" => Some("英式英语 (UK)"),
        "jp" => Some("日语 (JP)"),
        "kr" => Some("韩语 (KR)"),
        "de" => Some("德语 (DE)"),
        "fr" => Some("法语 (FR)"),
        "es" => Some("西班牙语 (ES)"),
        "it" => Some("意大利语 (IT)"),
        "ru" => Some("俄语 (RU)"),
        "br" => Some("巴西葡萄牙语 (BR)"),
        "ca" => Some("加拿大 (CA)"),
        "tw" => Some("繁体中文 (TW)"),
        _ => None,
    };
    match hint {
        Some(h) => format!("{code} · {h}"),
        None => code.to_string(),
    }
}

/// Convert a Hyprland `availableModes` entry such as `"1920x1080@60.00Hz"`
/// into `(hypr_mode_arg, friendly_label)`.
pub(crate) fn parse_monitor_mode_spec(raw: &str) -> Option<(String, String)> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return None;
    }
    let stripped = trimmed
        .strip_suffix("Hz")
        .or_else(|| trimmed.strip_suffix("hz"))
        .unwrap_or(trimmed);
    let (res, rate_str) = stripped.split_once('@')?;
    let (w_s, h_s) = res.split_once('x')?;
    let w: i64 = w_s.parse().ok()?;
    let h: i64 = h_s.parse().ok()?;
    let hz: f64 = rate_str.parse().ok()?;
    if w <= 0 || h <= 0 || !hz.is_finite() || hz <= 0.0 {
        return None;
    }
    let mode_arg = format!("{w}x{h}@{hz:.2}");
    let label = format!("{w}×{h} @ {hz:.2} Hz");
    Some((mode_arg, label))
}

fn monitor_transform_label(t: i64) -> &'static str {
    match t {
        0 => "正常 (0°)",
        1 => "逆时针 90°",
        2 => "倒置 180°",
        3 => "顺时针 270°",
        4 => "水平翻转 (0°)",
        5 => "翻转 + 90°",
        6 => "翻转 + 180°",
        7 => "翻转 + 270°",
        _ => "正常 (0°)",
    }
}

fn parse_hypr_option_json(stdout: &str) -> Option<Value> {
    serde_json::from_str::<Value>(stdout.trim()).ok()
}

fn query_hypr_option_timeout(option: &str, timeout_ms: u64) -> Option<Value> {
    let r = run_cmd_timeout(&["hyprctl", "getoption", option, "-j"], timeout_ms, None);
    if r.success() {
        parse_hypr_option_json(&r.stdout)
    } else {
        None
    }
}

fn query_hypr_option(option: &str) -> Option<Value> {
    query_hypr_option_timeout(option, 2500)
}

fn hypr_opt_bool(v: Option<&Value>) -> Option<bool> {
    let v = v?;
    if let Some(b) = v.get("bool").and_then(Value::as_bool) {
        return Some(b);
    }
    v.get("int").and_then(Value::as_i64).map(|i| i != 0)
}

fn hypr_opt_f64(v: Option<&Value>) -> Option<f64> {
    let v = v?;
    v.get("float")
        .and_then(Value::as_f64)
        .or_else(|| v.get("int").and_then(Value::as_i64).map(|i| i as f64))
}

fn hypr_opt_i64(v: Option<&Value>) -> Option<i64> {
    v?.get("int").and_then(Value::as_i64)
}

fn hypr_opt_str(v: Option<&Value>) -> Option<String> {
    v?.get("str")
        .and_then(Value::as_str)
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
}

fn list_directory_apps(current_default: &str) -> Vec<(String, String)> {
    let mut apps: Vec<(String, String)> = Vec::new();
    let mut seen: HashSet<String> = HashSet::new();
    for info in gio::AppInfo::all_for_type("inode/directory") {
        let Some(id_gs) = info.id() else {
            continue;
        };
        let id = id_gs.to_string();
        if id.is_empty() || !seen.insert(id.clone()) {
            continue;
        }
        let name = info.display_name().to_string();
        let label = if name.is_empty() || name == id {
            id.clone()
        } else {
            format!("{name} ({id})")
        };
        apps.push((id, label));
    }
    let cur = current_default.trim();
    if !cur.is_empty() && cur != "未设置" && seen.insert(cur.to_string()) {
        apps.insert(0, (cur.to_string(), cur.to_string()));
    }
    apps
}

impl SettingsWindow {
    // =========================================================================
    // Page 1: About
    // =========================================================================
    pub(crate) fn build_about_page(self: &Rc<Self>) -> gtk::Box {
        let box_ = gtk::Box::new(gtk::Orientation::Vertical, 12);

        let card1 = make_card();
        card1.append(&make_row_w(
            "Clarity Shell",
            "桌面外壳 · Quickshell + 原生 GTK4 套件",
            &gtk::Label::new(Some(APP_VERSION)),
        ));
        add_divider(&card1);

        let hypr_lbl = gtk::Label::new(Some("检测中…"));
        hypr_lbl.add_css_class("cs-muted");
        let _ = self.about_hypr.set(hypr_lbl.clone());
        card1.append(&make_row_w(
            "窗口管理",
            "自由重叠窗口 · 点击聚焦 · clarity-wm 原生引擎",
            &hypr_lbl,
        ));
        add_divider(&card1);

        let wm_lbl = gtk::Label::new(Some("检测中…"));
        wm_lbl.add_css_class("cs-muted");
        let _ = self.about_wm.set(wm_lbl.clone());
        card1.append(&make_row_w(
            "clarity-wm 插件",
            "原生标题栏 · 最小化 · Aero Snap",
            &wm_lbl,
        ));
        box_.append(&card1);

        let card2 = make_card();
        card2.append(&make_row_w(
            "操作系统",
            &system_os_name(),
            &gtk::Label::new(Some(std::env::consts::ARCH)),
        ));
        add_divider(&card2);
        card2.append(&make_row("内核版本", &kernel_release()));
        add_divider(&card2);
        card2.append(&make_row(
            "配置路径",
            &settings_file().to_string_lossy(),
        ));
        box_.append(&card2);
        box_
    }

    pub(crate) fn refresh_about(self: &Rc<Self>) {
        let st = self.clone();
        spawn_async(
            move || {
                let r1 = run_cmd_timeout(&["hyprctl", "version", "-j"], 3000, None);
                let mut hv = "Hyprland".to_string();
                if r1.success() {
                    if let Ok(v) = serde_json::from_str::<Value>(&r1.stdout) {
                        if let Some(ver) = v.get("version").and_then(Value::as_str) {
                            hv = format!("Hyprland {ver}");
                        }
                    }
                }
                let r2 = run_cmd_timeout(&["hyprctl", "clarity", "ping"], 3000, None);
                let wm_out = r2.stdout.trim();
                let wm = if r2.success() && !wm_out.is_empty() {
                    wm_out.to_string()
                } else {
                    "未加载".to_string()
                };
                (hv, wm)
            },
            move |(hv, wm)| {
                if let Some(l) = st.about_hypr.get() {
                    l.set_text(&hv);
                }
                if let Some(l) = st.about_wm.get() {
                    l.set_text(&wm);
                }
            },
        );
    }

    // =========================================================================
    // Page 2: Network
    // =========================================================================
    pub(crate) fn build_network_page(self: &Rc<Self>) -> gtk::Box {
        let box_ = gtk::Box::new(gtk::Orientation::Vertical, 12);
        let card = make_card();
        let open_btn = gtk::Button::with_label("打开网络连接管理器");
        open_btn.add_css_class("cs-btn-primary");
        {
            let st = self.clone();
            open_btn.connect_clicked(move |_| {
                let p = crate::prefs::network_app_path();
                let argv = if p.is_file() {
                    vec![p.to_string_lossy().into_owned()]
                } else {
                    vec!["clarity-network".to_string()]
                };
                let _ = st;
                launch_detached(&argv);
            });
        }
        card.append(&make_row_w(
            "Clarity Network",
            "管理以太网、Wi-Fi、PPPoE 拨号、VPN 与静态 IP/DNS",
            &open_btn,
        ));
        add_divider(&card);

        let wifi_sw = gtk::Switch::new();
        {
            let st = self.clone();
            wifi_sw.connect_state_set(move |_sw, state| {
                if !st.syncing_controls.get() {
                    spawn_bg(move || {
                        let _ = run_cmd_timeout(
                            &[
                                "nmcli",
                                "radio",
                                "wifi",
                                if state { "on" } else { "off" },
                            ],
                            8000,
                            None,
                        );
                    });
                }
                glib::Propagation::Proceed
            });
        }
        let _ = self.net_wifi_sw.set(wifi_sw.clone());
        card.append(&make_row_w(
            "Wi-Fi 开关",
            "通过 NetworkManager 开启或关闭无线网卡",
            &wifi_sw,
        ));
        box_.append(&card);

        box_.append(&make_section_label("活跃连接"));
        let list_card = make_card();
        let _ = self.net_list_card.set(list_card.clone());
        box_.append(&list_card);
        box_
    }

    pub(crate) fn refresh_network(self: &Rc<Self>) {
        let st = self.clone();
        spawn_async(
            move || {
                let w = run_cmd_timeout(&["nmcli", "radio", "wifi"], 4000, None);
                let wifi_on = w.stdout.trim().to_lowercase() == "enabled";
                let c = run_cmd_timeout(
                    &[
                        "nmcli",
                        "-t",
                        "-f",
                        "NAME,TYPE,DEVICE",
                        "connection",
                        "show",
                        "--active",
                    ],
                    4000,
                    None,
                );
                let rows: Vec<Vec<String>> = c
                    .stdout
                    .lines()
                    .filter(|line| !line.trim().is_empty())
                    .map(|line| line.split(':').map(str::to_string).collect())
                    .collect();
                (wifi_on, rows)
            },
            move |(wifi_on, rows)| {
                st.syncing_controls.set(true);
                if let Some(sw) = st.net_wifi_sw.get() {
                    sw.set_active(wifi_on);
                }
                st.syncing_controls.set(false);
                let Some(card) = st.net_list_card.get() else {
                    return;
                };
                clear_box(card);
                if rows.is_empty() {
                    card.append(&make_row(
                        "暂无活跃连接",
                        "请点击上方「打开网络连接管理器」配置网络",
                    ));
                } else {
                    for (i, parts) in rows.iter().enumerate() {
                        if i > 0 {
                            add_divider(card);
                        }
                        let cname = parts.first().map(String::as_str).unwrap_or("");
                        let ctype = parts.get(1).map(String::as_str).unwrap_or("");
                        let cdev = parts.get(2).map(String::as_str).unwrap_or("");
                        let lbl = gtk::Label::new(Some(cdev));
                        lbl.add_css_class("cs-mono");
                        card.append(&make_row_w(cname, ctype, &lbl));
                    }
                }
            },
        );
    }

    // =========================================================================
    // Page 3: Bluetooth
    // =========================================================================
    pub(crate) fn build_bluetooth_page(self: &Rc<Self>) -> gtk::Box {
        let box_ = gtk::Box::new(gtk::Orientation::Vertical, 12);
        let card = make_card();
        let bt_sw = gtk::Switch::new();
        {
            let st = self.clone();
            bt_sw.connect_state_set(move |_sw, state| {
                if !st.syncing_controls.get() {
                    let st2 = st.clone();
                    spawn_async(
                        move || {
                            if state {
                                let _ = run_cmd_timeout(
                                    &["rfkill", "unblock", "bluetooth"],
                                    3000,
                                    None,
                                );
                            }
                            let _ = run_cmd_timeout(
                                &[
                                    "bluetoothctl",
                                    "power",
                                    if state { "on" } else { "off" },
                                ],
                                4000,
                                None,
                            );
                        },
                        move |_| st2.refresh_bluetooth(),
                    );
                }
                glib::Propagation::Proceed
            });
        }
        let _ = self.bt_sw.set(bt_sw.clone());
        card.append(&make_row_w(
            "蓝牙开关",
            "开启后可连接音频、键鼠等蓝牙设备",
            &bt_sw,
        ));
        add_divider(&card);
        let scan_btn = gtk::Button::with_label("刷新设备列表");
        scan_btn.add_css_class("cs-btn");
        {
            let st = self.clone();
            scan_btn.connect_clicked(move |_| st.refresh_bluetooth());
        }
        card.append(&make_row_w(
            "已配对 / 已知设备",
            "使用 bluetoothctl 管理连接状态",
            &scan_btn,
        ));
        box_.append(&card);

        let list_card = make_card();
        let _ = self.bt_list_card.set(list_card.clone());
        box_.append(&list_card);
        box_
    }

    pub(crate) fn refresh_bluetooth(self: &Rc<Self>) {
        let st = self.clone();
        spawn_async(
            move || {
                let s = run_cmd_timeout(&["bluetoothctl", "show"], 4000, None);
                let powered = s.stdout.contains("Powered: yes");
                let d = run_cmd_timeout(&["bluetoothctl", "devices"], 4000, None);
                let mut devs: Vec<(String, String, bool)> = Vec::new();
                for line in d.stdout.lines() {
                    if let Some((mac, name)) = parse_bluetooth_device_line(line) {
                        let info = run_cmd_timeout(
                            &["bluetoothctl", "info", &mac],
                            3000,
                            None,
                        );
                        devs.push((mac, name, info.stdout.contains("Connected: yes")));
                    }
                }
                (powered, devs)
            },
            move |(powered, devs)| {
                st.syncing_controls.set(true);
                if let Some(sw) = st.bt_sw.get() {
                    sw.set_active(powered);
                }
                st.syncing_controls.set(false);
                let Some(card) = st.bt_list_card.get() else {
                    return;
                };
                clear_box(card);
                if devs.is_empty() {
                    card.append(&make_row(
                        "暂无蓝牙设备",
                        "请开启蓝牙或通过控制中心蓝牙面板配对",
                    ));
                    return;
                }
                for (i, (mac, name, conn)) in devs.into_iter().enumerate() {
                    if i > 0 {
                        add_divider(card);
                    }
                    let btn = gtk::Button::with_label(if conn { "断开" } else { "连接" });
                    btn.add_css_class(if conn {
                        "cs-btn-danger"
                    } else {
                        "cs-btn-primary"
                    });
                    {
                        let st2 = st.clone();
                        let m = mac.clone();
                        btn.connect_clicked(move |_| {
                            let st3 = st2.clone();
                            let m2 = m.clone();
                            spawn_async(
                                move || {
                                    let _ = run_cmd_timeout(
                                        &[
                                            "bluetoothctl",
                                            if conn { "disconnect" } else { "connect" },
                                            &m2,
                                        ],
                                        10_000,
                                        None,
                                    );
                                },
                                move |_| st3.refresh_bluetooth(),
                            );
                        });
                    }
                    let sub = format!(
                        "{} · {}",
                        mac,
                        if conn { "已连接" } else { "未连接" }
                    );
                    card.append(&make_row_w(&name, &sub, &btn));
                }
            },
        );
    }

    // =========================================================================
    // Page 4: Appearance
    // =========================================================================
    pub(crate) fn build_appearance_page(self: &Rc<Self>) -> gtk::Box {
        let box_ = gtk::Box::new(gtk::Orientation::Vertical, 12);
        box_.append(&make_section_label("主题"));
        let grid = gtk::Box::new(gtk::Orientation::Horizontal, 12);
        grid.set_homogeneous(true);
        self.theme_tiles.borrow_mut().clear();
        for (key, label, desc, _bg_hex, _accent_hex) in [
            ("dark", "深色", "深邃夜间配色", "#11151e", "#5b9bf8"),
            ("light", "浅色", "明亮日间配色", "#f7f9fc", "#2f6feb"),
            ("warm", "暖色", "柔和护眼暖调", "#f7f0e4", "#c05621"),
        ] {
            let btn = gtk::Button::new();
            btn.add_css_class("cs-theme-tile");
            if *self.theme_name.borrow() == key {
                btn.add_css_class("active");
            }
            let col = gtk::Box::new(gtk::Orientation::Vertical, 8);
            let swatch = gtk::Box::new(gtk::Orientation::Vertical, 0);
            swatch.set_size_request(-1, 68);
            swatch.add_css_class(&format!("sw-{key}"));
            col.append(&swatch);

            let l1 = gtk::Label::new(Some(label));
            l1.set_xalign(0.0);
            l1.add_css_class("cs-row-title");
            col.append(&l1);

            let l2 = gtk::Label::new(Some(desc));
            l2.set_xalign(0.0);
            l2.add_css_class("cs-muted");
            col.append(&l2);

            btn.set_child(Some(&col));
            {
                let st = self.clone();
                let k = key.to_string();
                btn.connect_clicked(move |_| st.set_theme(&k));
            }
            self.theme_tiles
                .borrow_mut()
                .insert(key.to_string(), btn.clone());
            grid.append(&btn);
        }
        box_.append(&grid);

        let note = gtk::Label::new(Some(
            "主题会立即应用到 Dock、通知、窗口标题栏和所有 Clarity 应用。",
        ));
        note.set_xalign(0.0);
        note.set_wrap(true);
        note.add_css_class("cs-muted");
        box_.append(&note);
        box_
    }

    pub(crate) fn set_theme(&self, key: &str) {
        let buttons: Vec<(String, gtk::Button)> = self
            .theme_tiles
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
        self.apply_theme(key);
        push_shell_pref("themeVariant", Value::String(key.to_string()));
    }

    // =========================================================================
    // Page 5: Wallpaper
    // =========================================================================
    pub(crate) fn build_wallpaper_page(self: &Rc<Self>) -> gtk::Box {
        let box_ = gtk::Box::new(gtk::Orientation::Vertical, 12);
        let top = make_card();

        let btn_box = gtk::Box::new(gtk::Orientation::Horizontal, 6);
        let reset_dir_btn = gtk::Button::with_label("恢复默认");
        reset_dir_btn.add_css_class("cs-btn");
        reset_dir_btn.set_visible(
            !json_string_or_empty(&read_settings(), "wallpaperDir")
                .trim()
                .is_empty(),
        );
        {
            let st = self.clone();
            reset_dir_btn.connect_clicked(move |_| st.set_wallpaper_dir(""));
        }
        let _ = self.wp_reset_dir_btn.set(reset_dir_btn.clone());
        btn_box.append(&reset_dir_btn);

        let dir_btn = gtk::Button::with_label("更改目录…");
        dir_btn.add_css_class("cs-btn");
        {
            let st = self.clone();
            dir_btn.connect_clicked(move |_| st.on_pick_wallpaper_dir());
        }
        btn_box.append(&dir_btn);

        let add_btn = gtk::Button::with_label("导入墙纸图片…");
        add_btn.add_css_class("cs-btn-primary");
        {
            let st = self.clone();
            add_btn.connect_clicked(move |_| st.on_import_wallpaper());
        }
        btn_box.append(&add_btn);

        let cur_dir_str = wallpaper_dir().to_string_lossy().into_owned();
        let (dir_row, dir_sub) = make_row_full(
            "墙纸目录",
            Some(&cur_dir_str),
            Some(btn_box.upcast_ref::<gtk::Widget>()),
            false,
        );
        if let Some(sub) = dir_sub {
            let _ = self.wp_dir_lbl.set(sub);
        }
        top.append(&dir_row);
        box_.append(&top);

        let flow = gtk::FlowBox::new();
        flow.set_selection_mode(gtk::SelectionMode::None);
        flow.set_max_children_per_line(3);
        flow.set_column_spacing(10);
        flow.set_row_spacing(10);
        let _ = self.wp_flow.set(flow.clone());
        box_.append(&flow);
        box_
    }

    fn on_pick_wallpaper_dir(self: &Rc<Self>) {
        let dialog = gtk::FileDialog::new();
        dialog.set_title("选择墙纸目录");
        let cur = self.active_wallpaper_dir();
        if cur.is_dir() {
            dialog.set_initial_folder(Some(&gio::File::for_path(&cur)));
        }
        let st = self.clone();
        let keep = dialog.clone();
        dialog.select_folder(
            Some(&self.window),
            None::<&gio::Cancellable>,
            move |res| {
                let _keep = &keep;
                if let Ok(gf) = res {
                    if let Some(path) = gf.path() {
                        st.set_wallpaper_dir(&path.to_string_lossy());
                    }
                }
            },
        );
    }

    fn set_wallpaper_dir(self: &Rc<Self>, path: &str) {
        let trimmed = path.trim();
        let default_dir = default_wallpaper_dir();
        let effective_pref = if trimmed.is_empty() || Path::new(trimmed) == default_dir {
            String::new()
        } else {
            trimmed.to_string()
        };
        if let Some(obj) = self.settings.borrow_mut().as_object_mut() {
            obj.insert("wallpaperDir".to_string(), Value::String(effective_pref.clone()));
        }
        push_shell_pref("wallpaperDir", Value::String(effective_pref));
        self.refresh_wallpaper();
    }

    fn active_wallpaper_dir(&self) -> PathBuf {
        let settings = self.settings.borrow();
        if let Some(val) = settings.get("wallpaperDir").and_then(Value::as_str) {
            let trimmed = val.trim();
            return if trimmed.is_empty() {
                default_wallpaper_dir()
            } else {
                clarity_common::env::expand_user(trimmed)
            };
        }
        drop(settings);
        wallpaper_dir()
    }

    pub(crate) fn refresh_wallpaper(self: &Rc<Self>) {
        let Some(flow) = self.wp_flow.get() else {
            return;
        };
        clear_flow(flow);
        let dir = self.active_wallpaper_dir();
        let is_custom = dir != default_wallpaper_dir();
        if let Some(lbl) = self.wp_dir_lbl.get() {
            lbl.set_text(&dir.to_string_lossy());
        }
        if let Some(btn) = self.wp_reset_dir_btn.get() {
            btn.set_visible(is_custom);
        }
        let _ = std::fs::create_dir_all(&dir);
        let mut imgs: Vec<PathBuf> = Vec::new();
        if let Ok(entries) = std::fs::read_dir(&dir) {
            for entry in entries.flatten() {
                let p = entry.path();
                if !p.is_file() {
                    continue;
                }
                let ext = p
                    .extension()
                    .and_then(|e| e.to_str())
                    .map(|s| s.to_lowercase())
                    .unwrap_or_default();
                if matches!(ext.as_str(), "png" | "jpg" | "jpeg" | "webp") {
                    imgs.push(p);
                }
            }
        }
        imgs.sort();
        let cur_mem = json_string_or_empty(&self.settings.borrow(), "wallpaperPath");
        let cur = if !cur_mem.is_empty() {
            cur_mem
        } else {
            json_string_or_empty(&read_settings(), "wallpaperPath")
        };
        if imgs.is_empty() {
            let empty = gtk::Label::new(Some(&format!(
                "暂无墙纸，点击上方「导入墙纸图片…」添加到 {} 或「更改目录…」选择其他文件夹",
                dir.to_string_lossy()
            )));
            empty.set_wrap(true);
            empty.add_css_class("cs-muted");
            flow.append(&empty);
            return;
        }
        for p in imgs {
            let btn = gtk::Button::new();
            btn.add_css_class("cs-theme-tile");
            let pstr = p.to_string_lossy().into_owned();
            if pstr == cur {
                btn.add_css_class("active");
            }
            let col = gtk::Box::new(gtk::Orientation::Vertical, 6);
            let pic = gtk::Picture::for_filename(&p);
            pic.set_size_request(180, 108);
            pic.set_content_fit(gtk::ContentFit::Cover);
            col.append(&pic);
            let lbl = gtk::Label::new(Some(
                &p.file_name()
                    .map(|n| n.to_string_lossy().into_owned())
                    .unwrap_or_default(),
            ));
            lbl.set_ellipsize(pango::EllipsizeMode::End);
            lbl.set_max_width_chars(22);
            lbl.add_css_class("cs-muted");
            col.append(&lbl);
            btn.set_child(Some(&col));
            {
                let st = self.clone();
                let path = pstr.clone();
                btn.connect_clicked(move |_| st.apply_wallpaper(&path));
            }
            flow.append(&btn);
        }
    }

    fn on_import_wallpaper(self: &Rc<Self>) {
        let dialog = gtk::FileDialog::new();
        dialog.set_title("选择墙纸图片");
        let flt = gtk::FileFilter::new();
        flt.set_name(Some("图片文件 (PNG, JPG, WebP)"));
        for pat in ["*.png", "*.jpg", "*.jpeg", "*.webp"] {
            flt.add_pattern(pat);
        }
        let store = gio::ListStore::new::<gtk::FileFilter>();
        store.append(&flt);
        dialog.set_filters(Some(&store));

        let st = self.clone();
        let keep = dialog.clone();
        dialog.open(
            Some(&self.window),
            None::<&gio::Cancellable>,
            move |res| {
                let _keep = &keep;
                if let Ok(gf) = res {
                    if let Some(path) = gf.path() {
                        let dir = st.active_wallpaper_dir();
                        if let Err(err) = std::fs::create_dir_all(&dir) {
                            let alert = gtk::AlertDialog::builder()
                                .modal(true)
                                .message("导入墙纸失败")
                                .detail(format!("无法创建墙纸目录：{err}"))
                                .build();
                            alert.show(Some(&st.window));
                            return;
                        }
                        let name = path
                            .file_name()
                            .map(PathBuf::from)
                            .unwrap_or_default();
                        let dst = dir.join(name);
                        let same = match (dst.canonicalize(), path.canonicalize()) {
                            (Ok(a), Ok(b)) => a == b,
                            _ => dst == path,
                        };
                        if !same {
                            if let Err(err) = std::fs::copy(&path, &dst) {
                                let alert = gtk::AlertDialog::builder()
                                    .modal(true)
                                    .message("导入墙纸失败")
                                    .detail(format!("无法复制图片文件：{err}"))
                                    .build();
                                alert.show(Some(&st.window));
                                return;
                            }
                        }
                        st.apply_wallpaper(&dst.to_string_lossy());
                    }
                }
            },
        );
    }

    pub(crate) fn apply_wallpaper(self: &Rc<Self>, path: &str) {
        if let Some(obj) = self.settings.borrow_mut().as_object_mut() {
            obj.insert("wallpaperPath".to_string(), Value::String(path.to_string()));
        }
        push_shell_pref("wallpaperPath", Value::String(path.to_string()));
        let st = self.clone();
        let path_owned = path.to_string();
        spawn_async(
            move || {
                let rc = run_cmd_timeout(&["hyprctl", "monitors", "-j"], 3000, None);
                if rc.success() {
                    if let Ok(v) = serde_json::from_str::<Value>(&rc.stdout) {
                        if let Some(arr) = v.as_array() {
                            for m in arr {
                                if let Some(name) = m.get("name").and_then(Value::as_str) {
                                    if !name.is_empty() {
                                        let arg = format!("{name},{path_owned}");
                                        let _ = run_cmd_timeout(
                                            &["hyprctl", "hyprpaper", "wallpaper", &arg],
                                            3000,
                                            None,
                                        );
                                    }
                                }
                            }
                        }
                    }
                }
            },
            move |_| st.refresh_wallpaper(),
        );
    }

    // =========================================================================
    // Page 6: Desktop & Dock
    // =========================================================================
    pub(crate) fn build_dock_page(self: &Rc<Self>) -> gtk::Box {
        let box_ = gtk::Box::new(gtk::Orientation::Vertical, 12);
        let card = make_card();
        let cur_sz = json_i64(&read_settings(), "dockIconSize", 32).clamp(20, 48);
        let sz_lbl = gtk::Label::new(Some(&format!("{cur_sz} px")));
        sz_lbl.add_css_class("cs-mono");
        let _ = self.dock_sz_lbl.set(sz_lbl.clone());

        let scale = gtk::Scale::with_range(gtk::Orientation::Horizontal, 20.0, 48.0, 1.0);
        scale.set_value(cur_sz as f64);
        scale.set_size_request(210, -1);
        scale.set_draw_value(false);
        {
            let st = self.clone();
            scale.connect_value_changed(move |sc| {
                if st.syncing_controls.get() {
                    return;
                }
                let v = (sc.value().round() as i64).clamp(20, 48);
                if let Some(lbl) = st.dock_sz_lbl.get() {
                    lbl.set_text(&format!("{v} px"));
                }
                if let Some(obj) = st.settings.borrow_mut().as_object_mut() {
                    obj.insert("dockIconSize".to_string(), json!(v));
                }
                if let Some((old_id, _)) = st.dock_sz_timer.borrow_mut().take() {
                    old_id.remove();
                }
                let st2 = st.clone();
                let sid = glib::timeout_add_local_once(Duration::from_millis(120), move || {
                    *st2.dock_sz_timer.borrow_mut() = None;
                    push_shell_pref("dockIconSize", json!(v));
                });
                *st.dock_sz_timer.borrow_mut() = Some((sid, v));
            });
        }
        let _ = self.dock_sz_scale.set(scale.clone());
        let ctrl = gtk::Box::new(gtk::Orientation::Horizontal, 10);
        ctrl.append(&scale);
        ctrl.append(&sz_lbl);
        card.append(&make_row_w(
            "程序坞图标大小",
            "实时调整底栏应用图标尺寸（20–48 px）",
            &ctrl,
        ));
        add_divider(&card);

        let fm_dd = make_searchable_dropdown(&["检测中…".to_string()], 260);
        {
            let st = self.clone();
            fm_dd.connect_selected_notify(move |dd| {
                if st.syncing_controls.get() {
                    return;
                }
                let idx = dd.selected() as usize;
                let id_opt = st.fm_ids.borrow().get(idx).cloned();
                let Some(desktop_id) = id_opt else {
                    return;
                };
                if desktop_id.is_empty() || desktop_id == *st.fm_current.borrow() {
                    return;
                }
                st.set_default_file_manager(desktop_id);
            });
        }
        let _ = self.fm_dd.set(fm_dd.clone());
        card.append(&make_row_w(
            "默认文档管理器",
            "选择打开文件夹（inode/directory）的默认应用程序",
            &fm_dd,
        ));
        box_.append(&card);

        let (status_bar, status_lbl) = make_status_bar("修改后即时写入 XDG MIME 默认配置");
        let _ = self.dock_status_bar.set(status_bar.clone());
        let _ = self.dock_status_lbl.set(status_lbl);
        box_.append(&status_bar);
        box_
    }

    pub(crate) fn refresh_dock(self: &Rc<Self>) {
        let cur_sz = {
            let mem = self.settings.borrow();
            if mem.get("dockIconSize").is_some() {
                json_i64(&mem, "dockIconSize", 32).clamp(20, 48)
            } else {
                drop(mem);
                json_i64(&read_settings(), "dockIconSize", 32).clamp(20, 48)
            }
        };
        let prev = self.syncing_controls.replace(true);
        if let Some(sc) = self.dock_sz_scale.get() {
            sc.set_value(cur_sz as f64);
        }
        if let Some(lbl) = self.dock_sz_lbl.get() {
            lbl.set_text(&format!("{cur_sz} px"));
        }
        self.syncing_controls.set(prev);

        let seq = self.dock_gen.get().wrapping_add(1);
        self.dock_gen.set(seq);
        let st = self.clone();
        spawn_async(
            move || {
                let r = run_cmd_timeout(
                    &["xdg-mime", "query", "default", "inode/directory"],
                    3000,
                    None,
                );
                r.stdout.trim().to_string()
            },
            move |current_default| {
                if st.dock_gen.get() != seq {
                    return;
                }
                let mut apps = list_directory_apps(&current_default);
                let prev = st.syncing_controls.replace(true);
                if apps.is_empty() {
                    st.fm_ids.borrow_mut().clear();
                    *st.fm_current.borrow_mut() = String::new();
                    if let Some(dd) = st.fm_dd.get() {
                        set_dropdown_items(dd, &["未检测到可用文件管理器".to_string()], Some(0));
                        dd.set_sensitive(false);
                    }
                } else {
                    let cur_trimmed = current_default.trim();
                    let sel_idx = if cur_trimmed.is_empty() {
                        apps.insert(0, (String::new(), "未设置".to_string()));
                        0
                    } else {
                        apps.iter()
                            .position(|(id, _)| id == cur_trimmed)
                            .unwrap_or_else(|| {
                                apps.insert(0, (String::new(), "未设置".to_string()));
                                0
                            })
                    };
                    let ids: Vec<String> = apps.iter().map(|(id, _)| id.clone()).collect();
                    let labels: Vec<String> = apps.iter().map(|(_, lbl)| lbl.clone()).collect();
                    let active_id = ids.get(sel_idx).cloned().unwrap_or_default();
                    *st.fm_ids.borrow_mut() = ids;
                    *st.fm_current.borrow_mut() = active_id;
                    if let Some(dd) = st.fm_dd.get() {
                        dd.set_sensitive(true);
                        set_dropdown_items(dd, &labels, Some(sel_idx as u32));
                    }
                }
                st.syncing_controls.set(prev);
            },
        );
    }

    fn set_default_file_manager(self: &Rc<Self>, desktop_id: String) {
        if !is_valid_desktop_id(&desktop_id) {
            if let (Some(bar), Some(lbl)) = (self.dock_status_bar.get(), self.dock_status_lbl.get())
            {
                set_status_bar(bar, lbl, "error", "无效的桌面应用标识符");
            }
            return;
        }
        let seq = self.dock_gen.get().wrapping_add(1);
        self.dock_gen.set(seq);
        if let (Some(bar), Some(lbl)) = (self.dock_status_bar.get(), self.dock_status_lbl.get()) {
            set_status_bar(
                bar,
                lbl,
                "info",
                &format!("正在将默认文档管理器切换为 {desktop_id}…"),
            );
        }
        let st = self.clone();
        let target = desktop_id.clone();
        spawn_async(
            move || {
                let r1 = run_cmd_timeout(
                    &["xdg-mime", "default", &target, "inode/directory"],
                    5000,
                    None,
                );
                let r_scheme = run_cmd_timeout(
                    &["xdg-mime", "default", &target, "x-scheme-handler/file"],
                    5000,
                    None,
                );
                let r_gio = if which("gio").is_some() {
                    Some(run_cmd_timeout(
                        &["gio", "mime", "inode/directory", &target],
                        5000,
                        None,
                    ))
                } else {
                    None
                };
                let ok_dir = r1.success() || r_gio.as_ref().is_some_and(CmdResult::success);
                let mut warnings: Vec<String> = Vec::new();
                if ok_dir {
                    if !r1.success() {
                        warnings.push(format!(
                            "xdg-mime 失败（{}）",
                            summarize_cmd_err(&r1, "未知错误")
                        ));
                    }
                    if let Some(ref rg) = r_gio {
                        if !rg.success() {
                            warnings.push(format!(
                                "gio mime 失败（{}）",
                                summarize_cmd_err(rg, "未知错误")
                            ));
                        }
                    }
                    if !r_scheme.success() {
                        warnings.push(format!(
                            "x-scheme-handler/file 未更新（{}）",
                            summarize_cmd_err(&r_scheme, "未知错误")
                        ));
                    }
                    if let Err(err) = sync_file_manager_dbus_service(&target) {
                        warnings.push(format!("D-Bus 服务同步失败（{err}）"));
                    }
                }
                let primary_err = if ok_dir {
                    String::new()
                } else if !r1.success() {
                    summarize_cmd_err(&r1, "无法修改默认文档管理器")
                } else if let Some(ref rg) = r_gio {
                    summarize_cmd_err(rg, "无法修改默认文档管理器")
                } else {
                    "无法修改默认文档管理器".to_string()
                };
                (ok_dir, primary_err, warnings)
            },
            move |(ok_dir, primary_err, warnings)| {
                if st.dock_gen.get() != seq {
                    return;
                }
                if ok_dir {
                    *st.fm_current.borrow_mut() = desktop_id.clone();
                    if let (Some(bar), Some(lbl)) =
                        (st.dock_status_bar.get(), st.dock_status_lbl.get())
                    {
                        if warnings.is_empty() {
                            set_status_bar(
                                bar,
                                lbl,
                                "success",
                                &format!("已将默认文档管理器设为 {desktop_id}"),
                            );
                        } else {
                            set_status_bar(
                                bar,
                                lbl,
                                "info",
                                &format!(
                                    "已将默认文档管理器设为 {desktop_id}，部分项有提示：{}",
                                    warnings.join("；")
                                ),
                            );
                        }
                    }
                } else {
                    if let (Some(bar), Some(lbl)) =
                        (st.dock_status_bar.get(), st.dock_status_lbl.get())
                    {
                        set_status_bar(bar, lbl, "error", &format!("设置失败：{primary_err}"));
                    }
                    let prev_id = st.fm_current.borrow().clone();
                    if let Some(pos) = st.fm_ids.borrow().iter().position(|id| *id == prev_id) {
                        let prev = st.syncing_controls.replace(true);
                        if let Some(dd) = st.fm_dd.get() {
                            dd.set_selected(pos as u32);
                        }
                        st.syncing_controls.set(prev);
                    }
                }
            },
        );
    }

    // =========================================================================
    // Page 8: Displays
    // =========================================================================
    pub(crate) fn build_displays_page(self: &Rc<Self>) -> gtk::Box {
        let box_ = gtk::Box::new(gtk::Orientation::Vertical, 12);
        let card = make_card();
        let _ = self.disp_card.set(card.clone());
        box_.append(&card);

        let (status_bar, status_lbl) = make_status_bar(
            "修改显示器参数后立即生效，并持久化保存到 ~/.config/hypr/monitors.lua",
        );
        let ref_btn = gtk::Button::with_label("刷新");
        ref_btn.add_css_class("cs-btn");
        {
            let st = self.clone();
            ref_btn.connect_clicked(move |_| st.refresh_displays());
        }
        status_bar.append(&ref_btn);

        let reset_btn = gtk::Button::with_label("恢复自动默认");
        reset_btn.add_css_class("cs-btn");
        reset_btn.set_visible(monitors_dropin_file().is_file());
        {
            let st = self.clone();
            reset_btn.connect_clicked(move |_| st.reset_displays());
        }
        let _ = self.disp_reset_btn.set(reset_btn.clone());
        status_bar.append(&reset_btn);

        let _ = self.disp_status_bar.set(status_bar.clone());
        let _ = self.disp_status_lbl.set(status_lbl);
        box_.append(&status_bar);
        box_
    }

    pub(crate) fn refresh_displays(self: &Rc<Self>) {
        let seq = self.disp_gen.get().wrapping_add(1);
        self.disp_gen.set(seq);
        let st = self.clone();
        spawn_async(
            move || {
                let rc = run_cmd_timeout(&["hyprctl", "monitors", "-j"], 3000, None);
                let mons = if rc.success() {
                    serde_json::from_str::<Value>(&rc.stdout).unwrap_or(Value::Array(vec![]))
                } else {
                    Value::Array(vec![])
                };
                let saved_vrr = read_monitors_dropin_vrr();
                let has_dropin = monitors_dropin_file().is_file();
                (mons, saved_vrr, has_dropin)
            },
            move |(mons, saved_vrr, has_dropin)| {
                if st.disp_gen.get() != seq {
                    return;
                }
                if let Some(btn) = st.disp_reset_btn.get() {
                    btn.set_visible(has_dropin);
                }
                let Some(card) = st.disp_card.get() else {
                    return;
                };
                clear_box(card);
                let arr = mons.as_array().cloned().unwrap_or_default();
                if arr.is_empty() {
                    st.disp_monitors_cache.borrow_mut().clear();
                    card.append(&make_row("未检测到显示器", "无法读取 hyprctl monitors"));
                    return;
                }

                let prev_sync = st.syncing_controls.replace(true);
                let multi_mon = arr.len() > 1;
                let mut cache_entries: Vec<MonitorDropinEntry> = Vec::new();

                for (i, m) in arr.iter().enumerate() {
                    if i > 0 {
                        add_divider(card);
                    }
                    let name = json_str(m, "name", "unknown");
                    let desc = json_str(m, "description", "");
                    let w = json_i64(m, "width", 0);
                    let h = json_i64(m, "height", 0);
                    let hz = json_f64(m, "refreshRate", 60.0);
                    let x = json_i64(m, "x", 0);
                    let y = json_i64(m, "y", 0);
                    let sc = json_f64(m, "scale", 1.0);
                    let transform = json_i64(m, "transform", 0).clamp(0, 7);
                    let live_vrr = json_bool(m, "vrr", false);
                    let vrr_capable = m
                        .get("hardwareDetails")
                        .and_then(|hw| hw.get("vrrCapable"))
                        .and_then(Value::as_bool)
                        .unwrap_or(live_vrr);
                    let cur_vrr: Option<i64> = if vrr_capable {
                        Some(
                            saved_vrr
                                .get(&name)
                                .copied()
                                .unwrap_or(if live_vrr { 1 } else { 0 }),
                        )
                    } else {
                        None
                    };
                    let pos_str = if multi_mon {
                        format!("{x}x{y}")
                    } else {
                        "auto".to_string()
                    };

                    // Parse available modes & match current active mode
                    let mut mode_args: Vec<String> = Vec::new();
                    let mut mode_labels: Vec<String> = Vec::new();
                    let mut seen_modes: HashSet<String> = HashSet::new();
                    if let Some(modes_arr) = m.get("availableModes").and_then(Value::as_array) {
                        for item in modes_arr {
                            if let Some(raw) = item.as_str() {
                                if let Some((arg, lbl)) = parse_monitor_mode_spec(raw) {
                                    if seen_modes.insert(arg.clone()) {
                                        mode_args.push(arg);
                                        mode_labels.push(lbl);
                                    }
                                }
                            }
                        }
                    }
                    let mut active_mode_idx: Option<usize> = None;
                    let mut best_diff = f64::INFINITY;
                    let cur_prefix = format!("{w}x{h}@");
                    for (idx, arg) in mode_args.iter().enumerate() {
                        if let Some(rate_s) = arg.strip_prefix(&cur_prefix) {
                            if let Ok(r) = rate_s.parse::<f64>() {
                                let diff = (r - hz).abs();
                                if diff < 0.6 && diff < best_diff {
                                    best_diff = diff;
                                    active_mode_idx = Some(idx);
                                }
                            }
                        }
                    }
                    if active_mode_idx.is_none() && w > 0 && h > 0 {
                        let cur_arg = format!("{w}x{h}@{hz:.2}");
                        let cur_lbl = format!("{w}×{h} @ {hz:.2} Hz");
                        mode_args.insert(0, cur_arg);
                        mode_labels.insert(0, cur_lbl);
                        active_mode_idx = Some(0);
                    }
                    mode_args.push("preferred".to_string());
                    mode_labels.push("自动首选 (preferred)".to_string());
                    let sel_mode_idx = active_mode_idx.unwrap_or(mode_args.len() - 1);
                    let cur_mode_arg = mode_args
                        .get(sel_mode_idx)
                        .cloned()
                        .unwrap_or_else(|| "preferred".to_string());

                    let entry = MonitorDropinEntry {
                        output: name.clone(),
                        mode: cur_mode_arg.clone(),
                        position: pos_str.clone(),
                        scale: sc,
                        transform,
                        vrr: cur_vrr,
                    };
                    cache_entries.push(entry.clone());

                    let wrap = gtk::Box::new(gtk::Orientation::Vertical, 10);
                    wrap.add_css_class("cs-row");

                    // Monitor title header
                    let hdr = gtk::Box::new(gtk::Orientation::Horizontal, 8);
                    let title_col = gtk::Box::new(gtk::Orientation::Vertical, 2);
                    title_col.set_hexpand(true);
                    let t_lbl = gtk::Label::new(Some(&name));
                    t_lbl.set_xalign(0.0);
                    t_lbl.add_css_class("cs-row-title");
                    title_col.append(&t_lbl);
                    if !desc.is_empty() {
                        let d_lbl = gtk::Label::new(Some(&desc));
                        d_lbl.set_xalign(0.0);
                        d_lbl.set_ellipsize(pango::EllipsizeMode::End);
                        d_lbl.add_css_class("cs-muted");
                        title_col.append(&d_lbl);
                    }
                    hdr.append(&title_col);

                    let summary = gtk::Label::new(Some(&format!(
                        "{w}×{h} @ {hz:.1} Hz · {}x",
                        format_g(sc)
                    )));
                    summary.add_css_class("cs-pill-off");
                    summary.set_valign(gtk::Align::Center);
                    hdr.append(&summary);
                    wrap.append(&hdr);

                    // Row 1: Resolution & refresh rate
                    let mode_row = gtk::Box::new(gtk::Orientation::Horizontal, 10);
                    let mode_lbl = gtk::Label::new(Some("分辨率与刷新率"));
                    mode_lbl.set_xalign(0.0);
                    mode_lbl.set_hexpand(true);
                    mode_lbl.add_css_class("cs-muted");
                    mode_row.append(&mode_lbl);

                    let mode_dd = make_searchable_dropdown(&mode_labels, 240);
                    mode_dd.set_selected(sel_mode_idx as u32);
                    {
                        let st2 = st.clone();
                        let out_name = name.clone();
                        let args_list = mode_args.clone();
                        mode_dd.connect_selected_notify(move |dd| {
                            if st2.syncing_controls.get() {
                                return;
                            }
                            if let Some(next_mode) = args_list.get(dd.selected() as usize) {
                                if let Some(mut updated) = st2.cached_monitor_entry(&out_name) {
                                    if updated.mode != *next_mode {
                                        updated.mode = next_mode.clone();
                                        st2.apply_monitor_entry(updated);
                                    }
                                }
                            }
                        });
                    }
                    mode_row.append(&mode_dd);
                    wrap.append(&mode_row);

                    // Row 2: Scale presets + custom SpinButton
                    let scale_row = gtk::Box::new(gtk::Orientation::Horizontal, 8);
                    let scale_lbl = gtk::Label::new(Some("缩放比例"));
                    scale_lbl.set_xalign(0.0);
                    scale_lbl.set_hexpand(true);
                    scale_lbl.add_css_class("cs-muted");
                    scale_row.append(&scale_lbl);

                    let scale_box = gtk::Box::new(gtk::Orientation::Horizontal, 4);
                    for s_val in [1.0_f64, 1.25, 1.5, 2.0] {
                        let sb = gtk::Button::with_label(&format!("{}x", format_g(s_val)));
                        sb.add_css_class("cs-chip");
                        if (sc - s_val).abs() < 0.03 {
                            sb.add_css_class("active");
                        }
                        {
                            let st2 = st.clone();
                            let out_name = name.clone();
                            sb.connect_clicked(move |_| {
                                if let Some(mut updated) = st2.cached_monitor_entry(&out_name) {
                                    updated.scale = s_val;
                                    st2.apply_monitor_entry(updated);
                                }
                            });
                        }
                        scale_box.append(&sb);
                    }
                    let scale_spin = gtk::SpinButton::with_range(0.50, 3.00, 0.05);
                    scale_spin.set_digits(2);
                    scale_spin.set_value(sc.clamp(0.50, 3.00));
                    scale_spin.set_tooltip_text(Some("自定义缩放倍率（0.50–3.00）"));
                    scale_spin.set_size_request(92, -1);
                    {
                        let st2 = st.clone();
                        let out_name = name.clone();
                        scale_spin.connect_value_changed(move |sp| {
                            if st2.syncing_controls.get() {
                                return;
                            }
                            let next_scale = (sp.value() * 100.0).round() / 100.0;
                            if let Some(mut updated) = st2.cached_monitor_entry(&out_name) {
                                if (next_scale - updated.scale).abs() >= 0.005 {
                                    updated.scale = next_scale;
                                    st2.schedule_monitor_entry(updated);
                                }
                            }
                        });
                    }
                    scale_box.append(&scale_spin);
                    scale_row.append(&scale_box);
                    wrap.append(&scale_row);

                    // Row 3: Rotation / Transform
                    let rot_row = gtk::Box::new(gtk::Orientation::Horizontal, 10);
                    let rot_lbl = gtk::Label::new(Some("屏幕方向"));
                    rot_lbl.set_xalign(0.0);
                    rot_lbl.set_hexpand(true);
                    rot_lbl.add_css_class("cs-muted");
                    rot_row.append(&rot_lbl);

                    let rot_values: Vec<i64> = if transform >= 4 {
                        vec![0, 1, 2, 3, 4, 5, 6, 7]
                    } else {
                        vec![0, 1, 2, 3]
                    };
                    let rot_labels: Vec<String> = rot_values
                        .iter()
                        .map(|t| monitor_transform_label(*t).to_string())
                        .collect();
                    let rot_refs: Vec<&str> = rot_labels.iter().map(String::as_str).collect();
                    let rot_dd = gtk::DropDown::from_strings(&rot_refs);
                    rot_dd.set_size_request(160, -1);
                    if let Some(pos) = rot_values.iter().position(|t| *t == transform) {
                        rot_dd.set_selected(pos as u32);
                    }
                    {
                        let st2 = st.clone();
                        let out_name = name.clone();
                        let rvals = rot_values.clone();
                        rot_dd.connect_selected_notify(move |dd| {
                            if st2.syncing_controls.get() {
                                return;
                            }
                            if let Some(&next_t) = rvals.get(dd.selected() as usize) {
                                if let Some(mut updated) = st2.cached_monitor_entry(&out_name) {
                                    if next_t != updated.transform {
                                        updated.transform = next_t;
                                        st2.apply_monitor_entry(updated);
                                    }
                                }
                            }
                        });
                    }
                    rot_row.append(&rot_dd);
                    wrap.append(&rot_row);

                    // Row 4: VRR (when monitor supports adaptive sync)
                    if let Some(vrr_val) = cur_vrr {
                        let vrr_row = gtk::Box::new(gtk::Orientation::Horizontal, 10);
                        let vrr_lbl = gtk::Label::new(Some("可变刷新率 (VRR)"));
                        vrr_lbl.set_xalign(0.0);
                        vrr_lbl.set_hexpand(true);
                        vrr_lbl.add_css_class("cs-muted");
                        vrr_row.append(&vrr_lbl);

                        let vrr_dd = gtk::DropDown::from_strings(&[
                            "关闭",
                            "始终开启",
                            "仅全屏开启",
                            "仅全屏视频/游戏",
                        ]);
                        vrr_dd.set_size_request(175, -1);
                        vrr_dd.set_selected(vrr_val.clamp(0, 3) as u32);
                        {
                            let st2 = st.clone();
                            let out_name = name.clone();
                            vrr_dd.connect_selected_notify(move |dd| {
                                if st2.syncing_controls.get() {
                                    return;
                                }
                                let next_vrr = dd.selected() as i64;
                                if let Some(mut updated) = st2.cached_monitor_entry(&out_name) {
                                    if Some(next_vrr) != updated.vrr {
                                        updated.vrr = Some(next_vrr);
                                        st2.apply_monitor_entry(updated);
                                    }
                                }
                            });
                        }
                        vrr_row.append(&vrr_dd);
                        wrap.append(&vrr_row);
                    }

                    card.append(&wrap);
                }

                *st.disp_monitors_cache.borrow_mut() = cache_entries;
                st.syncing_controls.set(prev_sync);
            },
        );
    }

    fn cached_monitor_entry(&self, output: &str) -> Option<MonitorDropinEntry> {
        self.disp_monitors_cache
            .borrow()
            .iter()
            .find(|e| e.output == output)
            .cloned()
    }

    fn schedule_monitor_entry(self: &Rc<Self>, entry: MonitorDropinEntry) {
        let out_key = entry.output.clone();
        if let Some((id, _)) = self.disp_scale_timers.borrow_mut().remove(&out_key) {
            id.remove();
        }
        let st = self.clone();
        let entry_cb = entry.clone();
        let out_cb = out_key.clone();
        let sid = glib::timeout_add_local_once(Duration::from_millis(350), move || {
            st.disp_scale_timers.borrow_mut().remove(&out_cb);
            st.apply_monitor_entry(entry_cb);
        });
        self.disp_scale_timers
            .borrow_mut()
            .insert(out_key, (sid, entry));
    }

    fn apply_monitor_entry(self: &Rc<Self>, entry: MonitorDropinEntry) {
        if let Some((id, _)) = self.disp_scale_timers.borrow_mut().remove(&entry.output) {
            id.remove();
        }
        let ui_gen = self.disp_gen.get().wrapping_add(1);
        self.disp_gen.set(ui_gen);
        let write_gen = next_monitors_write_gen();

        let mut all = self.disp_monitors_cache.borrow().clone();
        if let Some(slot) = all.iter_mut().find(|e| e.output == entry.output) {
            *slot = entry.clone();
        } else {
            all.push(entry.clone());
        }
        *self.disp_monitors_cache.borrow_mut() = all.clone();

        if let (Some(bar), Some(lbl)) = (self.disp_status_bar.get(), self.disp_status_lbl.get()) {
            set_status_bar(
                bar,
                lbl,
                "info",
                &format!("正在应用 {} 显示器配置…", entry.output),
            );
        }
        let st = self.clone();
        let out_name = entry.output.clone();
        spawn_async(
            move || apply_and_persist_monitor_dropin(&entry, &all, write_gen, 4000),
            move |result| {
                if matches!(result, MonitorApplyResult::Stale) {
                    return;
                }
                if st.disp_gen.get() != ui_gen {
                    match result {
                        MonitorApplyResult::Stale | MonitorApplyResult::Applied { .. } => {}
                        MonitorApplyResult::HyprFailed(ref rc) => {
                            let err = summarize_cmd_err(rc, "hyprctl 应用显示器配置失败");
                            eprintln!(
                                "clarity-settings: superseded monitor apply failed for {out_name}: {err}"
                            );
                        }
                        MonitorApplyResult::SaveFailed { ref err } => {
                            eprintln!(
                                "clarity-settings: superseded monitors.lua save failed for {out_name}: {err}"
                            );
                        }
                    }
                    return;
                }
                if let (Some(bar), Some(lbl)) =
                    (st.disp_status_bar.get(), st.disp_status_lbl.get())
                {
                    match result {
                        MonitorApplyResult::Stale => return,
                        MonitorApplyResult::HyprFailed(ref rc) => {
                            let err = summarize_cmd_err(rc, "hyprctl 应用显示器配置失败");
                            set_status_bar(
                                bar,
                                lbl,
                                "error",
                                &format!("{out_name} 设置失败：{err}"),
                            );
                        }
                        MonitorApplyResult::SaveFailed { ref err } => {
                            set_status_bar(
                                bar,
                                lbl,
                                "error",
                                &format!("已实时生效，但写入 monitors.lua 失败：{err}"),
                            );
                        }
                        MonitorApplyResult::Applied {
                            backup: Some(ref bak),
                        } => {
                            set_status_bar(
                                bar,
                                lbl,
                                "success",
                                &format!(
                                    "已应用 {out_name} 配置；原文件非 Clarity 管理，已备份至 {}",
                                    bak.display()
                                ),
                            );
                        }
                        MonitorApplyResult::Applied { backup: None } => {
                            set_status_bar(
                                bar,
                                lbl,
                                "success",
                                &format!("已应用并保存 {out_name} 的显示器配置"),
                            );
                        }
                    }
                }
                st.refresh_displays();
            },
        );
    }

    fn reset_displays(self: &Rc<Self>) {
        let pending: Vec<glib::SourceId> = self
            .disp_scale_timers
            .borrow_mut()
            .drain()
            .map(|(_, (id, _))| id)
            .collect();
        for id in pending {
            id.remove();
        }
        let ui_gen = self.disp_gen.get().wrapping_add(1);
        self.disp_gen.set(ui_gen);
        let reset_gen = next_monitors_write_gen();
        let outputs: Vec<(String, Option<i64>)> = self
            .disp_monitors_cache
            .borrow()
            .iter()
            .map(|m| (m.output.clone(), m.vrr.map(|_| 0)))
            .collect();
        if let (Some(bar), Some(lbl)) = (self.disp_status_bar.get(), self.disp_status_lbl.get()) {
            set_status_bar(bar, lbl, "info", "正在恢复显示器默认设置…");
        }
        let st = self.clone();
        spawn_async(
            move || reset_and_remove_monitors_dropin(&outputs, reset_gen, 4000),
            move |res| {
                if matches!(res, MonitorResetResult::Stale) {
                    return;
                }
                if st.disp_gen.get() != ui_gen {
                    match res {
                        MonitorResetResult::Reset { eval_errs } if eval_errs.is_empty() => {}
                        MonitorResetResult::Reset { eval_errs } => eprintln!(
                            "clarity-settings: superseded reset_displays eval errors: {}",
                            eval_errs.join("；")
                        ),
                        MonitorResetResult::RemoveFailed(e) => {
                            eprintln!("clarity-settings: superseded reset_displays failed: {e}")
                        }
                        MonitorResetResult::Stale => {}
                    }
                    return;
                }
                if let (Some(bar), Some(lbl)) =
                    (st.disp_status_bar.get(), st.disp_status_lbl.get())
                {
                    match res {
                        MonitorResetResult::Reset { eval_errs } if eval_errs.is_empty() => {
                            set_status_bar(
                                bar,
                                lbl,
                                "success",
                                "已恢复显示器默认配置并清除 monitors.lua",
                            )
                        }
                        MonitorResetResult::Reset { eval_errs } => set_status_bar(
                            bar,
                            lbl,
                            "error",
                            &format!(
                                "已清除 monitors.lua，但部分显示器实时重置失败：{}",
                                eval_errs.join("；")
                            ),
                        ),
                        MonitorResetResult::RemoveFailed(e) => {
                            set_status_bar(bar, lbl, "error", &format!("恢复失败：{e}"))
                        }
                        MonitorResetResult::Stale => {}
                    }
                }
                st.refresh_displays();
            },
        );
    }

    // =========================================================================
    // Page 8b: Power & Sleep
    // =========================================================================
    pub(crate) fn build_power_page(self: &Rc<Self>) -> gtk::Box {
        let box_ = gtk::Box::new(gtk::Orientation::Vertical, 12);
        let s = read_settings();

        box_.append(&make_section_label("电源状态与休眠策略"));
        let c1 = make_card();

        let pill = gtk::Label::new(Some("检测中…"));
        pill.add_css_class("cs-pill-off");
        let _ = self.pwr_status_pill.set(pill.clone());
        let profile_box = gtk::Box::new(gtk::Orientation::Horizontal, 6);
        let _ = self.pwr_profile_box.set(profile_box.clone());
        self.pwr_profile_buttons.borrow_mut().clear();
        let pwr_right = gtk::Box::new(gtk::Orientation::Horizontal, 8);
        pwr_right.append(&pill);
        pwr_right.append(&profile_box);
        c1.append(&make_row_w(
            "当前供电与性能模式",
            "动态检测硬件支持的能耗档位并通过 powerprofilesctl 切换",
            &pwr_right,
        ));
        add_divider(&c1);

        let idle_sw = gtk::Switch::new();
        idle_sw.set_active(json_bool(&s, "idleEnabled", true));
        {
            let st = self.clone();
            idle_sw.connect_state_set(move |_sw, state| {
                if !st.syncing_controls.get() {
                    push_shell_pref("idleEnabled", Value::Bool(state));
                    if let Some(lbl) = st.pwr_msg_lbl.get() {
                        lbl.set_text(if state {
                            "已开启自动节能与休眠"
                        } else {
                            "已暂停所有自动熄屏与休眠"
                        });
                    }
                }
                glib::Propagation::Proceed
            });
        }
        let _ = self.pwr_idle_sw.set(idle_sw.clone());
        c1.append(&make_row_w(
            "启用自动节能与休眠",
            "关闭后将暂停自动变暗、锁屏、熄屏和休眠（视频播放与投屏期间自动防休眠）",
            &idle_sw,
        ));
        add_divider(&c1);

        let ac_sw = gtk::Switch::new();
        ac_sw.set_active(json_bool(&s, "idleSuspendOnAc", false));
        {
            let st = self.clone();
            ac_sw.connect_state_set(move |_sw, state| {
                if !st.syncing_controls.get() {
                    push_shell_pref("idleSuspendOnAc", Value::Bool(state));
                    if let Some(lbl) = st.pwr_msg_lbl.get() {
                        lbl.set_text(if state {
                            "已允许接通电源时自动休眠"
                        } else {
                            "已切换为仅使用电池时自动休眠"
                        });
                    }
                }
                glib::Propagation::Proceed
            });
        }
        let _ = self.pwr_ac_sw.set(ac_sw.clone());
        c1.append(&make_row_w(
            "接通电源时也自动休眠",
            "关闭时仅使用电池会休眠，插电只熄屏；开启后插电也会按下方休眠时间休眠",
            &ac_sw,
        ));
        box_.append(&c1);

        box_.append(&make_section_label("电脑休眠与屏幕关闭时间"));
        let c2 = make_card();
        self.pwr_stage_controls.borrow_mut().clear();

        let stages: [(&str, &str, &str, i64, &[(&str, i64)]); 4] = [
            (
                "idleSuspendTimeout",
                "电脑自动休眠",
                "无操作达到此时间后进入系统休眠（先自动锁屏）；设为 0 表示从不休眠",
                json_i64(&s, "idleSuspendTimeout", 3270),
                &[
                    ("10 分钟", 600),
                    ("15 分钟", 900),
                    ("30 分钟", 1800),
                    ("1 小时", 3600),
                    ("2 小时", 7200),
                    ("从不", 0),
                ],
            ),
            (
                "idleDpmsTimeout",
                "自动关闭显示器",
                "无操作达到此时间后关闭显示器背光（DPMS Off）",
                json_i64(&s, "idleDpmsTimeout", 1800),
                &[
                    ("3 分钟", 180),
                    ("5 分钟", 300),
                    ("10 分钟", 600),
                    ("30 分钟", 1800),
                    ("1 小时", 3600),
                    ("从不", 0),
                ],
            ),
            (
                "idleLockTimeout",
                "自动锁定屏幕",
                "无操作达到此时间后自动锁定会话",
                json_i64(&s, "idleLockTimeout", 1770),
                &[
                    ("2 分钟", 120),
                    ("5 分钟", 300),
                    ("10 分钟", 600),
                    ("30 分钟", 1800),
                    ("从不", 0),
                ],
            ),
            (
                "idleDimTimeout",
                "空闲降低屏幕亮度",
                "锁屏前短暂降低背光提示，任意键鼠操作立即恢复原亮度",
                json_i64(&s, "idleDimTimeout", 1650),
                &[
                    ("1 分钟", 60),
                    ("3 分钟", 180),
                    ("5 分钟", 300),
                    ("15 分钟", 900),
                    ("从不", 0),
                ],
            ),
        ];

        for (idx, (pref_key, title, subtitle, default_sec, presets)) in
            stages.iter().enumerate()
        {
            if idx > 0 {
                add_divider(&c2);
            }
            let row_wrap = gtk::Box::new(gtk::Orientation::Vertical, 8);
            row_wrap.add_css_class("cs-row");

            let top_line = gtk::Box::new(gtk::Orientation::Horizontal, 10);
            let left_col = gtk::Box::new(gtk::Orientation::Vertical, 2);
            left_col.set_hexpand(true);
            let t_lbl = gtk::Label::new(Some(title));
            t_lbl.set_xalign(0.0);
            t_lbl.add_css_class("cs-row-title");
            left_col.append(&t_lbl);
            let s_lbl = gtk::Label::new(Some(subtitle));
            s_lbl.set_xalign(0.0);
            s_lbl.set_ellipsize(pango::EllipsizeMode::End);
            s_lbl.add_css_class("cs-muted");
            left_col.append(&s_lbl);
            top_line.append(&left_col);

            let val_lbl = gtk::Label::new(Some(&format_timeout_label(*default_sec)));
            val_lbl.add_css_class("cs-mono");
            val_lbl.set_valign(gtk::Align::Center);
            top_line.append(&val_lbl);

            let spin = gtk::SpinButton::with_range(0.0, 720.0, 1.0);
            spin.set_value((*default_sec as f64 / 60.0).round());
            spin.set_tooltip_text(Some("自定义分钟数（0 = 从不）"));
            spin.set_size_request(92, -1);
            {
                let st = self.clone();
                let pk = (*pref_key).to_string();
                spin.connect_value_changed(move |sp| st.on_pwr_spin_changed(&pk, sp));
            }
            top_line.append(&spin);

            let unit_lbl = gtk::Label::new(Some("分钟"));
            unit_lbl.add_css_class("cs-muted");
            unit_lbl.set_valign(gtk::Align::Center);
            top_line.append(&unit_lbl);
            row_wrap.append(&top_line);

            let chip_row = gtk::Box::new(gtk::Orientation::Horizontal, 6);
            let mut preset_btns: Vec<(i64, gtk::Button)> = Vec::new();
            for (plabel, psec) in presets.iter() {
                let cb = gtk::Button::with_label(plabel);
                cb.add_css_class("cs-chip");
                if *default_sec == *psec {
                    cb.add_css_class("active");
                }
                {
                    let st = self.clone();
                    let pk = (*pref_key).to_string();
                    let sec = *psec;
                    cb.connect_clicked(move |_| st.pwr_apply_timeout(&pk, sec));
                }
                preset_btns.push((*psec, cb.clone()));
                chip_row.append(&cb);
            }
            row_wrap.append(&chip_row);
            c2.append(&row_wrap);

            self.pwr_stage_controls.borrow_mut().insert(
                (*pref_key).to_string(),
                PwrStage {
                    label: val_lbl,
                    spin,
                    presets: preset_btns,
                },
            );
        }
        box_.append(&c2);

        let act_bar = gtk::Box::new(gtk::Orientation::Horizontal, 8);
        act_bar.add_css_class("cs-action-bar");
        let msg_lbl = gtk::Label::new(Some(
            "修改后立即生效",
        ));
        msg_lbl.set_xalign(0.0);
        msg_lbl.set_hexpand(true);
        msg_lbl.set_ellipsize(pango::EllipsizeMode::End);
        msg_lbl.add_css_class("cs-muted");
        let _ = self.pwr_msg_lbl.set(msg_lbl.clone());
        act_bar.append(&msg_lbl);

        let reset_btn = gtk::Button::with_label("恢复默认");
        reset_btn.add_css_class("cs-btn");
        {
            let st = self.clone();
            reset_btn.connect_clicked(move |_| st.pwr_reset_defaults());
        }
        act_bar.append(&reset_btn);

        let lock_btn = gtk::Button::with_label("立即锁屏");
        lock_btn.add_css_class("cs-btn");
        lock_btn.connect_clicked(move |_| {
            launch_detached(&str_args(&[
                "qs",
                "-c",
                "clarity-shell",
                "ipc",
                "call",
                "lock",
                "lock",
            ]));
        });
        act_bar.append(&lock_btn);

        let susp_btn = gtk::Button::with_label("立即休眠");
        susp_btn.add_css_class("cs-btn-primary");
        susp_btn.connect_clicked(move |_| {
            launch_detached(&str_args(&[
                "qs",
                "-c",
                "clarity-shell",
                "ipc",
                "call",
                "session",
                "suspend",
            ]));
        });
        act_bar.append(&susp_btn);
        box_.append(&act_bar);
        box_
    }

    pub(crate) fn refresh_power(self: &Rc<Self>) {
        let st = self.clone();
        spawn_async(
            move || {
                let mut live_idle = json!({});
                if let Some(qs) = which("qs") {
                    let qs_s = qs.to_string_lossy().into_owned();
                    let rc = run_cmd_timeout(
                        &[
                            &qs_s,
                            "-c",
                            "clarity-shell",
                            "ipc",
                            "call",
                            "idle",
                            "state",
                        ],
                        3000,
                        None,
                    );
                    if rc.success() && !rc.stdout.trim().is_empty() {
                        if let Ok(v) = serde_json::from_str::<Value>(rc.stdout.trim()) {
                            if v.is_object() {
                                live_idle = v;
                            }
                        }
                    }
                }

                let mut bat_pct: Option<i64> = None;
                let mut on_bat = live_idle
                    .get("onBattery")
                    .and_then(Value::as_bool)
                    .unwrap_or(false);
                let ps_root = std::path::Path::new("/sys/class/power_supply");
                if ps_root.is_dir() {
                    let mut entries: Vec<PathBuf> = std::fs::read_dir(ps_root)
                        .map(|rd| rd.flatten().map(|e| e.path()).collect())
                        .unwrap_or_default();
                    entries.sort();
                    for dev in entries {
                        let Ok(dtype) = std::fs::read_to_string(dev.join("type")) else {
                            continue;
                        };
                        if dtype.trim() == "Battery" && dev.join("capacity").is_file() {
                            if let Ok(cap) = std::fs::read_to_string(dev.join("capacity")) {
                                if let Ok(pct) = cap.trim().parse::<i64>() {
                                    bat_pct = Some(pct);
                                    if let Ok(status) =
                                        std::fs::read_to_string(dev.join("status"))
                                    {
                                        on_bat =
                                            status.trim().to_lowercase() == "discharging";
                                    }
                                    break;
                                }
                            }
                        }
                    }
                }

                let mut cur_prof = String::new();
                let mut avail_profs: Vec<String> = Vec::new();
                if which("powerprofilesctl").is_some() {
                    let rp = run_cmd_timeout(&["powerprofilesctl", "get"], 3000, None);
                    if rp.success() {
                        cur_prof = rp.stdout.trim().to_string();
                    }
                    let rl = run_cmd_timeout(&["powerprofilesctl", "list"], 3000, None);
                    if rl.success() {
                        avail_profs = parse_power_profiles(&rl.stdout);
                    }
                    if !cur_prof.is_empty() && !avail_profs.iter().any(|p| p == &cur_prof) {
                        avail_profs.push(cur_prof.clone());
                    }
                }
                let disk = read_settings();
                PowerRefresh {
                    live_idle,
                    bat_pct,
                    on_bat,
                    cur_prof,
                    avail_profs,
                    disk,
                }
            },
            move |pr| {
                let prev_sync = st.syncing_controls.replace(true);
                let en = pr
                    .live_idle
                    .get("enabled")
                    .and_then(Value::as_bool)
                    .unwrap_or_else(|| json_bool(&pr.disk, "idleEnabled", true));
                let ac = pr
                    .live_idle
                    .get("suspendOnAc")
                    .and_then(Value::as_bool)
                    .unwrap_or_else(|| json_bool(&pr.disk, "idleSuspendOnAc", false));
                if let Some(sw) = st.pwr_idle_sw.get() {
                    sw.set_active(en);
                }
                if let Some(sw) = st.pwr_ac_sw.get() {
                    sw.set_active(ac);
                }
                let mapping: [(&str, &str, i64); 4] = [
                    ("idleSuspendTimeout", "suspend", 3270),
                    ("idleDpmsTimeout", "dpms", 1800),
                    ("idleLockTimeout", "lock", 1770),
                    ("idleDimTimeout", "dim", 1650),
                ];
                for (pref, live_key, default_sec) in mapping {
                    let sec = pr
                        .live_idle
                        .get(live_key)
                        .and_then(|v| {
                            v.as_f64()
                                .or_else(|| v.as_str().and_then(|s| s.parse::<f64>().ok()))
                        })
                        .map(|f| f.round() as i64)
                        .unwrap_or_else(|| json_i64(&pr.disk, pref, default_sec));
                    st.pwr_sync_stage_ui(pref, sec);
                }
                if let Some(pill) = st.pwr_status_pill.get() {
                    pill.remove_css_class("cs-pill-on");
                    pill.remove_css_class("cs-pill-off");
                    if let Some(pct) = pr.bat_pct {
                        if pr.on_bat {
                            pill.set_text(&format!("电池供电 · {pct}%"));
                            pill.add_css_class("cs-pill-off");
                        } else {
                            pill.set_text(&format!("交流电源 · {pct}%"));
                            pill.add_css_class("cs-pill-on");
                        }
                    } else {
                        pill.set_text("交流电源");
                        pill.add_css_class("cs-pill-on");
                    }
                }
                if let Some(pb_box) = st.pwr_profile_box.get() {
                    clear_box(pb_box);
                    st.pwr_profile_buttons.borrow_mut().clear();
                    pb_box.set_visible(!pr.avail_profs.is_empty());
                    for pkey in &pr.avail_profs {
                        let pb = gtk::Button::with_label(power_profile_label(pkey));
                        pb.add_css_class("cs-chip");
                        if *pkey == pr.cur_prof {
                            pb.add_css_class("active");
                        }
                        {
                            let st2 = st.clone();
                            let k = pkey.clone();
                            pb.connect_clicked(move |_| st2.set_power_profile(&k));
                        }
                        st.pwr_profile_buttons
                            .borrow_mut()
                            .insert(pkey.clone(), pb.clone());
                        pb_box.append(&pb);
                    }
                }
                st.syncing_controls.set(prev_sync);
            },
        );
    }

    fn pwr_sync_stage_ui(&self, pref_key: &str, seconds: i64) {
        let ctrl = self.pwr_stage_controls.borrow().get(pref_key).cloned();
        let Some(ctrl) = ctrl else {
            return;
        };
        let sec = seconds.max(0);
        ctrl.label.set_text(&format_timeout_label(sec));
        ctrl.spin.set_value((sec as f64 / 60.0).round());
        for (psec, btn) in &ctrl.presets {
            if sec == *psec {
                btn.add_css_class("active");
            } else {
                btn.remove_css_class("active");
            }
        }
    }

    fn pwr_apply_timeout(&self, pref_key: &str, seconds: i64) {
        let sec = seconds.clamp(0, 86400);
        self.syncing_controls.set(true);
        self.pwr_sync_stage_ui(pref_key, sec);
        self.syncing_controls.set(false);
        push_shell_pref(pref_key, json!(sec));
        if let Some(lbl) = self.pwr_msg_lbl.get() {
            lbl.set_text(&format!(
                "已更新为 {} 并实时生效",
                format_timeout_label(sec)
            ));
        }
    }

    fn on_pwr_spin_changed(&self, pref_key: &str, spin: &gtk::SpinButton) {
        if self.syncing_controls.get() {
            return;
        }
        let mins = spin.value().round() as i64;
        self.pwr_apply_timeout(pref_key, mins * 60);
    }

    fn set_power_profile(self: &Rc<Self>, profile: &str) {
        if !is_valid_power_profile(profile) {
            if let Some(lbl) = self.pwr_msg_lbl.get() {
                lbl.set_text("无效的性能模式名称");
            }
            return;
        }
        let btns: Vec<(String, gtk::Button)> = self
            .pwr_profile_buttons
            .borrow()
            .iter()
            .map(|(k, b)| (k.clone(), b.clone()))
            .collect();
        for (k, b) in btns {
            if k == profile {
                b.add_css_class("active");
            } else {
                b.remove_css_class("active");
            }
        }
        let st = self.clone();
        let prof = profile.to_string();
        let prof_done = prof.clone();
        spawn_async(
            move || run_cmd_timeout(&["powerprofilesctl", "set", &prof], 4000, None),
            move |res| {
                if res.success() {
                    if let Some(lbl) = st.pwr_msg_lbl.get() {
                        lbl.set_text(&format!("已切换性能模式为 {prof_done}"));
                    }
                } else {
                    let err = summarize_cmd_err(&res, "powerprofilesctl 切换失败");
                    if let Some(lbl) = st.pwr_msg_lbl.get() {
                        lbl.set_text(&format!("切换性能模式失败：{err}"));
                    }
                    st.refresh_power();
                }
            },
        );
    }

    fn pwr_reset_defaults(&self) {
        self.syncing_controls.set(true);
        if let Some(sw) = self.pwr_idle_sw.get() {
            sw.set_active(true);
        }
        if let Some(sw) = self.pwr_ac_sw.get() {
            sw.set_active(false);
        }
        self.pwr_sync_stage_ui("idleSuspendTimeout", 3270);
        self.pwr_sync_stage_ui("idleDpmsTimeout", 1800);
        self.pwr_sync_stage_ui("idleLockTimeout", 1770);
        self.pwr_sync_stage_ui("idleDimTimeout", 1650);
        self.syncing_controls.set(false);
        push_shell_pref("idleEnabled", Value::Bool(true));
        push_shell_pref("idleSuspendOnAc", Value::Bool(false));
        push_shell_pref("idleDimTimeout", json!(1650));
        push_shell_pref("idleLockTimeout", json!(1770));
        push_shell_pref("idleDpmsTimeout", json!(1800));
        push_shell_pref("idleSuspendTimeout", json!(3270));
        if let Some(lbl) = self.pwr_msg_lbl.get() {
            lbl.set_text("已恢复默认休眠与屏幕节能时间");
        }
    }

    // =========================================================================
    // Page 9: Notifications
    // =========================================================================
    pub(crate) fn build_notifications_page(self: &Rc<Self>) -> gtk::Box {
        let box_ = gtk::Box::new(gtk::Orientation::Vertical, 12);
        let s = read_settings();
        let card = make_card();

        let dnd_sw = gtk::Switch::new();
        dnd_sw.set_active(json_bool(&s, "dndEnabled", false));
        {
            let st = self.clone();
            dnd_sw.connect_state_set(move |_sw, state| {
                if !st.syncing_controls.get() {
                    if let Some(obj) = st.settings.borrow_mut().as_object_mut() {
                        obj.insert("dndEnabled".to_string(), Value::Bool(state));
                    }
                    push_shell_pref("dndEnabled", Value::Bool(state));
                }
                glib::Propagation::Proceed
            });
        }
        let _ = self.notif_dnd_sw.set(dnd_sw.clone());
        card.append(&make_row_w(
            "勿扰模式",
            "隐藏所有桌面弹窗通知（仍可在通知中心查看）",
            &dnd_sw,
        ));
        add_divider(&card);

        let cur_tc = json_i64(&s, "toastCount", 4).clamp(1, 10);
        let tc_lbl = gtk::Label::new(Some(&format!("{cur_tc} 条")));
        tc_lbl.add_css_class("cs-mono");
        let _ = self.notif_tc_lbl.set(tc_lbl.clone());
        let tc_scale = gtk::Scale::with_range(gtk::Orientation::Horizontal, 1.0, 10.0, 1.0);
        tc_scale.set_value(cur_tc as f64);
        tc_scale.set_size_request(180, -1);
        tc_scale.set_draw_value(false);
        {
            let st = self.clone();
            let lbl = tc_lbl.clone();
            tc_scale.connect_value_changed(move |sc| {
                if st.syncing_controls.get() {
                    return;
                }
                let v = (sc.value().round() as i64).clamp(1, 10);
                lbl.set_text(&format!("{v} 条"));
                if let Some(obj) = st.settings.borrow_mut().as_object_mut() {
                    obj.insert("toastCount".to_string(), json!(v));
                }
                if let Some((old_id, _)) = st.notif_tc_timer.borrow_mut().take() {
                    old_id.remove();
                }
                let st2 = st.clone();
                let sid = glib::timeout_add_local_once(Duration::from_millis(120), move || {
                    *st2.notif_tc_timer.borrow_mut() = None;
                    push_shell_pref("toastCount", json!(v));
                });
                *st.notif_tc_timer.borrow_mut() = Some((sid, v));
            });
        }
        let _ = self.notif_tc_scale.set(tc_scale.clone());
        let ctrl = gtk::Box::new(gtk::Orientation::Horizontal, 10);
        ctrl.append(&tc_scale);
        ctrl.append(&tc_lbl);
        card.append(&make_row_w(
            "最大同时显示通知数",
            "桌面右上角弹窗堆叠上限（1–10 条）",
            &ctrl,
        ));
        box_.append(&card);
        box_
    }

    pub(crate) fn refresh_notifications(self: &Rc<Self>) {
        let disk = read_settings();
        let mem = self.settings.borrow();
        let dnd = if mem.get("dndEnabled").is_some() {
            json_bool(&mem, "dndEnabled", false)
        } else {
            json_bool(&disk, "dndEnabled", false)
        };
        let tc = if mem.get("toastCount").is_some() {
            json_i64(&mem, "toastCount", 4).clamp(1, 10)
        } else {
            json_i64(&disk, "toastCount", 4).clamp(1, 10)
        };
        drop(mem);
        let prev = self.syncing_controls.replace(true);
        if let Some(sw) = self.notif_dnd_sw.get() {
            sw.set_active(dnd);
        }
        if let Some(sc) = self.notif_tc_scale.get() {
            sc.set_value(tc as f64);
        }
        if let Some(lbl) = self.notif_tc_lbl.get() {
            lbl.set_text(&format!("{tc} 条"));
        }
        self.syncing_controls.set(prev);
    }

    // =========================================================================
    // Page 11: Keyboard
    // =========================================================================
    pub(crate) fn build_keyboard_page(self: &Rc<Self>) -> gtk::Box {
        let box_ = gtk::Box::new(gtk::Orientation::Vertical, 12);
        let s = read_settings();
        let card = make_card();

        let kb_dd = make_searchable_dropdown(&["检测中…".to_string()], 240);
        {
            let st = self.clone();
            kb_dd.connect_selected_notify(move |dd| {
                if st.syncing_controls.get() {
                    return;
                }
                let idx = dd.selected() as usize;
                let Some(layout) = st.kb_layouts.borrow().get(idx).cloned() else {
                    return;
                };
                if layout.is_empty() || layout == *st.kb_layout_current.borrow() {
                    return;
                }
                st.apply_kb_layout(layout);
            });
        }
        let _ = self.kb_layout_dd.set(kb_dd.clone());
        card.append(&make_row_w(
            "键盘布局",
            "动态选择 XKB 键盘布局并实时应用到 Hyprland（支持搜索）",
            &kb_dd,
        ));
        add_divider(&card);

        let rate = json_i64(&s, "keyRepeatRate", 25).clamp(10, 80);
        let rate_lbl = gtk::Label::new(Some(&format!("{rate} 次/秒")));
        rate_lbl.add_css_class("cs-mono");
        let _ = self.kb_rate_lbl.set(rate_lbl.clone());
        let rate_sc = gtk::Scale::with_range(gtk::Orientation::Horizontal, 10.0, 80.0, 1.0);
        rate_sc.set_value(rate as f64);
        rate_sc.set_size_request(190, -1);
        rate_sc.set_draw_value(false);
        {
            let st = self.clone();
            let lbl = rate_lbl.clone();
            rate_sc.connect_value_changed(move |sc| {
                if st.syncing_controls.get() {
                    return;
                }
                let v = sc.value().round() as i64;
                lbl.set_text(&format!("{v} 次/秒"));
                st.kb_rate_dirty.set(true);
                st.kb_gen.set(st.kb_gen.get().wrapping_add(1));
                st.schedule_key_repeat_apply();
            });
        }
        let _ = self.kb_rate_scale.set(rate_sc.clone());
        let rc1 = gtk::Box::new(gtk::Orientation::Horizontal, 10);
        rc1.append(&rate_sc);
        rc1.append(&rate_lbl);
        card.append(&make_row_w(
            "按键重复速率",
            "长按按键时的字符重复频率（10–80 次/秒）",
            &rc1,
        ));
        add_divider(&card);

        let delay = json_i64(&s, "keyRepeatDelay", 600).clamp(100, 1000);
        let delay_lbl = gtk::Label::new(Some(&format!("{delay} ms")));
        delay_lbl.add_css_class("cs-mono");
        let _ = self.kb_delay_lbl.set(delay_lbl.clone());
        let delay_sc = gtk::Scale::with_range(gtk::Orientation::Horizontal, 100.0, 1000.0, 10.0);
        delay_sc.set_value(delay as f64);
        delay_sc.set_size_request(190, -1);
        delay_sc.set_draw_value(false);
        {
            let st = self.clone();
            let lbl = delay_lbl.clone();
            delay_sc.connect_value_changed(move |sc| {
                if st.syncing_controls.get() {
                    return;
                }
                let v = sc.value().round() as i64;
                lbl.set_text(&format!("{v} ms"));
                st.kb_delay_dirty.set(true);
                st.kb_gen.set(st.kb_gen.get().wrapping_add(1));
                st.schedule_key_repeat_apply();
            });
        }
        let _ = self.kb_delay_scale.set(delay_sc.clone());
        let rc2 = gtk::Box::new(gtk::Orientation::Horizontal, 10);
        rc2.append(&delay_sc);
        rc2.append(&delay_lbl);
        card.append(&make_row_w(
            "重复前延迟",
            "长按多久后开始连续重复输入（100–1000 ms）",
            &rc2,
        ));
        add_divider(&card);

        let go_kb = gtk::Button::with_label("打开快捷键管理 →");
        go_kb.add_css_class("cs-btn-primary");
        {
            let st = self.clone();
            go_kb.connect_clicked(move |_| st.select_page("shortcuts"));
        }
        card.append(&make_row_w(
            "全局快捷键",
            "搜索、筛选、录制修改系统快捷键或新增自定义热键",
            &go_kb,
        ));
        box_.append(&card);

        let (status_bar, status_lbl) = make_status_bar("键盘布局与重复速率修改后即时生效");
        let _ = self.kb_page_status_bar.set(status_bar.clone());
        let _ = self.kb_page_status_lbl.set(status_lbl);
        box_.append(&status_bar);
        box_
    }

    pub(crate) fn flush_key_repeat_apply(self: &Rc<Self>) {
        let initialized = self.kb_initialized.get();
        let send_rate = initialized || self.kb_rate_dirty.get();
        let send_delay = initialized || self.kb_delay_dirty.get();
        if !send_rate && !send_delay {
            return;
        }
        let rate = self
            .kb_rate_scale
            .get()
            .map(|s| s.value().round() as i64)
            .unwrap_or(25)
            .clamp(10, 80);
        let delay = self
            .kb_delay_scale
            .get()
            .map(|s| s.value().round() as i64)
            .unwrap_or(600)
            .clamp(100, 1000);
        let mut lua_fields = Vec::new();
        {
            let mut settings = self.settings.borrow_mut();
            if send_rate {
                if let Some(obj) = settings.as_object_mut() {
                    obj.insert("keyRepeatRate".to_string(), json!(rate));
                }
                lua_fields.push(format!("repeat_rate={rate}"));
            }
            if send_delay {
                if let Some(obj) = settings.as_object_mut() {
                    obj.insert("keyRepeatDelay".to_string(), json!(delay));
                }
                lua_fields.push(format!("repeat_delay={delay}"));
            }
        }
        if send_rate {
            self.kb_rate_dirty.set(false);
            push_shell_pref("keyRepeatRate", json!(rate));
        }
        if send_delay {
            self.kb_delay_dirty.set(false);
            push_shell_pref("keyRepeatDelay", json!(delay));
        }
        let arg = format!("hl.config({{input={{{}}}}})", lua_fields.join(","));
        let msg = match (send_rate, send_delay) {
            (true, true) => format!("已应用按键重复：{rate} 次/秒，延迟 {delay} ms"),
            (true, false) => format!("已应用按键重复速率：{rate} 次/秒"),
            (false, true) => format!("已应用按键重复延迟：{delay} ms"),
            (false, false) => String::new(),
        };
        let st = self.clone();
        spawn_async(
            move || run_cmd_timeout(&["hyprctl", "eval", &arg], 2500, None),
            move |res| {
                if let (Some(bar), Some(lbl)) =
                    (st.kb_page_status_bar.get(), st.kb_page_status_lbl.get())
                {
                    if res.success() {
                        set_status_bar(bar, lbl, "success", &msg);
                    } else {
                        let err = summarize_cmd_err(&res, "无法实时应用按键重复参数");
                        set_status_bar(
                            bar,
                            lbl,
                            "error",
                            &format!("已保存偏好，但 Hyprland 实时应用失败：{err}"),
                        );
                    }
                }
            },
        );
    }

    fn schedule_key_repeat_apply(self: &Rc<Self>) {
        if let Some(id) = self.kb_repeat_timer.borrow_mut().take() {
            id.remove();
        }
        let st = self.clone();
        let sid = glib::timeout_add_local_once(Duration::from_millis(120), move || {
            *st.kb_repeat_timer.borrow_mut() = None;
            st.flush_key_repeat_apply();
        });
        *self.kb_repeat_timer.borrow_mut() = Some(sid);
    }

    pub(crate) fn refresh_keyboard(self: &Rc<Self>) {
        let seq = self.kb_gen.get().wrapping_add(1);
        self.kb_gen.set(seq);
        let st = self.clone();
        spawn_async(
            move || {
                let s = read_settings();
                let live_layout = query_hypr_option("input:kb_layout")
                    .as_ref()
                    .and_then(|v| hypr_opt_str(Some(v)));
                let raw_layout = live_layout
                    .or_else(|| {
                        let saved = json_string_or_empty(&s, "kbLayout");
                        (!saved.trim().is_empty()).then_some(saved)
                    })
                    .unwrap_or_else(|| "us".to_string());
                let cur_layout = normalize_xkb_layouts(&raw_layout).unwrap_or_else(|| "us".to_string());
                let list_res = run_cmd_timeout(
                    &["localectl", "list-x11-keymap-layouts"],
                    4000,
                    None,
                );
                let layouts = parse_x11_layouts(
                    if list_res.success() {
                        &list_res.stdout
                    } else {
                        ""
                    },
                    &cur_layout,
                );
                let repeat_rate = query_hypr_option("input:repeat_rate")
                    .as_ref()
                    .and_then(|v| hypr_opt_i64(Some(v)))
                    .unwrap_or_else(|| json_i64(&s, "keyRepeatRate", 25))
                    .clamp(10, 80);
                let repeat_delay = query_hypr_option("input:repeat_delay")
                    .as_ref()
                    .and_then(|v| hypr_opt_i64(Some(v)))
                    .unwrap_or_else(|| json_i64(&s, "keyRepeatDelay", 600))
                    .clamp(100, 1000);
                KeyboardRefresh {
                    layouts,
                    cur_layout,
                    repeat_rate,
                    repeat_delay,
                }
            },
            move |kr| {
                if st.kb_gen.get() != seq {
                    return;
                }
                let prev = st.syncing_controls.replace(true);
                let labels: Vec<String> = kr
                    .layouts
                    .iter()
                    .map(|l| kb_layout_display_label(l))
                    .collect();
                let sel_idx = kr
                    .layouts
                    .iter()
                    .position(|l| l == &kr.cur_layout)
                    .unwrap_or(0);
                *st.kb_layouts.borrow_mut() = kr.layouts;
                *st.kb_layout_current.borrow_mut() = kr.cur_layout;
                if let Some(dd) = st.kb_layout_dd.get() {
                    set_dropdown_items(dd, &labels, Some(sel_idx as u32));
                }
                if !st.kb_rate_dirty.get() {
                    if let Some(sc) = st.kb_rate_scale.get() {
                        sc.set_value(kr.repeat_rate as f64);
                    }
                    if let Some(lbl) = st.kb_rate_lbl.get() {
                        lbl.set_text(&format!("{} 次/秒", kr.repeat_rate));
                    }
                }
                if !st.kb_delay_dirty.get() {
                    if let Some(sc) = st.kb_delay_scale.get() {
                        sc.set_value(kr.repeat_delay as f64);
                    }
                    if let Some(lbl) = st.kb_delay_lbl.get() {
                        lbl.set_text(&format!("{} ms", kr.repeat_delay));
                    }
                }
                st.kb_initialized.set(true);
                st.syncing_controls.set(prev);
            },
        );
    }

    fn apply_kb_layout(self: &Rc<Self>, layout: String) {
        let Some(norm) = normalize_xkb_layouts(&layout) else {
            if let (Some(bar), Some(lbl)) =
                (self.kb_page_status_bar.get(), self.kb_page_status_lbl.get())
            {
                set_status_bar(bar, lbl, "error", "无效的键盘布局名称");
            }
            return;
        };
        let layout = norm;
        self.kb_gen.set(self.kb_gen.get().wrapping_add(1));
        *self.kb_layout_current.borrow_mut() = layout.clone();
        if let Some(obj) = self.settings.borrow_mut().as_object_mut() {
            obj.insert("kbLayout".to_string(), Value::String(layout.clone()));
        }
        push_shell_pref("kbLayout", Value::String(layout.clone()));
        if let (Some(bar), Some(lbl)) =
            (self.kb_page_status_bar.get(), self.kb_page_status_lbl.get())
        {
            set_status_bar(
                bar,
                lbl,
                "info",
                &format!("正在切换键盘布局为 {layout}…"),
            );
        }
        let st = self.clone();
        let lay = layout.clone();
        spawn_async(
            move || {
                let arg = format!("hl.config({{input={{kb_layout=\"{lay}\"}}}})");
                run_cmd_timeout(&["hyprctl", "eval", &arg], 3000, None)
            },
            move |res| {
                if let (Some(bar), Some(lbl)) =
                    (st.kb_page_status_bar.get(), st.kb_page_status_lbl.get())
                {
                    if res.success() {
                        set_status_bar(
                            bar,
                            lbl,
                            "success",
                            &format!("已将键盘布局切换为 {} 并持久化保存", kb_layout_display_label(&layout)),
                        );
                    } else {
                        let err = summarize_cmd_err(&res, "无法实时应用键盘布局");
                        set_status_bar(
                            bar,
                            lbl,
                            "error",
                            &format!("已保存偏好，但 Hyprland 实时应用失败：{err}"),
                        );
                    }
                }
            },
        );
    }

    // =========================================================================
    // Page 12: Touchpad
    // =========================================================================
    pub(crate) fn build_touchpad_page(self: &Rc<Self>) -> gtk::Box {
        let box_ = gtk::Box::new(gtk::Orientation::Vertical, 12);
        let s = read_settings();
        let card = make_card();

        let sw = gtk::Switch::new();
        {
            let st = self.clone();
            sw.connect_state_set(move |_sw, state| {
                if !st.syncing_controls.get() && touchpad_script().is_file() {
                    let flag = if state { "--on" } else { "--off" };
                    let script = touchpad_script().to_string_lossy().into_owned();
                    let flag = flag.to_string();
                    spawn_bg(move || {
                        let _ = run_cmd_timeout(&["sh", &script, &flag], 4000, None);
                    });
                }
                glib::Propagation::Proceed
            });
        }
        let _ = self.tp_sw.set(sw.clone());
        card.append(&make_row_w(
            "启用触摸板",
            "与硬件 Fn+F8 快捷键保持同步",
            &sw,
        ));
        add_divider(&card);

        let nat_sw = gtk::Switch::new();
        nat_sw.set_active(json_bool(&s, "touchpadNaturalScroll", true));
        {
            let st = self.clone();
            nat_sw.connect_state_set(move |_sw, state| {
                if !st.syncing_controls.get() {
                    st.apply_touchpad_bool(
                        "touchpadNaturalScroll",
                        "natural_scroll",
                        state,
                        if state {
                            "已开启自然滚动"
                        } else {
                            "已切换为传统方向滚动"
                        },
                    );
                }
                glib::Propagation::Proceed
            });
        }
        let _ = self.tp_nat_scroll_sw.set(nat_sw.clone());
        card.append(&make_row_w(
            "自然滚动",
            "内容随手指滑动方向移动（类似 macOS / 触屏方向）",
            &nat_sw,
        ));
        add_divider(&card);

        let tap_sw = gtk::Switch::new();
        tap_sw.set_active(json_bool(&s, "touchpadTapToClick", true));
        {
            let st = self.clone();
            tap_sw.connect_state_set(move |_sw, state| {
                if !st.syncing_controls.get() {
                    st.apply_touchpad_bool(
                        "touchpadTapToClick",
                        "tap_to_click",
                        state,
                        if state {
                            "已开启轻触点击"
                        } else {
                            "已关闭轻触点击（仅按压生效）"
                        },
                    );
                }
                glib::Propagation::Proceed
            });
        }
        let _ = self.tp_tap_sw.set(tap_sw.clone());
        card.append(&make_row_w(
            "轻触点击",
            "轻点触摸板即可触发左键点击（双指轻点为右键）",
            &tap_sw,
        ));
        add_divider(&card);

        let dwt_sw = gtk::Switch::new();
        dwt_sw.set_active(json_bool(&s, "touchpadDisableWhileTyping", true));
        {
            let st = self.clone();
            dwt_sw.connect_state_set(move |_sw, state| {
                if !st.syncing_controls.get() {
                    st.apply_touchpad_bool(
                        "touchpadDisableWhileTyping",
                        "disable_while_typing",
                        state,
                        if state {
                            "已开启打字时自动防误触"
                        } else {
                            "已关闭打字时禁用触摸板"
                        },
                    );
                }
                glib::Propagation::Proceed
            });
        }
        let _ = self.tp_dwt_sw.set(dwt_sw.clone());
        card.append(&make_row_w(
            "打字时禁用触摸板",
            "键盘输入期间自动忽略手掌误触",
            &dwt_sw,
        ));
        add_divider(&card);

        let cur_sens = json_f64(&s, "pointerSensitivity", 0.0).clamp(-1.0, 1.0);
        let sens_lbl = gtk::Label::new(Some(&format!("{cur_sens:+.2}")));
        sens_lbl.add_css_class("cs-mono");
        let _ = self.tp_sens_lbl.set(sens_lbl.clone());
        let sens_sc = gtk::Scale::with_range(gtk::Orientation::Horizontal, -1.0, 1.0, 0.05);
        sens_sc.set_value(cur_sens);
        sens_sc.set_size_request(190, -1);
        sens_sc.set_draw_value(false);
        {
            let st = self.clone();
            let lbl = sens_lbl.clone();
            sens_sc.connect_value_changed(move |sc| {
                if st.syncing_controls.get() {
                    return;
                }
                let v = (sc.value().clamp(-1.0, 1.0) * 100.0).round() / 100.0;
                lbl.set_text(&format!("{v:+.2}"));
                st.schedule_pointer_sensitivity_apply(v);
            });
        }
        let _ = self.tp_sens_scale.set(sens_sc.clone());
        let sens_ctrl = gtk::Box::new(gtk::Orientation::Horizontal, 10);
        sens_ctrl.append(&sens_sc);
        sens_ctrl.append(&sens_lbl);
        card.append(&make_row_w(
            "指针灵敏度",
            "调整指针移动速度（-1.00 最慢 · 0.00 默认 · +1.00 最快）",
            &sens_ctrl,
        ));
        box_.append(&card);

        let (status_bar, status_lbl) = make_status_bar("触摸板与指针参数修改后即时生效并保存");
        let _ = self.tp_status_bar.set(status_bar.clone());
        let _ = self.tp_status_lbl.set(status_lbl);
        box_.append(&status_bar);
        box_
    }

    fn query_live_touchpad_options_timeout(timeout_ms: u64) -> (bool, bool, bool, f64) {
        let s = read_settings();
        let natural_scroll = hypr_opt_bool(
            query_hypr_option_timeout("input:touchpad:natural_scroll", timeout_ms).as_ref(),
        )
        .unwrap_or_else(|| json_bool(&s, "touchpadNaturalScroll", true));
        let tap_to_click = hypr_opt_bool(
            query_hypr_option_timeout("input:touchpad:tap-to-click", timeout_ms).as_ref(),
        )
        .unwrap_or_else(|| json_bool(&s, "touchpadTapToClick", true));
        let disable_while_typing = hypr_opt_bool(
            query_hypr_option_timeout("input:touchpad:disable_while_typing", timeout_ms).as_ref(),
        )
        .unwrap_or_else(|| json_bool(&s, "touchpadDisableWhileTyping", true));
        let sensitivity =
            hypr_opt_f64(query_hypr_option_timeout("input:sensitivity", timeout_ms).as_ref())
                .unwrap_or_else(|| json_f64(&s, "pointerSensitivity", 0.0))
                .clamp(-1.0, 1.0);
        let sensitivity = (sensitivity * 100.0).round() / 100.0;
        let sensitivity = if sensitivity == 0.0 {
            0.0
        } else {
            sensitivity
        };
        (natural_scroll, tap_to_click, disable_while_typing, sensitivity)
    }

    fn query_live_touchpad_options() -> (bool, bool, bool, f64) {
        Self::query_live_touchpad_options_timeout(2500)
    }

    fn merge_live_touchpad_into_untouched(&self, nat: bool, tap: bool, dwt: bool, sens: f64) {
        let sens = (sens.clamp(-1.0, 1.0) * 100.0).round() / 100.0;
        let sens = if sens == 0.0 { 0.0 } else { sens };
        let nat_dirty = self.tp_nat_dirty.get();
        let tap_dirty = self.tp_tap_dirty.get();
        let dwt_dirty = self.tp_dwt_dirty.get();
        let sens_dirty = self.tp_sens_dirty.get();

        let prev = self.syncing_controls.replace(true);
        if !nat_dirty {
            if let Some(sw) = self.tp_nat_scroll_sw.get() {
                sw.set_active(nat);
            }
        }
        if !tap_dirty {
            if let Some(sw) = self.tp_tap_sw.get() {
                sw.set_active(tap);
            }
        }
        if !dwt_dirty {
            if let Some(sw) = self.tp_dwt_sw.get() {
                sw.set_active(dwt);
            }
        }
        if !sens_dirty {
            if let Some(sc) = self.tp_sens_scale.get() {
                sc.set_value(sens);
            }
            if let Some(lbl) = self.tp_sens_lbl.get() {
                lbl.set_text(&format!("{sens:+.2}"));
            }
        }
        self.syncing_controls.set(prev);

        if let Some(obj) = self.settings.borrow_mut().as_object_mut() {
            if !nat_dirty {
                obj.insert("touchpadNaturalScroll".to_string(), Value::Bool(nat));
            }
            if !tap_dirty {
                obj.insert("touchpadTapToClick".to_string(), Value::Bool(tap));
            }
            if !dwt_dirty {
                obj.insert("touchpadDisableWhileTyping".to_string(), Value::Bool(dwt));
            }
            if !sens_dirty {
                obj.insert("pointerSensitivity".to_string(), json!(sens));
            }
        }
    }

    fn clear_touchpad_dirty(&self) {
        self.tp_nat_dirty.set(false);
        self.tp_tap_dirty.set(false);
        self.tp_dwt_dirty.set(false);
        self.tp_sens_dirty.set(false);
    }

    fn push_all_touchpad_prefs(
        &self,
        nat_scroll: bool,
        tap: bool,
        dwt: bool,
        sens: f64,
    ) {
        let sens = (sens.clamp(-1.0, 1.0) * 100.0).round() / 100.0;
        let sens = if sens == 0.0 { 0.0 } else { sens };
        if let Some(obj) = self.settings.borrow_mut().as_object_mut() {
            obj.insert("touchpadNaturalScroll".to_string(), Value::Bool(nat_scroll));
            obj.insert("touchpadTapToClick".to_string(), Value::Bool(tap));
            obj.insert("touchpadDisableWhileTyping".to_string(), Value::Bool(dwt));
            obj.insert("pointerSensitivity".to_string(), json!(sens));
            obj.insert("hasCustomTouchpad".to_string(), Value::Bool(true));
        }
        push_touchpad_prefs_batch(nat_scroll, tap, dwt, sens);
    }

    fn current_touchpad_values(
        &self,
        override_key: Option<(&str, bool)>,
        override_sens: Option<f64>,
    ) -> (bool, bool, bool, f64) {
        let s = self.settings.borrow();
        let mut nat = self
            .tp_nat_scroll_sw
            .get()
            .map(|sw| sw.is_active())
            .unwrap_or_else(|| json_bool(&s, "touchpadNaturalScroll", true));
        let mut tap = self
            .tp_tap_sw
            .get()
            .map(|sw| sw.is_active())
            .unwrap_or_else(|| json_bool(&s, "touchpadTapToClick", true));
        let mut dwt = self
            .tp_dwt_sw
            .get()
            .map(|sw| sw.is_active())
            .unwrap_or_else(|| json_bool(&s, "touchpadDisableWhileTyping", true));
        let sens = override_sens.unwrap_or_else(|| {
            self.tp_sens_scale
                .get()
                .map(|sc| sc.value())
                .unwrap_or_else(|| json_f64(&s, "pointerSensitivity", 0.0))
        });
        if let Some((key, val)) = override_key {
            match key {
                "touchpadNaturalScroll" => nat = val,
                "touchpadTapToClick" => tap = val,
                "touchpadDisableWhileTyping" => dwt = val,
                _ => {}
            }
        }
        let sens = (sens.clamp(-1.0, 1.0) * 100.0).round() / 100.0;
        let sens = if sens == 0.0 { 0.0 } else { sens };
        (nat, tap, dwt, sens)
    }

    fn spawn_close_sensitivity_eval(val: f64) {
        let (tx, rx) = std::sync::mpsc::channel();
        std::thread::spawn(move || {
            let arg = format!("hl.config({{input={{sensitivity={val:.2}}}}})");
            let res = run_cmd_timeout(&["hyprctl", "eval", &arg], 700, None);
            if !res.success() {
                eprintln!(
                    "clarity-settings: close flush pointer sensitivity failed: {}",
                    summarize_cmd_err(&res, "hyprctl eval failed")
                );
            }
            let _ = tx.send(());
        });
        if rx.recv_timeout(Duration::from_millis(800)).is_err() {
            eprintln!("clarity-settings: close flush pointer sensitivity timed out after 800ms");
        }
    }

    pub(crate) fn flush_touchpad_on_close(self: &Rc<Self>, had_sens_timer: bool) {
        if self.tp_initialized.get() {
            let (nat, tap, dwt, val) = self.current_touchpad_values(None, None);
            self.clear_touchpad_dirty();
            self.push_all_touchpad_prefs(nat, tap, dwt, val);
            if had_sens_timer {
                Self::spawn_close_sensitivity_eval(val);
            }
            return;
        }
        let nat_dirty = self.tp_nat_dirty.get();
        let tap_dirty = self.tp_tap_dirty.get();
        let dwt_dirty = self.tp_dwt_dirty.get();
        let sens_dirty = self.tp_sens_dirty.get();
        let (cur_nat, cur_tap, cur_dwt, cur_sens) = self.current_touchpad_values(None, None);
        self.clear_touchpad_dirty();
        if nat_dirty && tap_dirty && dwt_dirty && sens_dirty {
            push_touchpad_prefs_batch(cur_nat, cur_tap, cur_dwt, cur_sens);
            if had_sens_timer {
                Self::spawn_close_sensitivity_eval(cur_sens);
            }
            return;
        }
        let (tx, rx) = std::sync::mpsc::channel();
        std::thread::spawn(move || {
            let deadline = std::time::Instant::now() + Duration::from_millis(700);
            let s = read_settings();
            let remaining_query_ms = || -> Option<u64> {
                let rem = deadline.checked_duration_since(std::time::Instant::now())?;
                let ms = rem.as_millis() as u64;
                if ms == 0 {
                    None
                } else {
                    Some(ms.min(350))
                }
            };
            let nat = if nat_dirty {
                cur_nat
            } else {
                remaining_query_ms()
                    .and_then(|ms| {
                        hypr_opt_bool(
                            query_hypr_option_timeout("input:touchpad:natural_scroll", ms).as_ref(),
                        )
                    })
                    .unwrap_or_else(|| json_bool(&s, "touchpadNaturalScroll", true))
            };
            let tap = if tap_dirty {
                cur_tap
            } else {
                remaining_query_ms()
                    .and_then(|ms| {
                        hypr_opt_bool(
                            query_hypr_option_timeout("input:touchpad:tap-to-click", ms).as_ref(),
                        )
                    })
                    .unwrap_or_else(|| json_bool(&s, "touchpadTapToClick", true))
            };
            let dwt = if dwt_dirty {
                cur_dwt
            } else {
                remaining_query_ms()
                    .and_then(|ms| {
                        hypr_opt_bool(
                            query_hypr_option_timeout("input:touchpad:disable_while_typing", ms)
                                .as_ref(),
                        )
                    })
                    .unwrap_or_else(|| json_bool(&s, "touchpadDisableWhileTyping", true))
            };
            let sens = if sens_dirty {
                cur_sens
            } else {
                remaining_query_ms()
                    .and_then(|ms| {
                        hypr_opt_f64(query_hypr_option_timeout("input:sensitivity", ms).as_ref())
                    })
                    .unwrap_or_else(|| json_f64(&s, "pointerSensitivity", 0.0))
            };
            let sens = (sens.clamp(-1.0, 1.0) * 100.0).round() / 100.0;
            let sens = if sens == 0.0 { 0.0 } else { sens };
            push_touchpad_prefs_batch(nat, tap, dwt, sens);
            if had_sens_timer {
                let eval_timeout_ms = (deadline + Duration::from_millis(400))
                    .checked_duration_since(std::time::Instant::now())
                    .map(|d| (d.as_millis() as u64).min(400))
                    .unwrap_or(0);
                if eval_timeout_ms > 0 {
                    let arg = format!("hl.config({{input={{sensitivity={sens:.2}}}}})");
                    let res = run_cmd_timeout(&["hyprctl", "eval", &arg], eval_timeout_ms, None);
                    if !res.success() {
                        eprintln!(
                            "clarity-settings: close flush pointer sensitivity failed: {}",
                            summarize_cmd_err(&res, "hyprctl eval failed")
                        );
                    }
                } else {
                    eprintln!(
                        "clarity-settings: close flush pointer sensitivity skipped (budget exhausted)"
                    );
                }
            }
            let _ = tx.send(());
        });
        if rx.recv_timeout(Duration::from_millis(1200)).is_err() {
            eprintln!("clarity-settings: close flush for touchpad timed out after 1200ms");
        }
    }

    fn flush_pointer_sensitivity_apply(self: &Rc<Self>) {
        let seq = self.tp_gen.get().wrapping_add(1);
        self.tp_gen.set(seq);
        let initialized = self.tp_initialized.get();
        let (_, _, _, val) = self.current_touchpad_values(None, None);
        if initialized {
            self.clear_touchpad_dirty();
            let (nat, tap, dwt, sens) = self.current_touchpad_values(None, Some(val));
            self.push_all_touchpad_prefs(nat, tap, dwt, sens);
        }
        let st = self.clone();
        spawn_async(
            move || {
                let live = if initialized {
                    None
                } else {
                    Some(Self::query_live_touchpad_options())
                };
                let arg = format!("hl.config({{input={{sensitivity={val:.2}}}}})");
                let res = run_cmd_timeout(&["hyprctl", "eval", &arg], 2500, None);
                (live, res)
            },
            move |(live, res)| {
                if let Some((live_nat, live_tap, live_dwt, live_sens)) = live {
                    if !st.tp_initialized.get() {
                        st.merge_live_touchpad_into_untouched(
                            live_nat, live_tap, live_dwt, live_sens,
                        );
                        st.tp_initialized.set(true);
                    }
                    if st.tp_gen.get() == seq {
                        let (nat, tap, dwt, sens) = st.current_touchpad_values(None, None);
                        st.clear_touchpad_dirty();
                        st.push_all_touchpad_prefs(nat, tap, dwt, sens);
                    }
                }
                if st.tp_gen.get() == seq {
                    if let (Some(bar), Some(slbl)) =
                        (st.tp_status_bar.get(), st.tp_status_lbl.get())
                    {
                        if res.success() {
                            set_status_bar(
                                bar,
                                slbl,
                                "success",
                                &format!("已将指针灵敏度调整为 {val:+.2}"),
                            );
                        } else {
                            let err = summarize_cmd_err(&res, "无法实时应用指针灵敏度");
                            set_status_bar(
                                bar,
                                slbl,
                                "error",
                                &format!("已保存偏好，但 Hyprland 实时应用失败：{err}"),
                            );
                        }
                    }
                } else if !res.success() {
                    let err = summarize_cmd_err(&res, "无法实时应用指针灵敏度");
                    eprintln!(
                        "clarity-settings: superseded pointer sensitivity apply failed: {err}"
                    );
                }
            },
        );
    }

    fn schedule_pointer_sensitivity_apply(self: &Rc<Self>, val: f64) {
        self.tp_sens_dirty.set(true);
        self.tp_gen.set(self.tp_gen.get().wrapping_add(1));
        if let Some(obj) = self.settings.borrow_mut().as_object_mut() {
            obj.insert("pointerSensitivity".to_string(), json!(val));
        }
        if let Some(id) = self.tp_sens_timer.borrow_mut().take() {
            id.remove();
        }
        let st = self.clone();
        let sid = glib::timeout_add_local_once(Duration::from_millis(120), move || {
            *st.tp_sens_timer.borrow_mut() = None;
            st.flush_pointer_sensitivity_apply();
        });
        *self.tp_sens_timer.borrow_mut() = Some(sid);
    }

    fn apply_touchpad_bool(
        self: &Rc<Self>,
        pref_key: &str,
        lua_field: &str,
        state: bool,
        msg: &str,
    ) {
        match pref_key {
            "touchpadNaturalScroll" => self.tp_nat_dirty.set(true),
            "touchpadTapToClick" => self.tp_tap_dirty.set(true),
            "touchpadDisableWhileTyping" => self.tp_dwt_dirty.set(true),
            _ => {}
        }
        let seq = self.tp_gen.get().wrapping_add(1);
        self.tp_gen.set(seq);
        let initialized = self.tp_initialized.get();
        if let Some(obj) = self.settings.borrow_mut().as_object_mut() {
            obj.insert(pref_key.to_string(), Value::Bool(state));
        }
        if initialized {
            let (nat, tap, dwt, sens) = self.current_touchpad_values(Some((pref_key, state)), None);
            self.clear_touchpad_dirty();
            self.push_all_touchpad_prefs(nat, tap, dwt, sens);
        }
        let field = lua_field.to_string();
        let val_s = if state { "true" } else { "false" };
        let msg_ok = msg.to_string();
        let st = self.clone();
        spawn_async(
            move || {
                let live = if initialized {
                    None
                } else {
                    Some(Self::query_live_touchpad_options())
                };
                let arg = format!("hl.config({{input={{touchpad={{{field}={val_s}}}}}}})");
                let res = run_cmd_timeout(&["hyprctl", "eval", &arg], 2500, None);
                (live, res)
            },
            move |(live, res)| {
                if let Some((live_nat, live_tap, live_dwt, live_sens)) = live {
                    if !st.tp_initialized.get() {
                        st.merge_live_touchpad_into_untouched(
                            live_nat, live_tap, live_dwt, live_sens,
                        );
                        st.tp_initialized.set(true);
                    }
                    if st.tp_gen.get() == seq {
                        let (nat, tap, dwt, sens) = st.current_touchpad_values(None, None);
                        st.clear_touchpad_dirty();
                        st.push_all_touchpad_prefs(nat, tap, dwt, sens);
                    }
                }
                if st.tp_gen.get() == seq {
                    if let (Some(bar), Some(lbl)) =
                        (st.tp_status_bar.get(), st.tp_status_lbl.get())
                    {
                        if res.success() {
                            set_status_bar(bar, lbl, "success", &msg_ok);
                        } else {
                            let err = summarize_cmd_err(&res, "无法实时应用触摸板设置");
                            set_status_bar(
                                bar,
                                lbl,
                                "error",
                                &format!("已保存偏好，但 Hyprland 实时应用失败：{err}"),
                            );
                        }
                    }
                } else if !res.success() {
                    let err = summarize_cmd_err(&res, "无法实时应用触摸板设置");
                    eprintln!("clarity-settings: superseded touchpad bool apply failed: {err}");
                }
            },
        );
    }

    pub(crate) fn refresh_touchpad(self: &Rc<Self>) {
        let seq = self.tp_gen.get().wrapping_add(1);
        self.tp_gen.set(seq);
        let st = self.clone();
        spawn_async(
            move || {
                let mut enabled = true;
                if let Ok(text) = std::fs::read_to_string(touchpad_state()) {
                    if text.trim() == "off" {
                        enabled = false;
                    }
                }
                let (natural_scroll, tap_to_click, disable_while_typing, sensitivity) =
                    Self::query_live_touchpad_options();
                TouchpadRefresh {
                    enabled,
                    natural_scroll,
                    tap_to_click,
                    disable_while_typing,
                    sensitivity,
                }
            },
            move |tr| {
                if st.tp_gen.get() != seq {
                    return;
                }
                let prev = st.syncing_controls.replace(true);
                if let Some(sw) = st.tp_sw.get() {
                    sw.set_active(tr.enabled);
                }
                st.syncing_controls.set(prev);
                st.merge_live_touchpad_into_untouched(
                    tr.natural_scroll,
                    tr.tap_to_click,
                    tr.disable_while_typing,
                    tr.sensitivity,
                );
                st.tp_initialized.set(true);
            },
        );
    }

    // =========================================================================
    // Page 13: Fonts
    // =========================================================================
    pub(crate) fn build_fonts_page(self: &Rc<Self>) -> gtk::Box {
        let box_ = gtk::Box::new(gtk::Orientation::Vertical, 12);
        let card = make_card();

        let ui_dd = make_searchable_dropdown(&["正在读取系统字体…".to_string()], 260);
        {
            let st = self.clone();
            ui_dd.connect_selected_notify(move |dd| {
                if st.syncing_controls.get() {
                    return;
                }
                let idx = dd.selected() as usize;
                let Some(fam) = st.font_ui_list.borrow().get(idx).cloned() else {
                    return;
                };
                if fam.is_empty() || fam == *st.font_ui_cur.borrow() {
                    return;
                }
                st.apply_font_selection("uiFont", fam);
            });
        }
        let _ = self.font_ui_dd.set(ui_dd.clone());
        card.append(&make_row_w(
            "界面字体",
            "用于桌面外壳、设置面板与应用界面的主字体（支持搜索）",
            &ui_dd,
        ));
        add_divider(&card);

        let mono_dd = make_searchable_dropdown(&["正在读取等宽字体…".to_string()], 260);
        {
            let st = self.clone();
            mono_dd.connect_selected_notify(move |dd| {
                if st.syncing_controls.get() {
                    return;
                }
                let idx = dd.selected() as usize;
                let Some(fam) = st.font_mono_list.borrow().get(idx).cloned() else {
                    return;
                };
                if fam.is_empty() || fam == *st.font_mono_cur.borrow() {
                    return;
                }
                st.apply_font_selection("monoFont", fam);
            });
        }
        let _ = self.font_mono_dd.set(mono_dd.clone());
        card.append(&make_row_w(
            "等宽字体",
            "用于终端、代码、快捷键标签与数值显示",
            &mono_dd,
        ));
        add_divider(&card);

        let cjk_dd = make_searchable_dropdown(&["系统默认 (Fontconfig)".to_string()], 260);
        {
            let st = self.clone();
            cjk_dd.connect_selected_notify(move |dd| {
                if st.syncing_controls.get() {
                    return;
                }
                let idx = dd.selected() as usize;
                let Some(fam) = st.font_cjk_list.borrow().get(idx).cloned() else {
                    return;
                };
                if fam == *st.font_cjk_cur.borrow() {
                    return;
                }
                st.apply_font_selection("cjkFont", fam);
            });
        }
        let _ = self.font_cjk_dd.set(cjk_dd.clone());
        card.append(&make_row_w(
            "中文字体 (CJK 回退)",
            "选择中文 / CJK 字符渲染字体（写入 ~/.config/fontconfig/conf.d/65-clarity-fonts.conf）",
            &cjk_dd,
        ));
        box_.append(&card);

        box_.append(&make_section_label("字体效果预览"));
        let prev_card = make_card();
        let prev_wrap = gtk::Box::new(gtk::Orientation::Vertical, 6);
        prev_wrap.add_css_class("cs-row");
        let p_ui = gtk::Label::new(Some(
            "界面字体预览：清晰锐利的中英文混排 · Clarity Shell 0123456789",
        ));
        p_ui.set_xalign(0.0);
        p_ui.set_wrap(true);
        p_ui.add_css_class("cs-preview-ui");
        prev_wrap.append(&p_ui);
        let p_mono = gtk::Label::new(Some(
            "const clarity = { font: \"mono\", zh: \"等宽对齐 0O 1lI\" };",
        ));
        p_mono.set_xalign(0.0);
        p_mono.set_wrap(true);
        p_mono.add_css_class("cs-preview-mono");
        prev_wrap.append(&p_mono);
        prev_card.append(&prev_wrap);
        box_.append(&prev_card);

        let (status_bar, status_lbl) = make_status_bar("已从系统 fontconfig 动态加载已安装字体");
        let reset_btn = gtk::Button::with_label("恢复默认字体");
        reset_btn.add_css_class("cs-btn");
        {
            let st = self.clone();
            reset_btn.connect_clicked(move |_| st.reset_fonts());
        }
        status_bar.append(&reset_btn);
        let _ = self.font_status_bar.set(status_bar.clone());
        let _ = self.font_status_lbl.set(status_lbl);
        box_.append(&status_bar);
        box_
    }

    pub(crate) fn refresh_fonts(self: &Rc<Self>) {
        let seq = self.fonts_gen.get().wrapping_add(1);
        self.fonts_gen.set(seq);
        let st = self.clone();
        spawn_async(
            move || {
                let s = read_settings();
                let ui_font = {
                    let v = json_str(&s, "uiFont", "Inter");
                    if v.trim().is_empty() {
                        "Inter".to_string()
                    } else {
                        v
                    }
                };
                let mono_font = {
                    let v = json_str(&s, "monoFont", "JetBrains Mono");
                    if v.trim().is_empty() {
                        "JetBrains Mono".to_string()
                    } else {
                        v
                    }
                };
                let cjk_font = json_string_or_empty(&s, "cjkFont").trim().to_string();

                let r_all = run_cmd_timeout(&["fc-list", ":", "family"], 5000, None);
                let mut all_fonts = if r_all.success() {
                    parse_fc_list_families(&r_all.stdout)
                } else {
                    Vec::new()
                };
                if !all_fonts.iter().any(|f| f == &ui_font) {
                    all_fonts.insert(0, ui_font.clone());
                }

                let r_mono =
                    run_cmd_timeout(&["fc-list", ":spacing=100", "family"], 5000, None);
                let mut mono_fonts = if r_mono.success() {
                    parse_fc_list_families(&r_mono.stdout)
                } else {
                    Vec::new()
                };
                if mono_fonts.is_empty() {
                    mono_fonts = all_fonts.clone();
                }
                if !mono_fonts.iter().any(|f| f == &mono_font) {
                    mono_fonts.insert(0, mono_font.clone());
                }

                let r_cjk = run_cmd_timeout(&["fc-list", ":lang=zh", "family"], 5000, None);
                let mut cjk_fonts = if r_cjk.success() {
                    parse_fc_list_families(&r_cjk.stdout)
                } else {
                    Vec::new()
                };
                if !cjk_font.is_empty() && !cjk_fonts.iter().any(|f| f == &cjk_font) {
                    cjk_fonts.insert(0, cjk_font.clone());
                }

                FontsRefresh {
                    all_fonts,
                    mono_fonts,
                    cjk_fonts,
                    ui_font,
                    mono_font,
                    cjk_font,
                }
            },
            move |fr| {
                if st.fonts_gen.get() != seq {
                    return;
                }
                let prev = st.syncing_controls.replace(true);
                let ui_idx = fr
                    .all_fonts
                    .iter()
                    .position(|f| f == &fr.ui_font)
                    .or_else(|| {
                        fr.all_fonts
                            .iter()
                            .position(|f| f.eq_ignore_ascii_case(&fr.ui_font))
                    })
                    .unwrap_or(0);
                let active_ui = fr
                    .all_fonts
                    .get(ui_idx)
                    .cloned()
                    .unwrap_or_else(|| fr.ui_font.clone());
                *st.font_ui_list.borrow_mut() = fr.all_fonts.clone();
                *st.font_ui_cur.borrow_mut() = active_ui;
                if let Some(dd) = st.font_ui_dd.get() {
                    set_dropdown_items(dd, &fr.all_fonts, Some(ui_idx as u32));
                }

                let mono_idx = fr
                    .mono_fonts
                    .iter()
                    .position(|f| f == &fr.mono_font)
                    .or_else(|| {
                        fr.mono_fonts
                            .iter()
                            .position(|f| f.eq_ignore_ascii_case(&fr.mono_font))
                    })
                    .unwrap_or(0);
                let active_mono = fr
                    .mono_fonts
                    .get(mono_idx)
                    .cloned()
                    .unwrap_or_else(|| fr.mono_font.clone());
                *st.font_mono_list.borrow_mut() = fr.mono_fonts.clone();
                *st.font_mono_cur.borrow_mut() = active_mono;
                if let Some(dd) = st.font_mono_dd.get() {
                    set_dropdown_items(dd, &fr.mono_fonts, Some(mono_idx as u32));
                }

                // Index 0 in CJK dropdown is "" ("系统默认 (Fontconfig)")
                let mut cjk_values = vec![String::new()];
                let mut cjk_labels = vec!["系统默认 (Fontconfig)".to_string()];
                for f in fr.cjk_fonts {
                    cjk_values.push(f.clone());
                    cjk_labels.push(f);
                }
                let cjk_idx = cjk_values
                    .iter()
                    .position(|f| f == &fr.cjk_font)
                    .unwrap_or(0);
                *st.font_cjk_list.borrow_mut() = cjk_values;
                *st.font_cjk_cur.borrow_mut() = fr.cjk_font;
                if let Some(dd) = st.font_cjk_dd.get() {
                    set_dropdown_items(dd, &cjk_labels, Some(cjk_idx as u32));
                }

                st.syncing_controls.set(prev);
            },
        );
    }

    fn apply_font_selection(&self, key: &str, value: String) {
        self.fonts_gen.set(self.fonts_gen.get().wrapping_add(1));
        match key {
            "uiFont" => *self.font_ui_cur.borrow_mut() = value.clone(),
            "monoFont" => *self.font_mono_cur.borrow_mut() = value.clone(),
            "cjkFont" => *self.font_cjk_cur.borrow_mut() = value.clone(),
            _ => {}
        }
        if let Some(obj) = self.settings.borrow_mut().as_object_mut() {
            obj.insert(key.to_string(), Value::String(value.clone()));
        }
        self.reload_css();
        push_shell_pref(key, Value::String(value.clone()));

        let ui = self.font_ui_cur.borrow().clone();
        let mono = self.font_mono_cur.borrow().clone();
        let cjk = self.font_cjk_cur.borrow().clone();
        let should_sync_fc = key == "cjkFont" || !cjk.is_empty();
        if should_sync_fc {
            let fc_res = write_cjk_fontconfig(&ui, &mono, &cjk);
            if let (Some(bar), Some(lbl)) =
                (self.font_status_bar.get(), self.font_status_lbl.get())
            {
                match fc_res {
                    Ok(Some(bak)) => {
                        set_status_bar(
                            bar,
                            lbl,
                            "success",
                            &format!(
                                "已应用字体：{cjk}；原 fontconfig 非 Clarity 管理，已备份至 {}",
                                bak.display()
                            ),
                        );
                    }
                    Ok(None) => {
                        let shown = if cjk.is_empty() {
                            "已恢复系统默认 CJK 字体配置".to_string()
                        } else {
                            format!("已应用字体并更新 fontconfig：{cjk}")
                        };
                        set_status_bar(bar, lbl, "success", &shown);
                    }
                    Err(err) => {
                        set_status_bar(
                            bar,
                            lbl,
                            "error",
                            &format!("界面字体已应用，但写入 fontconfig 失败：{err}"),
                        );
                    }
                }
            }
        } else if let (Some(bar), Some(lbl)) =
            (self.font_status_bar.get(), self.font_status_lbl.get())
        {
            let kind_lbl = if key == "monoFont" { "等宽字体" } else { "界面字体" };
            set_status_bar(
                bar,
                lbl,
                "success",
                &format!("已将{kind_lbl}切换为 {value} 并实时生效"),
            );
        }
    }

    pub(crate) fn sync_font_dropdown_value(
        dd: &gtk::DropDown,
        list_cell: &std::cell::RefCell<Vec<String>>,
        target: &str,
        empty_label: Option<&str>,
    ) {
        let mut list = list_cell.borrow_mut();
        if let Some(pos) = list.iter().position(|f| f == target) {
            dd.set_selected(pos as u32);
            return;
        }
        list.insert(0, target.to_string());
        let labels: Vec<String> = list
            .iter()
            .map(|f| {
                if f.is_empty() {
                    empty_label.unwrap_or("系统默认 (Fontconfig)").to_string()
                } else {
                    f.clone()
                }
            })
            .collect();
        set_dropdown_items(dd, &labels, Some(0));
    }

    fn reset_fonts(self: &Rc<Self>) {
        self.fonts_gen.set(self.fonts_gen.get().wrapping_add(1));
        if let Some(obj) = self.settings.borrow_mut().as_object_mut() {
            obj.insert("uiFont".to_string(), Value::String("Inter".to_string()));
            obj.insert(
                "monoFont".to_string(),
                Value::String("JetBrains Mono".to_string()),
            );
            obj.insert("cjkFont".to_string(), Value::String(String::new()));
        }
        *self.font_ui_cur.borrow_mut() = "Inter".to_string();
        *self.font_mono_cur.borrow_mut() = "JetBrains Mono".to_string();
        *self.font_cjk_cur.borrow_mut() = String::new();
        let fc_res = write_cjk_fontconfig("Inter", "JetBrains Mono", "");
        push_shell_pref("uiFont", Value::String("Inter".to_string()));
        push_shell_pref("monoFont", Value::String("JetBrains Mono".to_string()));
        push_shell_pref("cjkFont", Value::String(String::new()));
        self.reload_css();

        let prev = self.syncing_controls.replace(true);
        if let Some(dd) = self.font_ui_dd.get() {
            Self::sync_font_dropdown_value(dd, &self.font_ui_list, "Inter", None);
        }
        if let Some(dd) = self.font_mono_dd.get() {
            Self::sync_font_dropdown_value(dd, &self.font_mono_list, "JetBrains Mono", None);
        }
        if let Some(dd) = self.font_cjk_dd.get() {
            Self::sync_font_dropdown_value(
                dd,
                &self.font_cjk_list,
                "",
                Some("系统默认 (Fontconfig)"),
            );
        }
        self.syncing_controls.set(prev);

        if let (Some(bar), Some(lbl)) = (self.font_status_bar.get(), self.font_status_lbl.get()) {
            match fc_res {
                Ok(_) => set_status_bar(bar, lbl, "success", "已恢复默认字体设置"),
                Err(err) => set_status_bar(
                    bar,
                    lbl,
                    "error",
                    &format!("已恢复默认字体，但清除 fontconfig 失败：{err}"),
                ),
            }
        }
    }

    // =========================================================================
    // Page 14: Language & Region
    // =========================================================================
    pub(crate) fn build_language_page(self: &Rc<Self>) -> gtk::Box {
        let box_ = gtk::Box::new(gtk::Orientation::Vertical, 12);
        let s = read_settings();
        let card = make_card();

        let init_lang = read_user_locale_env()
            .or_else(|| std::env::var("LANG").ok())
            .unwrap_or_else(|| "en_US.UTF-8".to_string());
        let lang_dd = make_searchable_dropdown(&[locale_display_label(&init_lang)], 280);
        {
            let st = self.clone();
            lang_dd.connect_selected_notify(move |dd| {
                if st.syncing_controls.get() || st.lang_busy.get() {
                    return;
                }
                let idx = dd.selected() as usize;
                let Some(code) = st.lang_codes.borrow().get(idx).cloned() else {
                    return;
                };
                if code.is_empty() || code == *st.lang_current.borrow() {
                    return;
                }
                st.apply_system_locale(code);
            });
        }
        let _ = self.lang_dd.set(lang_dd.clone());
        card.append(&make_row_w(
            "系统语言",
            "管理系统与会话区域语言（通过 localectl 与用户会话环境生效）",
            &lang_dd,
        ));
        add_divider(&card);

        let tz_dd = make_searchable_dropdown(&["读取中…".to_string()], 280);
        {
            let st = self.clone();
            tz_dd.connect_selected_notify(move |dd| {
                if st.syncing_controls.get() || st.lang_busy.get() {
                    return;
                }
                let idx = dd.selected() as usize;
                let Some(tz) = st.tz_names.borrow().get(idx).cloned() else {
                    return;
                };
                if tz.is_empty() || tz == *st.tz_current.borrow() {
                    return;
                }
                st.apply_system_timezone(tz);
            });
        }
        let _ = self.tz_dd.set(tz_dd.clone());
        card.append(&make_row_w(
            "时区",
            "由 systemd-timedated 管理（下拉框支持搜索城市或区域）",
            &tz_dd,
        ));
        add_divider(&card);

        let ntp_sw = gtk::Switch::new();
        {
            let st = self.clone();
            ntp_sw.connect_state_set(move |_sw, state| {
                if !st.syncing_controls.get() {
                    if st.lang_busy.get() {
                        return glib::Propagation::Stop;
                    }
                    st.apply_system_ntp(state);
                }
                glib::Propagation::Proceed
            });
        }
        let _ = self.ntp_sw.set(ntp_sw.clone());
        card.append(&make_row_w(
            "自动同步网络时间 (NTP)",
            "通过 systemd-timedated 自动校准系统日期与时间",
            &ntp_sw,
        ));
        add_divider(&card);

        let sw24 = gtk::Switch::new();
        sw24.set_active(json_bool(&s, "use24h", true));
        {
            let st = self.clone();
            sw24.connect_state_set(move |_sw, state| {
                if !st.syncing_controls.get() {
                    if let Some(obj) = st.settings.borrow_mut().as_object_mut() {
                        obj.insert("use24h".to_string(), Value::Bool(state));
                    }
                    push_shell_pref("use24h", Value::Bool(state));
                    if let (Some(bar), Some(lbl)) =
                        (st.lang_status_bar.get(), st.lang_status_lbl.get())
                    {
                        set_status_bar(
                            bar,
                            lbl,
                            "success",
                            if state {
                                "已切换为 24 小时制时钟"
                            } else {
                                "已切换为 12 小时制时钟"
                            },
                        );
                    }
                }
                glib::Propagation::Proceed
            });
        }
        let _ = self.use24h_sw.set(sw24.clone());
        card.append(&make_row_w(
            "24 小时制",
            "Dock 与锁屏时钟的显示格式",
            &sw24,
        ));
        box_.append(&card);

        let (status_bar, status_lbl) = make_status_bar(
            "切换系统语言、时区或 NTP 时可能会弹出管理员授权窗口",
        );
        let ref_btn = gtk::Button::with_label("刷新");
        ref_btn.add_css_class("cs-btn");
        {
            let st = self.clone();
            ref_btn.connect_clicked(move |_| st.refresh_language());
        }
        status_bar.append(&ref_btn);
        let _ = self.lang_status_bar.set(status_bar.clone());
        let _ = self.lang_status_lbl.set(status_lbl);
        box_.append(&status_bar);
        box_
    }

    fn set_lang_busy(&self, busy: bool) {
        self.lang_busy.set(busy);
        if let Some(dd) = self.lang_dd.get() {
            dd.set_sensitive(!busy);
        }
        if let Some(dd) = self.tz_dd.get() {
            dd.set_sensitive(!busy);
        }
        if let Some(sw) = self.ntp_sw.get() {
            sw.set_sensitive(!busy);
        }
    }

    pub(crate) fn refresh_language(self: &Rc<Self>) {
        if self.lang_busy.get() {
            return;
        }
        let seq = self.lang_gen.get().wrapping_add(1);
        self.lang_gen.set(seq);
        let st = self.clone();
        spawn_async(
            move || {
                let loc_status = run_cmd_timeout(&["localectl", "status"], 3000, None);
                let raw_locale = read_user_locale_env()
                    .or_else(|| {
                        if loc_status.success() {
                            parse_localectl_lang(&loc_status.stdout)
                        } else {
                            None
                        }
                    })
                    .or_else(|| std::env::var("LANG").ok())
                    .filter(|s| !s.trim().is_empty())
                    .unwrap_or_else(|| "en_US.UTF-8".to_string());
                let cur_locale = normalize_locale_name(&raw_locale).unwrap_or(raw_locale);

                let loc_list = run_cmd_timeout(&["localectl", "list-locales"], 4000, None);
                let loc_a = if loc_list.success() && !loc_list.stdout.trim().is_empty() {
                    String::new()
                } else {
                    let r = run_cmd_timeout(&["locale", "-a"], 4000, None);
                    if r.success() {
                        r.stdout
                    } else {
                        String::new()
                    }
                };
                let locales = parse_locales(
                    if loc_list.success() {
                        &loc_list.stdout
                    } else {
                        ""
                    },
                    &loc_a,
                    &cur_locale,
                );

                let tz_cur_res = run_cmd_timeout(
                    &["timedatectl", "show", "-p", "Timezone", "--value"],
                    3000,
                    None,
                );
                let cur_tz = if tz_cur_res.success() && !tz_cur_res.stdout.trim().is_empty() {
                    tz_cur_res.stdout.trim().to_string()
                } else {
                    current_timezone_fallback()
                };

                let tz_list_res = run_cmd_timeout(&["timedatectl", "list-timezones"], 4000, None);
                let timezones = if tz_list_res.success() && !tz_list_res.stdout.trim().is_empty() {
                    parse_timezones(&tz_list_res.stdout, &cur_tz)
                } else {
                    let mut list = scan_zoneinfo_fallback();
                    if !cur_tz.is_empty() && !list.iter().any(|t| t == &cur_tz) {
                        list.push(cur_tz.clone());
                        list.sort();
                    }
                    list
                };

                let ntp_res = run_cmd_timeout(
                    &["timedatectl", "show", "-p", "NTP", "--value"],
                    3000,
                    None,
                );
                let ntp_enabled = ntp_res.success()
                    && matches!(ntp_res.stdout.trim().to_lowercase().as_str(), "yes" | "true" | "1");

                let use24h = json_bool(&read_settings(), "use24h", true);

                LanguageRefresh {
                    locales,
                    cur_locale,
                    timezones,
                    cur_tz,
                    ntp_enabled,
                    use24h,
                }
            },
            move |lr| {
                if st.lang_busy.get() || st.lang_gen.get() != seq {
                    return;
                }
                let prev = st.syncing_controls.replace(true);
                let lang_labels: Vec<String> = lr
                    .locales
                    .iter()
                    .map(|c| locale_display_label(c))
                    .collect();
                let lang_idx = lr
                    .locales
                    .iter()
                    .position(|c| c == &lr.cur_locale)
                    .unwrap_or(0);
                let active_lang = lr
                    .locales
                    .get(lang_idx)
                    .cloned()
                    .unwrap_or_else(|| lr.cur_locale.clone());
                *st.lang_codes.borrow_mut() = lr.locales;
                *st.lang_current.borrow_mut() = active_lang;
                if let Some(dd) = st.lang_dd.get() {
                    set_dropdown_items(dd, &lang_labels, Some(lang_idx as u32));
                }

                let tz_idx = lr
                    .timezones
                    .iter()
                    .position(|t| t == &lr.cur_tz)
                    .unwrap_or(0);
                let active_tz = lr
                    .timezones
                    .get(tz_idx)
                    .cloned()
                    .unwrap_or_else(|| lr.cur_tz.clone());
                *st.tz_names.borrow_mut() = lr.timezones.clone();
                *st.tz_current.borrow_mut() = active_tz;
                if let Some(dd) = st.tz_dd.get() {
                    set_dropdown_items(dd, &lr.timezones, Some(tz_idx as u32));
                }

                if let Some(sw) = st.ntp_sw.get() {
                    sw.set_active(lr.ntp_enabled);
                }
                let use24h = st
                    .settings
                    .borrow()
                    .get("use24h")
                    .and_then(Value::as_bool)
                    .unwrap_or(lr.use24h);
                if let Some(sw) = st.use24h_sw.get() {
                    sw.set_active(use24h);
                }
                st.syncing_controls.set(prev);
            },
        );
    }

    fn apply_system_locale(self: &Rc<Self>, locale: String) {
        self.lang_gen.set(self.lang_gen.get().wrapping_add(1));
        self.set_lang_busy(true);
        if let (Some(bar), Some(lbl)) = (self.lang_status_bar.get(), self.lang_status_lbl.get()) {
            set_status_bar(
                bar,
                lbl,
                "info",
                &format!("正在将系统语言切换为 {locale}（如需授权请完成认证）…"),
            );
        }
        let st = self.clone();
        let target = locale.clone();
        spawn_async(
            move || {
                let has_localectl = which("localectl").is_some();
                let sys_res = if has_localectl {
                    let arg = format!("LANG={target}");
                    run_cmd_timeout(&["localectl", "set-locale", &arg], 60_000, None)
                } else {
                    CmdResult {
                        code: 0,
                        stdout: String::new(),
                        stderr: String::new(),
                        timed_out: false,
                    }
                };
                if !sys_res.success() {
                    return (false, summarize_cmd_err(&sys_res, "localectl 设置失败"), false);
                }
                let env_res = write_user_locale_env(&target);
                let lang_kv = format!("LANG={target}");
                if which("systemctl").is_some() {
                    let _ = run_cmd_timeout(
                        &["systemctl", "--user", "set-environment", &lang_kv],
                        4000,
                        None,
                    );
                }
                if which("dbus-update-activation-environment").is_some() {
                    let _ = run_cmd_timeout(
                        &["dbus-update-activation-environment", "--systemd", &lang_kv],
                        4000,
                        None,
                    );
                }
                match env_res {
                    Ok(()) => (true, String::new(), has_localectl),
                    Err(e) if !has_localectl => (
                        false,
                        format!("写入用户 environment.d 失败：{e}"),
                        false,
                    ),
                    Err(e) => (
                        true,
                        format!("系统语言已更新，但写入用户 environment.d 失败：{e}"),
                        has_localectl,
                    ),
                }
            },
            move |(ok, note, used_sys)| {
                st.set_lang_busy(false);
                if ok {
                    *st.lang_current.borrow_mut() = locale.clone();
                    if let (Some(bar), Some(lbl)) =
                        (st.lang_status_bar.get(), st.lang_status_lbl.get())
                    {
                        if !note.is_empty() {
                            set_status_bar(bar, lbl, "info", &note);
                        } else if used_sys {
                            set_status_bar(
                                bar,
                                lbl,
                                "success",
                                &format!(
                                    "已将系统语言设为 {locale}（新启动应用或重新登录后完全生效）"
                                ),
                            );
                        } else {
                            set_status_bar(
                                bar,
                                lbl,
                                "success",
                                &format!(
                                    "已更新用户会话语言为 {locale}（新启动应用或重新登录后生效）"
                                ),
                            );
                        }
                    }
                } else {
                    if let (Some(bar), Some(lbl)) =
                        (st.lang_status_bar.get(), st.lang_status_lbl.get())
                    {
                        set_status_bar(bar, lbl, "error", &format!("语言设置失败：{note}"));
                    }
                    let prev_loc = st.lang_current.borrow().clone();
                    if let Some(pos) = st.lang_codes.borrow().iter().position(|c| *c == prev_loc) {
                        let prev = st.syncing_controls.replace(true);
                        if let Some(dd) = st.lang_dd.get() {
                            dd.set_selected(pos as u32);
                        }
                        st.syncing_controls.set(prev);
                    }
                }
            },
        );
    }

    fn apply_system_timezone(self: &Rc<Self>, tz: String) {
        if !is_valid_timezone(&tz) {
            if let (Some(bar), Some(lbl)) =
                (self.lang_status_bar.get(), self.lang_status_lbl.get())
            {
                set_status_bar(bar, lbl, "error", "无效的时区名称");
            }
            let prev_tz = self.tz_current.borrow().clone();
            if let Some(pos) = self.tz_names.borrow().iter().position(|t| *t == prev_tz) {
                let prev = self.syncing_controls.replace(true);
                if let Some(dd) = self.tz_dd.get() {
                    dd.set_selected(pos as u32);
                }
                self.syncing_controls.set(prev);
            }
            return;
        }
        self.lang_gen.set(self.lang_gen.get().wrapping_add(1));
        self.set_lang_busy(true);
        if let (Some(bar), Some(lbl)) = (self.lang_status_bar.get(), self.lang_status_lbl.get()) {
            set_status_bar(
                bar,
                lbl,
                "info",
                &format!("正在将系统时区切换为 {tz}（如需授权请完成认证）…"),
            );
        }
        let st = self.clone();
        let target = tz.clone();
        spawn_async(
            move || run_cmd_timeout(&["timedatectl", "set-timezone", &target], 60_000, None),
            move |res| {
                st.set_lang_busy(false);
                if res.success() {
                    *st.tz_current.borrow_mut() = tz.clone();
                    if let (Some(bar), Some(lbl)) =
                        (st.lang_status_bar.get(), st.lang_status_lbl.get())
                    {
                        set_status_bar(
                            bar,
                            lbl,
                            "success",
                            &format!("已将系统时区切换为 {tz}"),
                        );
                    }
                } else {
                    let err = summarize_cmd_err(&res, "timedatectl 设置时区失败");
                    if let (Some(bar), Some(lbl)) =
                        (st.lang_status_bar.get(), st.lang_status_lbl.get())
                    {
                        set_status_bar(bar, lbl, "error", &format!("时区设置失败：{err}"));
                    }
                    let prev_tz = st.tz_current.borrow().clone();
                    if let Some(pos) = st.tz_names.borrow().iter().position(|t| *t == prev_tz) {
                        let prev = st.syncing_controls.replace(true);
                        if let Some(dd) = st.tz_dd.get() {
                            dd.set_selected(pos as u32);
                        }
                        st.syncing_controls.set(prev);
                    }
                }
            },
        );
    }

    fn apply_system_ntp(self: &Rc<Self>, enabled: bool) {
        self.lang_gen.set(self.lang_gen.get().wrapping_add(1));
        self.set_lang_busy(true);
        if let (Some(bar), Some(lbl)) = (self.lang_status_bar.get(), self.lang_status_lbl.get()) {
            set_status_bar(
                bar,
                lbl,
                "info",
                if enabled {
                    "正在开启自动网络时间同步（NTP）…"
                } else {
                    "正在关闭自动网络时间同步（NTP）…"
                },
            );
        }
        let st = self.clone();
        spawn_async(
            move || {
                run_cmd_timeout(
                    &[
                        "timedatectl",
                        "set-ntp",
                        if enabled { "true" } else { "false" },
                    ],
                    60_000,
                    None,
                )
            },
            move |res| {
                st.set_lang_busy(false);
                if res.success() {
                    if let (Some(bar), Some(lbl)) =
                        (st.lang_status_bar.get(), st.lang_status_lbl.get())
                    {
                        set_status_bar(
                            bar,
                            lbl,
                            "success",
                            if enabled {
                                "已开启自动同步网络时间 (NTP)"
                            } else {
                                "已关闭自动同步网络时间 (NTP)"
                            },
                        );
                    }
                } else {
                    let err = summarize_cmd_err(&res, "无法修改 NTP 状态");
                    if let (Some(bar), Some(lbl)) =
                        (st.lang_status_bar.get(), st.lang_status_lbl.get())
                    {
                        set_status_bar(bar, lbl, "error", &format!("NTP 设置失败：{err}"));
                    }
                    let prev = st.syncing_controls.replace(true);
                    if let Some(sw) = st.ntp_sw.get() {
                        sw.set_active(!enabled);
                    }
                    st.syncing_controls.set(prev);
                }
            },
        );
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parse_localectl_lang_handles_single_and_multiline_status() {
        let single = "System Locale: LANG=zh_CN.UTF-8\n    VC Keymap: us\n   X11 Layout: us\n";
        assert_eq!(
            parse_localectl_lang(single).as_deref(),
            Some("zh_CN.UTF-8")
        );

        let multi = "System Locale: LC_TIME=C.UTF-8\n               LANG=ja_JP.UTF-8\n    VC Keymap: jp\n";
        assert_eq!(
            parse_localectl_lang(multi).as_deref(),
            Some("ja_JP.UTF-8")
        );

        assert_eq!(parse_localectl_lang("VC Keymap: us\n"), None);
    }

    #[test]
    fn parse_locales_normalizes_utf8_and_preserves_current() {
        let locs = parse_locales("en_US.UTF-8\nzh_CN.UTF-8\n", "", "zh_CN.utf8");
        assert_eq!(locs, vec!["en_US.UTF-8", "zh_CN.UTF-8"]);

        let from_locale_a = parse_locales("", "C\nPOSIX\nen_GB.utf8\nzh_TW.utf8\n", "en_US.UTF-8");
        assert_eq!(
            from_locale_a,
            vec!["en_GB.UTF-8", "en_US.UTF-8", "zh_TW.UTF-8"]
        );

        assert!(locale_display_label("zh_CN.UTF-8").contains("简体中文"));
        assert_eq!(locale_display_label("xx_YY.UTF-8"), "xx_YY.UTF-8");
    }

    #[test]
    fn parse_timezones_deduplicates_and_includes_current() {
        let tzs = parse_timezones("Asia/Shanghai\nAmerica/New_York\nAsia/Shanghai\n", "UTC");
        assert_eq!(tzs, vec!["America/New_York", "Asia/Shanghai", "UTC"]);
    }

    #[test]
    fn parse_power_profiles_orders_available_hardware_profiles() {
        let sample = "\
* performance:
    CpuDriver:\tamd_pstate
    PlatformDriver:\tplatform_profile

  balanced:
    CpuDriver:\tamd_pstate

  power-saver:
    CpuDriver:\tamd_pstate
";
        assert_eq!(
            parse_power_profiles(sample),
            vec!["power-saver", "balanced", "performance"]
        );

        let two_only = "  balanced:\n    CpuDriver: intel\n* power-saver:\n    CpuDriver: intel\n";
        assert_eq!(parse_power_profiles(two_only), vec!["power-saver", "balanced"]);
        assert_eq!(power_profile_label("balanced"), "平衡");
        assert_eq!(power_profile_label("custom-mode"), "custom-mode");
    }

    #[test]
    fn parse_fc_list_families_splits_dedups_and_unescapes() {
        let sample = "\
JetBrains Mono,JetBrains Mono Medium
Inter
Noto Sans CJK SC
Fusion Pixel 12px Prop zh\\-Hans
inter
";
        let fams = parse_fc_list_families(sample);
        assert_eq!(
            fams,
            vec![
                "Fusion Pixel 12px Prop zh-Hans",
                "Inter",
                "JetBrains Mono",
                "JetBrains Mono Medium",
                "Noto Sans CJK SC",
            ]
        );
    }

    #[test]
    fn parse_x11_layouts_and_monitor_modes() {
        let lays = parse_x11_layouts("de\nus\ncn\n", "us");
        assert_eq!(lays, vec!["cn", "de", "us"]);
        assert!(kb_layout_display_label("us").contains("美式英语"));

        assert_eq!(
            parse_monitor_mode_spec("1920x1080@60.00Hz"),
            Some(("1920x1080@60.00".to_string(), "1920×1080 @ 60.00 Hz".to_string()))
        );
        assert_eq!(
            parse_monitor_mode_spec("2560x1440@143.99Hz"),
            Some(("2560x1440@143.99".to_string(), "2560×1440 @ 143.99 Hz".to_string()))
        );
        assert_eq!(parse_monitor_mode_spec("invalid"), None);
    }

    #[test]
    fn summarize_cmd_err_classifies_polkit_and_timeout() {
        let to = CmdResult {
            code: 124,
            stdout: String::new(),
            stderr: "timeout".to_string(),
            timed_out: true,
        };
        assert!(summarize_cmd_err(&to, "fallback").contains("超时"));

        let denied = CmdResult {
            code: 1,
            stdout: String::new(),
            stderr: "Failed to set timezone: Interactive authentication required.\n".to_string(),
            timed_out: false,
        };
        assert!(summarize_cmd_err(&denied, "fallback").contains("权限认证"));
    }

    #[test]
    fn normalize_locale_name_handles_utf8_with_modifier() {
        assert_eq!(
            normalize_locale_name("sr_RS.utf8@latin").as_deref(),
            Some("sr_RS.UTF-8@latin")
        );
        assert_eq!(
            normalize_locale_name("ca_ES.UTF8@valencia").as_deref(),
            Some("ca_ES.UTF-8@valencia")
        );
        let locs = parse_locales("", "sr_RS.utf8@latin\nPOSIX\n", "sr_RS.utf8@latin");
        assert_eq!(locs, vec!["sr_RS.UTF-8@latin"]);
    }

    #[test]
    fn parse_timezones_and_power_profiles_reject_leading_dash_and_traversal() {
        let tzs = parse_timezones("-set-timezone\n../evil\nAsia/Tokyo\nBad\x07Tz\n", "--help");
        assert_eq!(tzs, vec!["Asia/Tokyo"]);
        assert!(!is_valid_timezone("-foo"));
        assert!(!is_valid_timezone("Asia/../UTC"));
        assert!(!is_valid_timezone("Asia/Tokyo\n"));
        assert!(is_valid_timezone("Asia/Shanghai"));

        let profs = parse_power_profiles("  -bad:\n  balanced:\n  --flag:\n  power-saver:\n");
        assert_eq!(profs, vec!["power-saver", "balanced"]);
        assert!(!is_valid_power_profile("-bad"));
        assert!(!is_valid_desktop_id("-bad.desktop"));
        assert!(!is_valid_desktop_id("a/b.desktop"));
        assert!(is_valid_desktop_id("io.clarity.Files.desktop"));
    }

    #[test]
    fn parse_x11_layouts_normalizes_comma_space() {
        assert_eq!(normalize_xkb_layouts("us, ru").as_deref(), Some("us,ru"));
        assert_eq!(
            normalize_xkb_layouts(" us , de , fr ").as_deref(),
            Some("us,de,fr")
        );
        assert_eq!(normalize_xkb_layouts("us;rm -rf"), None);
        let lays = parse_x11_layouts("us, ru\nde\n", "us, jp");
        assert!(lays.contains(&"us,ru".to_string()));
        assert!(lays.contains(&"us,jp".to_string()));
    }

    #[cfg(unix)]
    #[test]
    fn scan_zoneinfo_dir_handles_symlink_loops_and_caps_depth() {
        use std::os::unix::fs::symlink;
        let root = std::env::temp_dir().join(format!("clarity-zoneinfo-test-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&root);
        let deep = root.join("A/B/C/D/E/F");
        std::fs::create_dir_all(&deep).expect("create nested dirs");
        std::fs::write(root.join("A/Zone1"), b"tz").expect("write Zone1");
        std::fs::write(deep.join("TooDeep"), b"tz").expect("write TooDeep");
        // Create symlink loop pointing back to root and parent dir.
        let _ = symlink(&root, root.join("A/loop"));
        let _ = symlink(&root.join("A"), root.join("A/B/self_loop"));
        // Valid symlink to leaf file.
        let _ = symlink(root.join("A/Zone1"), root.join("A/AliasZone"));

        let list = scan_zoneinfo_dir(&root, 4);
        assert!(list.contains(&"A/Zone1".to_string()));
        assert!(list.contains(&"A/AliasZone".to_string()));
        assert!(list.contains(&"UTC".to_string()));
        assert!(!list.iter().any(|z| z.ends_with("TooDeep")));

        let _ = std::fs::remove_dir_all(&root);
    }
}
