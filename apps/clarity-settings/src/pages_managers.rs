//! Desktop App Creator and Autostart / systemd session manager pages.

use std::cell::RefCell;
use std::path::{Path, PathBuf};
use std::rc::Rc;
use std::time::Duration;

use clarity_common::gio;
use clarity_common::glib;
use clarity_common::proc_util::{run_cmd_timeout, which};
use gtk4::prelude::*;
use gtk4::{self as gtk, pango};
use libadwaita as adw;
use libadwaita::prelude::AdwWindowExt;
use serde_json::{json, Value};

use crate::async_util::{spawn_async, spawn_bg};
use crate::prefs::{
    json_bool, json_i64, json_str, json_string_or_empty, run_autostart_json, run_desktop_json,
    str_args,
};
use crate::widgets::{
    add_divider, clear_box, clear_flow, format_size, make_card, make_field_row,
    make_field_row_extra, make_row, make_row_w, make_section_label,
};
use crate::window::{launch_detached, SettingsWindow, APP_CATEGORIES};

fn push_flag(cmd: &mut Vec<String>, flag: &str, val: &str) {
    cmd.push(flag.to_string());
    cmd.push(val.to_string());
}

fn capitalize_py(text: &str) -> String {
    let mut chars = text.chars();
    match chars.next() {
        Some(first) => format!(
            "{}{}",
            first.to_uppercase().collect::<String>(),
            chars.as_str().to_lowercase()
        ),
        None => String::new(),
    }
}

fn pin_entry_to_dock(entry: &Value) {
    let Some(qs_path) = which("qs") else {
        return;
    };
    if !entry.is_object() || entry.as_object().map(|o| o.is_empty()).unwrap_or(true) {
        return;
    }
    let qs = qs_path.to_string_lossy().into_owned();
    let argv = vec![
        qs,
        "-c".to_string(),
        "clarity-shell".to_string(),
        "ipc".to_string(),
        "call".to_string(),
        "settings".to_string(),
        "pinApp".to_string(),
        json_str(entry, "name", ""),
        json_str(entry, "desktopId", ""),
        json_str(entry, "binaryPath", ""),
        json_str(entry, "iconPath", ""),
        json_str(entry, "wmClass", ""),
    ];
    let _ = run_cmd_timeout(&argv, 4000, None);
}

