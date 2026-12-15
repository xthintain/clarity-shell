//! Sidebar rendering: quick-access pins, LFU recent, built-in places and
//! mounted volumes, plus the sidebar right-click menu.

use std::collections::HashSet;
use std::fs;
use std::path::{Path, PathBuf};

use clarity_common::env;
use clarity_common::gdk;
use clarity_common::gio::prelude::*;
use clarity_common::pango;
use gtk4 as gtk;
use gtk4::prelude::*;

use crate::actions::add_menu_action;
use crate::model::MAX_RECENT_DIRS;
use crate::ops;
use crate::window::{display_name, Inner};

impl Inner {
    fn add_side_hdr(&self, text: &str) {
        let lbl = gtk::Label::new(Some(text));
        lbl.set_xalign(0.0);
        lbl.add_css_class("cf-side-hdr");
        self.ui.sidebar_box.append(&lbl);
    }

    fn add_side_item(
        &self,
        label: &str,
        icon_name: &str,
        path: &Path,
        section: &'static str,
        badge: &str,
        tooltip: &str,
    ) {
        let btn = gtk::Button::new();
        btn.add_css_class("cf-side-btn");
        {
            let cur = self.current_dir.borrow();
            if *cur == path {
                btn.add_css_class("active");
            }
        }
        if !tooltip.is_empty() {
            btn.set_tooltip_text(Some(tooltip));
        }
        let box_ = gtk::Box::new(gtk::Orientation::Horizontal, 8);
        let img = gtk::Image::from_icon_name(icon_name);
        img.set_pixel_size(15);
        let lbl = gtk::Label::new(Some(label));
        lbl.set_xalign(0.0);
        lbl.set_hexpand(true);
        lbl.set_ellipsize(pango::EllipsizeMode::End);
        box_.append(&img);
        box_.append(&lbl);
        if !badge.is_empty() {
            let bl = gtk::Label::new(Some(badge));
            bl.set_xalign(1.0);
            bl.add_css_class("cf-side-badge");
            box_.append(&bl);
        }
        btn.set_child(Some(&box_));

        {
            let weak_click = self.self_weak.clone();
            let click_path = path.to_path_buf();
            btn.connect_clicked(move |_| {
                if let Some(inner) = weak_click.upgrade() {
                    inner.open_place(&click_path);
                }
            });
        }

        let rclick = gtk::GestureClick::new();
        rclick.set_button(3);
        {
            let weak_rc = self.self_weak.clone();
            let rc_path = path.to_path_buf();
            rclick.connect_pressed(move |gesture, _n_press, x, y| {
                if let Some(inner) = weak_rc.upgrade() {
                    if let Some(parent_btn) = gesture.widget() {
                        inner.show_side_context_menu(&parent_btn, &rc_path, section, x, y);
                    }
                }
            });
        }
        btn.add_controller(rclick);

        self.ui.sidebar_box.append(&btn);
    }

    pub(crate) fn rebuild_sidebar(&self) {
        while let Some(child) = self.ui.sidebar_box.first_child() {
            self.ui.sidebar_box.remove(&child);
        }

        let home = env::home_dir();
        let trash = ops::trash_dir();

        // 1. Quick Access (user-pinned directories)
        self.add_side_hdr("快捷访问");
        let pinned: Vec<String> = self.places.borrow().pinned.clone();
        let valid_pins: Vec<PathBuf> = pinned
            .into_iter()
            .map(PathBuf::from)
            .filter(|p| p.is_dir())
            .collect();
        if !valid_pins.is_empty() {
            for p in valid_pins {
                let label = display_name(&p);
                let tip = p.to_string_lossy().into_owned();
                self.add_side_item(&label, "starred-symbolic", &p, "pinned", "", &tip);
            }
        } else {
            let hint = gtk::Label::new(Some("点 ★ 或右键目录固定"));
            hint.set_xalign(0.0);
            hint.add_css_class("cf-side-hint");
            hint.set_ellipsize(pango::EllipsizeMode::End);
            self.ui.sidebar_box.append(&hint);
        }

        // 2. Recent Directories (max 5, LFU eviction)
        let rec_items: Vec<crate::model::RecentEntry> = self
            .places
            .borrow()
            .recent_sorted()
            .into_iter()
            .filter(|r| Path::new(&r.path).is_dir())
            .collect();
        if !rec_items.is_empty() {
            self.add_side_hdr("最近访问");
            for r in rec_items.iter().take(MAX_RECENT_DIRS) {
                let p = PathBuf::from(&r.path);
                let cnt = r.count;
                let label = display_name(&p);
                let badge = if cnt > 1 {
                    format!("×{cnt}")
                } else {
                    String::new()
                };
                let tip = format!("{}\n访问 {} 次（右键可固定到快捷访问）", p.display(), cnt);
                self.add_side_item(
                    &label,
                    "document-open-recent-symbolic",
                    &p,
                    "recent",
                    &badge,
                    &tip,
                );
            }
        }

        // 3. Standard Built-in Places
        self.add_side_hdr("位置");
        let places: [(&str, &str, PathBuf); 6] = [
            ("主目录", "user-home-symbolic", home.clone()),
            ("桌面", "user-desktop-symbolic", home.join("Desktop")),
            ("文档", "folder-documents-symbolic", home.join("Documents")),
            ("下载", "folder-download-symbolic", home.join("Downloads")),
            ("图片", "folder-pictures-symbolic", home.join("Pictures")),
            ("回收站", "user-trash-symbolic", trash.clone()),
        ];
        for (label, icon, path) in places.iter() {
            if *path != home && *path != trash && !path.exists() {
                continue;
            }
            let tip = path.to_string_lossy().into_owned();
            self.add_side_item(label, icon, path, "place", "", &tip);
        }

        // 4. Mounted Devices
        self.add_side_hdr("设备");
        self.add_side_item(
            "文件系统 (/)",
            "drive-harddisk-symbolic",
            Path::new("/"),
            "place",
            "",
            "/",
        );
        let mut seen: HashSet<PathBuf> = HashSet::new();
        seen.insert(PathBuf::from("/"));
        for mnt in self.vol_monitor.mounts() {
            let root_f = mnt.root();
            let Some(mp) = root_f.path() else {
                continue;
            };
            if seen.contains(&mp) || !mp.is_dir() {
                continue;
            }
            seen.insert(mp.clone());
            let mnt_name = mnt.name().to_string();
            let label = if mnt_name.is_empty() {
                display_name(&mp)
            } else {
                mnt_name
            };
            let tip = mp.to_string_lossy().into_owned();
            self.add_side_item(
                &label,
                "drive-removable-media-symbolic",
                &mp,
                "place",
                "",
                &tip,
            );
        }
    }

