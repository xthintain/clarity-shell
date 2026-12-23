//! Core settings pages: About, Network, Bluetooth, Appearance, Wallpaper,
//! Dock, Displays, Power, Notifications, Keyboard, Touchpad, Fonts, Language.

use std::path::PathBuf;
use std::rc::Rc;

use clarity_common::gio;
use clarity_common::glib;
use clarity_common::proc_util::{run_cmd_timeout, which};
use gtk4::prelude::*;
use gtk4::{self as gtk, pango};
use serde_json::{json, Value};

use crate::async_util::{spawn_async, spawn_bg};
use crate::prefs::{
    json_bool, json_f64, json_i64, json_str, json_string_or_empty, push_shell_pref,
    read_settings, settings_file, str_args, touchpad_script, touchpad_state, wallpaper_dir,
};
use crate::widgets::{
    add_divider, clear_box, clear_flow, make_card, make_field_row_extra, make_row, make_row_w,
    make_section_label,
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
    disk: Value,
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
        let add_btn = gtk::Button::with_label("导入墙纸图片…");
        add_btn.add_css_class("cs-btn-primary");
        {
            let st = self.clone();
            add_btn.connect_clicked(move |_| st.on_import_wallpaper());
        }
        top.append(&make_row_w(
            "墙纸目录",
            &wallpaper_dir().to_string_lossy(),
            &add_btn,
        ));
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

    pub(crate) fn refresh_wallpaper(self: &Rc<Self>) {
        let Some(flow) = self.wp_flow.get() else {
            return;
        };
        clear_flow(flow);
        let dir = wallpaper_dir();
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
        let cur = json_string_or_empty(&read_settings(), "wallpaperPath");
        if imgs.is_empty() {
            let empty = gtk::Label::new(Some(
                "暂无墙纸，点击上方「导入墙纸图片…」添加到 ~/.config/hypr/wallpapers/",
            ));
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
                        let dir = wallpaper_dir();
                        let _ = std::fs::create_dir_all(&dir);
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
                            let _ = std::fs::copy(&path, &dst);
                        }
                        st.apply_wallpaper(&dst.to_string_lossy());
                    }
                }
            },
        );
    }

    pub(crate) fn apply_wallpaper(self: &Rc<Self>, path: &str) {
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
        let cur_sz = json_i64(&read_settings(), "dockIconSize", 34) as i32;
        let sz_lbl = gtk::Label::new(Some(&format!("{cur_sz} px")));
        sz_lbl.add_css_class("cs-mono");
        let _ = self.dock_sz_lbl.set(sz_lbl.clone());

        let scale = gtk::Scale::with_range(gtk::Orientation::Horizontal, 24.0, 44.0, 1.0);
        scale.set_value(cur_sz as f64);
        scale.set_size_request(210, -1);
        scale.set_draw_value(false);
        {
            let st = self.clone();
            scale.connect_value_changed(move |sc| {
                let v = sc.value().round() as i64;
                if let Some(lbl) = st.dock_sz_lbl.get() {
                    lbl.set_text(&format!("{v} px"));
                }
                push_shell_pref("dockIconSize", json!(v));
            });
        }
        let ctrl = gtk::Box::new(gtk::Orientation::Horizontal, 10);
        ctrl.append(&scale);
        ctrl.append(&sz_lbl);
        card.append(&make_row_w(
            "程序坞图标大小",
            "实时调整底栏应用图标尺寸（24–44 px）",
            &ctrl,
        ));
        add_divider(&card);

        let fm_lbl = gtk::Label::new(Some("检测中…"));
        fm_lbl.add_css_class("cs-mono");
        let _ = self.fm_lbl.set(fm_lbl.clone());
        card.append(&make_row_w(
            "默认文档管理器",
            "inode/directory 默认应用",
            &fm_lbl,
        ));
        box_.append(&card);
        box_
    }

    pub(crate) fn refresh_dock(self: &Rc<Self>) {
        let st = self.clone();
        spawn_async(
            move || {
                let r = run_cmd_timeout(
                    &["xdg-mime", "query", "default", "inode/directory"],
                    3000,
                    None,
                );
                let out = r.stdout.trim();
                if out.is_empty() {
                    "未设置".to_string()
                } else {
                    out.to_string()
                }
            },
            move |text| {
                if let Some(l) = st.fm_lbl.get() {
                    l.set_text(&text);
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
        box_
    }

    pub(crate) fn refresh_displays(self: &Rc<Self>) {
        let st = self.clone();
        spawn_async(
            move || {
                let rc = run_cmd_timeout(&["hyprctl", "monitors", "-j"], 3000, None);
                if rc.success() {
                    serde_json::from_str::<Value>(&rc.stdout).unwrap_or(Value::Array(vec![]))
                } else {
                    Value::Array(vec![])
                }
            },
            move |mons| {
                let Some(card) = st.disp_card.get() else {
                    return;
                };
                clear_box(card);
                let arr = mons.as_array().cloned().unwrap_or_default();
                if arr.is_empty() {
                    card.append(&make_row("未检测到显示器", "无法读取 hyprctl monitors"));
                    return;
                }
                for (i, m) in arr.iter().enumerate() {
                    if i > 0 {
                        add_divider(card);
                    }
                    let name = json_str(m, "name", "unknown");
                    let w = json_i64(m, "width", 0);
                    let h = json_i64(m, "height", 0);
                    let hz = json_f64(m, "refreshRate", 60.0);
                    let sc = json_f64(m, "scale", 1.0);
                    let scale_box = gtk::Box::new(gtk::Orientation::Horizontal, 4);
                    for s_val in [1.0_f64, 1.25, 1.5, 2.0] {
                        let sb = gtk::Button::with_label(&format!("{}x", format_g(s_val)));
                        sb.add_css_class("cs-chip");
                        if (sc - s_val).abs() < 0.05 {
                            sb.add_css_class("active");
                        }
                        {
                            let st2 = st.clone();
                            let mn = name.clone();
                            sb.connect_clicked(move |_| st2.set_monitor_scale(&mn, s_val));
                        }
                        scale_box.append(&sb);
                    }
                    card.append(&make_row_w(
                        &name,
                        &format!(
                            "{w}×{h} @ {hz:.1} Hz · 当前缩放 {}x",
                            format_g(sc)
                        ),
                        &scale_box,
                    ));
                }
            },
        );
    }

    fn set_monitor_scale(self: &Rc<Self>, mon: &str, scale: f64) {
        let st = self.clone();
        // `hyprctl keyword` no longer exists under the Lua config; apply via eval.
        // Monitor names come from `hyprctl monitors -j` ([A-Za-z0-9-]); escape anyway.
        let name = mon.replace('\\', "\\\\").replace('"', "\\\"");
        let arg = format!(
            "hl.monitor({{output=\"{name}\", mode=\"preferred\", position=\"auto\", scale={}}})",
            format_g(scale)
        );
        spawn_async(
            move || {
                let _ = run_cmd_timeout(&["hyprctl", "eval", &arg], 3000, None);
            },
            move |_| st.refresh_displays(),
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
        for (pkey, plbl) in [
            ("power-saver", "省电"),
            ("balanced", "平衡"),
            ("performance", "性能"),
        ] {
            let pb = gtk::Button::with_label(plbl);
            pb.add_css_class("cs-chip");
            {
                let st = self.clone();
                let k = pkey.to_string();
                pb.connect_clicked(move |_| st.set_power_profile(&k));
            }
            self.pwr_profile_buttons
                .borrow_mut()
                .insert(pkey.to_string(), pb.clone());
            profile_box.append(&pb);
        }
        let pwr_right = gtk::Box::new(gtk::Orientation::Horizontal, 8);
        pwr_right.append(&pill);
        pwr_right.append(&profile_box);
        c1.append(&make_row_w(
            "当前供电与性能模式",
            "读取电池状态并通过 powerprofilesctl 切换能耗档位",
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
                if which("powerprofilesctl").is_some() {
                    let rp = run_cmd_timeout(&["powerprofilesctl", "get"], 3000, None);
                    if rp.success() {
                        cur_prof = rp.stdout.trim().to_string();
                    }
                }
                let disk = read_settings();
                PowerRefresh {
                    live_idle,
                    bat_pct,
                    on_bat,
                    cur_prof,
                    disk,
                }
            },
            move |pr| {
                st.syncing_controls.set(true);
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
                if let Some(pb) = st.pwr_profile_box.get() {
                    pb.set_visible(!pr.cur_prof.is_empty());
                }
                let btns: Vec<(String, gtk::Button)> = st
                    .pwr_profile_buttons
                    .borrow()
                    .iter()
                    .map(|(k, b)| (k.clone(), b.clone()))
                    .collect();
                for (k, b) in btns {
                    if k == pr.cur_prof {
                        b.add_css_class("active");
                    } else {
                        b.remove_css_class("active");
                    }
                }
                st.syncing_controls.set(false);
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

    fn set_power_profile(&self, profile: &str) {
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
        let prof = profile.to_string();
        spawn_bg(move || {
            let _ = run_cmd_timeout(&["powerprofilesctl", "set", &prof], 4000, None);
        });
        if let Some(lbl) = self.pwr_msg_lbl.get() {
            lbl.set_text(&format!("已切换性能模式为 {profile}"));
        }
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
        dnd_sw.connect_state_set(move |_sw, st| {
            push_shell_pref("dndEnabled", Value::Bool(st));
            glib::Propagation::Proceed
        });
        card.append(&make_row_w(
            "勿扰模式",
            "隐藏所有桌面弹窗通知（仍可在通知中心查看）",
            &dnd_sw,
        ));
        add_divider(&card);

        let cur_tc = json_i64(&s, "toastCount", 3);
        let tc_lbl = gtk::Label::new(Some(&format!("{cur_tc} 条")));
        tc_lbl.add_css_class("cs-mono");
        let tc_scale = gtk::Scale::with_range(gtk::Orientation::Horizontal, 1.0, 6.0, 1.0);
        tc_scale.set_value(cur_tc as f64);
        tc_scale.set_size_request(180, -1);
        tc_scale.set_draw_value(false);
        {
            let lbl = tc_lbl.clone();
            tc_scale.connect_value_changed(move |sc| {
                let v = sc.value().round() as i64;
                lbl.set_text(&format!("{v} 条"));
                push_shell_pref("toastCount", json!(v));
            });
        }
        let ctrl = gtk::Box::new(gtk::Orientation::Horizontal, 10);
        ctrl.append(&tc_scale);
        ctrl.append(&tc_lbl);
        card.append(&make_row_w(
            "最大同时显示通知数",
            "桌面右上角弹窗堆叠上限",
            &ctrl,
        ));
        box_.append(&card);
        box_
    }

    // =========================================================================
    // Page 11: Keyboard
    // =========================================================================
    pub(crate) fn build_keyboard_page(self: &Rc<Self>) -> gtk::Box {
        let box_ = gtk::Box::new(gtk::Orientation::Vertical, 12);
        let s = read_settings();
        let card = make_card();

        let rate = json_i64(&s, "keyRepeatRate", 30);
        let rate_lbl = gtk::Label::new(Some(&format!("{rate} 次/秒")));
        rate_lbl.add_css_class("cs-mono");
        let rate_sc = gtk::Scale::with_range(gtk::Orientation::Horizontal, 15.0, 60.0, 1.0);
        rate_sc.set_value(rate as f64);
        rate_sc.set_size_request(190, -1);
        rate_sc.set_draw_value(false);
        {
            let lbl = rate_lbl.clone();
            rate_sc.connect_value_changed(move |sc| {
                let v = sc.value().round() as i64;
                lbl.set_text(&format!("{v} 次/秒"));
                push_shell_pref("keyRepeatRate", json!(v));
            });
        }
        let rc1 = gtk::Box::new(gtk::Orientation::Horizontal, 10);
        rc1.append(&rate_sc);
        rc1.append(&rate_lbl);
        card.append(&make_row_w(
            "按键重复速率",
            "长按按键时的字符重复频率",
            &rc1,
        ));
        add_divider(&card);

        let delay = json_i64(&s, "keyRepeatDelay", 300);
        let delay_lbl = gtk::Label::new(Some(&format!("{delay} ms")));
        delay_lbl.add_css_class("cs-mono");
        let delay_sc = gtk::Scale::with_range(gtk::Orientation::Horizontal, 150.0, 600.0, 10.0);
        delay_sc.set_value(delay as f64);
        delay_sc.set_size_request(190, -1);
        delay_sc.set_draw_value(false);
        {
            let lbl = delay_lbl.clone();
            delay_sc.connect_value_changed(move |sc| {
                let v = sc.value().round() as i64;
                lbl.set_text(&format!("{v} ms"));
                push_shell_pref("keyRepeatDelay", json!(v));
            });
        }
        let rc2 = gtk::Box::new(gtk::Orientation::Horizontal, 10);
        rc2.append(&delay_sc);
        rc2.append(&delay_lbl);
        card.append(&make_row_w(
            "重复前延迟",
            "长按多久后开始连续重复输入",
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
        box_
    }

    // =========================================================================
    // Page 12: Touchpad
    // =========================================================================
    pub(crate) fn build_touchpad_page(self: &Rc<Self>) -> gtk::Box {
        let box_ = gtk::Box::new(gtk::Orientation::Vertical, 12);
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
        box_.append(&card);
        box_
    }

    pub(crate) fn refresh_touchpad(self: &Rc<Self>) {
        let mut on = true;
        if let Ok(text) = std::fs::read_to_string(touchpad_state()) {
            if text.trim() == "off" {
                on = false;
            }
        }
        self.syncing_controls.set(true);
        if let Some(sw) = self.tp_sw.get() {
            sw.set_active(on);
        }
        self.syncing_controls.set(false);
    }

    // =========================================================================
    // Page 13: Fonts
    // =========================================================================
    pub(crate) fn build_fonts_page(self: &Rc<Self>) -> gtk::Box {
        let box_ = gtk::Box::new(gtk::Orientation::Vertical, 12);
        let s = read_settings();
        let card = make_card();

        let ui_apply = gtk::Button::with_label("应用");
        ui_apply.add_css_class("cs-btn-primary");
        let (r_ui, ui_entry) = make_field_row_extra("界面字体", "Inter", false, &ui_apply);
        ui_entry.set_text(&json_str(&s, "uiFont", "Inter"));
        {
            let entry = ui_entry.clone();
            ui_apply.connect_clicked(move |_| {
                let val = entry.text().trim().to_string();
                push_shell_pref(
                    "uiFont",
                    Value::String(if val.is_empty() {
                        "Inter".to_string()
                    } else {
                        val
                    }),
                );
            });
        }
        card.append(&r_ui);
        add_divider(&card);

        let mono_apply = gtk::Button::with_label("应用");
        mono_apply.add_css_class("cs-btn-primary");
        let (r_mo, mo_entry) =
            make_field_row_extra("等宽字体", "JetBrains Mono", true, &mono_apply);
        mo_entry.set_text(&json_str(&s, "monoFont", "JetBrains Mono"));
        {
            let entry = mo_entry.clone();
            mono_apply.connect_clicked(move |_| {
                let val = entry.text().trim().to_string();
                push_shell_pref(
                    "monoFont",
                    Value::String(if val.is_empty() {
                        "JetBrains Mono".to_string()
                    } else {
                        val
                    }),
                );
            });
        }
        card.append(&r_mo);
        box_.append(&card);
        box_
    }

    // =========================================================================
    // Page 14: Language & Region
    // =========================================================================
    pub(crate) fn build_language_page(self: &Rc<Self>) -> gtk::Box {
        let box_ = gtk::Box::new(gtk::Orientation::Vertical, 12);
        let s = read_settings();
        let card = make_card();

        let lang_lbl = gtk::Label::new(Some(
            &std::env::var("LANG").unwrap_or_else(|_| "en_US.UTF-8".to_string()),
        ));
        lang_lbl.add_css_class("cs-mono");
        let _ = self.lang_lbl.set(lang_lbl.clone());
        card.append(&make_row_w(
            "系统语言",
            "中文渲染由 Noto Sans CJK 字体负责",
            &lang_lbl,
        ));
        add_divider(&card);

        let tz_lbl = gtk::Label::new(Some("读取中…"));
        tz_lbl.add_css_class("cs-mono");
        let _ = self.tz_lbl.set(tz_lbl.clone());
        card.append(&make_row_w(
            "时区",
            "由 systemd-timedated 管理",
            &tz_lbl,
        ));
        add_divider(&card);

        let sw24 = gtk::Switch::new();
        sw24.set_active(json_bool(&s, "use24h", true));
        sw24.connect_state_set(move |_sw, st| {
            push_shell_pref("use24h", Value::Bool(st));
            glib::Propagation::Proceed
        });
        card.append(&make_row_w(
            "24 小时制",
            "Dock 与锁屏时钟的显示格式",
            &sw24,
        ));
        box_.append(&card);
        box_
    }

    pub(crate) fn refresh_language(self: &Rc<Self>) {
        let st = self.clone();
        spawn_async(
            move || {
                let r = run_cmd_timeout(
                    &["timedatectl", "show", "-p", "Timezone", "--value"],
                    3000,
                    None,
                );
                if r.success() {
                    r.stdout.trim().to_string()
                } else {
                    "—".to_string()
                }
            },
            move |text| {
                if let Some(l) = st.tz_lbl.get() {
                    l.set_text(&text);
                }
            },
        );
    }
}
