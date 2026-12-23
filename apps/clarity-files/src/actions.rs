//! File operations, dialogs, context menus and clipboard interactions.

use std::ffi::OsString;
use std::fs;
use std::path::{Path, PathBuf};
use std::rc::Weak;
use std::sync::{Arc, Mutex};
use std::thread;

use clarity_common::env;
use clarity_common::gdk;
use clarity_common::gio;
use clarity_common::gio::prelude::*;
use clarity_common::proc_util::spawn_detached;
use gtk4 as gtk;
use gtk4::prelude::*;
use libadwaita as adw;
use libadwaita::prelude::*;

use crate::model;
use crate::ops;
use crate::window::{python_parent, Inner};

pub(crate) fn add_menu_action(
    pop: &gtk::Popover,
    box_: &gtk::Box,
    weak: &Weak<Inner>,
    text: &str,
    action: impl Fn(&Inner) + 'static,
    enabled: bool,
) {
    let b = gtk::Button::with_label(text);
    b.set_halign(gtk::Align::Fill);
    b.add_css_class("flat");
    b.set_sensitive(enabled);
    if let Some(child) = b.child() {
        if let Some(label) = child.downcast_ref::<gtk::Label>() {
            label.set_xalign(0.0);
        }
    }
    let weak = weak.clone();
    let pop_weak = pop.downgrade();
    b.connect_clicked(move |_| {
        if let Some(popover) = pop_weak.upgrade() {
            popover.popdown();
        }
        if let Some(inner) = weak.upgrade() {
            action(&inner);
        }
    });
    box_.append(&b);
}

impl Inner {
    pub(crate) fn toggle_perm_style(&self) {
        let next = if self.places.borrow().perm_style == "symbolic" {
            "text"
        } else {
            "symbolic"
        };
        self.places.borrow_mut().set_perm_style(next);
        self.update_toolbar_states();
        self.refresh_view();
        let msg = if next == "text" {
            "权限显示已切换为: 文字表述"
        } else {
            "权限显示已切换为: 符号 (rwx)"
        };
        self.flash_status(msg);
    }

    pub(crate) fn open_entry(&self, e: &model::FileEntry) {
        if e.is_dir {
            self.navigate(&e.path);
            return;
        }
        let uri = model::path_to_uri(&e.path);
        if gio::AppInfo::launch_default_for_uri(&uri, None::<&gio::AppLaunchContext>).is_err() {
            let argv: Vec<OsString> = vec![
                OsString::from("xdg-open"),
                e.path.as_os_str().to_os_string(),
            ];
            if let Err(err) = spawn_detached(&argv, None) {
                self.flash_status(&format!("无法打开 {}: {}", e.name, err));
            }
        }
    }

    pub(crate) fn open_in_terminal(&self, path: &Path) {
        let target = if path.is_dir() {
            path.to_path_buf()
        } else {
            python_parent(path)
        };
        let local_term = env::home_dir().join(".local").join("bin").join("clarity-term");
        let prog = if local_term.is_file() {
            local_term.into_os_string()
        } else {
            OsString::from("clarity-term")
        };
        let argv: Vec<OsString> = vec![prog, OsString::from("-d"), target.as_os_str().to_os_string()];
        if spawn_detached(&argv, None).is_err() {
            let fallback: Vec<OsString> = vec![
                OsString::from("kitty"),
                OsString::from("--directory"),
                target.as_os_str().to_os_string(),
            ];
            let _ = spawn_detached(&fallback, None);
        }
    }

    pub(crate) fn copy_selection(&self, cut: bool) {
        let sel = self.selected_entries();
        if sel.is_empty() {
            return;
        }
        self.clipboard_mode
            .replace(if cut { "cut" } else { "copy" }.to_string());
        let paths: Vec<PathBuf> = sel.iter().map(|e| e.path.clone()).collect();
        self.clipboard_paths.replace(paths.clone());
        let uris = paths
            .iter()
            .map(|p| model::path_to_uri(p))
            .collect::<Vec<_>>()
            .join("\n");
        let _ = ops::wl_copy_text(&uris, true);
        self.update_status_bar();
        self.flash_status(&format!(
            "{} {} 项",
            if cut { "已剪切" } else { "已复制" },
            sel.len()
        ));
    }

    pub(crate) fn copy_paths_text(&self) {
        let sel = self.selected_entries();
        let paths: Vec<String> = if !sel.is_empty() {
            sel.iter()
                .map(|e| e.path.to_string_lossy().into_owned())
                .collect()
        } else {
            vec![self.current_dir.borrow().to_string_lossy().into_owned()]
        };
        if ops::wl_copy_text(&paths.join("\n"), false) {
            self.flash_status(&format!("已复制路径 ({} 项)", paths.len()));
        }
    }