impl SettingsWindow {
    // =========================================================================
    // Page 7: Desktop App Creator
    // =========================================================================
    pub(crate) fn build_apps_page(self: &Rc<Self>) -> gtk::Box {
        let box_ = gtk::Box::new(gtk::Orientation::Vertical, 12);

        box_.append(&make_section_label(
            "1. 选择下载的二进制文件或压缩包 (.tar.gz)",
        ));
        let c1 = make_card();

        let browse_bin_btn = gtk::Button::with_label("浏览文件…");
        browse_bin_btn.add_css_class("cs-btn");
        {
            let st = self.clone();
            browse_bin_btn.connect_clicked(move |_| st.pick_native_file("binary"));
        }
        let (r_src, src_entry) = make_field_row_extra(
            "程序或压缩包路径",
            "/path/to/app.AppImage、ELF 二进制或 .tar.gz 压缩包",
            true,
            &browse_bin_btn,
        );
        let _ = self.app_src_entry.set(src_entry.clone());
        c1.append(&r_src);

        let inspect_row = gtk::Box::new(gtk::Orientation::Horizontal, 8);
        inspect_row.add_css_class("cs-row");
        let inspect_btn = gtk::Button::with_label("解析并提取 Logo");
        inspect_btn.add_css_class("cs-btn-primary");
        {
            let st = self.clone();
            let entry = src_entry.clone();
            inspect_btn.connect_clicked(move |_| st.apps_inspect(&entry.text()));
        }
        let _ = self.app_inspect_btn.set(inspect_btn.clone());
        inspect_row.append(&inspect_btn);

        let kind_lbl = gtk::Label::new(Some(""));
        kind_lbl.add_css_class("cs-muted");
        kind_lbl.set_hexpand(true);
        kind_lbl.set_xalign(1.0);
        let _ = self.app_kind_lbl.set(kind_lbl.clone());
        inspect_row.append(&kind_lbl);
        c1.append(&inspect_row);

        add_divider(&c1);
        let dl_wrap = gtk::Box::new(gtk::Orientation::Vertical, 6);
        dl_wrap.add_css_class("cs-row");
        let dl_hdr = gtk::Box::new(gtk::Orientation::Horizontal, 8);
        let dl_t = gtk::Label::new(Some(
            "最近下载的可执行文件与压缩包（点击自动填入并提取图标）",
        ));
        dl_t.set_xalign(0.0);
        dl_t.set_hexpand(true);
        dl_t.add_css_class("cs-muted");
        dl_hdr.append(&dl_t);
        let dl_ref = gtk::Button::with_label("刷新");
        dl_ref.add_css_class("cs-btn");
        {
            let st = self.clone();
            dl_ref.connect_clicked(move |_| st.apps_scan_downloads());
        }
        dl_hdr.append(&dl_ref);
        dl_wrap.append(&dl_hdr);

        let dl_flow = gtk::FlowBox::new();
        dl_flow.set_selection_mode(gtk::SelectionMode::None);
        dl_flow.set_column_spacing(6);
        dl_flow.set_row_spacing(6);
        let _ = self.app_dl_flow.set(dl_flow.clone());
        dl_wrap.append(&dl_flow);
        c1.append(&dl_wrap);
        box_.append(&c1);

        box_.append(&make_section_label("2. 自动提取的 Logo 图标"));
        let c2 = make_card();
        let icon_row = gtk::Box::new(gtk::Orientation::Horizontal, 14);
        icon_row.add_css_class("cs-row");

        let icon_frame = gtk::Box::new(gtk::Orientation::Vertical, 0);
        icon_frame.add_css_class("cs-icon-box");
        icon_frame.set_size_request(62, 62);
        icon_frame.set_halign(gtk::Align::Center);
        icon_frame.set_valign(gtk::Align::Center);
        let icon_preview =
            gtk::Image::from_icon_name("application-x-executable-symbolic");
        icon_preview.set_pixel_size(46);
        icon_preview.set_margin_start(8);
        icon_preview.set_margin_end(8);
        icon_preview.set_margin_top(8);
        icon_preview.set_margin_bottom(8);
        let _ = self.app_icon_preview.set(icon_preview.clone());
        icon_frame.append(&icon_preview);
        icon_row.append(&icon_frame);

        let icon_info = gtk::Box::new(gtk::Orientation::Vertical, 4);
        icon_info.set_hexpand(true);
        icon_info.set_valign(gtk::Align::Center);
        let icon_title = gtk::Label::new(Some(
            "选择文件或 .tar.gz 后自动从 AppImage / Electron app.asar / ELF / 包内提取 Logo",
        ));
        icon_title.set_xalign(0.0);
        icon_title.set_ellipsize(pango::EllipsizeMode::End);
        icon_title.add_css_class("cs-row-title");
        let _ = self.app_icon_title.set(icon_title.clone());
        icon_info.append(&icon_title);

        let icon_path_lbl = gtk::Label::new(Some(""));
        icon_path_lbl.set_xalign(0.0);
        icon_path_lbl.set_ellipsize(pango::EllipsizeMode::Middle);
        icon_path_lbl.add_css_class("cs-muted");
        let _ = self.app_icon_path_lbl.set(icon_path_lbl.clone());
        icon_info.append(&icon_path_lbl);

        let cand_box = gtk::Box::new(gtk::Orientation::Horizontal, 6);
        cand_box.set_margin_top(2);
        let _ = self.app_cand_box.set(cand_box.clone());
        icon_info.append(&cand_box);
        icon_row.append(&icon_info);

        let custom_ic_btn = gtk::Button::with_label("自定义图标…");
        custom_ic_btn.add_css_class("cs-btn");
        custom_ic_btn.set_valign(gtk::Align::Center);
        {
            let st = self.clone();
            custom_ic_btn.connect_clicked(move |_| st.pick_native_file("icon"));
        }
        icon_row.append(&custom_ic_btn);
        c2.append(&icon_row);
        box_.append(&c2);

        box_.append(&make_section_label("3. 安装到指定目录（复制或解压）"));
        let c3 = make_card();
        let browse_dir_btn = gtk::Button::with_label("选择目录…");
        browse_dir_btn.add_css_class("cs-btn");
        {
            let st = self.clone();
            browse_dir_btn.connect_clicked(move |_| st.pick_native_file("dir"));
        }
        let (r_dst, dst_entry) =
            make_field_row_extra("目标目录", "~/.local/bin", true, &browse_dir_btn);
        let default_dst = clarity_common::env::home_dir()
            .join(".local")
            .join("bin")
            .to_string_lossy()
            .into_owned();
        dst_entry.set_text(&default_dst);
        let _ = self.app_dst_entry.set(dst_entry.clone());
        c3.append(&r_dst);

        let preset_row = gtk::Box::new(gtk::Orientation::Horizontal, 6);
        preset_row.add_css_class("cs-row");
        self.app_preset_buttons.borrow_mut().clear();
        let home = clarity_common::env::home_dir();
        let presets = [
            (
                "~/.local/bin",
                home.join(".local").join("bin").to_string_lossy().into_owned(),
            ),
            (
                "~/Applications",
                home.join("Applications").to_string_lossy().into_owned(),
            ),
            (
                "~/.local/opt",
                home.join(".local").join("opt").to_string_lossy().into_owned(),
            ),
        ];
        for (plabel, ppath) in presets {
            let pb = gtk::Button::with_label(plabel);
            pb.add_css_class("cs-chip");
            if ppath == default_dst {
                pb.add_css_class("active");
            }
            {
                let st = self.clone();
                let p = ppath.clone();
                pb.connect_clicked(move |_| st.set_app_target_dir(&p));
            }
            self.app_preset_buttons
                .borrow_mut()
                .push((ppath, pb.clone()));
            preset_row.append(&pb);
        }
        c3.append(&preset_row);

        add_divider(&c3);
        let mode_box = gtk::Box::new(gtk::Orientation::Horizontal, 6);
        self.app_mode_buttons.borrow_mut().clear();
        for (mkey, mlabel) in [("file", "单文件"), ("dir", "整个应用目录")] {
            let mb = gtk::Button::with_label(mlabel);
            mb.add_css_class("cs-btn");
            if *self.app_copy_mode.borrow() == mkey {
                mb.add_css_class("active");
            }
            {
                let st = self.clone();
                let k = mkey.to_string();
                mb.connect_clicked(move |_| st.set_app_copy_mode(&k));
            }
            self.app_mode_buttons
                .borrow_mut()
                .insert(mkey.to_string(), mb.clone());
            mode_box.append(&mb);
        }
        let mode_desc_row = make_row_w(
            "复制方式",
            "仅复制该二进制文件并赋予可执行权限（适合 AppImage / 单文件）",
            &mode_box,
        );
        let _ = self.app_mode_desc_row.set(mode_desc_row.clone());
        c3.append(&mode_desc_row);

        let dd = gtk::DropDown::from_strings(&[] as &[&str]);
        dd.set_size_request(220, -1);
        let _ = self.app_archive_exec_dd.set(dd.clone());
        let archive_row = make_row_w(
            "压缩包启动入口",
            "自动解压整个压缩包到「目标目录/快捷方式 ID/」，并以所选文件作为启动程序",
            &dd,
        );
        archive_row.set_visible(false);
        let _ = self.app_archive_row.set(archive_row.clone());
        c3.append(&archive_row);
        box_.append(&c3);

        box_.append(&make_section_label("4. Desktop 快捷方式信息"));
        let c4 = make_card();
        let (r_name, name_entry) = make_field_row("应用名称", "例如：Magpie / Cursor", false);
        let _ = self.app_name_entry.set(name_entry.clone());
        c4.append(&r_name);
        let (r_slug, slug_entry) =
            make_field_row("快捷方式 ID", "自动生成（英文/数字/短横线）", true);
        let _ = self.app_slug_entry.set(slug_entry.clone());
        c4.append(&r_slug);
        let (r_cmt, cmt_entry) = make_field_row("应用简介", "可选描述", false);
        let _ = self.app_cmt_entry.set(cmt_entry.clone());
        c4.append(&r_cmt);
        let (r_args, args_entry) = make_field_row(
            "启动参数",
            "可选，例如：--ozone-platform=wayland",
            true,
        );
        let _ = self.app_args_entry.set(args_entry.clone());
        c4.append(&r_args);
        let (r_wm, wm_entry) = make_field_row(
            "窗口类 (WMClass)",
            "用于底栏图标匹配（可选）",
            true,
        );
        let _ = self.app_wm_entry.set(wm_entry.clone());
        c4.append(&r_wm);

        add_divider(&c4);
        let cat_wrap = gtk::Box::new(gtk::Orientation::Vertical, 6);
        cat_wrap.add_css_class("cs-row");
        let cat_lbl = gtk::Label::new(Some("应用分类"));
        cat_lbl.set_xalign(0.0);
        cat_lbl.add_css_class("cs-row-title");
        cat_wrap.append(&cat_lbl);
        let cat_flow = gtk::FlowBox::new();
        cat_flow.set_selection_mode(gtk::SelectionMode::None);
        cat_flow.set_column_spacing(6);
        cat_flow.set_row_spacing(6);
        self.app_cat_buttons.borrow_mut().clear();
        for (ck, cl) in APP_CATEGORIES {
            let cb = gtk::Button::with_label(cl);
            cb.add_css_class("cs-chip");
            if *self.app_category.borrow() == *ck {
                cb.add_css_class("active");
            }
            {
                let st = self.clone();
                let k = (*ck).to_string();
                cb.connect_clicked(move |_| st.set_app_category(&k));
            }
            self.app_cat_buttons
                .borrow_mut()
                .insert((*ck).to_string(), cb.clone());
            cat_flow.append(&cb);
        }
        cat_wrap.append(&cat_flow);
        c4.append(&cat_wrap);

        add_divider(&c4);
        let term_sw = gtk::Switch::new();
        let _ = self.app_term_sw.set(term_sw.clone());
        c4.append(&make_row_w(
            "在终端中运行",
            "命令行工具开启此项，图形界面程序保持关闭",
            &term_sw,
        ));
        add_divider(&c4);
        let pin_sw = gtk::Switch::new();
        pin_sw.set_active(true);
        let _ = self.app_pin_sw.set(pin_sw.clone());
        c4.append(&make_row_w(
            "创建后自动固定到底栏 (Dock)",
            "写入 ~/.local/share/applications/ 后立即固定到程序坞",
            &pin_sw,
        ));
        box_.append(&c4);

        let action_bar = gtk::Box::new(gtk::Orientation::Horizontal, 8);
        action_bar.add_css_class("cs-action-bar");
        let status_lbl = gtk::Label::new(Some(
            "将复制二进制到目标目录并写入 ~/.local/share/applications/",
        ));
        status_lbl.set_xalign(0.0);
        status_lbl.set_hexpand(true);
        status_lbl.set_ellipsize(pango::EllipsizeMode::Middle);
        status_lbl.add_css_class("cs-muted");
        let _ = self.app_status_lbl.set(status_lbl.clone());
        action_bar.append(&status_lbl);

        let launch_new_btn = gtk::Button::with_label("立即启动");
        launch_new_btn.add_css_class("cs-btn");
        launch_new_btn.set_visible(false);
        {
            let st = self.clone();
            launch_new_btn.connect_clicked(move |_| {
                let entry = st.app_last_entry.borrow().clone();
                st.apps_launch_entry(entry.as_ref());
            });
        }
        let _ = self.app_launch_new_btn.set(launch_new_btn.clone());
        action_bar.append(&launch_new_btn);

        let overwrite_btn = gtk::Button::with_label("确认覆盖更新");
        overwrite_btn.add_css_class("cs-btn-danger");
        overwrite_btn.set_visible(false);
        {
            let st = self.clone();
            overwrite_btn.connect_clicked(move |_| st.apps_install(true));
        }
        let _ = self.app_overwrite_btn.set(overwrite_btn.clone());
        action_bar.append(&overwrite_btn);

        let reset_btn = gtk::Button::with_label("重置");
        reset_btn.add_css_class("cs-btn");
        {
            let st = self.clone();
            reset_btn.connect_clicked(move |_| st.apps_reset_form());
        }
        action_bar.append(&reset_btn);

        let create_btn = gtk::Button::with_label("复制并创建 Desktop");
        create_btn.add_css_class("cs-btn-primary");
        {
            let st = self.clone();
            create_btn.connect_clicked(move |_| st.apps_install(false));
        }
        let _ = self.app_create_btn.set(create_btn.clone());
        action_bar.append(&create_btn);
        let _ = self.app_action_bar.set(action_bar.clone());
        box_.append(&action_bar);

        for e_widget in [&src_entry, &dst_entry, &name_entry, &slug_entry] {
            let ob = overwrite_btn.clone();
            e_widget.connect_changed(move |_| ob.set_visible(false));
        }

        let managed_hdr = make_section_label("已创建的自定义应用");
        let _ = self.app_managed_hdr.set(managed_hdr.clone());
        box_.append(&managed_hdr);
        let managed_card = make_card();
        let _ = self.app_managed_card.set(managed_card.clone());
        box_.append(&managed_card);
        box_
    }

    fn set_app_status(&self, kind: &str, text: &str) {
        let Some(bar) = self.app_action_bar.get() else {
            return;
        };
        let Some(lbl) = self.app_status_lbl.get() else {
            return;
        };
        bar.remove_css_class("success");
        bar.remove_css_class("error");
        lbl.remove_css_class("cs-muted");
        lbl.remove_css_class("cs-ok-text");
        lbl.remove_css_class("cs-err-text");
        if kind == "success" {
            bar.add_css_class("success");
            lbl.add_css_class("cs-ok-text");
        } else if kind == "error" {
            bar.add_css_class("error");
            lbl.add_css_class("cs-err-text");
        } else {
            lbl.add_css_class("cs-muted");
        }
        lbl.set_text(text);
    }

    fn set_app_target_dir(&self, path: &str) {
        if let Some(e) = self.app_dst_entry.get() {
            e.set_text(path);
        }
        let buttons = self.app_preset_buttons.borrow().clone();
        for (p, b) in buttons {
            if p == path {
                b.add_css_class("active");
            } else {
                b.remove_css_class("active");
            }
        }
    }

    fn set_app_copy_mode(&self, mode: &str) {
        *self.app_copy_mode.borrow_mut() = mode.to_string();
        let btns: Vec<(String, gtk::Button)> = self
            .app_mode_buttons
            .borrow()
            .iter()
            .map(|(k, b)| (k.clone(), b.clone()))
            .collect();
        for (k, b) in btns {
            if k == mode {
                b.add_css_class("active");
            } else {
                b.remove_css_class("active");
            }
        }
    }

    fn set_app_category(&self, cat: &str) {
        *self.app_category.borrow_mut() = cat.to_string();
        let btns: Vec<(String, gtk::Button)> = self
            .app_cat_buttons
            .borrow()
            .iter()
            .map(|(k, b)| (k.clone(), b.clone()))
            .collect();
        for (k, b) in btns {
            if k == cat {
                b.add_css_class("active");
            } else {
                b.remove_css_class("active");
            }
        }
    }

