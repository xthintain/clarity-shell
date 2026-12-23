//! Main network connection manager window with live theme sync, grouped
//! sidebar, hero card, five editor tabs and async nmcli actions.

use std::cell::{Cell, RefCell};
use std::collections::{BTreeMap, HashMap};
use std::rc::{Rc, Weak};
use std::sync::atomic::{AtomicU64, Ordering};
use std::thread;
use std::time::Duration;

use clarity_common::adw;
use clarity_common::gdk;
use clarity_common::glib;
use clarity_common::gtk4 as gtk;
use clarity_common::pango;
use clarity_common::theme::{self, DirWatch, ThemeVariant};
use clarity_common::adw::prelude::*;

use crate::new_dialog;
use crate::nmcli::{
    self, ConnDetail, ConnSummary, DeviceSummary, IPV4_METHODS, IPV6_METHODS, METERED_MODES,
    WIFI_BANDS,
};

const TABS: [(&str, &str); 5] = [
    ("general", "常规"),
    ("ipv4", "IPv4"),
    ("ipv6", "IPv6"),
    ("specific", "介质 / 认证"),
    ("status", "实时状态"),
];

#[derive(Clone, Copy)]
struct AppPalette {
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
}

fn app_palette(variant: ThemeVariant) -> AppPalette {
    match variant {
        ThemeVariant::Dark => AppPalette {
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
        },
        ThemeVariant::Light => AppPalette {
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
        },
        ThemeVariant::Warm => AppPalette {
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
        },
    }
}