    pub(crate) fn paste_clipboard(&self) {
        let sources = self.clipboard_paths.borrow().clone();
        if sources.is_empty() {
            return;
        }
        let cut = self.clipboard_mode.borrow().as_str() == "cut";
        let dest_dir = self.current_dir.borrow().clone();
        self.flash_status(&format!(
            "正在{} {} 项...",
            if cut { "移动" } else { "复制" },
            sources.len()
        ));

        let slot: Arc<Mutex<Option<ops::PasteOutcome>>> = Arc::new(Mutex::new(None));
        let slot_thread = Arc::clone(&slot);
        let slot_fallback = Arc::clone(&slot);
        let dest_worker = dest_dir.clone();
        let spawn_result = thread::Builder::new()
            .name("clarity-files-paste".to_string())
            .spawn(move || {
                let outcome = ops::run_paste(sources, dest_worker, cut);
                match slot_thread.lock() {
                    Ok(mut guard) => *guard = Some(outcome),
                    Err(poisoned) => *poisoned.into_inner() = Some(outcome),
                }
            });
        if let Err(err) = spawn_result {
            if let Ok(mut guard) = slot_fallback.lock() {
                *guard = Some(ops::PasteOutcome {
                    ok_count: 0,
                    error: err.to_string(),
                });
            }
        }

        let weak = self.self_weak.clone();
        crate::window::watch_worker(weak, slot, move |inner, outcome| {
            if cut {
                inner.clipboard_paths.replace(Vec::new());
                inner.clipboard_mode.replace(String::new());
            }
            inner.load_directory_async();
            if !outcome.error.is_empty() {
                inner.flash_status_ms(
                    &format!("完成 {} 项，部分失败: {}", outcome.ok_count, outcome.error),
                    4000,
                );
            } else {
                inner.flash_status(&format!(
                    "已{} {} 项",
                    if cut { "移动" } else { "粘贴" },
                    outcome.ok_count
                ));
            }
        });
    }

    pub(crate) fn trash_selection(&self) {
        let sel = self.selected_entries();
        if sel.is_empty() {
            return;
        }
        let mut ok = 0usize;
        for e in sel {
            let file = gio::File::for_path(&e.path);
            match file.trash(None::<&gio::Cancellable>) {
                Ok(()) => ok += 1,
                Err(err) => self.flash_status(&format!("移至回收站失败: {err}")),
            }
        }
        if ok > 0 {
            self.load_directory_async();
            self.flash_status(&format!("已移至回收站 ({ok} 项)"));
        }
    }

    pub(crate) fn delete_permanently_prompt(&self) {
        let sel = self.selected_entries();
        if sel.is_empty() {
            return;
        }
        let joined = sel
            .iter()
            .take(3)
            .map(|e| e.name.clone())
            .collect::<Vec<_>>()
            .join(", ");
        let names = if sel.len() > 3 {
            format!("{joined} 等 {} 项", sel.len())
        } else {
            joined
        };
        let body = format!("将不可恢复地删除：{names}");
        let dlg = adw::MessageDialog::new(Some(&self.window), Some("永久删除？"), Some(&body));
        dlg.add_response("cancel", "取消");
        dlg.add_response("delete", "永久删除");
        dlg.set_response_appearance("delete", adw::ResponseAppearance::Destructive);
        dlg.set_default_response(Some("cancel"));

        let weak = self.self_weak.clone();
        dlg.connect_response(None, move |_dlg, resp| {
            if resp != "delete" {
                return;
            }
            let Some(inner) = weak.upgrade() else {
                return;
            };
            let mut ok = 0usize;
            for e in &sel {
                let result = if e.is_dir && !e.is_link {
                    fs::remove_dir_all(&e.path)
                } else {
                    fs::remove_file(&e.path)
                };
                match result {
                    Ok(()) => ok += 1,
                    Err(err) => inner.flash_status(&format!("删除失败: {err}")),
                }
            }
            inner.load_directory_async();
            inner.flash_status(&format!("已永久删除 {ok} 项"));
        });
        dlg.present();
    }