    fn pick_native_file(self: &Rc<Self>, kind: &str) {
        let dialog = gtk::FileDialog::new();
        let home = clarity_common::env::home_dir();
        if kind == "dir" {
            dialog.set_title("选择二进制复制目标目录");
            let cur = self
                .app_dst_entry
                .get()
                .map(|e| e.text().to_string())
                .unwrap_or_else(|| "~".to_string());
            let mut start = if let Some(rest) = cur.strip_prefix("~/") {
                home.join(rest)
            } else if cur == "~" {
                home.clone()
            } else {
                PathBuf::from(&cur)
            };
            if !start.is_dir() {
                start = home.clone();
            }
            dialog.set_initial_folder(Some(&gio::File::for_path(&start)));

            let st = self.clone();
            let keep = dialog.clone();
            dialog.select_folder(
                Some(&self.window),
                None::<&gio::Cancellable>,
                move |res| {
                    let _keep = &keep;
                    if let Ok(gf) = res {
                        if let Some(p) = gf.path() {
                            st.set_app_target_dir(&p.to_string_lossy());
                        }
                    }
                },
            );
            return;
        }

        if kind == "icon" {
            dialog.set_title("选择自定义应用图标");
            let mut start = home.join("Pictures");
            if !start.is_dir() {
                start = home.clone();
            }
            dialog.set_initial_folder(Some(&gio::File::for_path(&start)));
            let flt = gtk::FileFilter::new();
            flt.set_name(Some("图标文件 (SVG, PNG, ICO, WebP)"));
            for pat in ["*.svg", "*.png", "*.ico", "*.webp", "*.jpg", "*.jpeg"] {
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
                        if let Some(p) = gf.path() {
                            st.set_app_icon_preview(&p.to_string_lossy(), "自定义图标");
                        }
                    }
                },
            );
            return;
        }

        dialog.set_title("选择二进制文件或 Tar 压缩包");
        let mut start = home.join("Downloads");
        if !start.is_dir() {
            start = home;
        }
        dialog.set_initial_folder(Some(&gio::File::for_path(&start)));

        let st = self.clone();
        let keep = dialog.clone();
        dialog.open(
            Some(&self.window),
            None::<&gio::Cancellable>,
            move |res| {
                let _keep = &keep;
                if let Ok(gf) = res {
                    if let Some(p) = gf.path() {
                        let pstr = p.to_string_lossy().into_owned();
                        if let Some(entry) = st.app_src_entry.get() {
                            entry.set_text(&pstr);
                        }
                        st.apps_inspect(&pstr);
                    }
                }
            },
        );
    }

    fn set_app_icon_preview(&self, path: &str, label: &str) {
        *self.app_selected_icon.borrow_mut() = path.to_string();
        *self.app_selected_icon_label.borrow_mut() = label.to_string();
        if let Some(lbl) = self.app_icon_title.get() {
            lbl.set_text(if label.is_empty() {
                "已提取图标"
            } else {
                label
            });
        }
        if let Some(lbl) = self.app_icon_path_lbl.get() {
            lbl.set_text(path);
        }
        if let Some(preview) = self.app_icon_preview.get() {
            if !path.is_empty() && Path::new(path).is_file() {
                preview.set_from_file(Some(path));
            } else {
                preview.set_icon_name(Some("application-x-executable-symbolic"));
            }
        }
    }

    fn apps_reset_form(&self) {
        if let Some(e) = self.app_src_entry.get() {
            e.set_text("");
        }
        self.app_is_archive.set(false);
        self.app_archive_execs.borrow_mut().clear();
        if let Some(dd) = self.app_archive_exec_dd.get() {
            let empty = gtk::StringList::new(&[] as &[&str]);
            dd.set_model(Some(&empty));
        }
        if let Some(row) = self.app_archive_row.get() {
            row.set_visible(false);
        }
        if let Some(row) = self.app_mode_desc_row.get() {
            row.set_visible(true);
        }
        if let Some(btn) = self.app_create_btn.get() {
            btn.set_label("复制并创建 Desktop");
        }
        let default_dst = clarity_common::env::home_dir()
            .join(".local")
            .join("bin")
            .to_string_lossy()
            .into_owned();
        self.set_app_target_dir(&default_dst);
        self.set_app_copy_mode("file");
        if let Some(e) = self.app_name_entry.get() {
            e.set_text("");
        }
        if let Some(e) = self.app_slug_entry.get() {
            e.set_text("");
        }
        if let Some(e) = self.app_cmt_entry.get() {
            e.set_text("");
        }
        if let Some(e) = self.app_args_entry.get() {
            e.set_text("");
        }
        if let Some(e) = self.app_wm_entry.get() {
            e.set_text("");
        }
        self.set_app_category("Utility");
        if let Some(sw) = self.app_term_sw.get() {
            sw.set_active(false);
        }
        if let Some(lbl) = self.app_kind_lbl.get() {
            lbl.set_text("");
        }
        *self.app_selected_icon.borrow_mut() = String::new();
        if let Some(lbl) = self.app_icon_title.get() {
            lbl.set_text("选择文件或 .tar.gz 后自动从 AppImage / Electron app.asar / ELF / 包内提取 Logo");
        }
        if let Some(lbl) = self.app_icon_path_lbl.get() {
            lbl.set_text("");
        }
        if let Some(preview) = self.app_icon_preview.get() {
            preview.set_icon_name(Some("application-x-executable-symbolic"));
        }
        if let Some(cand) = self.app_cand_box.get() {
            clear_box(cand);
        }
        if let Some(btn) = self.app_launch_new_btn.get() {
            btn.set_visible(false);
        }
        if let Some(btn) = self.app_overwrite_btn.get() {
            btn.set_visible(false);
        }
        self.set_app_status(
            "info",
            "将复制二进制到目标目录并写入 ~/.local/share/applications/",
        );
    }

    pub(crate) fn apps_scan_downloads(self: &Rc<Self>) {
        let st = self.clone();
        spawn_async(
            move || {
                let args = str_args(&["scan-downloads"]);
                let res = run_desktop_json(&args, 10_000);
                if res.get("ok").and_then(Value::as_bool).unwrap_or(false) {
                    res.get("items")
                        .and_then(Value::as_array)
                        .cloned()
                        .unwrap_or_default()
                } else {
                    Vec::new()
                }
            },
            move |items| {
                let Some(flow) = st.app_dl_flow.get() else {
                    return;
                };
                clear_flow(flow);
                if items.is_empty() {
                    let lbl = gtk::Label::new(Some(
                        "~/Downloads 中暂未发现可执行二进制文件",
                    ));
                    lbl.add_css_class("cs-muted");
                    flow.append(&lbl);
                    return;
                }
                for it in items {
                    let name = json_string_or_empty(&it, "name");
                    let path = json_string_or_empty(&it, "path");
                    let b = gtk::Button::with_label(&name);
                    b.add_css_class("cs-chip");
                    {
                        let st2 = st.clone();
                        let p = path.clone();
                        b.connect_clicked(move |_| {
                            if let Some(entry) = st2.app_src_entry.get() {
                                entry.set_text(&p);
                            }
                            st2.apps_inspect(&p);
                        });
                    }
                    flow.append(&b);
                }
            },
        );
    }

    fn apps_inspect(self: &Rc<Self>, path: &str) {
        let p = path.trim().to_string();
        if p.is_empty() {
            self.set_app_status("error", "请先选择或输入二进制文件或 .tar.gz 路径");
            return;
        }
        if let Some(btn) = self.app_inspect_btn.get() {
            btn.set_sensitive(false);
            btn.set_label("提取中…");
        }
        self.set_app_status("info", "正在分析文件/压缩包并提取 Logo…");
        let st = self.clone();
        let args = str_args(&["inspect", &p]);
        spawn_async(
            move || run_desktop_json(&args, 60_000),
            move |res| st.apps_apply_inspect(&res, &p),
        );
    }

    fn apps_apply_inspect(self: &Rc<Self>, res: &Value, original: &str) {
        if let Some(btn) = self.app_inspect_btn.get() {
            btn.set_sensitive(true);
            btn.set_label("解析并提取 Logo");
        }
        if !res.get("ok").and_then(Value::as_bool).unwrap_or(false) {
            let err = json_str(res, "error", "解析失败");
            self.set_app_status("error", &err);
            return;
        }
        if let Some(e) = self.app_src_entry.get() {
            e.set_text(&json_str(res, "sourcePath", original));
        }
        if let Some(e) = self.app_name_entry.get() {
            e.set_text(&json_str(res, "name", ""));
        }
        if let Some(e) = self.app_slug_entry.get() {
            e.set_text(&json_str(res, "slug", ""));
        }
        if let Some(e) = self.app_cmt_entry.get() {
            e.set_text(&json_str(res, "comment", ""));
        }
        if let Some(e) = self.app_wm_entry.get() {
            e.set_text(&json_str(res, "wmClass", ""));
        }
        if let Some(sw) = self.app_term_sw.get() {
            sw.set_active(json_bool(res, "terminal", false));
        }
        self.set_app_category(&json_str(res, "category", "Utility"));
        let sz = format_size(json_i64(res, "sizeBytes", 0));
        if let Some(lbl) = self.app_kind_lbl.get() {
            lbl.set_text(&format!(
                "{}{}",
                json_str(res, "binaryKindLabel", ""),
                if sz.is_empty() {
                    String::new()
                } else {
                    format!(" · {sz}")
                }
            ));
        }

        let is_arch = res.get("binaryKind").and_then(Value::as_str) == Some("archive");
        self.app_is_archive.set(is_arch);
        let rec_dir = json_string_or_empty(res, "recommendedTargetDir");
        let rec_mode = json_string_or_empty(res, "recommendedCopyMode");
        let cur_dst = self
            .app_dst_entry
            .get()
            .map(|e| e.text().trim().to_string())
            .unwrap_or_default();
        let default_bin_dir = clarity_common::env::home_dir()
            .join(".local")
            .join("bin")
            .to_string_lossy()
            .into_owned();
        if !rec_dir.is_empty() && (cur_dst.is_empty() || cur_dst == default_bin_dir) {
            self.set_app_target_dir(&rec_dir);
        }

        if is_arch {
            let mut exes: Vec<String> = res
                .get("archiveExecutables")
                .and_then(Value::as_array)
                .map(|arr| {
                    arr.iter()
                        .filter_map(|e| e.get("relPath").and_then(Value::as_str))
                        .filter(|s| !s.is_empty())
                        .map(str::to_string)
                        .collect()
                })
                .unwrap_or_default();
            let mut best_exec = json_string_or_empty(res, "archiveExec");
            if best_exec.is_empty() {
                best_exec = exes.first().cloned().unwrap_or_default();
            }
            if !best_exec.is_empty() && !exes.contains(&best_exec) {
                exes.insert(0, best_exec.clone());
            }
            *self.app_archive_execs.borrow_mut() = exes.clone();
            let model_strings: Vec<String> = if exes.is_empty() {
                vec!["（未检测到可执行文件）".to_string()]
            } else {
                exes.clone()
            };
            let refs: Vec<&str> = model_strings.iter().map(String::as_str).collect();
            let model = gtk::StringList::new(&refs);
            if let Some(dd) = self.app_archive_exec_dd.get() {
                dd.set_model(Some(&model));
                if !exes.is_empty() {
                    if let Some(pos) = exes.iter().position(|e| *e == best_exec) {
                        dd.set_selected(pos as u32);
                    }
                }
            }
            if let Some(row) = self.app_mode_desc_row.get() {
                row.set_visible(false);
            }
            if let Some(row) = self.app_archive_row.get() {
                row.set_visible(true);
            }
            if let Some(btn) = self.app_create_btn.get() {
                btn.set_label("解压并创建 Desktop");
            }
        } else {
            self.app_archive_execs.borrow_mut().clear();
            if let Some(row) = self.app_archive_row.get() {
                row.set_visible(false);
            }
            if let Some(row) = self.app_mode_desc_row.get() {
                row.set_visible(true);
            }
            if rec_mode == "file" || rec_mode == "dir" {
                self.set_app_copy_mode(&rec_mode);
            }
            if let Some(btn) = self.app_create_btn.get() {
                btn.set_label("复制并创建 Desktop");
            }
        }

        let sel_icon = json_string_or_empty(res, "selectedIcon");
        let sel_lbl = json_string_or_empty(res, "selectedIconLabel");
        self.set_app_icon_preview(&sel_icon, &sel_lbl);

        let Some(cand_box) = self.app_cand_box.get() else {
            return;
        };
        clear_box(cand_box);
        let cand_vec: Rc<RefCell<Vec<(String, gtk::Button)>>> =
            Rc::new(RefCell::new(Vec::new()));
        let cands = res
            .get("candidates")
            .and_then(Value::as_array)
            .cloned()
            .unwrap_or_default();
        for c in cands.iter().take(6) {
            let cp = json_string_or_empty(c, "path");
            let cl = json_string_or_empty(c, "label");
            if cp.is_empty() || !Path::new(&cp).is_file() {
                continue;
            }
            let cb = gtk::Button::new();
            cb.add_css_class("cs-cand-btn");
            if cp == sel_icon {
                cb.add_css_class("active");
            }
            cb.set_tooltip_text(Some(&cl));
            let im = gtk::Image::from_file(&cp);
            im.set_pixel_size(26);
            cb.set_child(Some(&im));
            {
                let st2 = self.clone();
                let ip = cp.clone();
                let il = cl.clone();
                let cv = cand_vec.clone();
                cb.connect_clicked(move |_| {
                    st2.set_app_icon_preview(&ip, &il);
                    let list = cv.borrow();
                    for (p0, b0) in list.iter() {
                        if *p0 == ip {
                            b0.add_css_class("active");
                        } else {
                            b0.remove_css_class("active");
                        }
                    }
                });
            }
            cand_vec.borrow_mut().push((cp, cb.clone()));
            cand_box.append(&cb);
        }

        let conflicts = res
            .get("conflicts")
            .and_then(Value::as_array)
            .cloned()
            .unwrap_or_default();
        if !conflicts.is_empty() {
            let first_detail = conflicts
                .first()
                .and_then(|c| c.get("detail"))
                .and_then(Value::as_str)
                .unwrap_or("已存在同名或同 ID 应用");
            if let Some(btn) = self.app_overwrite_btn.get() {
                btn.set_visible(true);
            }
            self.set_app_status(
                "error",
                &format!("注意：{first_detail}（可修改名称/ID，或直接点「确认覆盖更新」）"),
            );
        } else {
            if let Some(btn) = self.app_overwrite_btn.get() {
                btn.set_visible(false);
            }
            self.set_app_status(
                "info",
                &format!("已识别 {} · {}", json_str(res, "name", ""), sel_lbl),
            );
        }
    }

    fn apps_install(self: &Rc<Self>, overwrite: bool) {
        let src = self
            .app_src_entry
            .get()
            .map(|e| e.text().trim().to_string())
            .unwrap_or_default();
        let dst = self
            .app_dst_entry
            .get()
            .map(|e| e.text().trim().to_string())
            .unwrap_or_default();
        let name = self
            .app_name_entry
            .get()
            .map(|e| e.text().trim().to_string())
            .unwrap_or_default();
        if src.is_empty() {
            self.set_app_status("error", "请先选择要安装的二进制文件");
            return;
        }
        if dst.is_empty() {
            self.set_app_status("error", "请指定二进制复制的目标目录");
            return;
        }
        if name.is_empty() {
            self.set_app_status("error", "请填写应用名称");
            return;
        }

        let mode_arg = if self.app_is_archive.get() {
            "archive".to_string()
        } else {
            self.app_copy_mode.borrow().clone()
        };
        let mut cmd = vec![
            "install".to_string(),
            "--source".to_string(),
            src.clone(),
            "--target-dir".to_string(),
            dst.clone(),
            "--copy-mode".to_string(),
            mode_arg,
            "--name".to_string(),
            name.clone(),
            "--category".to_string(),
            self.app_category.borrow().clone(),
        ];
        if self.app_is_archive.get() && !self.app_archive_execs.borrow().is_empty() {
            let idx = self
                .app_archive_exec_dd
                .get()
                .map(|d| d.selected() as usize)
                .unwrap_or(usize::MAX);
            let exes = self.app_archive_execs.borrow().clone();
            if idx < exes.len() {
                push_flag(&mut cmd, "--archive-exec", &exes[idx]);
            }
        }
        let slug = self
            .app_slug_entry
            .get()
            .map(|e| e.text().trim().to_string())
            .unwrap_or_default();
        if !slug.is_empty() {
            push_flag(&mut cmd, "--slug", &slug);
        }
        let cmt = self
            .app_cmt_entry
            .get()
            .map(|e| e.text().trim().to_string())
            .unwrap_or_default();
        if !cmt.is_empty() {
            push_flag(&mut cmd, "--comment", &cmt);
        }
        let args = self
            .app_args_entry
            .get()
            .map(|e| e.text().trim().to_string())
            .unwrap_or_default();
        if !args.is_empty() {
            push_flag(&mut cmd, "--args", &args);
        }
        let wm = self
            .app_wm_entry
            .get()
            .map(|e| e.text().trim().to_string())
            .unwrap_or_default();
        if !wm.is_empty() {
            push_flag(&mut cmd, "--wm-class", &wm);
        }
        if self
            .app_term_sw
            .get()
            .map(|s| s.is_active())
            .unwrap_or(false)
        {
            cmd.push("--terminal".to_string());
        }
        let selected_icon = self.app_selected_icon.borrow().clone();
        if !selected_icon.is_empty() {
            push_flag(&mut cmd, "--icon-path", &selected_icon);
        }
        if overwrite {
            cmd.push("--overwrite".to_string());
        }

        let pin_now = self
            .app_pin_sw
            .get()
            .map(|s| s.is_active())
            .unwrap_or(false);
        let is_arch_now = self.app_is_archive.get();
        if let Some(btn) = self.app_create_btn.get() {
            btn.set_sensitive(false);
            btn.set_label(if overwrite {
                "正在覆盖…"
            } else if is_arch_now {
                "正在解压…"
            } else {
                "正在安装…"
            });
        }
        if let Some(btn) = self.app_overwrite_btn.get() {
            btn.set_sensitive(false);
        }
        self.set_app_status(
            "info",
            if is_arch_now {
                "正在解压压缩包并生成 .desktop…"
            } else {
                "正在复制二进制并生成 .desktop…"
            },
        );

        let st = self.clone();
        let timeout = if is_arch_now { 180_000 } else { 60_000 };
        spawn_async(
            move || {
                let res = run_desktop_json(&cmd, timeout);
                if res.get("ok").and_then(Value::as_bool).unwrap_or(false) && pin_now {
                    if let Some(entry) = res.get("entry") {
                        pin_entry_to_dock(entry);
                    }
                }
                res
            },
            move |res| {
                if let Some(btn) = st.app_create_btn.get() {
                    btn.set_sensitive(true);
                }
                if let Some(btn) = st.app_overwrite_btn.get() {
                    btn.set_sensitive(true);
                }
                if !res.get("ok").and_then(Value::as_bool).unwrap_or(false) {
                    if let Some(btn) = st.app_create_btn.get() {
                        btn.set_label(if st.app_is_archive.get() {
                            "解压并创建 Desktop"
                        } else {
                            "复制并创建 Desktop"
                        });
                    }
                    if res.get("duplicate").and_then(Value::as_bool).unwrap_or(false) {
                        if let Some(btn) = st.app_overwrite_btn.get() {
                            btn.set_visible(true);
                        }
                    }
                    let err = json_str(&res, "error", "创建失败");
                    st.set_app_status("error", &err);
                    return;
                }
                let entry = res
                    .get("entry")
                    .cloned()
                    .unwrap_or_else(|| json!({}));
                *st.app_last_entry.borrow_mut() = Some(entry.clone());
                if let Some(btn) = st.app_overwrite_btn.get() {
                    btn.set_visible(false);
                }
                if let Some(btn) = st.app_launch_new_btn.get() {
                    btn.set_visible(true);
                }
                let ename = json_str(&entry, "name", &name);
                let bpath = json_str(&entry, "binaryPath", &dst);
                st.set_app_status(
                    "success",
                    &format!(
                        "已{}「{}」→ {}",
                        if overwrite { "覆盖更新" } else { "创建" },
                        ename,
                        bpath
                    ),
                );
                if let Some(btn) = st.app_create_btn.get() {
                    btn.remove_css_class("cs-btn-primary");
                    btn.add_css_class("cs-btn-success");
                    btn.set_label(if overwrite {
                        "✓ 更新成功"
                    } else {
                        "✓ 创建成功"
                    });
                }
                if let Some(id) = st.app_created_timer.borrow_mut().take() {
                    id.remove();
                }
                let st_timer = st.clone();
                let sid = glib::timeout_add_local_once(Duration::from_millis(2500), move || {
                    st_timer.reset_create_btn();
                });
                *st.app_created_timer.borrow_mut() = Some(sid);
                st.apps_refresh_managed();
            },
        );
    }

    fn reset_create_btn(&self) {
        *self.app_created_timer.borrow_mut() = None;
        if let Some(btn) = self.app_create_btn.get() {
            btn.remove_css_class("cs-btn-success");
            btn.add_css_class("cs-btn-primary");
            btn.set_label(if self.app_is_archive.get() {
                "解压并创建 Desktop"
            } else {
                "复制并创建 Desktop"
            });
        }
    }

    fn apps_launch_entry(&self, entry: Option<&Value>) {
        let Some(entry) = entry else {
            return;
        };
        let did = json_string_or_empty(entry, "desktopId").trim().to_string();
        let bpath = json_string_or_empty(entry, "binaryPath").trim().to_string();
        if !did.is_empty() && which("gtk-launch").is_some() {
            launch_detached(&str_args(&["gtk-launch", &did]));
        } else if !bpath.is_empty() {
            launch_detached(&[bpath]);
        }
    }

    pub(crate) fn apps_refresh_managed(self: &Rc<Self>) {
        let st = self.clone();
        spawn_async(
            move || {
                let args = str_args(&["list"]);
                let res = run_desktop_json(&args, 8000);
                if res.get("ok").and_then(Value::as_bool).unwrap_or(false) {
                    res.get("entries")
                        .and_then(Value::as_array)
                        .cloned()
                        .unwrap_or_default()
                } else {
                    Vec::new()
                }
            },
            move |entries| {
                if let Some(hdr) = st.app_managed_hdr.get() {
                    hdr.set_text(&format!("已创建的自定义应用（{}）", entries.len()));
                }
                let Some(card) = st.app_managed_card.get() else {
                    return;
                };
                clear_box(card);
                if entries.is_empty() {
                    card.append(&make_row(
                        "尚未创建自定义应用",
                        "在上方选择下载好的二进制文件即可一键复制并生成 .desktop 快捷方式",
                    ));
                    return;
                }
                for (i, ent) in entries.iter().enumerate() {
                    if i > 0 {
                        add_divider(card);
                    }
                    let row = gtk::Box::new(gtk::Orientation::Horizontal, 10);
                    row.add_css_class("cs-row");

                    let ip = json_string_or_empty(ent, "iconPath");
                    let im = if !ip.is_empty() && Path::new(&ip).is_file() {
                        gtk::Image::from_file(&ip)
                    } else {
                        gtk::Image::from_icon_name(
                            "application-x-executable-symbolic",
                        )
                    };
                    im.set_pixel_size(30);
                    row.append(&im);

                    let info = gtk::Box::new(gtk::Orientation::Vertical, 2);
                    info.set_hexpand(true);
                    let t = gtk::Label::new(Some(&json_string_or_empty(ent, "name")));
                    t.set_xalign(0.0);
                    t.add_css_class("cs-row-title");
                    info.append(&t);
                    let bpath = json_string_or_empty(ent, "binaryPath");
                    let dpath = json_string_or_empty(ent, "desktopPath");
                    let sub = gtk::Label::new(Some(if !bpath.is_empty() {
                        &bpath
                    } else {
                        &dpath
                    }));
                    sub.set_xalign(0.0);
                    sub.set_ellipsize(pango::EllipsizeMode::Middle);
                    sub.add_css_class("cs-mono");
                    info.append(&sub);
                    row.append(&info);

                    let b_run = gtk::Button::with_label("启动");
                    b_run.add_css_class("cs-btn");
                    {
                        let st2 = st.clone();
                        let e = ent.clone();
                        b_run.connect_clicked(move |_| st2.apps_launch_entry(Some(&e)));
                    }
                    row.append(&b_run);

                    let b_pin = gtk::Button::with_label("固定");
                    b_pin.add_css_class("cs-btn");
                    {
                        let st2 = st.clone();
                        let e = ent.clone();
                        b_pin.connect_clicked(move |_| {
                            let e2 = e.clone();
                            spawn_bg(move || pin_entry_to_dock(&e2));
                            st2.set_app_status(
                                "success",
                                &format!("已将「{}」固定到底栏", json_str(&e, "name", "")),
                            );
                        });
                    }
                    row.append(&b_pin);

                    let b_del = gtk::Button::with_label("删除");
                    b_del.add_css_class("cs-btn-danger");
                    {
                        let st2 = st.clone();
                        let e = ent.clone();
                        b_del.connect_clicked(move |_| st2.apps_remove_entry(&e));
                    }
                    row.append(&b_del);

                    card.append(&row);
                }
            },
        );
    }

    fn apps_remove_entry(self: &Rc<Self>, entry: &Value) {
        let dp = json_string_or_empty(entry, "desktopPath");
        if dp.is_empty() {
            return;
        }
        let name = json_string_or_empty(entry, "name");
        let args = str_args(&["remove", "--desktop-path", &dp, "--delete-binary"]);
        let st = self.clone();
        spawn_async(
            move || run_desktop_json(&args, 10_000),
            move |res| {
                if res.get("ok").and_then(Value::as_bool).unwrap_or(false) {
                    st.set_app_status(
                        "success",
                        &format!("已删除「{name}」快捷方式及二进制副本"),
                    );
                    st.apps_refresh_managed();
                } else {
                    let err = json_str(&res, "error", "删除失败");
                    st.set_app_status("error", &err);
                }
            },
        );
    }

    // =========================================================================
    // Page 7b: Startup Apps & Systemd Session Manager
    // =========================================================================
    pub(crate) fn build_autostart_page(self: &Rc<Self>) -> gtk::Box {
        let box_ = gtk::Box::new(gtk::Orientation::Vertical, 12);

        box_.append(&make_section_label("Systemd 图形会话管理器"));
        let st_card = make_card();

        let st_top = gtk::Box::new(gtk::Orientation::Horizontal, 8);
        st_top.add_css_class("cs-row");
        let sess_pill = gtk::Label::new(Some("clarity-session: 检测中"));
        sess_pill.add_css_class("cs-pill-off");
        let _ = self.as_sess_pill.set(sess_pill.clone());
        st_top.append(&sess_pill);
        let xdg_pill = gtk::Label::new(Some("xdg-autostart: 检测中"));
        xdg_pill.add_css_class("cs-pill-off");
        let _ = self.as_xdg_pill.set(xdg_pill.clone());
        st_top.append(&xdg_pill);
        let summary_lbl = gtk::Label::new(Some(""));
        summary_lbl.add_css_class("cs-muted");
        summary_lbl.set_hexpand(true);
        summary_lbl.set_xalign(1.0);
        let _ = self.as_summary_lbl.set(summary_lbl.clone());
        st_top.append(&summary_lbl);
        st_card.append(&st_top);

        add_divider(&st_card);
        let st_btns = gtk::Box::new(gtk::Orientation::Horizontal, 8);
        st_btns.add_css_class("cs-row");
        let sync_btn = gtk::Button::with_label("立即触发开机自启目标");
        sync_btn.add_css_class("cs-btn-primary");
        sync_btn.set_tooltip_text(Some(
            "启动 clarity-session.target 与 xdg-desktop-autostart.target",
        ));
        {
            let st = self.clone();
            sync_btn.connect_clicked(move |_| st.as_start_session());
        }
        st_btns.append(&sync_btn);
        let reload_btn = gtk::Button::with_label("重载 systemd");
        reload_btn.add_css_class("cs-btn");
        {
            let st = self.clone();
            reload_btn.connect_clicked(move |_| st.as_daemon_reload());
        }
        st_btns.append(&reload_btn);
        let ref_btn = gtk::Button::with_label("刷新状态");
        ref_btn.add_css_class("cs-btn");
        {
            let st = self.clone();
            ref_btn.connect_clicked(move |_| st.as_refresh_all());
        }
        st_btns.append(&ref_btn);
        st_card.append(&st_btns);
        box_.append(&st_card);

        box_.append(&make_section_label("添加开机自启动应用"));
        let add_card = make_card();
        let pick_app_btn = gtk::Button::with_label("从已安装应用选择…");
        pick_app_btn.add_css_class("cs-btn-primary");
        {
            let st = self.clone();
            pick_app_btn.connect_clicked(move |_| st.as_open_app_picker());
        }
        add_card.append(&make_row_w(
            "快速选择应用",
            "自动读取桌面应用列表（含自定义 Desktop 应用）的名称、图标与命令",
            &pick_app_btn,
        ));
        add_divider(&add_card);

        let (r_aname, name_entry) = make_field_row("应用名称", "例如：FlClash / Magpie", false);
        let _ = self.as_name_entry.set(name_entry.clone());
        add_card.append(&r_aname);

        let browse_cmd_btn = gtk::Button::with_label("浏览程序…");
        browse_cmd_btn.add_css_class("cs-btn");
        {
            let st = self.clone();
            browse_cmd_btn.connect_clicked(move |_| st.as_pick_binary());
        }
        let (r_aexec, exec_entry) = make_field_row_extra(
            "启动命令",
            "/path/to/app --flag",
            true,
            &browse_cmd_btn,
        );
        let _ = self.as_exec_entry.set(exec_entry.clone());
        add_card.append(&r_aexec);

        add_divider(&add_card);
        let delay_box = gtk::Box::new(gtk::Orientation::Horizontal, 6);
        self.as_delay_buttons.borrow_mut().clear();
        for (sec, slbl) in [
            (0_i64, "立即"),
            (3, "延迟 3s"),
            (5, "延迟 5s"),
            (10, "延迟 10s"),
        ] {
            let db = gtk::Button::with_label(slbl);
            db.add_css_class("cs-chip");
            if sec == self.as_delay.get() {
                db.add_css_class("active");
            }
            {
                let st = self.clone();
                db.connect_clicked(move |_| st.as_set_delay(sec));
            }
            self.as_delay_buttons
                .borrow_mut()
                .insert(sec, db.clone());
            delay_box.append(&db);
        }
        let delay_spin = gtk::SpinButton::with_range(0.0, 300.0, 1.0);
        delay_spin.set_value(self.as_delay.get() as f64);
        delay_spin.set_tooltip_text(Some("自定义启动延迟秒数（0–300 秒）"));
        delay_spin.set_size_request(86, -1);
        {
            let st = self.clone();
            delay_spin.connect_value_changed(move |sp| {
                if st.syncing_controls.get() {
                    return;
                }
                st.as_set_delay(sp.value().round() as i64);
            });
        }
        let _ = self.as_delay_spin.set(delay_spin.clone());
        delay_box.append(&delay_spin);
        let sec_unit = gtk::Label::new(Some("秒"));
        sec_unit.add_css_class("cs-muted");
        delay_box.append(&sec_unit);
        add_card.append(&make_row_w(
            "启动延迟",
            "等待桌面与网络就绪后再启动（支持预设或自定义秒数）",
            &delay_box,
        ));
        add_divider(&add_card);

        let restart_sw = gtk::Switch::new();
        restart_sw.set_active(true);
        let _ = self.as_restart_sw.set(restart_sw.clone());
        add_card.append(&make_row_w(
            "崩溃自动重启",
            "通过 systemd Restart=on-failure 守护后台常驻应用",
            &restart_sw,
        ));
        add_divider(&add_card);

        let startnow_sw = gtk::Switch::new();
        startnow_sw.set_active(true);
        let _ = self.as_startnow_sw.set(startnow_sw.clone());
        add_card.append(&make_row_w(
            "添加后立即启动",
            "保存并启用 systemd 服务后立刻拉起运行",
            &startnow_sw,
        ));
        box_.append(&add_card);

        let action_bar = gtk::Box::new(gtk::Orientation::Horizontal, 8);
        action_bar.add_css_class("cs-action-bar");
        let status_lbl = gtk::Label::new(Some(
            "通过 systemd user 服务托管，随 Hyprland 会话自动启停",
        ));
        status_lbl.set_xalign(0.0);
        status_lbl.set_hexpand(true);
        status_lbl.set_ellipsize(pango::EllipsizeMode::Middle);
        status_lbl.add_css_class("cs-muted");
        let _ = self.as_status_lbl.set(status_lbl.clone());
        action_bar.append(&status_lbl);
        let add_btn = gtk::Button::with_label("添加到开机自启");
        add_btn.add_css_class("cs-btn-primary");
        {
            let st = self.clone();
            add_btn.connect_clicked(move |_| st.as_add_item());
        }
        let _ = self.as_add_btn.set(add_btn.clone());
        action_bar.append(&add_btn);
        let _ = self.as_action_bar.set(action_bar.clone());
        box_.append(&action_bar);

        let list_hdr = make_section_label("开机自启动应用");
        let _ = self.as_list_hdr.set(list_hdr.clone());
        box_.append(&list_hdr);
        let list_card = make_card();
        let _ = self.as_list_card.set(list_card.clone());
        box_.append(&list_card);

        let svc_hdr = make_section_label("用户 Systemd 服务");
        let _ = self.as_svc_hdr.set(svc_hdr.clone());
        box_.append(&svc_hdr);
        let svc_card = make_card();
        let _ = self.as_svc_card.set(svc_card.clone());
        box_.append(&svc_card);
        box_
    }

    fn as_set_status(&self, kind: &str, text: &str) {
        let Some(bar) = self.as_action_bar.get() else {
            return;
        };
        let Some(lbl) = self.as_status_lbl.get() else {
            return;
        };
        bar.remove_css_class("success");
        bar.remove_css_class("error");
        lbl.remove_css_class("cs-muted");
        lbl.remove_css_class("cs-ok-text");
        lbl.remove_css_class("cs-err-text");
        if kind == "success" {
            bar.add_css_class("success");
            lbl.add_css_class("cs-ok-text");
        } else if kind == "error" {
            bar.add_css_class("error");
            lbl.add_css_class("cs-err-text");
        } else {
            lbl.add_css_class("cs-muted");
        }
        lbl.set_text(text);
    }

    fn as_set_delay(&self, sec: i64) {
        let sec = sec.clamp(0, 300);
        self.as_delay.set(sec);
        let prev = self.syncing_controls.replace(true);
        if let Some(sp) = self.as_delay_spin.get() {
            if (sp.value().round() as i64) != sec {
                sp.set_value(sec as f64);
            }
        }
        self.syncing_controls.set(prev);
        let btns: Vec<(i64, gtk::Button)> = self
            .as_delay_buttons
            .borrow()
            .iter()
            .map(|(k, b)| (*k, b.clone()))
            .collect();
        for (k, b) in btns {
            if k == sec {
                b.add_css_class("active");
            } else {
                b.remove_css_class("active");
            }
        }
    }

    fn as_pick_binary(self: &Rc<Self>) {
        let dialog = gtk::FileDialog::new();
        dialog.set_title("选择自启动程序");
        let home = clarity_common::env::home_dir();
        let mut start = home.join(".local").join("bin");
        if !start.is_dir() {
            start = home;
        }
        dialog.set_initial_folder(Some(&gio::File::for_path(&start)));
        let st = self.clone();
        let keep = dialog.clone();
        dialog.open(
            Some(&self.window),
            None::<&gio::Cancellable>,
            move |res| {
                let _keep = &keep;
                if let Ok(gf) = res {
                    if let Some(p) = gf.path() {
                        let pstr = p.to_string_lossy().into_owned();
                        if let Some(e) = st.as_exec_entry.get() {
                            e.set_text(&pstr);
                        }
                        let name_empty = st
                            .as_name_entry
                            .get()
                            .map(|e| e.text().trim().is_empty())
                            .unwrap_or(true);
                        if name_empty {
                            if let Some(stem) = p.file_stem().and_then(|s| s.to_str()) {
                                if let Some(e) = st.as_name_entry.get() {
                                    e.set_text(&capitalize_py(stem));
                                }
                            }
                        }
                    }
                }
            },
        );
    }

    fn as_open_app_picker(self: &Rc<Self>) {
        let win = adw::Window::new();
        win.set_transient_for(Some(&self.window));
        win.set_modal(true);
        win.set_title(Some("选择已安装应用"));
        win.set_default_size(480, 520);

        let root = gtk::Box::new(gtk::Orientation::Vertical, 10);
        root.set_margin_top(14);
        root.set_margin_bottom(14);
        root.set_margin_start(14);
        root.set_margin_end(14);

        let hdr = gtk::Box::new(gtk::Orientation::Horizontal, 8);
        let search = gtk::SearchEntry::new();
        search.set_placeholder_text(Some("搜索应用名称或命令…"));
        search.set_hexpand(true);
        hdr.append(&search);
        let close_b = gtk::Button::with_label("关闭");
        close_b.add_css_class("cs-btn");
        {
            let w = win.clone();
            close_b.connect_clicked(move |_| w.close());
        }
        hdr.append(&close_b);
        root.append(&hdr);

        let scroll = gtk::ScrolledWindow::new();
        scroll.set_vexpand(true);
        let list_box = gtk::Box::new(gtk::Orientation::Vertical, 4);
        scroll.set_child(Some(&list_box));
        root.append(&scroll);
        win.set_content(Some(&root));

        let apps_store: Rc<RefCell<Vec<Value>>> = Rc::new(RefCell::new(Vec::new()));
        let render: Rc<dyn Fn(&[Value], &str)> = {
            let st = self.clone();
            let list_box = list_box.clone();
            let win = win.clone();
            Rc::new(move |apps: &[Value], query: &str| {
                clear_box(&list_box);
                let q = query.trim().to_lowercase();
                let shown: Vec<&Value> = apps
                    .iter()
                    .filter(|a| {
                        if q.is_empty() {
                            return true;
                        }
                        json_string_or_empty(a, "name")
                            .to_lowercase()
                            .contains(&q)
                            || json_string_or_empty(a, "exec")
                                .to_lowercase()
                                .contains(&q)
                    })
                    .collect();
                if shown.is_empty() {
                    let lbl = gtk::Label::new(Some("未找到匹配的应用"));
                    lbl.add_css_class("cs-muted");
                    list_box.append(&lbl);
                    return;
                }
                for app_info in shown.into_iter().take(80) {
                    let btn = gtk::Button::new();
                    btn.add_css_class("cs-btn");
                    let row = gtk::Box::new(gtk::Orientation::Horizontal, 10);
                    let ic_str = json_string_or_empty(app_info, "icon");
                    let im = if ic_str.starts_with('/') && Path::new(&ic_str).is_file() {
                        gtk::Image::from_file(&ic_str)
                    } else {
                        gtk::Image::from_icon_name(if ic_str.is_empty() {
                            "application-x-executable-symbolic"
                        } else {
                            &ic_str
                        })
                    };
                    im.set_pixel_size(24);
                    row.append(&im);
                    let col = gtk::Box::new(gtk::Orientation::Vertical, 1);
                    col.set_hexpand(true);
                    let l1 = gtk::Label::new(Some(&json_string_or_empty(app_info, "name")));
                    l1.set_xalign(0.0);
                    l1.add_css_class("cs-row-title");
                    col.append(&l1);
                    let l2 = gtk::Label::new(Some(&json_string_or_empty(app_info, "exec")));
                    l2.set_xalign(0.0);
                    l2.set_ellipsize(pango::EllipsizeMode::End);
                    l2.add_css_class("cs-mono");
                    col.append(&l2);
                    row.append(&col);
                    btn.set_child(Some(&row));
                    {
                        let st2 = st.clone();
                        let win2 = win.clone();
                        let info = app_info.clone();
                        btn.connect_clicked(move |_| {
                            let nm = json_string_or_empty(&info, "name");
                            let ex = json_string_or_empty(&info, "exec");
                            let ic = json_string_or_empty(&info, "icon");
                            if let Some(e) = st2.as_name_entry.get() {
                                e.set_text(&nm);
                            }
                            if let Some(e) = st2.as_exec_entry.get() {
                                e.set_text(&ex);
                            }
                            *st2.as_icon.borrow_mut() = if ic.is_empty() {
                                "system-run-symbolic".to_string()
                            } else {
                                ic
                            };
                            win2.close();
                        });
                    }
                    list_box.append(&btn);
                }
            })
        };

        {
            let render_s = render.clone();
            let store_s = apps_store.clone();
            search.connect_search_changed(move |e| {
                let q = e.text().to_string();
                render_s(&store_s.borrow(), &q);
            });
        }

        let loading = gtk::Label::new(Some("正在加载已安装应用列表…"));
        loading.add_css_class("cs-muted");
        list_box.append(&loading);
        win.present();

        let apps_args = str_args(&["list-apps"]);
        let render_done = render.clone();
        let store_done = apps_store.clone();
        let search_done = search.clone();
        let st_done = self.clone();
        spawn_async(
            move || {
                let res = run_autostart_json(&apps_args, 10_000);
                if res.get("ok").and_then(Value::as_bool).unwrap_or(false) {
                    res.get("apps")
                        .and_then(Value::as_array)
                        .cloned()
                        .unwrap_or_default()
                } else {
                    Vec::new()
                }
            },
            move |apps| {
                *store_done.borrow_mut() = apps.clone();
                *st_done.as_installed_apps.borrow_mut() = apps.clone();
                let q = search_done.text().to_string();
                render_done(&apps, &q);
            },
        );
    }

    fn as_start_session(self: &Rc<Self>) {
        self.as_set_status(
            "info",
            "正在触发 clarity-session.target 与 xdg-desktop-autostart.target…",
        );
        let st = self.clone();
        let args = str_args(&["start-session"]);
        spawn_async(
            move || run_autostart_json(&args, 10_000),
            move |res| {
                if res.get("ok").and_then(Value::as_bool).unwrap_or(false) {
                    let msg = json_str(&res, "message", "已触发开机自启目标");
                    st.as_set_status("success", &msg);
                    let st2 = st.clone();
                    glib::timeout_add_local_once(Duration::from_millis(700), move || {
                        st2.as_refresh_all();
                    });
                } else {
                    let err = json_str(&res, "error", "触发失败");
                    st.as_set_status("error", &err);
                }
            },
        );
    }

    fn as_daemon_reload(self: &Rc<Self>) {
        let st = self.clone();
        let args = str_args(&["daemon-reload"]);
        spawn_async(
            move || run_autostart_json(&args, 10_000),
            move |res| {
                if res.get("ok").and_then(Value::as_bool).unwrap_or(false) {
                    st.as_set_status("success", "已重载 systemd --user 配置");
                    st.as_refresh_all();
                } else {
                    let err = json_str(&res, "error", "重载失败");
                    st.as_set_status("error", &err);
                }
            },
        );
    }

    fn as_add_item(self: &Rc<Self>) {
        if let Some(sp) = self.as_delay_spin.get() {
            sp.update();
            let v = (sp.value().round() as i64).clamp(0, 300);
            self.as_delay.set(v);
        }
        let name = self
            .as_name_entry
            .get()
            .map(|e| e.text().trim().to_string())
            .unwrap_or_default();
        let exec_cmd = self
            .as_exec_entry
            .get()
            .map(|e| e.text().trim().to_string())
            .unwrap_or_default();
        if name.is_empty() {
            self.as_set_status("error", "请填写应用名称");
            return;
        }
        if exec_cmd.is_empty() {
            self.as_set_status("error", "请填写启动命令");
            return;
        }
        let icon = {
            let ic = self.as_icon.borrow().clone();
            if ic.is_empty() {
                "system-run-symbolic".to_string()
            } else {
                ic
            }
        };
        let mut cmd = vec![
            "add".to_string(),
            "--name".to_string(),
            name.clone(),
            "--exec".to_string(),
            exec_cmd,
            "--icon".to_string(),
            icon,
            "--delay".to_string(),
            self.as_delay.get().to_string(),
        ];
        if self
            .as_restart_sw
            .get()
            .map(|s| s.is_active())
            .unwrap_or(false)
        {
            cmd.push("--restart".to_string());
        }
        if self
            .as_startnow_sw
            .get()
            .map(|s| s.is_active())
            .unwrap_or(false)
        {
            cmd.push("--start-now".to_string());
        }
        if let Some(btn) = self.as_add_btn.get() {
            btn.set_sensitive(false);
        }
        self.as_set_status(
            "info",
            &format!("正在创建并启用 {name} 的 systemd 自启服务…"),
        );
        let st = self.clone();
        spawn_async(
            move || run_autostart_json(&cmd, 12_000),
            move |res| {
                if let Some(btn) = st.as_add_btn.get() {
                    btn.set_sensitive(true);
                }
                if !res.get("ok").and_then(Value::as_bool).unwrap_or(false) {
                    let err = json_str(&res, "error", "添加失败");
                    st.as_set_status("error", &err);
                    return;
                }
                let unit = json_str(&res, "unit", &name);
                st.as_set_status("success", &format!("已添加开机自启：{unit}"));
                if let Some(e) = st.as_name_entry.get() {
                    e.set_text("");
                }
                if let Some(e) = st.as_exec_entry.get() {
                    e.set_text("");
                }
                *st.as_icon.borrow_mut() = "system-run-symbolic".to_string();
                let st2 = st.clone();
                glib::timeout_add_local_once(Duration::from_millis(400), move || {
                    st2.as_refresh_all();
                });
            },
        );
    }

    fn as_set_pill(&self, lbl: &gtk::Label, text: &str, state: &str) {
        lbl.remove_css_class("cs-pill-on");
        lbl.remove_css_class("cs-pill-err");
        lbl.remove_css_class("cs-pill-off");
        if state == "active" {
            lbl.add_css_class("cs-pill-on");
        } else if state == "failed" {
            lbl.add_css_class("cs-pill-err");
        } else {
            lbl.add_css_class("cs-pill-off");
        }
        lbl.set_text(text);
    }

    pub(crate) fn as_refresh_all(self: &Rc<Self>) {
        let st = self.clone();
        spawn_async(
            move || {
                let st_args = str_args(&["status"]);
                let ls_args = str_args(&["list"]);
                let status = run_autostart_json(&st_args, 8000);
                let list = run_autostart_json(&ls_args, 8000);
                (status, list)
            },
            move |(status, list)| {
                if status.get("ok").and_then(Value::as_bool).unwrap_or(false) {
                    let cs = json_str(&status, "claritySession", "inactive");
                    let xs = json_str(&status, "xdgAutostart", "inactive");
                    if let Some(pill) = st.as_sess_pill.get() {
                        let text = if cs == "active" {
                            "clarity-session: 已激活".to_string()
                        } else {
                            format!("clarity-session: {cs}")
                        };
                        st.as_set_pill(pill, &text, &cs);
                    }
                    if let Some(pill) = st.as_xdg_pill.get() {
                        let text = if xs == "active" {
                            "xdg-autostart: 已激活".to_string()
                        } else {
                            format!("xdg-autostart: {xs}")
                        };
                        st.as_set_pill(pill, &text, &xs);
                    }
                    if let Some(lbl) = st.as_summary_lbl.get() {
                        lbl.set_text(&format!(
                            "已启用 {}/{} · 运行中 {} · 失败 {}",
                            json_i64(&status, "autostartEnabled", 0),
                            json_i64(&status, "autostartTotal", 0),
                            json_i64(&status, "autostartRunning", 0),
                            json_i64(&status, "failedCount", 0)
                        ));
                    }
                }
                let items: Vec<Value> = if list.get("ok").and_then(Value::as_bool).unwrap_or(false)
                {
                    list.get("items")
                        .and_then(Value::as_array)
                        .cloned()
                        .unwrap_or_default()
                } else {
                    Vec::new()
                };
                let autostart_items: Vec<Value> = items
                    .iter()
                    .filter(|x| x.get("group").and_then(Value::as_str) == Some("autostart"))
                    .cloned()
                    .collect();
                let svc_items: Vec<Value> = items
                    .iter()
                    .filter(|x| x.get("group").and_then(Value::as_str) == Some("services"))
                    .cloned()
                    .collect();
                if let Some(hdr) = st.as_list_hdr.get() {
                    hdr.set_text(&format!("开机自启动应用（{}）", autostart_items.len()));
                }
                if let Some(card) = st.as_list_card.get() {
                    st.as_render_rows(card, &autostart_items, "暂无开机自启动应用");
                }
                if let Some(hdr) = st.as_svc_hdr.get() {
                    hdr.set_text(&format!("用户 Systemd 服务（{}）", svc_items.len()));
                }
                if let Some(card) = st.as_svc_card.get() {
                    st.as_render_rows(card, &svc_items, "暂无其他用户 systemd 单元");
                }
            },
        );
    }

    fn as_render_rows(
        self: &Rc<Self>,
        card: &gtk::Box,
        items: &[Value],
        empty_text: &str,
    ) {
        clear_box(card);
        if items.is_empty() {
            card.append(&make_row(empty_text, ""));
            return;
        }
        for (i, item) in items.iter().enumerate() {
            if i > 0 {
                add_divider(card);
            }
            let row = gtk::Box::new(gtk::Orientation::Horizontal, 10);
            row.add_css_class("cs-row");

            let ic_str = json_string_or_empty(item, "icon");
            let im = if ic_str.starts_with('/') && Path::new(&ic_str).is_file() {
                gtk::Image::from_file(&ic_str)
            } else {
                gtk::Image::from_icon_name(if ic_str.is_empty() {
                    "system-run-symbolic"
                } else {
                    &ic_str
                })
            };
            im.set_pixel_size(24);
            row.append(&im);

            let info = gtk::Box::new(gtk::Orientation::Vertical, 2);
            info.set_hexpand(true);

            let top_line = gtk::Box::new(gtk::Orientation::Horizontal, 6);
            let name_lbl = gtk::Label::new(Some(&json_string_or_empty(item, "name")));
            name_lbl.set_xalign(0.0);
            name_lbl.set_ellipsize(pango::EllipsizeMode::End);
            name_lbl.add_css_class("cs-row-title");
            top_line.append(&name_lbl);

            let src_lbl = gtk::Label::new(Some(&json_string_or_empty(item, "sourceLabel")));
            src_lbl.add_css_class("cs-pill-off");
            top_line.append(&src_lbl);

            let st_state = json_str(item, "activeState", "inactive");
            let st_text = if st_state == "active" {
                "运行中"
            } else if st_state == "failed" {
                "失败"
            } else {
                "未运行"
            };
            let st_pill = gtk::Label::new(None);
            self.as_set_pill(&st_pill, st_text, &st_state);
            top_line.append(&st_pill);
            info.append(&top_line);

            let mut sub_parts: Vec<String> = Vec::new();
            let first = {
                let ex = json_string_or_empty(item, "exec");
                if !ex.is_empty() {
                    ex
                } else {
                    let cm = json_string_or_empty(item, "comment");
                    if !cm.is_empty() {
                        cm
                    } else {
                        json_string_or_empty(item, "unit")
                    }
                }
            };
            sub_parts.push(first);
            let delay = json_i64(item, "delay", 0);
            if delay > 0 {
                sub_parts.push(format!("延迟 {delay}s"));
            }
            if json_bool(item, "restart", false) {
                sub_parts.push("自动重启".to_string());
            }
            let sub_text = sub_parts
                .into_iter()
                .filter(|p| !p.is_empty())
                .collect::<Vec<_>>()
                .join(" · ");
            let sub_lbl = gtk::Label::new(Some(&sub_text));
            sub_lbl.set_xalign(0.0);
            sub_lbl.set_ellipsize(pango::EllipsizeMode::Middle);
            sub_lbl.add_css_class("cs-mono");
            info.append(&sub_lbl);
            row.append(&info);

            let unit = json_string_or_empty(item, "unit");
            let is_running = st_state == "active";
            let op_btn = gtk::Button::with_label(if is_running { "停止" } else { "启动" });
            op_btn.add_css_class("cs-btn");
            {
                let st2 = self.clone();
                let u = unit.clone();
                let op = if is_running { "stop" } else { "start" };
                op_btn.connect_clicked(move |_| st2.as_unit_action(&u, op));
            }
            row.append(&op_btn);

            let log_btn = gtk::Button::with_label("日志");
            log_btn.add_css_class("cs-btn");
            {
                let st2 = self.clone();
                let u = unit.clone();
                let nm = {
                    let n = json_string_or_empty(item, "name");
                    if n.is_empty() {
                        unit.clone()
                    } else {
                        n
                    }
                };
                log_btn.connect_clicked(move |_| st2.as_show_logs(&u, &nm));
            }
            row.append(&log_btn);

            if json_bool(item, "removable", false) {
                let del_btn = gtk::Button::with_label("删除");
                del_btn.add_css_class("cs-btn-danger");
                {
                    let st2 = self.clone();
                    let it = item.clone();
                    del_btn.connect_clicked(move |_| st2.as_remove_item(&it));
                }
                row.append(&del_btn);
            }

            let sw = gtk::Switch::new();
            sw.set_valign(gtk::Align::Center);
            sw.set_active(json_bool(item, "enabled", false));
            {
                let st2 = self.clone();
                let it = item.clone();
                sw.connect_state_set(move |_sw, state| {
                    st2.as_toggle_item(&it, state);
                    glib::Propagation::Proceed
                });
            }
            row.append(&sw);

            card.append(&row);
        }
    }

    fn as_toggle_item(self: &Rc<Self>, item: &Value, enabled: bool) {
        let kind = json_string_or_empty(item, "kind");
        let id = json_string_or_empty(item, "id");
        let name = json_string_or_empty(item, "name");
        let st = self.clone();
        let cmd = str_args(&[
            "toggle",
            "--kind",
            &kind,
            "--id",
            &id,
            "--enabled",
            if enabled { "true" } else { "false" },
        ]);
        spawn_async(
            move || run_autostart_json(&cmd, 8000),
            move |res| {
                if res.get("ok").and_then(Value::as_bool).unwrap_or(false) {
                    st.as_set_status(
                        "success",
                        &format!(
                            "已{}「{}」开机自启",
                            if enabled { "启用" } else { "禁用" },
                            name
                        ),
                    );
                } else {
                    let err = json_str(&res, "error", "切换失败");
                    st.as_set_status("error", &err);
                }
                st.as_refresh_all();
            },
        );
    }

    fn as_unit_action(self: &Rc<Self>, unit: &str, op: &str) {
        self.as_set_status("info", &format!("正在对 {unit} 执行 {op}…"));
        let st = self.clone();
        let u = unit.to_string();
        let o = op.to_string();
        let cmd = str_args(&["action", "--unit", unit, "--op", op]);
        spawn_async(
            move || run_autostart_json(&cmd, 10_000),
            move |res| {
                if res.get("ok").and_then(Value::as_bool).unwrap_or(false) {
                    st.as_set_status("success", &format!("已对 {u} 执行 {o}"));
                    let st2 = st.clone();
                    glib::timeout_add_local_once(Duration::from_millis(600), move || {
                        st2.as_refresh_all();
                    });
                } else {
                    let err = json_str(&res, "error", &format!("{o} 失败"));
                    st.as_set_status("error", &err);
                }
            },
        );
    }

    fn as_remove_item(self: &Rc<Self>, item: &Value) {
        let kind = json_string_or_empty(item, "kind");
        let id = json_string_or_empty(item, "id");
        let name = json_string_or_empty(item, "name");
        let st = self.clone();
        let cmd = str_args(&["remove", "--kind", &kind, "--id", &id]);
        spawn_async(
            move || run_autostart_json(&cmd, 10_000),
            move |res| {
                if res.get("ok").and_then(Value::as_bool).unwrap_or(false) {
                    st.as_set_status("success", &format!("已移除「{name}」开机自启"));
                    st.as_refresh_all();
                } else {
                    let err = json_str(&res, "error", "移除失败");
                    st.as_set_status("error", &err);
                }
            },
        );
    }

    fn as_show_logs(self: &Rc<Self>, unit: &str, title: &str) {
        let win = adw::Window::new();
        win.set_transient_for(Some(&self.window));
        win.set_modal(true);
        win.set_title(Some(&format!("日志 — {title}")));
        win.set_default_size(680, 440);

        let root = gtk::Box::new(gtk::Orientation::Vertical, 10);
        root.set_margin_top(14);
        root.set_margin_bottom(14);
        root.set_margin_start(14);
        root.set_margin_end(14);

        let hdr = gtk::Box::new(gtk::Orientation::Horizontal, 8);
        let lbl = gtk::Label::new(Some(&format!("journalctl --user -u {unit}")));
        lbl.set_xalign(0.0);
        lbl.set_hexpand(true);
        lbl.add_css_class("cs-mono");
        hdr.append(&lbl);
        let close_b = gtk::Button::with_label("关闭");
        close_b.add_css_class("cs-btn");
        {
            let w = win.clone();
            close_b.connect_clicked(move |_| w.close());
        }
        hdr.append(&close_b);
        root.append(&hdr);

        let scroll = gtk::ScrolledWindow::new();
        scroll.set_vexpand(true);
        let tv = gtk::TextView::new();
        tv.set_editable(false);
        tv.set_monospace(true);
        tv.set_wrap_mode(gtk::WrapMode::WordChar);
        tv.buffer().set_text("正在读取日志…");
        scroll.set_child(Some(&tv));
        root.append(&scroll);
        win.set_content(Some(&root));
        win.present();

        let args = str_args(&["logs", "--unit", unit, "--lines", "80"]);
        let tv_done = tv.clone();
        spawn_async(
            move || run_autostart_json(&args, 8000),
            move |res| {
                let txt = if res.get("ok").and_then(Value::as_bool).unwrap_or(false) {
                    json_str(&res, "logs", "")
                } else {
                    json_str(&res, "error", "读取失败")
                };
                tv_done.buffer().set_text(&txt);
            },
        );
    }
}