fn build_css(variant: ThemeVariant) -> String {
    let p = app_palette(variant);
    const TEMPLATE: &str = r#"
        window.clarity-net-win {
            background-color: __BG__;
            color: __TEXT__;
        }
        .cn-header {
            background-color: __BAR_BG__;
            border-bottom: 1px solid __BAR_BORDER__;
            padding: 8px 12px;
        }
        .cn-dot {
            min-width: 12px; min-height: 12px;
            padding: 0; margin: 0;
            border-radius: 999px;
            border: 1px solid rgba(0, 0, 0, 0.18);
        }
        .cn-dot-close { background-color: #ff5f57; }
        .cn-dot-min   { background-color: #febc2e; }
        .cn-dot-max   { background-color: #28c840; }
        .cn-title {
            font-weight: 600;
            font-size: 13px;
            color: __TEXT__;
        }
        .cn-sidebar {
            background-color: __SIDEBAR__;
        }
        .cn-paned > separator {
            background-color: __BAR_BORDER__;
            min-width: 1px;
        }
        .cn-section-hdr {
            font-size: 11px;
            font-weight: 700;
            color: __TEXT_MUTED__;
            padding: 10px 10px 4px 10px;
        }
        .cn-conn-row {
            background: transparent;
            border: 1px solid transparent;
            border-radius: 9px;
            padding: 7px 10px;
            margin: 1px 6px;
        }
        .cn-conn-row:hover {
            background-color: __HOVER__;
        }
        .cn-conn-row.selected {
            background-color: __SEL__;
            border-color: __SEL_BORDER__;
        }
        .cn-conn-name {
            font-size: 13px;
            font-weight: 500;
            color: __TEXT__;
        }
        .cn-conn-sub {
            font-size: 11px;
            color: __TEXT_MUTED__;
        }
        .cn-status-dot-on {
            background-color: __SUCCESS__;
            min-width: 8px; min-height: 8px;
            border-radius: 999px;
        }
        .cn-status-dot-off {
            background-color: __TEXT_MUTED__;
            opacity: 0.4;
            min-width: 8px; min-height: 8px;
            border-radius: 999px;
        }
        .cn-card {
            background-color: __SURFACE__;
            border: 1px solid __CARD_BORDER__;
            border-radius: 12px;
            padding: 14px 16px;
        }
        .cn-pill-on {
            background-color: __SUCCESS_SOFT__;
            color: __SUCCESS__;
            border-radius: 999px;
            padding: 2px 9px;
            font-size: 11px;
            font-weight: 600;
        }
        .cn-pill-off {
            background-color: __CARD_BG__;
            color: __TEXT_MUTED__;
            border-radius: 999px;
            padding: 2px 9px;
            font-size: 11px;
            font-weight: 600;
        }
        .cn-badge {
            background-color: __ACCENT_SOFT__;
            color: __ACCENT__;
            border-radius: 6px;
            padding: 2px 7px;
            font-size: 11px;
            font-weight: 600;
        }
        .cn-btn {
            background-color: __CARD_BG__;
            border: 1px solid __CARD_BORDER__;
            border-radius: 8px;
            padding: 5px 12px;
            color: __TEXT__;
            font-size: 12px;
        }
        .cn-btn:hover {
            background-color: __HOVER__;
        }
        .cn-btn.active {
            background-color: __ACCENT_SOFT__;
            border-color: __SEL_BORDER__;
            color: __ACCENT__;
        }
        .cn-btn-primary {
            background-color: __ACCENT__;
            border: 1px solid __ACCENT__;
            border-radius: 8px;
            padding: 5px 14px;
            color: #ffffff;
            font-weight: 600;
            font-size: 12px;
        }
        .cn-btn-danger {
            background-color: __DANGER_SOFT__;
            border: 1px solid __DANGER__;
            border-radius: 8px;
            padding: 5px 12px;
            color: __DANGER__;
            font-weight: 600;
            font-size: 12px;
        }
        .cn-tab-btn {
            background: transparent;
            border: 1px solid transparent;
            border-radius: 8px;
            padding: 5px 12px;
            color: __TEXT_SEC__;
            font-size: 12px;
            font-weight: 500;
        }
        .cn-tab-btn:hover {
            background-color: __HOVER__;
        }
        .cn-tab-btn.active {
            background-color: __ACCENT_SOFT__;
            border-color: __SEL_BORDER__;
            color: __ACCENT__;
            font-weight: 600;
        }
        .cn-field-label {
            font-size: 12px;
            color: __TEXT_SEC__;
        }
        .cn-muted {
            font-size: 11.5px;
            color: __TEXT_MUTED__;
        }
        .cn-mono {
            font-family: "JetBrains Mono", monospace;
            font-size: 12px;
            color: __TEXT__;
        }
        .cn-footer {
            background-color: __BAR_BG__;
            border-top: 1px solid __BAR_BORDER__;
            padding: 8px 14px;
        }
        .cn-error-text {
            color: __DANGER__;
            font-size: 12px;
        }
        .cn-ok-text {
            color: __SUCCESS__;
            font-size: 12px;
        }
        entry, passwordentry {
            background-color: __SURFACE_ALT__;
            color: __TEXT__;
            border: 1px solid __CARD_BORDER__;
            border-radius: 8px;
            min-height: 30px;
        }
        "#;
    TEMPLATE
        .replace("__BG__", p.bg)
        .replace("__SIDEBAR__", p.sidebar)
        .replace("__SURFACE_ALT__", p.surface_alt)
        .replace("__SURFACE__", p.surface)
        .replace("__BAR_BG__", p.bar_bg)
        .replace("__BAR_BORDER__", p.bar_border)
        .replace("__CARD_BG__", p.card_bg)
        .replace("__CARD_BORDER__", p.card_border)
        .replace("__HOVER__", p.hover)
        .replace("__SEL_BORDER__", p.sel_border)
        .replace("__SEL__", p.sel)
        .replace("__TEXT_MUTED__", p.text_muted)
        .replace("__TEXT_SEC__", p.text_sec)
        .replace("__TEXT__", p.text)
        .replace("__ACCENT_SOFT__", p.accent_soft)
        .replace("__ACCENT__", p.accent)
        .replace("__SUCCESS_SOFT__", p.success_soft)
        .replace("__SUCCESS__", p.success)
        .replace("__DANGER_SOFT__", p.danger_soft)
        .replace("__DANGER__", p.danger)
}

enum MainTask {
    Connections {
        generation: u64,
        conns: Vec<ConnSummary>,
        devices: Vec<DeviceSummary>,
    },
    Detail {
        generation: u64,
        summary: ConnSummary,
        detail: ConnDetail,
    },
    ActionDone {
        rc: i32,
        err: String,
        ok_msg: String,
    },
    DeleteDone {
        rc: i32,
        err: String,
        name: String,
    },
    SaveDone {
        rc: i32,
        err: String,
    },
}

thread_local! {
    static ACTIVE_STATE: RefCell<Option<Rc<WindowState>>> = RefCell::new(None);
}

static NEXT_GEN: AtomicU64 = AtomicU64::new(0);

fn next_gen() -> u64 {
    NEXT_GEN.fetch_add(1, Ordering::Relaxed) + 1
}

pub fn clear_active_state() {
    ACTIVE_STATE.with(|cell| {
        *cell.borrow_mut() = None;
    });
}

fn send_task(task: MainTask) {
    glib::idle_add_once(move || {
        let st = ACTIVE_STATE.with(|cell| cell.borrow().clone());
        if let Some(st) = st {
            handle_task(&st, task);
        }
    });
}

fn push_pair(mods: &mut Vec<String>, key: &str, value: &str) {
    mods.push(key.to_string());
    mods.push(value.to_string());
}

fn pget(map: &HashMap<String, String>, key: &str, default: &str) -> String {
    map.get(key).cloned().unwrap_or_else(|| default.to_string())
}

fn pget_yes(map: &HashMap<String, String>, key: &str, default: bool) -> bool {
    map.get(key).map(|v| v == "yes").unwrap_or(default)
}

fn first_nonempty<'a>(a: Option<&'a String>, b: Option<&'a String>) -> &'a str {
    if let Some(v) = a {
        if !v.is_empty() {
            return v;
        }
    }
    if let Some(v) = b {
        if !v.is_empty() {
            return v;
        }
    }
    ""
}

fn select_dropdown_key(dd: &gtk::DropDown, choices: &[(&str, &str)], key: &str) {
    for (i, (k, _label)) in choices.iter().enumerate() {
        if *k == key {
            dd.set_selected(i as u32);
            return;
        }
    }
    dd.set_selected(0);
}

fn make_entry(box_: &gtk::Box, label: &str, placeholder: &str) -> gtk::Entry {
    let row = gtk::Box::new(gtk::Orientation::Horizontal, 12);
    let lbl = gtk::Label::new(Some(label));
    lbl.set_width_chars(12);
    lbl.set_xalign(0.0);
    lbl.add_css_class("cn-field-label");
    row.append(&lbl);
    let entry = gtk::Entry::new();
    entry.set_placeholder_text(Some(placeholder));
    entry.set_hexpand(true);
    row.append(&entry);
    box_.append(&row);
    entry
}

fn make_password_entry(box_: &gtk::Box, label: &str, placeholder: &str) -> gtk::PasswordEntry {
    let row = gtk::Box::new(gtk::Orientation::Horizontal, 12);
    let lbl = gtk::Label::new(Some(label));
    lbl.set_width_chars(12);
    lbl.set_xalign(0.0);
    lbl.add_css_class("cn-field-label");
    row.append(&lbl);
    let entry = gtk::PasswordEntry::new();
    entry.set_show_peek_icon(true);
    entry.set_placeholder_text(Some(placeholder));
    entry.set_hexpand(true);
    row.append(&entry);
    box_.append(&row);
    entry
}

fn make_switch(box_: &gtk::Box, label: &str, subtitle: &str) -> gtk::Switch {
    let row = gtk::Box::new(gtk::Orientation::Horizontal, 12);
    let text_box = gtk::Box::new(gtk::Orientation::Vertical, 2);
    text_box.set_hexpand(true);
    let lbl = gtk::Label::new(Some(label));
    lbl.set_xalign(0.0);
    lbl.add_css_class("cn-field-label");
    text_box.append(&lbl);
    let sub = gtk::Label::new(Some(subtitle));
    sub.set_xalign(0.0);
    sub.add_css_class("cn-muted");
    text_box.append(&sub);
    row.append(&text_box);
    let sw = gtk::Switch::new();
    sw.set_valign(gtk::Align::Center);
    row.append(&sw);
    box_.append(&row);
    sw
}

fn make_dropdown(box_: &gtk::Box, label: &str, items: &[&str]) -> gtk::DropDown {
    let row = gtk::Box::new(gtk::Orientation::Horizontal, 12);
    let lbl = gtk::Label::new(Some(label));
    lbl.set_width_chars(12);
    lbl.set_xalign(0.0);
    lbl.add_css_class("cn-field-label");
    row.append(&lbl);
    let dd = gtk::DropDown::from_strings(items);
    dd.set_hexpand(true);
    row.append(&dd);
    box_.append(&row);
    dd
}

struct TabFields {
    tab_stack: gtk::Stack,
    f_name: gtk::Entry,
    f_iface: gtk::Entry,
    f_autoconnect: gtk::Switch,
    f_priority: gtk::Entry,
    f_metered: gtk::DropDown,
    f_v4_method: gtk::DropDown,
    f_v4_addr: gtk::Entry,
    f_v4_gw: gtk::Entry,
    f_v4_dns: gtk::Entry,
    f_v4_search: gtk::Entry,
    f_v4_ignore_dns: gtk::Switch,
    f_v6_method: gtk::DropDown,
    f_v6_addr: gtk::Entry,
    f_v6_gw: gtk::Entry,
    f_v6_dns: gtk::Entry,
    f_v6_ignore_dns: gtk::Switch,
    spec_eth: gtk::Box,
    spec_wifi: gtk::Box,
    spec_pppoe: gtk::Box,
    spec_other: gtk::Box,
    f_eth_mtu: gtk::Entry,
    f_eth_mac: gtk::Entry,
    f_wifi_ssid: gtk::Entry,
    f_wifi_psk: gtk::PasswordEntry,
    f_wifi_band: gtk::DropDown,
    f_wifi_hidden: gtk::Switch,
    f_pppoe_user: gtk::Entry,
    f_pppoe_pass: gtk::PasswordEntry,
    f_pppoe_parent: gtk::Entry,
    f_pppoe_svc: gtk::Entry,
    f_pppoe_mtu: gtk::Entry,
    status_card: gtk::Box,
}

fn build_tabs() -> TabFields {
    let tab_stack = gtk::Stack::new();
    tab_stack.set_transition_type(gtk::StackTransitionType::None);

    // ---- Tab 1: General ----
    let gen_card = gtk::Box::new(gtk::Orientation::Vertical, 12);
    gen_card.add_css_class("cn-card");
    let f_name = make_entry(&gen_card, "连接名称", "connection.id");
    let f_iface = make_entry(
        &gen_card,
        "绑定接口",
        "留空表示任意可用网卡（如 eno1 / wlp4s0）",
    );
    let f_autoconnect = make_switch(
        &gen_card,
        "自动连接",
        "启动或检测到链路时自动启用此连接",
    );
    let f_priority = make_entry(&gen_card, "连接优先级", "整数，越大越优先（默认 0）");
    let meter_labels: Vec<&str> = METERED_MODES.iter().map(|(_, l)| *l).collect();
    let f_metered = make_dropdown(&gen_card, "计费连接", &meter_labels);
    tab_stack.add_named(&gen_card, Some("general"));

    // ---- Tab 2: IPv4 ----
    let v4_card = gtk::Box::new(gtk::Orientation::Vertical, 12);
    v4_card.add_css_class("cn-card");
    let v4_labels: Vec<&str> = IPV4_METHODS.iter().map(|(_, l)| *l).collect();
    let f_v4_method = make_dropdown(&v4_card, "IPv4 方式", &v4_labels);
    let f_v4_addr = make_entry(
        &v4_card,
        "IPv4 地址",
        "CIDR 格式，例如 192.168.1.100/24（多个用逗号分隔）",
    );
    let f_v4_gw = make_entry(&v4_card, "默认网关", "例如 192.168.1.1");
    let f_v4_dns = make_entry(&v4_card, "DNS 服务器", "例如 223.5.5.5, 1.1.1.1");
    let f_v4_search = make_entry(&v4_card, "搜索域", "可选，例如 lan, corp.local");
    let f_v4_ignore_dns = make_switch(&v4_card, "忽略自动 DNS", "仅使用上方手动配置的 DNS 服务器");
    tab_stack.add_named(&v4_card, Some("ipv4"));

    // ---- Tab 3: IPv6 ----
    let v6_card = gtk::Box::new(gtk::Orientation::Vertical, 12);
    v6_card.add_css_class("cn-card");
    let v6_labels: Vec<&str> = IPV6_METHODS.iter().map(|(_, l)| *l).collect();
    let f_v6_method = make_dropdown(&v6_card, "IPv6 方式", &v6_labels);
    let f_v6_addr = make_entry(&v6_card, "IPv6 地址", "例如 2001:db8::10/64");
    let f_v6_gw = make_entry(&v6_card, "IPv6 网关", "可选");
    let f_v6_dns = make_entry(
        &v6_card,
        "IPv6 DNS",
        "例如 2400:3200::1, 2606:4700:4700::1111",
    );
    let f_v6_ignore_dns = make_switch(
        &v6_card,
        "忽略自动 DNS",
        "仅使用上方手动配置的 IPv6 DNS",
    );
    tab_stack.add_named(&v6_card, Some("ipv6"));

    // ---- Tab 4: Specific (Ethernet / Wi-Fi / PPPoE / Other) ----
    let spec_wrap = gtk::Box::new(gtk::Orientation::Vertical, 12);

    let spec_eth = gtk::Box::new(gtk::Orientation::Vertical, 12);
    spec_eth.add_css_class("cn-card");
    let f_eth_mtu = make_entry(&spec_eth, "MTU", "自动（留空或填 0；常规为 1500）");
    let f_eth_mac = make_entry(
        &spec_eth,
        "克隆 MAC 地址",
        "留空使用硬件默认 MAC（支持 preserve / random / permanent）",
    );
    spec_wrap.append(&spec_eth);

    let spec_wifi = gtk::Box::new(gtk::Orientation::Vertical, 12);
    spec_wifi.add_css_class("cn-card");
    let f_wifi_ssid = make_entry(&spec_wifi, "Wi-Fi SSID", "无线网络名称");
    let f_wifi_psk = make_password_entry(&spec_wifi, "安全密码", "WPA/WPA2/WPA3 预共享密钥");
    let band_labels: Vec<&str> = WIFI_BANDS.iter().map(|(_, l)| *l).collect();
    let f_wifi_band = make_dropdown(&spec_wifi, "频段偏好", &band_labels);
    let f_wifi_hidden = make_switch(&spec_wifi, "隐藏网络", "连接不广播 SSID 的无线网络");
    spec_wrap.append(&spec_wifi);

    let spec_pppoe = gtk::Box::new(gtk::Orientation::Vertical, 12);
    spec_pppoe.add_css_class("cn-card");
    let f_pppoe_user = make_entry(&spec_pppoe, "宽带账号", "PPPoE 用户名");
    let f_pppoe_pass = make_password_entry(&spec_pppoe, "宽带密码", "PPPoE 密码");
    let f_pppoe_parent = make_entry(&spec_pppoe, "父网卡接口", "例如 eno1");
    let f_pppoe_svc = make_entry(&spec_pppoe, "服务名", "留空自动协商");
    let f_pppoe_mtu = make_entry(&spec_pppoe, "PPP MTU", "推荐 1492（留空自动）");
    spec_wrap.append(&spec_pppoe);

    let spec_other = gtk::Box::new(gtk::Orientation::Vertical, 8);
    spec_other.add_css_class("cn-card");
    let spec_other_lbl = gtk::Label::new(Some(
        "该类型连接可在「常规 / IPv4 / IPv6」标签页中调整配置，或在「实时状态」查看运行详情。",
    ));
    spec_other_lbl.set_wrap(true);
    spec_other_lbl.set_xalign(0.0);
    spec_other_lbl.add_css_class("cn-muted");
    spec_other.append(&spec_other_lbl);
    spec_wrap.append(&spec_other);

    tab_stack.add_named(&spec_wrap, Some("specific"));

    // ---- Tab 5: Live Status ----
    let status_card = gtk::Box::new(gtk::Orientation::Vertical, 8);
    status_card.add_css_class("cn-card");
    tab_stack.add_named(&status_card, Some("status"));

    TabFields {
        tab_stack,
        f_name,
        f_iface,
        f_autoconnect,
        f_priority,
        f_metered,
        f_v4_method,
        f_v4_addr,
        f_v4_gw,
        f_v4_dns,
        f_v4_search,
        f_v4_ignore_dns,
        f_v6_method,
        f_v6_addr,
        f_v6_gw,
        f_v6_dns,
        f_v6_ignore_dns,
        spec_eth,
        spec_wifi,
        spec_pppoe,
        spec_other,
        f_eth_mtu,
        f_eth_mac,
        f_wifi_ssid,
        f_wifi_psk,
        f_wifi_band,
        f_wifi_hidden,
        f_pppoe_user,
        f_pppoe_pass,
        f_pppoe_parent,
        f_pppoe_svc,
        f_pppoe_mtu,
        status_card,
    }
}

pub struct WindowState {
    pub window: adw::ApplicationWindow,
    self_ref: RefCell<Weak<WindowState>>,
    css: gtk::CssProvider,
    theme_name: Cell<ThemeVariant>,
    settings_watch: RefCell<Option<DirWatch>>,

    connections: RefCell<Vec<ConnSummary>>,
    devices: RefCell<Vec<DeviceSummary>>,
    selected_uuid: RefCell<String>,
    selected_summary: RefCell<Option<ConnSummary>>,
    selected_detail: RefCell<Option<ConnDetail>>,
    show_virtual: Cell<bool>,
    search_text: RefCell<String>,
    delete_armed_uuid: RefCell<String>,
    delete_timer_id: RefCell<Option<glib::SourceId>>,
    status_timer_id: RefCell<Option<glib::SourceId>>,
    load_gen: Cell<u64>,
    detail_gen: Cell<u64>,

    search_entry: gtk::SearchEntry,
    virt_btn: gtk::ToggleButton,
    sidebar_box: gtk::Box,
    sb_del: gtk::Button,
    count_label: gtk::Label,
    right_stack: gtk::Stack,
    hero_icon: gtk::Image,
    hero_name: gtk::Label,
    hero_meta: gtk::Label,
    hero_status_pill: gtk::Label,
    toggle_conn_btn: gtk::Button,
    del_btn: gtk::Button,
    hero_quick_ip: gtk::Label,
    tab_buttons: BTreeMap<&'static str, gtk::Button>,
    tab_stack: gtk::Stack,
    status_label: gtk::Label,
    save_btn: gtk::Button,

    f_name: gtk::Entry,
    f_iface: gtk::Entry,
    f_autoconnect: gtk::Switch,
    f_priority: gtk::Entry,
    f_metered: gtk::DropDown,

    f_v4_method: gtk::DropDown,
    f_v4_addr: gtk::Entry,
    f_v4_gw: gtk::Entry,
    f_v4_dns: gtk::Entry,
    f_v4_search: gtk::Entry,
    f_v4_ignore_dns: gtk::Switch,

    f_v6_method: gtk::DropDown,
    f_v6_addr: gtk::Entry,
    f_v6_gw: gtk::Entry,
    f_v6_dns: gtk::Entry,
    f_v6_ignore_dns: gtk::Switch,

    spec_eth: gtk::Box,
    spec_wifi: gtk::Box,
    spec_pppoe: gtk::Box,
    spec_other: gtk::Box,
    f_eth_mtu: gtk::Entry,
    f_eth_mac: gtk::Entry,
    f_wifi_ssid: gtk::Entry,
    f_wifi_psk: gtk::PasswordEntry,
    f_wifi_band: gtk::DropDown,
    f_wifi_hidden: gtk::Switch,
    f_pppoe_user: gtk::Entry,
    f_pppoe_pass: gtk::PasswordEntry,
    f_pppoe_parent: gtk::Entry,
    f_pppoe_svc: gtk::Entry,
    f_pppoe_mtu: gtk::Entry,
    status_card: gtk::Box,
}

impl WindowState {
    pub fn new(app: &adw::Application, initial_uuid: String) -> Rc<Self> {
        let window = adw::ApplicationWindow::new(app);
        window.set_title(Some("网络连接"));
        window.set_decorated(false);
        window.set_default_size(940, 640);
        window.set_size_request(760, 500);
        window.add_css_class("clarity-net-win");

        let css = gtk::CssProvider::new();
        theme::apply_app_css(&css);

        let root = gtk::Box::new(gtk::Orientation::Vertical, 0);

        // ---- Top draggable CSD HeaderBar ----
        let handle = gtk::WindowHandle::new();
        let hbar = gtk::Box::new(gtk::Orientation::Horizontal, 10);
        hbar.add_css_class("cn-header");

        let lights = gtk::Box::new(gtk::Orientation::Horizontal, 7);
        lights.set_valign(gtk::Align::Center);

        let close_btn = gtk::Button::new();
        close_btn.add_css_class("cn-dot");
        close_btn.add_css_class("cn-dot-close");
        close_btn.set_tooltip_text(Some("关闭"));
        close_btn.set_focusable(false);
        {
            let weak_win = window.downgrade();
            close_btn.connect_clicked(move |_| {
                if let Some(win) = weak_win.upgrade() {
                    win.close();
                }
            });
        }
        lights.append(&close_btn);

        let min_btn = gtk::Button::new();
        min_btn.add_css_class("cn-dot");
        min_btn.add_css_class("cn-dot-min");
        min_btn.set_tooltip_text(Some("最小化"));
        min_btn.set_focusable(false);
        {
            let weak_win = window.downgrade();
            min_btn.connect_clicked(move |_| {
                if let Some(win) = weak_win.upgrade() {
                    win.minimize();
                }
            });
        }
        lights.append(&min_btn);

        let max_btn = gtk::Button::new();
        max_btn.add_css_class("cn-dot");
        max_btn.add_css_class("cn-dot-max");
        max_btn.set_tooltip_text(Some("最大化 / 还原"));
        max_btn.set_focusable(false);
        {
            let weak_win = window.downgrade();
            max_btn.connect_clicked(move |_| {
                if let Some(win) = weak_win.upgrade() {
                    if win.is_maximized() {
                        win.unmaximize();
                    } else {
                        win.maximize();
                    }
                }
            });
        }
        lights.append(&max_btn);
        hbar.append(&lights);

        let title = gtk::Label::new(Some("网络连接"));
        title.add_css_class("cn-title");
        title.set_margin_start(6);
        hbar.append(&title);

        let search_entry = gtk::SearchEntry::new();
        search_entry.set_placeholder_text(Some("过滤连接名或接口…"));
        search_entry.set_hexpand(true);
        search_entry.set_size_request(180, -1);
        hbar.append(&search_entry);

        let virt_btn = gtk::ToggleButton::with_label("显示网桥/虚拟");
        virt_btn.set_active(true);
        virt_btn.add_css_class("cn-btn");
        virt_btn.add_css_class("active");
        virt_btn.set_tooltip_text(Some(
            "显示或隐藏 docker0 / br-* / tun / lo 等虚拟接口",
        ));
        hbar.append(&virt_btn);

        let add_btn = gtk::Button::with_label("+ 新建");
        add_btn.add_css_class("cn-btn-primary");
        add_btn.set_tooltip_text(Some(
            "新建以太网、Wi-Fi、PPPoE、网桥或导入 VPN 连接",
        ));
        hbar.append(&add_btn);

        let ref_btn = gtk::Button::new();
        ref_btn.set_icon_name("view-refresh-symbolic");
        ref_btn.add_css_class("cn-btn");
        ref_btn.set_tooltip_text(Some("刷新连接列表 (F5)"));
        hbar.append(&ref_btn);

        let dbl = gtk::GestureClick::new();
        dbl.set_button(1);
        {
            let weak_win = window.downgrade();
            dbl.connect_pressed(move |_gesture, n_press, _x, _y| {
                if n_press == 2 {
                    if let Some(win) = weak_win.upgrade() {
                        if win.is_maximized() {
                            win.unmaximize();
                        } else {
                            win.maximize();
                        }
                    }
                }
            });
        }
        hbar.add_controller(dbl);

        handle.set_child(Some(&hbar));
        root.append(&handle);

        // ---- Main Paned Split ----
        let paned = gtk::Paned::new(gtk::Orientation::Horizontal);
        paned.add_css_class("cn-paned");
        paned.set_vexpand(true);
        paned.set_position(285);
        paned.set_shrink_start_child(false);
        paned.set_shrink_end_child(false);

        // Left sidebar
        let side_wrap = gtk::Box::new(gtk::Orientation::Vertical, 0);
        side_wrap.add_css_class("cn-sidebar");
        side_wrap.set_size_request(230, -1);

        let side_scroll = gtk::ScrolledWindow::new();
        side_scroll.set_vexpand(true);
        side_scroll.set_policy(gtk::PolicyType::Never, gtk::PolicyType::Automatic);
        let sidebar_box = gtk::Box::new(gtk::Orientation::Vertical, 2);
        sidebar_box.set_margin_bottom(10);
        side_scroll.set_child(Some(&sidebar_box));
        side_wrap.append(&side_scroll);

        let side_foot = gtk::Box::new(gtk::Orientation::Horizontal, 6);
        side_foot.add_css_class("cn-footer");
        let sb_add = gtk::Button::with_label("+");
        sb_add.add_css_class("cn-btn");
        sb_add.set_tooltip_text(Some("新建连接"));
        side_foot.append(&sb_add);

        let sb_del = gtk::Button::with_label("−");
        sb_del.add_css_class("cn-btn");
        sb_del.set_tooltip_text(Some("删除当前选中连接"));
        side_foot.append(&sb_del);

        let count_label = gtk::Label::new(Some(""));
        count_label.add_css_class("cn-muted");
        count_label.set_hexpand(true);
        count_label.set_halign(gtk::Align::End);
        side_foot.append(&count_label);
        side_wrap.append(&side_foot);

        paned.set_start_child(Some(&side_wrap));

        // Right inspector / editor pane
        let right_wrap = gtk::Box::new(gtk::Orientation::Vertical, 0);
        right_wrap.set_hexpand(true);
        right_wrap.set_vexpand(true);

        let right_stack = gtk::Stack::new();
        right_stack.set_vexpand(true);
        right_stack.set_hexpand(true);

        let empty_box = gtk::Box::new(gtk::Orientation::Vertical, 8);
        empty_box.set_valign(gtk::Align::Center);
        empty_box.set_halign(gtk::Align::Center);
        let empty_lbl = gtk::Label::new(Some("在左侧选择一个网络连接进行查看或编辑"));
        empty_lbl.add_css_class("cn-muted");
        empty_box.append(&empty_lbl);
        right_stack.add_named(&empty_box, Some("empty"));

        let editor_scroll = gtk::ScrolledWindow::new();
        editor_scroll.set_vexpand(true);
        editor_scroll.set_hexpand(true);
        editor_scroll.set_policy(gtk::PolicyType::Never, gtk::PolicyType::Automatic);

        let editor_body = gtk::Box::new(gtk::Orientation::Vertical, 14);
        editor_body.set_margin_top(16);
        editor_body.set_margin_bottom(16);
        editor_body.set_margin_start(18);
        editor_body.set_margin_end(18);

        // Top connection hero card
        let hero = gtk::Box::new(gtk::Orientation::Vertical, 10);
        hero.add_css_class("cn-card");

        let hero_top = gtk::Box::new(gtk::Orientation::Horizontal, 10);
        let hero_icon = gtk::Image::from_icon_name("network-wired-symbolic");
        hero_icon.set_pixel_size(28);
        hero_top.append(&hero_icon);

        let hero_titles = gtk::Box::new(gtk::Orientation::Vertical, 2);
        hero_titles.set_hexpand(true);
        let hero_name = gtk::Label::new(Some(""));
        hero_name.set_xalign(0.0);
        hero_name.add_css_class("cn-title");
        hero_name.set_ellipsize(pango::EllipsizeMode::End);
        hero_titles.append(&hero_name);

        let hero_meta = gtk::Label::new(Some(""));
        hero_meta.set_xalign(0.0);
        hero_meta.add_css_class("cn-muted");
        hero_meta.set_ellipsize(pango::EllipsizeMode::End);
        hero_titles.append(&hero_meta);
        hero_top.append(&hero_titles);

        let hero_status_pill = gtk::Label::new(Some("未连接"));
        hero_status_pill.set_valign(gtk::Align::Center);
        hero_status_pill.add_css_class("cn-pill-off");
        hero_top.append(&hero_status_pill);

        let toggle_conn_btn = gtk::Button::with_label("连接");
        toggle_conn_btn.add_css_class("cn-btn");
        toggle_conn_btn.set_valign(gtk::Align::Center);
        hero_top.append(&toggle_conn_btn);

        let del_btn = gtk::Button::with_label("删除");
        del_btn.add_css_class("cn-btn");
        del_btn.set_valign(gtk::Align::Center);
        hero_top.append(&del_btn);

        hero.append(&hero_top);

        let hero_quick_ip = gtk::Label::new(Some(""));
        hero_quick_ip.set_xalign(0.0);
        hero_quick_ip.set_selectable(true);
        hero_quick_ip.add_css_class("cn-mono");
        hero.append(&hero_quick_ip);
        editor_body.append(&hero);

        // Sub-tabs bar
        let tab_bar = gtk::Box::new(gtk::Orientation::Horizontal, 6);
        let mut tab_buttons: BTreeMap<&'static str, gtk::Button> = BTreeMap::new();
        for (key, label) in TABS {
            let tb = gtk::Button::with_label(label);
            tb.add_css_class("cn-tab-btn");
            tab_bar.append(&tb);
            tab_buttons.insert(key, tb);
        }
        editor_body.append(&tab_bar);

        let tabs = build_tabs();
        editor_body.append(&tabs.tab_stack);

        editor_scroll.set_child(Some(&editor_body));
        right_stack.add_named(&editor_scroll, Some("editor"));
        right_wrap.append(&right_stack);

        // Bottom action footer
        let foot = gtk::Box::new(gtk::Orientation::Horizontal, 10);
        foot.add_css_class("cn-footer");

        let status_label = gtk::Label::new(Some("就绪"));
        status_label.set_xalign(0.0);
        status_label.set_hexpand(true);
        status_label.set_ellipsize(pango::EllipsizeMode::End);
        status_label.add_css_class("cn-muted");
        foot.append(&status_label);

        let reset_btn = gtk::Button::with_label("重置");
        reset_btn.add_css_class("cn-btn");
        foot.append(&reset_btn);

        let save_btn = gtk::Button::with_label("保存并应用");
        save_btn.add_css_class("cn-btn-primary");
        foot.append(&save_btn);

        right_wrap.append(&foot);
        paned.set_end_child(Some(&right_wrap));
        root.append(&paned);

        window.set_content(Some(&root));

        let state = Rc::new(WindowState {
            window,
            self_ref: RefCell::new(Weak::new()),
            css,
            theme_name: Cell::new(ThemeVariant::Dark),
            settings_watch: RefCell::new(None),
            connections: RefCell::new(Vec::new()),
            devices: RefCell::new(Vec::new()),
            selected_uuid: RefCell::new(initial_uuid),
            selected_summary: RefCell::new(None),
            selected_detail: RefCell::new(None),
            show_virtual: Cell::new(true),
            search_text: RefCell::new(String::new()),
            delete_armed_uuid: RefCell::new(String::new()),
            delete_timer_id: RefCell::new(None),
            status_timer_id: RefCell::new(None),
            load_gen: Cell::new(0),
            detail_gen: Cell::new(0),
            search_entry,
            virt_btn,
            sidebar_box,
            sb_del,
            count_label,
            right_stack,
            hero_icon,
            hero_name,
            hero_meta,
            hero_status_pill,
            toggle_conn_btn,
            del_btn,
            hero_quick_ip,
            tab_buttons,
            tab_stack: tabs.tab_stack,
            status_label,
            save_btn,
            f_name: tabs.f_name,
            f_iface: tabs.f_iface,
            f_autoconnect: tabs.f_autoconnect,
            f_priority: tabs.f_priority,
            f_metered: tabs.f_metered,
            f_v4_method: tabs.f_v4_method,
            f_v4_addr: tabs.f_v4_addr,
            f_v4_gw: tabs.f_v4_gw,
            f_v4_dns: tabs.f_v4_dns,
            f_v4_search: tabs.f_v4_search,
            f_v4_ignore_dns: tabs.f_v4_ignore_dns,
            f_v6_method: tabs.f_v6_method,
            f_v6_addr: tabs.f_v6_addr,
            f_v6_gw: tabs.f_v6_gw,
            f_v6_dns: tabs.f_v6_dns,
            f_v6_ignore_dns: tabs.f_v6_ignore_dns,
            spec_eth: tabs.spec_eth,
            spec_wifi: tabs.spec_wifi,
            spec_pppoe: tabs.spec_pppoe,
            spec_other: tabs.spec_other,
            f_eth_mtu: tabs.f_eth_mtu,
            f_eth_mac: tabs.f_eth_mac,
            f_wifi_ssid: tabs.f_wifi_ssid,
            f_wifi_psk: tabs.f_wifi_psk,
            f_wifi_band: tabs.f_wifi_band,
            f_wifi_hidden: tabs.f_wifi_hidden,
            f_pppoe_user: tabs.f_pppoe_user,
            f_pppoe_pass: tabs.f_pppoe_pass,
            f_pppoe_parent: tabs.f_pppoe_parent,
            f_pppoe_svc: tabs.f_pppoe_svc,
            f_pppoe_mtu: tabs.f_pppoe_mtu,
            status_card: tabs.status_card,
        });
        *state.self_ref.borrow_mut() = Rc::downgrade(&state);

        ACTIVE_STATE.with(|cell| {
            *cell.borrow_mut() = Some(state.clone());
        });

        // ---- Signal wiring (Weak captures; ownership lives in ACTIVE_STATE) ----
        {
            let weak = Rc::downgrade(&state);
            state.search_entry.connect_search_changed(move |_| {
                if let Some(st) = weak.upgrade() {
                    st.on_search_changed();
                }
            });
        }
        {
            let weak = Rc::downgrade(&state);
            state.virt_btn.connect_toggled(move |_| {
                if let Some(st) = weak.upgrade() {
                    st.on_toggle_virtual();
                }
            });
        }
        for btn in [&add_btn, &sb_add] {
            let weak = Rc::downgrade(&state);
            btn.connect_clicked(move |_| {
                if let Some(st) = weak.upgrade() {
                    st.on_new_connection();
                }
            });
        }
        {
            let weak = Rc::downgrade(&state);
            ref_btn.connect_clicked(move |_| {
                if let Some(st) = weak.upgrade() {
                    st.reload_connections();
                }
            });
        }
        for btn in [state.sb_del.clone(), state.del_btn.clone()] {
            let weak = Rc::downgrade(&state);
            btn.connect_clicked(move |_| {
                if let Some(st) = weak.upgrade() {
                    st.on_delete_clicked();
                }
            });
        }
        {
            let weak = Rc::downgrade(&state);
            state.toggle_conn_btn.connect_clicked(move |_| {
                if let Some(st) = weak.upgrade() {
                    st.on_toggle_active();
                }
            });
        }
        {
            let weak = Rc::downgrade(&state);
            reset_btn.connect_clicked(move |_| {
                if let Some(st) = weak.upgrade() {
                    st.load_selected_detail();
                }
            });
        }
        {
            let weak = Rc::downgrade(&state);
            state.save_btn.connect_clicked(move |_| {
                if let Some(st) = weak.upgrade() {
                    st.on_save_clicked();
                }
            });
        }
        for (key, _label) in TABS {
            if let Some(btn) = state.tab_buttons.get(key).cloned() {
                let weak = Rc::downgrade(&state);
                btn.connect_clicked(move |_| {
                    if let Some(st) = weak.upgrade() {
                        st.set_active_tab(key);
                    }
                });
            }
        }
        {
            let weak = Rc::downgrade(&state);
            state.f_v4_method.connect_selected_notify(move |_| {
                if let Some(st) = weak.upgrade() {
                    st.sync_ipv4_sensitivity();
                }
            });
        }
        {
            let weak = Rc::downgrade(&state);
            state.f_v6_method.connect_selected_notify(move |_| {
                if let Some(st) = weak.upgrade() {
                    st.sync_ipv6_sensitivity();
                }
            });
        }

        // ---- Shortcuts ----
        let key_ctrl = gtk::EventControllerKey::new();
        {
            let weak = Rc::downgrade(&state);
            key_ctrl.connect_key_pressed(move |_ctrl, keyval, _keycode, modifiers| {
                let Some(st) = weak.upgrade() else {
                    return glib::Propagation::Proceed;
                };
                let ctrl_down = modifiers.contains(gdk::ModifierType::CONTROL_MASK);
                if keyval == gdk::Key::F5
                    || (ctrl_down && (keyval == gdk::Key::r || keyval == gdk::Key::R))
                {
                    st.reload_connections();
                    return glib::Propagation::Stop;
                }
                if ctrl_down && (keyval == gdk::Key::n || keyval == gdk::Key::N) {
                    st.on_new_connection();
                    return glib::Propagation::Stop;
                }
                if ctrl_down && (keyval == gdk::Key::s || keyval == gdk::Key::S) {
                    st.on_save_clicked();
                    return glib::Propagation::Stop;
                }
                if ctrl_down && (keyval == gdk::Key::f || keyval == gdk::Key::F) {
                    st.search_entry.grab_focus();
                    return glib::Propagation::Stop;
                }
                if ctrl_down && (keyval == gdk::Key::w || keyval == gdk::Key::W) {
                    st.window.close();
                    return glib::Propagation::Stop;
                }
                glib::Propagation::Proceed
            });
        }
        state.window.add_controller(key_ctrl);

        // ---- Theme sync ----
        let theme_name = theme::read_clarity_theme();
        state.apply_theme(theme_name);

        let watch = DirWatch::file(clarity_common::env::settings_file());
        let weak = Rc::downgrade(&state);
        let _ = watch.connect(move |_event| {
            if let Some(st) = weak.upgrade() {
                let nxt = theme::read_clarity_theme();
                if nxt != st.theme_name.get() {
                    st.apply_theme(nxt);
                }
            }
        });
        *state.settings_watch.borrow_mut() = Some(watch);

        state.set_active_tab("general");
        state.reload_connections();

        state
    }

    fn apply_theme(&self, variant: ThemeVariant) {
        self.theme_name.set(variant);
        theme::apply_adw_color_scheme(variant);
        self.css.load_from_string(&build_css(variant));
    }

    /// Cancel active timers and drop the settings file watch on close so the
    /// window state can be deallocated once its active-window slot is cleared.
    pub fn teardown(&self) {
        self.disarm_delete();
        if let Some(id) = self.status_timer_id.borrow_mut().take() {
            id.remove();
        }
        if let Some(watch) = self.settings_watch.borrow_mut().take() {
            watch.cancel();
            drop(watch);
        }
        self.self_ref.replace(Weak::new());
        let generation = next_gen();
        self.load_gen.set(generation);
        self.detail_gen.set(generation);
    }

    fn set_active_tab(&self, key: &'static str) {
        self.tab_stack.set_visible_child_name(key);
        for (k, btn) in &self.tab_buttons {
            if *k == key {
                btn.add_css_class("active");
            } else {
                btn.remove_css_class("active");
            }
        }
    }

    fn on_search_changed(&self) {
        let text = self.search_entry.text().trim().to_lowercase();
        self.search_text.replace(text);
        self.rebuild_sidebar();
    }

    fn on_toggle_virtual(&self) {
        let active = self.virt_btn.is_active();
        self.show_virtual.set(active);
        if active {
            self.virt_btn.add_css_class("active");
        } else {
            self.virt_btn.remove_css_class("active");
        }
        self.rebuild_sidebar();
    }

    pub fn flash_status(&self, text: &str, is_error: bool) {
        if let Some(id) = self.status_timer_id.borrow_mut().take() {
            id.remove();
        }
        self.status_label.remove_css_class("cn-muted");
        self.status_label.remove_css_class("cn-error-text");
        self.status_label.remove_css_class("cn-ok-text");
        self.status_label
            .add_css_class(if is_error { "cn-error-text" } else { "cn-ok-text" });
        self.status_label.set_text(text);
        let weak = self.self_ref.borrow().clone();
        let id = glib::timeout_add_local_once(Duration::from_millis(4500), move || {
            if let Some(st) = weak.upgrade() {
                st.reset_status_label();
            }
        });
        *self.status_timer_id.borrow_mut() = Some(id);
    }

    fn reset_status_label(&self) {
        self.status_timer_id.replace(None);
        self.status_label.remove_css_class("cn-error-text");
        self.status_label.remove_css_class("cn-ok-text");
        self.status_label.add_css_class("cn-muted");
        self.status_label.set_text("就绪 · 更改保存至 NetworkManager");
    }

    pub fn reload_connections(&self) {
        let generation = next_gen();
        self.load_gen.set(generation);
        thread::spawn(move || {
            let (conns, devices) = nmcli::fetch_connections();
            send_task(MainTask::Connections {
                generation,
                conns,
                devices,
            });
        });
    }

    fn rebuild_sidebar(&self) {
        while let Some(child) = self.sidebar_box.first_child() {
            self.sidebar_box.remove(&child);
        }

        let conns = self.connections.borrow().clone();
        let total = conns.len();
        let q = self.search_text.borrow().clone();
        let show_virtual = self.show_virtual.get();
        let selected = self.selected_uuid.borrow().clone();

        let mut grouped: BTreeMap<(u32, &'static str), Vec<ConnSummary>> = BTreeMap::new();
        let mut shown_count: usize = 0;
        for c in &conns {
            if !nmcli::connection_visible(c, show_virtual, &q) {
                continue;
            }
            let meta = c.meta();
            grouped
                .entry((meta.sort_order, meta.group_label))
                .or_default()
                .push(c.clone());
            shown_count += 1;
        }

        self.count_label
            .set_text(&format!("{shown_count} / {total} 个连接"));

        if shown_count == 0 {
            let lbl = gtk::Label::new(Some("无匹配的网络连接"));
            lbl.add_css_class("cn-muted");
            lbl.set_margin_top(24);
            self.sidebar_box.append(&lbl);
            return;
        }

        for ((_ord, glabel), list) in grouped {
            let hdr = gtk::Label::new(Some(&format!("{glabel}  ({})", list.len())));
            hdr.set_xalign(0.0);
            hdr.add_css_class("cn-section-hdr");
            self.sidebar_box.append(&hdr);

            for c in list {
                let btn = gtk::Button::new();
                btn.add_css_class("cn-conn-row");
                if c.uuid == selected {
                    btn.add_css_class("selected");
                }
                {
                    let weak = self.self_ref.borrow().clone();
                    let uuid = c.uuid.clone();
                    btn.connect_clicked(move |_| {
                        if let Some(st) = weak.upgrade() {
                            st.select_uuid(uuid.clone());
                        }
                    });
                }

                let row = gtk::Box::new(gtk::Orientation::Horizontal, 9);
                let dot = gtk::Box::new(gtk::Orientation::Horizontal, 0);
                dot.set_valign(gtk::Align::Center);
                dot.add_css_class(if c.active {
                    "cn-status-dot-on"
                } else {
                    "cn-status-dot-off"
                });
                row.append(&dot);

                let col = gtk::Box::new(gtk::Orientation::Vertical, 2);
                col.set_hexpand(true);
                let nlbl = gtk::Label::new(Some(&c.name));
                nlbl.set_xalign(0.0);
                nlbl.set_ellipsize(pango::EllipsizeMode::End);
                nlbl.add_css_class("cn-conn-name");
                col.append(&nlbl);

                let mut sub_parts: Vec<String> = Vec::new();
                if !c.device.is_empty() {
                    sub_parts.push(c.device.clone());
                }
                sub_parts.push(nmcli::format_relative_time(c.timestamp));
                let slbl = gtk::Label::new(Some(&sub_parts.join(" · ")));
                slbl.set_xalign(0.0);
                slbl.set_ellipsize(pango::EllipsizeMode::End);
                slbl.add_css_class("cn-conn-sub");
                col.append(&slbl);
                row.append(&col);

                btn.set_child(Some(&row));
                self.sidebar_box.append(&btn);
            }
        }
    }

    pub fn select_uuid(&self, uuid: String) {
        self.selected_uuid.replace(uuid.clone());
        self.disarm_delete();
        let summary = self
            .connections
            .borrow()
            .iter()
            .find(|c| c.uuid == uuid)
            .cloned();
        self.selected_summary.replace(summary.clone());
        self.selected_detail.replace(None);
        self.rebuild_sidebar();
        let Some(summary) = summary else {
            self.right_stack.set_visible_child_name("empty");
            return;
        };
        let _ = summary;
        self.right_stack.set_visible_child_name("editor");
        self.load_selected_detail();
    }

    fn load_selected_detail(&self) {
        let Some(summary) = self.selected_summary.borrow().clone() else {
            return;
        };
        let generation = next_gen();
        self.detail_gen.set(generation);
        let meta = summary.meta();
        self.hero_name.set_text(&summary.name);
        let dev_label = if summary.device.is_empty() {
            "未绑定接口".to_string()
        } else {
            summary.device.clone()
        };
        let short_uuid: String = summary.uuid.chars().take(8).collect();
        self.hero_meta.set_text(&format!(
            "{}  ·  {}  ·  UUID {}…",
            meta.group_label, dev_label, short_uuid
        ));
        self.hero_icon.set_icon_name(Some(meta.icon_name));
        self.update_hero_active(summary.active);

        let uuid = summary.uuid.clone();
        let device = summary.device.clone();
        let summary_for_task = summary.clone();
        thread::spawn(move || {
            let detail = nmcli::fetch_connection_detail(&uuid, &device);
            send_task(MainTask::Detail {
                generation,
                summary: summary_for_task,
                detail,
            });
        });
    }

    fn update_hero_active(&self, active: bool) {
        self.hero_status_pill.remove_css_class("cn-pill-on");
        self.hero_status_pill.remove_css_class("cn-pill-off");
        if active {
            self.hero_status_pill.add_css_class("cn-pill-on");
            self.hero_status_pill.set_text("已连接");
            self.toggle_conn_btn.set_label("断开");
        } else {
            self.hero_status_pill.add_css_class("cn-pill-off");
            self.hero_status_pill.set_text("未连接");
            self.toggle_conn_btn.set_label("连接");
        }
    }

    fn populate_editor(&self, summary: &ConnSummary, det: &ConnDetail) {
        let p = &det.props;
        let d = &det.dev_info;

        let ip4 = first_nonempty(d.get("IP4.ADDRESS[1]"), p.get("IP4.ADDRESS[1]")).to_string();
        let gw4 = first_nonempty(d.get("IP4.GATEWAY"), p.get("IP4.GATEWAY")).to_string();
        let mut quick_parts: Vec<String> = Vec::new();
        if !ip4.is_empty() {
            quick_parts.push(format!("IPv4 {ip4}"));
        }
        if !gw4.is_empty() {
            quick_parts.push(format!("网关 {gw4}"));
        }
        if !det.link_speed.is_empty() {
            quick_parts.push(format!("速率 {}", det.link_speed));
        }
        if quick_parts.is_empty() {
            self.hero_quick_ip.set_text("暂无活动 IP 信息");
        } else {
            self.hero_quick_ip.set_text(&quick_parts.join("   ·   "));
        }

        // General
        self.f_name.set_text(
            &p.get("connection.id")
                .cloned()
                .unwrap_or_else(|| summary.name.clone()),
        );
        self.f_iface
            .set_text(&pget(p, "connection.interface-name", ""));
        self.f_autoconnect
            .set_active(pget_yes(p, "connection.autoconnect", true));
        self.f_priority
            .set_text(&pget(p, "connection.autoconnect-priority", "0"));
        let metered_val = pget(p, "connection.metered", "unknown");
        select_dropdown_key(&self.f_metered, &METERED_MODES, &metered_val);

        // IPv4
        let v4_method = pget(p, "ipv4.method", "auto");
        select_dropdown_key(&self.f_v4_method, &IPV4_METHODS, &v4_method);
        self.f_v4_addr.set_text(&pget(p, "ipv4.addresses", ""));
        self.f_v4_gw.set_text(&pget(p, "ipv4.gateway", ""));
        self.f_v4_dns.set_text(&pget(p, "ipv4.dns", ""));
        self.f_v4_search
            .set_text(&pget(p, "ipv4.dns-search", ""));
        self.f_v4_ignore_dns
            .set_active(pget_yes(p, "ipv4.ignore-auto-dns", false));
        self.sync_ipv4_sensitivity();

        // IPv6
        let v6_method = pget(p, "ipv6.method", "auto");
        select_dropdown_key(&self.f_v6_method, &IPV6_METHODS, &v6_method);
        self.f_v6_addr.set_text(&pget(p, "ipv6.addresses", ""));
        self.f_v6_gw.set_text(&pget(p, "ipv6.gateway", ""));
        self.f_v6_dns.set_text(&pget(p, "ipv6.dns", ""));
        self.f_v6_ignore_dns
            .set_active(pget_yes(p, "ipv6.ignore-auto-dns", false));
        self.sync_ipv6_sensitivity();

        // Type-specific
        let ctype = summary.conn_type.as_str();
        let is_eth = ctype == "802-3-ethernet" || ctype == "ethernet";
        let is_wifi = ctype == "802-11-wireless" || ctype == "wifi";
        let is_pppoe = ctype == "pppoe";
        self.spec_eth.set_visible(is_eth);
        self.spec_wifi.set_visible(is_wifi);
        self.spec_pppoe.set_visible(is_pppoe);
        self.spec_other
            .set_visible(!(is_eth || is_wifi || is_pppoe));

        if is_eth {
            let mtu = pget(p, "802-3-ethernet.mtu", "auto");
            self.f_eth_mtu.set_text(if mtu == "auto" || mtu == "0" || mtu.is_empty() {
                ""
            } else {
                &mtu
            });
            let mac = pget(p, "802-3-ethernet.cloned-mac-address", "");
            self.f_eth_mac.set_text(if mac == "--" { "" } else { &mac });
        } else if is_wifi {
            self.f_wifi_ssid
                .set_text(&pget(p, "802-11-wireless.ssid", ""));
            self.f_wifi_psk
                .set_text(&pget(p, "802-11-wireless-security.psk", ""));
            let band = pget(p, "802-11-wireless.band", "");
            select_dropdown_key(&self.f_wifi_band, &WIFI_BANDS, &band);
            self.f_wifi_hidden
                .set_active(pget_yes(p, "802-11-wireless.hidden", false));
        } else if is_pppoe {
            self.f_pppoe_user
                .set_text(&pget(p, "pppoe.username", ""));
            self.f_pppoe_pass
                .set_text(&pget(p, "pppoe.password", ""));
            self.f_pppoe_parent
                .set_text(&pget(p, "pppoe.parent", ""));
            self.f_pppoe_svc
                .set_text(&pget(p, "pppoe.service", ""));
            let pmtu = pget(p, "ppp.mtu", "auto");
            self.f_pppoe_mtu
                .set_text(if pmtu == "auto" || pmtu == "0" || pmtu.is_empty() {
                    ""
                } else {
                    &pmtu
                });
        }

        self.populate_status_tab(summary, det);
    }

    fn populate_status_tab(&self, summary: &ConnSummary, det: &ConnDetail) {
        while let Some(child) = self.status_card.first_child() {
            self.status_card.remove(&child);
        }

        let p = &det.props;
        let d = &det.dev_info;
        let meta = summary.meta();

        let active_iface = if !summary.device.is_empty() {
            summary.device.clone()
        } else {
            p.get("connection.interface-name")
                .filter(|s| !s.is_empty())
                .cloned()
                .unwrap_or_else(|| "—".to_string())
        };
        let state_text = d
            .get("GENERAL.STATE")
            .filter(|s| !s.is_empty())
            .cloned()
            .unwrap_or_else(|| {
                if summary.active {
                    "已连接".to_string()
                } else {
                    "未连接".to_string()
                }
            });
        let either = |key: &str| -> String {
            let v = first_nonempty(d.get(key), p.get(key));
            if v.is_empty() {
                "—".to_string()
            } else {
                v.to_string()
            }
        };

        let rows: Vec<(&'static str, String)> = vec![
            ("连接 UUID", summary.uuid.clone()),
            (
                "连接类型",
                format!("{} ({})", meta.group_label, summary.conn_type),
            ),
            ("活动接口", active_iface),
            ("连接状态", state_text),
            (
                "驱动模块",
                d.get("GENERAL.DRIVER")
                    .cloned()
                    .unwrap_or_else(|| "—".to_string()),
            ),
            (
                "硬件 MAC",
                d.get("GENERAL.HWADDR")
                    .cloned()
                    .unwrap_or_else(|| "—".to_string()),
            ),
            (
                "链路速率",
                if det.link_speed.is_empty() {
                    "—".to_string()
                } else {
                    det.link_speed.clone()
                },
            ),
            (
                "当前 MTU",
                d.get("GENERAL.MTU")
                    .cloned()
                    .unwrap_or_else(|| "—".to_string()),
            ),
            ("活动 IPv4", either("IP4.ADDRESS[1]")),
            ("IPv4 网关", either("IP4.GATEWAY")),
            ("IPv4 DNS", either("IP4.DNS[1]")),
            ("活动 IPv6", either("IP6.ADDRESS[1]")),
            ("IPv6 网关", either("IP6.GATEWAY")),
            (
                "最近使用",
                nmcli::format_relative_time(summary.timestamp),
            ),
        ];

        for (k, v) in rows {
            let row = gtk::Box::new(gtk::Orientation::Horizontal, 12);
            let kl = gtk::Label::new(Some(k));
            kl.set_width_chars(12);
            kl.set_xalign(0.0);
            kl.add_css_class("cn-field-label");
            row.append(&kl);
            let value = if v.is_empty() { "—".to_string() } else { v };
            let vl = gtk::Label::new(Some(&value));
            vl.set_xalign(0.0);
            vl.set_hexpand(true);
            vl.set_selectable(true);
            vl.set_ellipsize(pango::EllipsizeMode::End);
            vl.add_css_class("cn-mono");
            row.append(&vl);
            self.status_card.append(&row);
        }
    }

    fn sync_ipv4_sensitivity(&self) {
        let m = IPV4_METHODS
            .get(self.f_v4_method.selected() as usize)
            .map(|(k, _)| *k)
            .unwrap_or("auto");
        let is_manual = m == "manual";
        let is_off = m == "disabled";
        self.f_v4_addr.set_sensitive(is_manual);
        self.f_v4_gw.set_sensitive(is_manual);
        self.f_v4_dns.set_sensitive(!is_off);
        self.f_v4_search.set_sensitive(!is_off);
        self.f_v4_ignore_dns
            .set_sensitive(m == "auto" || m == "manual");
    }

    fn sync_ipv6_sensitivity(&self) {
        let m = IPV6_METHODS
            .get(self.f_v6_method.selected() as usize)
            .map(|(k, _)| *k)
            .unwrap_or("auto");
        let is_manual = m == "manual";
        let is_off = m == "disabled" || m == "ignore";
        self.f_v6_addr.set_sensitive(is_manual);
        self.f_v6_gw.set_sensitive(is_manual);
        self.f_v6_dns.set_sensitive(!is_off);
        self.f_v6_ignore_dns.set_sensitive(!is_off);
    }

    fn on_new_connection(&self) {
        let weak = self.self_ref.borrow().clone();
        if let Some(st) = weak.upgrade() {
            let devices = self.devices.borrow().clone();
            new_dialog::present(&st, devices);
        }
    }

    fn on_toggle_active(&self) {
        let Some(summary) = self.selected_summary.borrow().clone() else {
            return;
        };
        let action = if summary.active { "down" } else { "up" };
        self.toggle_conn_btn.set_sensitive(false);
        self.flash_status(
            if action == "down" {
                "正在断开连接…"
            } else {
                "正在建立连接…"
            },
            false,
        );
        let uuid = summary.uuid.clone();
        let ok_msg = if action == "down" {
            "已断开连接"
        } else {
            "连接已激活"
        };
        thread::spawn(move || {
            let (rc, _out, err) =
                nmcli::run_nmcli_str(&["con", action, "uuid", uuid.as_str()], true, 20);
            send_task(MainTask::ActionDone {
                rc,
                err,
                ok_msg: ok_msg.to_string(),
            });
        });
    }

    fn disarm_delete(&self) {
        if let Some(id) = self.delete_timer_id.borrow_mut().take() {
            id.remove();
        }
        self.delete_armed_uuid.replace(String::new());
        self.del_btn.set_label("删除");
        self.del_btn.remove_css_class("cn-btn-danger");
        self.del_btn.add_css_class("cn-btn");
    }

    fn on_delete_clicked(&self) {
        let Some(summary) = self.selected_summary.borrow().clone() else {
            return;
        };
        let armed = self.delete_armed_uuid.borrow().clone();
        if armed != summary.uuid {
            self.delete_armed_uuid.replace(summary.uuid.clone());
            self.del_btn.set_label("确认删除?");
            self.del_btn.remove_css_class("cn-btn");
            self.del_btn.add_css_class("cn-btn-danger");
            if let Some(id) = self.delete_timer_id.borrow_mut().take() {
                id.remove();
            }
            let weak = self.self_ref.borrow().clone();
            let id = glib::timeout_add_local_once(Duration::from_secs(4), move || {
                if let Some(st) = weak.upgrade() {
                    st.delete_timer_id.replace(None);
                    st.disarm_delete();
                }
            });
            *self.delete_timer_id.borrow_mut() = Some(id);
            return;
        }

        let uuid = summary.uuid.clone();
        let name = summary.name.clone();
        self.disarm_delete();
        self.del_btn.set_sensitive(false);
        thread::spawn(move || {
            let (rc, _out, err) =
                nmcli::run_nmcli_str(&["con", "delete", "uuid", uuid.as_str()], true, 12);
            send_task(MainTask::DeleteDone { rc, err, name });
        });
    }

    fn on_save_clicked(&self) {
        let Some(summary) = self.selected_summary.borrow().clone() else {
            return;
        };

        let name = self.f_name.text().trim().to_string();
        if name.is_empty() {
            self.flash_status("连接名称不能为空", true);
            return;
        }

        let prio_txt = {
            let t = self.f_priority.text().trim().to_string();
            if t.is_empty() {
                "0".to_string()
            } else {
                t
            }
        };
        let prio_val = match prio_txt.parse::<i64>() {
            Ok(v) => v.to_string(),
            Err(_) => {
                self.flash_status("连接优先级必须是整数", true);
                return;
            }
        };

        let v4_method = IPV4_METHODS
            .get(self.f_v4_method.selected() as usize)
            .map(|(k, _)| *k)
            .unwrap_or("auto");
        let v4_addr = self.f_v4_addr.text().trim().to_string();
        let v4_gw = self.f_v4_gw.text().trim().to_string();
        let v4_dns = self.f_v4_dns.text().trim().to_string();
        let v4_search = self.f_v4_search.text().trim().to_string();

        if v4_method == "manual" && v4_addr.is_empty() {
            self.flash_status(
                "手动 IPv4 模式需要填写 IP 地址（例如 192.168.1.100/24）",
                true,
            );
            return;
        }
        if v4_method == "manual" && !v4_addr.contains('/') {
            self.flash_status("IPv4 地址需包含子网前缀长度（例如 /24）", true);
            return;
        }

        let v6_method = IPV6_METHODS
            .get(self.f_v6_method.selected() as usize)
            .map(|(k, _)| *k)
            .unwrap_or("auto");
        let v6_addr = self.f_v6_addr.text().trim().to_string();
        let v6_gw = self.f_v6_gw.text().trim().to_string();
        let v6_dns = self.f_v6_dns.text().trim().to_string();

        if v6_method == "manual" && v6_addr.is_empty() {
            self.flash_status(
                "手动 IPv6 模式需要填写 IPv6 地址（例如 2001:db8::10/64）",
                true,
            );
            return;
        }

        let metered = METERED_MODES
            .get(self.f_metered.selected() as usize)
            .map(|(k, _)| *k)
            .unwrap_or("unknown");

        let mut mods: Vec<String> = Vec::new();
        push_pair(&mut mods, "connection.id", &name);
        push_pair(
            &mut mods,
            "connection.interface-name",
            self.f_iface.text().trim(),
        );
        push_pair(
            &mut mods,
            "connection.autoconnect",
            if self.f_autoconnect.is_active() {
                "yes"
            } else {
                "no"
            },
        );
        push_pair(&mut mods, "connection.autoconnect-priority", &prio_val);
        push_pair(&mut mods, "connection.metered", metered);
        push_pair(&mut mods, "ipv4.method", v4_method);
        push_pair(
            &mut mods,
            "ipv4.addresses",
            if v4_method == "manual" { &v4_addr } else { "" },
        );
        push_pair(
            &mut mods,
            "ipv4.gateway",
            if v4_method == "manual" { &v4_gw } else { "" },
        );
        push_pair(
            &mut mods,
            "ipv4.dns",
            if v4_method != "disabled" { &v4_dns } else { "" },
        );
        push_pair(
            &mut mods,
            "ipv4.dns-search",
            if v4_method != "disabled" { &v4_search } else { "" },
        );
        push_pair(
            &mut mods,
            "ipv4.ignore-auto-dns",
            if self.f_v4_ignore_dns.is_active() {
                "yes"
            } else {
                "no"
            },
        );
        push_pair(&mut mods, "ipv6.method", v6_method);
        push_pair(
            &mut mods,
            "ipv6.addresses",
            if v6_method == "manual" { &v6_addr } else { "" },
        );
        push_pair(
            &mut mods,
            "ipv6.gateway",
            if v6_method == "manual" { &v6_gw } else { "" },
        );
        push_pair(
            &mut mods,
            "ipv6.dns",
            if v6_method != "disabled" && v6_method != "ignore" {
                &v6_dns
            } else {
                ""
            },
        );
        push_pair(
            &mut mods,
            "ipv6.ignore-auto-dns",
            if self.f_v6_ignore_dns.is_active() {
                "yes"
            } else {
                "no"
            },
        );

        let ctype = summary.conn_type.as_str();
        if ctype == "802-3-ethernet" || ctype == "ethernet" {
            let mtu = self.f_eth_mtu.text().trim().to_string();
            push_pair(
                &mut mods,
                "802-3-ethernet.mtu",
                if mtu.is_empty() { "auto" } else { &mtu },
            );
            push_pair(
                &mut mods,
                "802-3-ethernet.cloned-mac-address",
                self.f_eth_mac.text().trim(),
            );
        } else if ctype == "802-11-wireless" || ctype == "wifi" {
            let ssid = self.f_wifi_ssid.text().trim().to_string();
            if !ssid.is_empty() {
                push_pair(&mut mods, "802-11-wireless.ssid", &ssid);
            }
            let psk = self.f_wifi_psk.text().to_string();
            if !psk.is_empty() {
                let detail_ref = self.selected_detail.borrow();
                let key_mgmt = detail_ref
                    .as_ref()
                    .filter(|d| {
                        d.props
                            .get("connection.uuid")
                            .map(|u| u.trim() == summary.uuid.as_str())
                            .unwrap_or(true)
                    })
                    .and_then(|d| d.props.get("802-11-wireless-security.key-mgmt"))
                    .map(|s| s.trim())
                    .filter(|s| !s.is_empty())
                    .unwrap_or("wpa-psk");
                push_pair(&mut mods, "802-11-wireless-security.key-mgmt", key_mgmt);
                push_pair(&mut mods, "802-11-wireless-security.psk", &psk);
            }
            let band = WIFI_BANDS
                .get(self.f_wifi_band.selected() as usize)
                .map(|(k, _)| *k)
                .unwrap_or("");
            push_pair(&mut mods, "802-11-wireless.band", band);
            push_pair(
                &mut mods,
                "802-11-wireless.hidden",
                if self.f_wifi_hidden.is_active() {
                    "yes"
                } else {
                    "no"
                },
            );
        } else if ctype == "pppoe" {
            let user = self.f_pppoe_user.text().trim().to_string();
            if !user.is_empty() {
                push_pair(&mut mods, "pppoe.username", &user);
            }
            let pw = self.f_pppoe_pass.text().to_string();
            if !pw.is_empty() {
                push_pair(&mut mods, "pppoe.password", &pw);
            }
            push_pair(
                &mut mods,
                "pppoe.parent",
                self.f_pppoe_parent.text().trim(),
            );
            push_pair(&mut mods, "pppoe.service", self.f_pppoe_svc.text().trim());
            let pmtu = self.f_pppoe_mtu.text().trim().to_string();
            push_pair(
                &mut mods,
                "ppp.mtu",
                if pmtu.is_empty() { "auto" } else { &pmtu },
            );
        }

        let uuid = summary.uuid.clone();
        let was_active = summary.active;
        self.save_btn.set_sensitive(false);
        self.flash_status("正在保存配置…", false);

        thread::spawn(move || {
            let mut args: Vec<String> = vec![
                "con".to_string(),
                "modify".to_string(),
                "uuid".to_string(),
                uuid.clone(),
            ];
            args.extend(mods.into_iter());
            let (rc, _out, err) = nmcli::run_nmcli(&args, true, 12);
            if rc == 0 && was_active {
                let up_args: Vec<String> = vec![
                    "con".to_string(),
                    "up".to_string(),
                    "uuid".to_string(),
                    uuid,
                ];
                let (rc2, _o2, e2) = nmcli::run_nmcli(&up_args, true, 20);
                if rc2 != 0 {
                    send_task(MainTask::SaveDone {
                        rc: 0,
                        err: format!("配置已保存，但重新应用时提示：{}", e2.trim()),
                    });
                    return;
                }
            }
            send_task(MainTask::SaveDone { rc, err });
        });
    }
}

fn handle_task(st: &Rc<WindowState>, task: MainTask) {
    match task {
        MainTask::Connections { generation, conns, devices } => {
            if generation != st.load_gen.get() {
                return;
            }
            st.connections.replace(conns);
            st.devices.replace(devices);
            let uuids: Vec<String> = st
                .connections
                .borrow()
                .iter()
                .map(|c| c.uuid.clone())
                .collect();
            let mut selected = st.selected_uuid.borrow().clone();
            if !uuids.contains(&selected) {
                selected = st
                    .connections
                    .borrow()
                    .first()
                    .map(|c| c.uuid.clone())
                    .unwrap_or_default();
                st.selected_uuid.replace(selected.clone());
            }
            st.rebuild_sidebar();
            if !selected.is_empty() {
                st.select_uuid(selected);
            } else {
                st.right_stack.set_visible_child_name("empty");
            }
        }
        MainTask::Detail {
            generation,
            summary,
            detail,
        } => {
            if generation != st.detail_gen.get() {
                return;
            }
            st.selected_detail.replace(Some(detail.clone()));
            st.populate_editor(&summary, &detail);
        }
        MainTask::ActionDone { rc, err, ok_msg } => {
            st.toggle_conn_btn.set_sensitive(true);
            if rc != 0 {
                let msg = format!(
                    "操作失败：{}",
                    if err.trim().is_empty() {
                        "nmcli 返回错误"
                    } else {
                        err.trim()
                    }
                );
                st.flash_status(&msg, true);
            } else {
                st.flash_status(&ok_msg, false);
            }
            st.reload_connections();
        }
        MainTask::DeleteDone { rc, err, name } => {
            st.del_btn.set_sensitive(true);
            if rc != 0 {
                st.flash_status(&format!("删除失败：{}", err.trim()), true);
                return;
            }
            st.flash_status(&format!("已删除连接：{name}"), false);
            st.selected_uuid.replace(String::new());
            st.reload_connections();
        }
        MainTask::SaveDone { rc, err } => {
            st.save_btn.set_sensitive(true);
            if rc != 0 {
                let msg = format!(
                    "保存失败：{}",
                    if err.trim().is_empty() {
                        "nmcli 返回错误"
                    } else {
                        err.trim()
                    }
                );
                st.flash_status(&msg, true);
                return;
            }
            if !err.is_empty() {
                st.flash_status(&err, false);
            } else {
                st.flash_status("已保存并应用更改", false);
            }
            st.reload_connections();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn css_builds_all_three_themes_without_placeholders() {
        let dark = build_css(ThemeVariant::Dark);
        assert!(dark.contains("background-color: #11151e;"));
        assert!(dark.contains("color: #f1f5f9;"));
        assert!(dark.contains("rgba(91, 155, 248, 0.22)"));
        assert!(!dark.contains("__"));

        let light = build_css(ThemeVariant::Light);
        assert!(light.contains("background-color: #f7f9fc;"));
        assert!(light.contains("#2f6feb"));
        assert!(!light.contains("__"));

        let warm = build_css(ThemeVariant::Warm);
        assert!(warm.contains("background-color: #f7f0e4;"));
        assert!(warm.contains("#c05621"));
        assert!(!warm.contains("__"));
    }

    #[test]
    fn weak_signal_captures_allow_window_state_to_drop() {
        #[derive(Debug)]
        struct FakeWindowState {
            hits: Cell<u32>,
        }

        let state = Rc::new(FakeWindowState { hits: Cell::new(0) });
        // Mirrors the active-window slot + widget signal wiring.
        let active_slot: RefCell<Option<Rc<FakeWindowState>>> = RefCell::new(Some(state.clone()));
        let weak_for_signal = Rc::downgrade(&state);
        let signal = move || {
            weak_for_signal
                .upgrade()
                .map(|st| st.hits.set(st.hits.get() + 1))
        };

        assert_eq!(Rc::strong_count(&state), 2);
        assert!(signal().is_some());
        assert_eq!(state.hits.get(), 1);

        // Clearing the active slot is the only strong owner left.
        drop(state);
        assert_eq!(
            Rc::strong_count(active_slot.borrow().as_ref().unwrap()),
            1
        );
        *active_slot.borrow_mut() = None;
        // The Weak captured by the widget signal no longer keeps it alive.
        assert!(signal().is_none());
    }
}