    pub(crate) fn prompt_text_dialog<F>(
        &self,
        heading: &str,
        initial: &str,
        ok_label: &str,
        on_accept: F,
    ) where
        F: Fn(&Inner, &str) + 'static,
    {
        let dlg = adw::MessageDialog::new(Some(&self.window), Some(heading), None);
        let entry = gtk::Entry::new();
        entry.set_text(initial);
        entry.set_activates_default(true);
        dlg.set_extra_child(Some(&entry));
        dlg.add_response("cancel", "取消");
        dlg.add_response("ok", ok_label);
        dlg.set_response_appearance("ok", adw::ResponseAppearance::Suggested);
        dlg.set_default_response(Some("ok"));

        let weak = self.self_weak.clone();
        let entry_for_dialog = entry.clone();
        dlg.connect_response(None, move |_dlg, resp| {
            if resp == "ok" {
                let val = entry_for_dialog.text().trim().to_string();
                if !val.is_empty() {
                    if let Some(inner) = weak.upgrade() {
                        on_accept(&inner, &val);
                    }
                }
            }
        });
        dlg.present();
        let _ = entry.grab_focus();
        if initial.contains('.') && !initial.starts_with('.') {
            let last_dot_chars = initial
                .char_indices()
                .rev()
                .find(|(_, ch)| *ch == '.')
                .map(|(byte_idx, _)| initial[..byte_idx].chars().count() as i32)
                .unwrap_or(-1);
            entry.select_region(0, last_dot_chars);
        } else {
            entry.select_region(0, -1);
        }
    }

    pub(crate) fn prompt_new_folder(&self) {
        self.prompt_text_dialog("新建文件夹", "新建文件夹", "创建", |inner, name| {
            let target = {
                let cur = inner.current_dir.borrow();
                cur.join(name)
            };
            match fs::create_dir(&target) {
                Ok(()) => {
                    inner.load_directory_async();
                    inner.flash_status(&format!("已创建文件夹: {name}"));
                }
                Err(err) => inner.flash_status(&format!("创建失败: {err}")),
            }
        });
    }

    pub(crate) fn prompt_new_file(&self) {
        self.prompt_text_dialog("新建空文件", "untitled.txt", "创建", |inner, name| {
            let target = {
                let cur = inner.current_dir.borrow();
                cur.join(name)
            };
            let result = fs::OpenOptions::new()
                .write(true)
                .create_new(true)
                .open(&target);
            match result {
                Ok(file) => {
                    drop(file);
                    inner.load_directory_async();
                    inner.flash_status(&format!("已创建文件: {name}"));
                }
                Err(err) => inner.flash_status(&format!("创建失败: {err}")),
            }
        });
    }

    pub(crate) fn prompt_rename(&self) {
        let sel = self.selected_entries();
        if sel.len() != 1 {
            return;
        }
        let target = sel[0].clone();
        let initial_name = target.name.clone();
        self.prompt_text_dialog("重命名", &initial_name, "确定", move |inner, new_name| {
            if new_name == target.name {
                return;
            }
            if new_name.is_empty()
                || new_name == "."
                || new_name == ".."
                || new_name.contains('/')
                || new_name.contains('\0')
            {
                inner.flash_status(&format!("重命名失败: 无效名称 \"{new_name}\""));
                return;
            }
            let parent = python_parent(&target.path);
            let dst = parent.join(new_name);
            if fs::symlink_metadata(&dst).is_ok() {
                inner.flash_status(&format!("重命名失败: 目标 \"{new_name}\" 已存在"));
                return;
            }
            match fs::rename(&target.path, &dst) {
                Ok(()) => {
                    inner.load_directory_async();
                    inner.flash_status(&format!("已重命名为 {new_name}"));
                }
                Err(err) => inner.flash_status(&format!("重命名失败: {err}")),
            }
        });
    }

    pub(crate) fn show_properties(&self) {
        let sel = self.selected_entries();
        let target = if let Some(first) = sel.first() {
            first.path.clone()
        } else {
            self.current_dir.borrow().clone()
        };
        self.show_properties_for(&target);
    }

    pub(crate) fn show_properties_for(&self, target: &Path) {
        let body = ops::properties_body(target);
        let name = model::file_name_lossy(target);
        let heading = if name.is_empty() {
            target.to_string_lossy().into_owned()
        } else {
            name
        };
        let dlg = adw::MessageDialog::new(Some(&self.window), Some(&heading), Some(&body));
        dlg.add_response("close", "关闭");
        dlg.set_default_response(Some("close"));
        dlg.present();
    }