    fn show_side_context_menu(
        &self,
        parent_btn: &gtk::Widget,
        path: &Path,
        section: &'static str,
        x: f64,
        y: f64,
    ) {
        let pop = gtk::Popover::new();
        pop.set_parent(parent_btn);
        let rect = gdk::Rectangle::new(x as i32, y as i32, 1, 1);
        pop.set_pointing_to(Some(&rect));
        pop.set_has_arrow(false);

        let box_ = gtk::Box::new(gtk::Orientation::Vertical, 2);
        box_.set_margin_top(4);
        box_.set_margin_bottom(4);
        box_.set_margin_start(4);
        box_.set_margin_end(4);

        let weak = self.self_weak.clone();
        if section == "pinned" {
            let p = path.to_path_buf();
            add_menu_action(&pop, &box_, &weak, "取消快捷访问", move |inner| {
                inner.toggle_pin_dir(&p);
            }, true);
        } else if section == "recent" {
            let p = path.to_path_buf();
            add_menu_action(&pop, &box_, &weak, "固定到快捷访问", move |inner| {
                inner.toggle_pin_dir(&p);
            }, true);
            let p_rm = path.to_path_buf();
            add_menu_action(&pop, &box_, &weak, "从最近访问移除", move |inner| {
                inner.places.borrow_mut().remove_recent(&p_rm);
                inner.rebuild_sidebar();
            }, true);
        } else {
            let lbl = if self.places.borrow().is_pinned(path) {
                "取消快捷访问"
            } else {
                "固定到快捷访问"
            };
            let p = path.to_path_buf();
            add_menu_action(&pop, &box_, &weak, lbl, move |inner| {
                inner.toggle_pin_dir(&p);
            }, true);
        }

        let p_term = path.to_path_buf();
        add_menu_action(&pop, &box_, &weak, "在此打开终端", move |inner| {
            inner.open_in_terminal(&p_term);
        }, true);

        pop.set_child(Some(&box_));
        pop.connect_closed(|p| p.unparent());
        pop.popup();
    }

    pub(crate) fn open_place(&self, path: &Path) {
        if !path.exists() {
            if fs::create_dir_all(path).is_err() {
                self.flash_status(&format!("目录不存在: {}", path.display()));
                return;
            }
        }
        self.navigate(path);
    }

    pub(crate) fn toggle_pin_dir(&self, path: &Path) {
        let resolved = ops::resolve_path(path);
        if !resolved.is_dir() {
            return;
        }
        let pinned = self.places.borrow().is_pinned(&resolved);
        let shown = display_name(&resolved);
        if pinned {
            self.places.borrow_mut().unpin(&resolved);
            self.flash_status(&format!("已取消快捷访问: {shown}"));
        } else {
            self.places.borrow_mut().pin(&resolved);
            self.flash_status(&format!("已固定到快捷访问: {shown}"));
        }
        self.rebuild_sidebar();
        self.update_toolbar_states();
    }

    pub(crate) fn setup_volume_signals(&self) {
        let weak = self.self_weak.clone();
        let id = self.vol_monitor.connect_mount_added(move |_, _| {
            if let Some(inner) = weak.upgrade() {
                inner.rebuild_sidebar();
            }
        });
        self.vol_signal_ids.borrow_mut().push(id);
        let weak = self.self_weak.clone();
        let id = self.vol_monitor.connect_mount_removed(move |_, _| {
            if let Some(inner) = weak.upgrade() {
                inner.rebuild_sidebar();
            }
        });
        self.vol_signal_ids.borrow_mut().push(id);
        let weak = self.self_weak.clone();
        let id = self.vol_monitor.connect_mount_changed(move |_, _| {
            if let Some(inner) = weak.upgrade() {
                inner.rebuild_sidebar();
            }
        });
        self.vol_signal_ids.borrow_mut().push(id);
    }
}