    pub(crate) fn on_right_click(&self, parent_widget: &gtk::Widget, x: f64, y: f64) {
        let sel = self.selected_entries();
        let pop = gtk::Popover::new();
        pop.set_parent(parent_widget);
        let rect = gdk::Rectangle::new(x as i32, y as i32, 1, 1);
        pop.set_pointing_to(Some(&rect));
        pop.set_has_arrow(false);

        let box_ = gtk::Box::new(gtk::Orientation::Vertical, 2);
        box_.set_margin_top(4);
        box_.set_margin_bottom(4);
        box_.set_margin_start(4);
        box_.set_margin_end(4);
        let weak = self.self_weak.clone();

        if !sel.is_empty() {
            let sel_open = sel.clone();
            add_menu_action(
                &pop,
                &box_,
                &weak,
                "打开",
                move |inner| {
                    if let Some(e) = sel_open.first() {
                        inner.open_entry(e);
                    }
                },
                sel.len() == 1,
            );
            if sel.len() == 1 && sel[0].is_dir {
                let pin_lbl = if self.places.borrow().is_pinned(&sel[0].path) {
                    "取消快捷访问"
                } else {
                    "固定到快捷访问"
                };
                let p_pin = sel[0].path.clone();
                add_menu_action(
                    &pop,
                    &box_,
                    &weak,
                    pin_lbl,
                    move |inner| inner.toggle_pin_dir(&p_pin),
                    true,
                );
                let p_term = sel[0].path.clone();
                add_menu_action(
                    &pop,
                    &box_,
                    &weak,
                    "在此打开终端",
                    move |inner| inner.open_in_terminal(&p_term),
                    true,
                );
            }
            box_.append(&gtk::Separator::new(gtk::Orientation::Horizontal));
            add_menu_action(
                &pop,
                &box_,
                &weak,
                "复制 (Ctrl+C)",
                |inner| inner.copy_selection(false),
                true,
            );
            add_menu_action(
                &pop,
                &box_,
                &weak,
                "剪切 (Ctrl+X)",
                |inner| inner.copy_selection(true),
                true,
            );
            add_menu_action(
                &pop,
                &box_,
                &weak,
                "复制路径",
                |inner| inner.copy_paths_text(),
                true,
            );
            if sel.len() == 1 {
                add_menu_action(
                    &pop,
                    &box_,
                    &weak,
                    "重命名 (F2)",
                    |inner| inner.prompt_rename(),
                    true,
                );
            }
            box_.append(&gtk::Separator::new(gtk::Orientation::Horizontal));
            add_menu_action(
                &pop,
                &box_,
                &weak,
                "移至回收站 (Delete)",
                |inner| inner.trash_selection(),
                true,
            );
            add_menu_action(
                &pop,
                &box_,
                &weak,
                "永久删除 (Shift+Del)",
                |inner| inner.delete_permanently_prompt(),
                true,
            );
            box_.append(&gtk::Separator::new(gtk::Orientation::Horizontal));
            add_menu_action(
                &pop,
                &box_,
                &weak,
                "属性",
                |inner| inner.show_properties(),
                true,
            );
        } else {
            let pin_cur_lbl = {
                let cur = self.current_dir.borrow();
                if self.places.borrow().is_pinned(&cur) {
                    "取消当前目录快捷访问"
                } else {
                    "将当前目录固定到快捷访问 (Ctrl+D)"
                }
            };
            add_menu_action(
                &pop,
                &box_,
                &weak,
                pin_cur_lbl,
                |inner: &Inner| {
                    let dir = inner.current_dir.borrow().clone();
                    inner.toggle_pin_dir(&dir);
                },
                true,
            );
            box_.append(&gtk::Separator::new(gtk::Orientation::Horizontal));
            add_menu_action(
                &pop,
                &box_,
                &weak,
                "新建文件夹 (Ctrl+Shift+N)",
                |inner| inner.prompt_new_folder(),
                true,
            );
            add_menu_action(
                &pop,
                &box_,
                &weak,
                "新建空文件",
                |inner| inner.prompt_new_file(),
                true,
            );
            let has_clip = !self.clipboard_paths.borrow().is_empty();
            add_menu_action(
                &pop,
                &box_,
                &weak,
                "粘贴 (Ctrl+V)",
                |inner| inner.paste_clipboard(),
                has_clip,
            );
            box_.append(&gtk::Separator::new(gtk::Orientation::Horizontal));
            add_menu_action(
                &pop,
                &box_,
                &weak,
                "在此打开终端 (Ctrl+T)",
                |inner: &Inner| {
                    let dir = inner.current_dir.borrow().clone();
                    inner.open_in_terminal(&dir);
                },
                true,
            );
            add_menu_action(
                &pop,
                &box_,
                &weak,
                "复制当前路径",
                |inner| inner.copy_paths_text(),
                true,
            );
            add_menu_action(
                &pop,
                &box_,
                &weak,
                "显示隐藏文件 (Ctrl+H)",
                |inner| inner.toggle_hidden(),
                true,
            );
            add_menu_action(
                &pop,
                &box_,
                &weak,
                "切换权限显示 (rwx / 文字)",
                |inner| inner.toggle_perm_style(),
                true,
            );
            add_menu_action(
                &pop,
                &box_,
                &weak,
                "刷新 (F5)",
                |inner| inner.load_directory_async(),
                true,
            );
            box_.append(&gtk::Separator::new(gtk::Orientation::Horizontal));
            add_menu_action(
                &pop,
                &box_,
                &weak,
                "属性",
                |inner| inner.show_properties(),
                true,
            );
        }

        pop.set_child(Some(&box_));
        pop.connect_closed(|p| p.unparent());
        pop.popup();
    }
}
