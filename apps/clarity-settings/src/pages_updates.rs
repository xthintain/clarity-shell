//! Native Software Updates page wired asynchronously to `clarity-updater`.

use std::cell::RefCell;
use std::rc::Rc;

use gtk4::prelude::*;
use gtk4::{self as gtk, pango};
use serde_json::Value;

use crate::async_util::spawn_async;
use crate::prefs::{json_bool, json_i64, json_str, run_updater_json, str_args};
use crate::widgets::{add_divider, clear_box, make_card, make_section_label};
use crate::window::SettingsWindow;

const TIMEOUT_SHORT_MS: u64 = 30_000;
const TIMEOUT_CHECK_MS: u64 = 90_000;
const TIMEOUT_ACTION_MS: u64 = 1_800_000;

const POLICY_LABELS: &[&str] = &["仅提醒", "自动暂存", "跳过"];
const POLICY_KEYS: &[&str] = &["check-only", "auto-stage", "pin"];

const GROUP_ORDER: &[(&str, &str)] = &[
    ("user-app", "用户应用"),
    ("rpm-app", "第三方 RPM"),
    ("system", "系统更新"),
    ("clarity", "Clarity Shell"),
];

fn policy_to_idx(policy: &str) -> u32 {
    match policy {
        "auto-stage" => 1,
        "pin" => 2,
        _ => 0,
    }
}

fn idx_to_policy(idx: u32) -> &'static str {
    POLICY_KEYS.get(idx as usize).copied().unwrap_or("check-only")
}

fn adapter_label(adapter: &str) -> &str {
    match adapter {
        "antigravity-hub" => "Antigravity Hub",
        "github-release" => "GitHub Release",
        "http-manifest" => "HTTP Manifest",
        "system-pkg" => "系统包管理器",
        "flatpak" => "Flatpak",
        "clarity-git" => "Git",
        "" => "未知来源",
        other => other,
    }
}

fn status_badge(status: &str) -> (&'static str, &'static str) {
    match status {
        "staged" => ("已暂存·重启生效", "cs-pill-on"),
        "update-available" => ("可更新", "cs-pill-on"),
        "pinned" => ("已固定", "cs-pill-off"),
        "error" => ("检查失败", "cs-pill-err"),
        "not-installed" => ("未安装", "cs-pill-off"),
        _ => ("已是最新", "cs-pill-off"),
    }
}

fn set_pill(lbl: &gtk::Label, class_name: &str, text: &str) {
    lbl.remove_css_class("cs-pill-on");
    lbl.remove_css_class("cs-pill-err");
    lbl.remove_css_class("cs-pill-off");
    lbl.add_css_class(class_name);
    lbl.set_text(text);
}

fn format_checked_at(raw: &str) -> String {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return "上次检查：尚未检查".to_string();
    }
    let cleaned = trimmed.trim_end_matches('Z').replace('T', " ");
    if trimmed.ends_with('Z') {
        format!("上次检查：{cleaned} UTC")
    } else {
        format!("上次检查：{cleaned}")
    }
}

fn build_subtitle(item: &Value, status: &str) -> String {
    let cur = json_str(item, "currentVersion", "");
    let latest = json_str(item, "latestVersion", "");
    let detail = json_str(item, "detail", "");
    let error = json_str(item, "error", "");

    let mut parts: Vec<String> = Vec::new();
    match status {
        "update-available" | "staged" => {
            if !cur.is_empty() && !latest.is_empty() {
                parts.push(format!("{cur} → {latest}"));
            } else if !latest.is_empty() {
                parts.push(format!("新版本：{latest}"));
            } else if !cur.is_empty() {
                parts.push(cur);
            }
        }
        _ => {
            if !cur.is_empty() {
                parts.push(cur);
            } else if !latest.is_empty() {
                parts.push(latest);
            }
        }
    }

    if status == "error" && !error.is_empty() {
        parts.push(error);
    } else if !detail.is_empty() {
        parts.push(detail);
    } else if !error.is_empty() {
        parts.push(error);
    }

    parts.join(" · ")
}

fn has_warning_text(text: &str) -> bool {
    const NEEDLES: &[&str] = &[
        "接管失败",
        "接管超时",
        "锁定中",
        "未响应",
        "已跳过",
        "建议重启",
        "重新登录",
        "注销",
        "警告",
        "failed",
        "timeout",
    ];
    let lower = text.to_lowercase();
    NEEDLES.iter().any(|n| text.contains(n) || lower.contains(n))
}

fn extract_ok_entry_warning(entry: &Value) -> (bool, Option<String>) {
    let warning = json_str(entry, "warning", "").trim().to_string();
    let restart = json_bool(entry, "restartRecommended", false);
    let detail = json_str(entry, "detail", "").trim().to_string();

    if !warning.is_empty() {
        return (true, Some(warning));
    }
    if restart {
        let note = if !detail.is_empty() {
            detail
        } else {
            "建议重启 Clarity Shell 或重新登录以生效".to_string()
        };
        return (true, Some(note));
    }
    if !detail.is_empty() && has_warning_text(&detail) {
        return (true, Some(detail));
    }
    (false, None)
}

fn has_upgradeable_items(items: &[Value]) -> bool {
    items.iter().any(|item| {
        let policy = json_str(item, "policy", "check-only");
        if policy == "pin" {
            return false;
        }
        let status = json_str(item, "status", "");
        json_bool(item, "canUpgrade", false)
            || status == "update-available"
            || status == "staged"
    })
}

impl SettingsWindow {
    // =========================================================================
    // Page: Software Updates
    // =========================================================================
    pub(crate) fn build_updates_page(self: &Rc<Self>) -> gtk::Box {
        let root = gtk::Box::new(gtk::Orientation::Vertical, 12);

        // Summary card
        let summary_card = make_card();
        let summary_row = gtk::Box::new(gtk::Orientation::Horizontal, 12);
        summary_row.add_css_class("cs-row");

        let info = gtk::Box::new(gtk::Orientation::Vertical, 4);
        info.set_hexpand(true);
        info.set_valign(gtk::Align::Center);

        let title_row = gtk::Box::new(gtk::Orientation::Horizontal, 8);
        let title_lbl = gtk::Label::new(Some("更新概览"));
        title_lbl.add_css_class("cs-row-title");
        title_lbl.set_xalign(0.0);
        title_row.append(&title_lbl);

        let pill = gtk::Label::new(Some("正在读取…"));
        pill.add_css_class("cs-pill-off");
        pill.set_valign(gtk::Align::Center);
        let _ = self.upd_summary_pill.set(pill.clone());
        title_row.append(&pill);
        info.append(&title_row);

        let checked_lbl = gtk::Label::new(Some("上次检查：—"));
        checked_lbl.add_css_class("cs-muted");
        checked_lbl.set_xalign(0.0);
        let _ = self.upd_checked_lbl.set(checked_lbl.clone());
        info.append(&checked_lbl);
        summary_row.append(&info);

        let btn_box = gtk::Box::new(gtk::Orientation::Horizontal, 8);
        btn_box.set_valign(gtk::Align::Center);

        let check_btn = gtk::Button::with_label("检查更新");
        check_btn.add_css_class("cs-btn-primary");
        {
            let st = self.clone();
            check_btn.connect_clicked(move |_| st.upd_check_now());
        }
        let _ = self.upd_check_btn.set(check_btn.clone());
        btn_box.append(&check_btn);

        let all_btn = gtk::Button::with_label("全部更新");
        all_btn.add_css_class("cs-btn");
        all_btn.set_sensitive(false);
        {
            let st = self.clone();
            all_btn.connect_clicked(move |_| st.upd_upgrade_all());
        }
        let _ = self.upd_all_btn.set(all_btn.clone());
        btn_box.append(&all_btn);

        summary_row.append(&btn_box);
        summary_card.append(&summary_row);
        root.append(&summary_card);

        // Action status banner (hidden until an action or error occurs)
        let action_bar = gtk::Box::new(gtk::Orientation::Horizontal, 10);
        action_bar.add_css_class("cs-action-bar");
        action_bar.set_visible(false);
        let status_lbl = gtk::Label::new(Some(""));
        status_lbl.add_css_class("cs-muted");
        status_lbl.set_xalign(0.0);
        status_lbl.set_hexpand(true);
        status_lbl.set_wrap(true);
        action_bar.append(&status_lbl);
        let _ = self.upd_action_bar.set(action_bar.clone());
        let _ = self.upd_status_lbl.set(status_lbl);
        root.append(&action_bar);

        // Dynamic grouped item list
        let list_box = gtk::Box::new(gtk::Orientation::Vertical, 12);
        let _ = self.upd_list_box.set(list_box.clone());
        root.append(&list_box);

        root
    }

    fn upd_set_status(&self, kind: &str, text: &str) {
        let Some(bar) = self.upd_action_bar.get() else {
            return;
        };
        let Some(lbl) = self.upd_status_lbl.get() else {
            return;
        };
        bar.remove_css_class("success");
        bar.remove_css_class("error");
        lbl.remove_css_class("cs-muted");
        lbl.remove_css_class("cs-ok-text");
        lbl.remove_css_class("cs-err-text");
        if text.is_empty() {
            bar.set_visible(false);
            lbl.set_text("");
            return;
        }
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
        bar.set_visible(true);
    }

    fn upd_sync_button_sensitivity(&self) {
        let busy = self.upd_busy.get();
        if let Some(btn) = self.upd_check_btn.get() {
            btn.set_sensitive(!busy);
        }
        if let Some(btn) = self.upd_all_btn.get() {
            let can_all = !busy && has_upgradeable_items(&self.upd_items.borrow());
            btn.set_sensitive(can_all);
        }
    }

    fn upd_set_busy(&self, busy: bool) {
        self.upd_busy.set(busy);
        self.upd_sync_button_sensitivity();
    }

    pub(crate) fn upd_refresh_status(self: &Rc<Self>) {
        if self.upd_busy.get() {
            return;
        }
        let st = self.clone();
        spawn_async(
            || run_updater_json(&str_args(&["status"]), TIMEOUT_SHORT_MS),
            move |res| {
                if st.upd_busy.get() {
                    return;
                }
                if res.get("items").and_then(Value::as_array).is_some() {
                    st.upd_render_items(&res);
                } else {
                    let err = json_str(&res, "error", "无法读取更新状态");
                    st.upd_set_status("error", &err);
                    if let Some(pill) = st.upd_summary_pill.get() {
                        set_pill(pill, "cs-pill-err", "读取失败");
                    }
                }
            },
        );
    }

    fn upd_check_now(self: &Rc<Self>) {
        if self.upd_busy.get() {
            return;
        }
        self.upd_set_busy(true);
        self.upd_set_status("info", "正在检查所有更新源，请稍候…");
        let st = self.clone();
        spawn_async(
            || run_updater_json(&str_args(&["check", "--json"]), TIMEOUT_CHECK_MS),
            move |res| {
                st.upd_set_busy(false);
                if res.get("items").and_then(Value::as_array).is_some() {
                    st.upd_render_items(&res);
                    let pending = json_i64(&res, "pendingCount", 0);
                    let failed = json_i64(&res, "failedCount", 0);
                    if failed > 0 && pending > 0 {
                        st.upd_set_status(
                            "info",
                            &format!("检查完成：{pending} 项可更新，{failed} 项检查失败"),
                        );
                    } else if failed > 0 {
                        st.upd_set_status("error", &format!("检查完成：{failed} 项检查失败"));
                    } else if pending > 0 {
                        st.upd_set_status("success", &format!("检查完成：发现 {pending} 项可更新"));
                    } else {
                        st.upd_set_status("success", "检查完成：全部已是最新");
                    }
                } else {
                    let err = json_str(&res, "error", "检查更新失败");
                    st.upd_set_status("error", &err);
                }
            },
        );
    }

    fn upd_upgrade_all(self: &Rc<Self>) {
        if self.upd_busy.get() {
            return;
        }
        self.upd_set_busy(true);
        self.upd_set_status("info", "正在执行全部更新，请勿关闭窗口…");
        let st = self.clone();
        spawn_async(
            || run_updater_json(&str_args(&["upgrade", "--all", "--yes"]), TIMEOUT_ACTION_MS),
            move |res| {
                let ok = json_bool(&res, "ok", false);
                let results = res
                    .get("results")
                    .and_then(Value::as_array)
                    .cloned()
                    .unwrap_or_default();
                if results.is_empty() {
                    let err = json_str(
                        &res,
                        "error",
                        if ok { "没有需要更新的项目" } else { "更新失败" },
                    );
                    st.upd_set_status(if ok { "info" } else { "error" }, &err);
                } else {
                    let mut ok_count = 0usize;
                    let mut staged_count = 0usize;
                    let mut fail_count = 0usize;
                    let mut first_err = String::new();
                    let mut ok_warnings: Vec<String> = Vec::new();
                    let mut has_warning = false;
                    for entry in &results {
                        if json_bool(entry, "ok", false) {
                            if json_str(entry, "action", "") == "staged" {
                                staged_count += 1;
                            } else {
                                ok_count += 1;
                            }
                            let (warned, note) = extract_ok_entry_warning(entry);
                            if warned {
                                has_warning = true;
                                if let Some(n) = note {
                                    if !ok_warnings.contains(&n) {
                                        ok_warnings.push(n);
                                    }
                                }
                            }
                        } else {
                            fail_count += 1;
                            if first_err.is_empty() {
                                let d = json_str(entry, "detail", "");
                                let e = json_str(entry, "error", "");
                                first_err = if !d.is_empty() { d } else { e };
                            }
                        }
                    }
                    let mut summary = Vec::new();
                    if ok_count > 0 {
                        summary.push(format!("{ok_count} 项已更新"));
                    }
                    if staged_count > 0 {
                        summary.push(format!("{staged_count} 项已暂存"));
                    }
                    if fail_count > 0 {
                        summary.push(format!("{fail_count} 项失败"));
                    }
                    let mut msg = format!("批量更新完成：{}", summary.join("，"));
                    let mut notes: Vec<String> = Vec::new();
                    if !first_err.is_empty() {
                        notes.push(first_err);
                    }
                    for w in ok_warnings {
                        if !notes.contains(&w) {
                            notes.push(w);
                        }
                    }
                    if !notes.is_empty() {
                        msg.push_str(&format!("（{}）", notes.join("；")));
                    }
                    let kind = if !ok || fail_count > 0 {
                        "error"
                    } else if has_warning {
                        "info"
                    } else {
                        "success"
                    };
                    st.upd_set_status(kind, &msg);
                }
                st.upd_set_busy(false);
                st.upd_refresh_status();
            },
        );
    }

    fn upd_upgrade_one(self: &Rc<Self>, id: String, name: String) {
        if self.upd_busy.get() {
            return;
        }
        self.upd_set_busy(true);
        self.upd_set_status("info", &format!("正在更新 {name}，请稍候…"));
        let st = self.clone();
        spawn_async(
            move || run_updater_json(&str_args(&["upgrade", &id, "--yes"]), TIMEOUT_ACTION_MS),
            move |res| {
                let ok = json_bool(&res, "ok", false);
                let first = res
                    .get("results")
                    .and_then(Value::as_array)
                    .and_then(|arr| arr.first());
                let mut has_warning = false;
                let msg = if let Some(entry) = first {
                    let detail = json_str(entry, "detail", "");
                    let err = json_str(entry, "error", "");
                    let entry_ok = json_bool(entry, "ok", false);
                    let mut text = if !detail.is_empty() {
                        format!("{name}：{detail}")
                    } else if !err.is_empty() {
                        format!("{name}：{err}")
                    } else if entry_ok {
                        format!("{name} 更新完成")
                    } else {
                        format!("{name} 更新失败")
                    };
                    if entry_ok {
                        let (warned, note) = extract_ok_entry_warning(entry);
                        if warned {
                            has_warning = true;
                            if let Some(n) = note {
                                if !text.contains(&n) {
                                    text.push_str(&format!("（{n}）"));
                                }
                            }
                        }
                    }
                    text
                } else {
                    let err = json_str(&res, "error", "");
                    if !err.is_empty() {
                        format!("{name}：{err}")
                    } else if ok {
                        format!("{name} 更新完成")
                    } else {
                        format!("{name} 更新失败")
                    }
                };
                let kind = if !ok {
                    "error"
                } else if has_warning {
                    "info"
                } else {
                    "success"
                };
                st.upd_set_status(kind, &msg);
                st.upd_set_busy(false);
                st.upd_refresh_status();
            },
        );
    }

    fn upd_apply_staged(self: &Rc<Self>, id: String, name: String) {
        if self.upd_busy.get() {
            return;
        }
        self.upd_set_busy(true);
        self.upd_set_status("info", &format!("正在应用 {name} 的暂存更新…"));
        let st = self.clone();
        spawn_async(
            move || run_updater_json(&str_args(&["apply-staged", &id]), TIMEOUT_ACTION_MS),
            move |res| {
                let ok = json_bool(&res, "ok", false);
                let busy = json_bool(&res, "busy", false);
                if ok {
                    let new_ver = json_str(&res, "newVersion", "");
                    let msg = if !new_ver.is_empty() {
                        format!("{name} 已更新至 {new_ver}")
                    } else {
                        format!("{name} 暂存更新已应用")
                    };
                    st.upd_set_status("success", &msg);
                } else if busy {
                    st.upd_set_status(
                        "info",
                        &format!("{name} 正在运行中，请退出后再应用（或下次启动自动生效）"),
                    );
                } else {
                    let err = json_str(&res, "error", "应用暂存更新失败");
                    st.upd_set_status("error", &format!("{name}：{err}"));
                }
                st.upd_set_busy(false);
                st.upd_refresh_status();
            },
        );
    }

    fn upd_rollback(self: &Rc<Self>, id: String, name: String) {
        if self.upd_busy.get() {
            return;
        }
        self.upd_set_busy(true);
        self.upd_set_status("info", &format!("正在回滚 {name}…"));
        let st = self.clone();
        spawn_async(
            move || run_updater_json(&str_args(&["rollback", &id]), TIMEOUT_ACTION_MS),
            move |res| {
                let ok = json_bool(&res, "ok", false);
                let busy = json_bool(&res, "busy", false);
                if ok {
                    let ver = json_str(&res, "version", "");
                    let msg = if !ver.is_empty() {
                        format!("{name} 已回滚至 {ver}")
                    } else {
                        format!("{name} 已回滚至上一版本")
                    };
                    st.upd_set_status("success", &msg);
                } else if busy {
                    st.upd_set_status("info", &format!("{name} 正在运行中，请退出后再执行回滚"));
                } else {
                    let err = json_str(&res, "error", "回滚失败");
                    st.upd_set_status("error", &format!("{name}：{err}"));
                }
                st.upd_set_busy(false);
                st.upd_refresh_status();
            },
        );
    }

    fn upd_set_policy(self: &Rc<Self>, id: String, name: String, policy: String) {
        if self.upd_busy.get() {
            self.upd_set_status("info", "当前有更新任务正在执行，请稍后再调整策略");
            self.upd_refresh_status();
            return;
        }
        let st = self.clone();
        spawn_async(
            move || run_updater_json(&str_args(&["set-policy", &id, &policy]), TIMEOUT_SHORT_MS),
            move |res| {
                if json_bool(&res, "ok", false) {
                    st.upd_refresh_status();
                } else {
                    let err = json_str(&res, "error", "更新策略保存失败");
                    st.upd_set_status("error", &format!("{name}：{err}"));
                    st.upd_refresh_status();
                }
            },
        );
    }

    fn upd_render_items(self: &Rc<Self>, status_json: &Value) {
        let items: Vec<Value> = status_json
            .get("items")
            .and_then(Value::as_array)
            .cloned()
            .unwrap_or_default();
        let pending = json_i64(status_json, "pendingCount", 0);
        let staged = json_i64(status_json, "stagedCount", 0);
        let failed = json_i64(status_json, "failedCount", 0);
        let checked_at = json_str(status_json, "checkedAt", "");

        if let Some(pill) = self.upd_summary_pill.get() {
            if pending > 0 {
                let text = if staged > 0 {
                    format!("{pending} 项可更新（{staged} 项已暂存）")
                } else {
                    format!("{pending} 项可更新")
                };
                set_pill(pill, "cs-pill-on", &text);
            } else if failed > 0 {
                set_pill(pill, "cs-pill-err", &format!("{failed} 项检查失败"));
            } else if checked_at.is_empty() {
                set_pill(pill, "cs-pill-off", "尚未检查");
            } else {
                set_pill(pill, "cs-pill-off", "全部已是最新");
            }
        }

        if let Some(lbl) = self.upd_checked_lbl.get() {
            lbl.set_text(&format_checked_at(&checked_at));
        }

        *self.upd_items.borrow_mut() = items.clone();
        self.upd_sync_button_sensitivity();

        let Some(list_box) = self.upd_list_box.get() else {
            return;
        };
        clear_box(list_box);

        if items.is_empty() {
            let empty_card = make_card();
            let empty_lbl = gtk::Label::new(Some("未检测到可管理的软件更新项，可点击「检查更新」重试。"));
            empty_lbl.add_css_class("cs-muted");
            empty_lbl.add_css_class("cs-row");
            empty_lbl.set_xalign(0.0);
            empty_card.append(&empty_lbl);
            list_box.append(&empty_card);
            return;
        }

        let prev_sync = self.syncing_controls.replace(true);
        for (group_key, group_title) in GROUP_ORDER {
            let group_items: Vec<&Value> = items
                .iter()
                .filter(|it| json_str(it, "group", "user-app") == *group_key)
                .collect();
            if group_items.is_empty() {
                continue;
            }
            list_box.append(&make_section_label(group_title));
            let card = make_card();
            for (idx, item) in group_items.iter().enumerate() {
                if idx > 0 {
                    add_divider(&card);
                }
                card.append(&self.upd_build_row(item));
            }
            list_box.append(&card);
        }

        // Fallback group if config contains an unrecognized group name.
        let other_items: Vec<&Value> = items
            .iter()
            .filter(|it| {
                let g = json_str(it, "group", "user-app");
                !GROUP_ORDER.iter().any(|(k, _)| *k == g)
            })
            .collect();
        if !other_items.is_empty() {
            list_box.append(&make_section_label("其他"));
            let card = make_card();
            for (idx, item) in other_items.iter().enumerate() {
                if idx > 0 {
                    add_divider(&card);
                }
                card.append(&self.upd_build_row(item));
            }
            list_box.append(&card);
        }
        self.syncing_controls.set(prev_sync);
    }

    fn upd_build_row(self: &Rc<Self>, item: &Value) -> gtk::Box {
        let id = json_str(item, "id", "");
        let name = json_str(item, "name", &id);
        let adapter = json_str(item, "adapter", "");
        let status = json_str(item, "status", "up-to-date");
        let policy = json_str(item, "policy", "check-only");
        let can_upgrade = json_bool(item, "canUpgrade", false);
        let can_apply_staged = json_bool(item, "canApplyStaged", false);
        let can_rollback = json_bool(item, "canRollback", false);

        let row = gtk::Box::new(gtk::Orientation::Horizontal, 12);
        row.add_css_class("cs-row");

        let left = gtk::Box::new(gtk::Orientation::Vertical, 3);
        left.set_hexpand(true);
        left.set_valign(gtk::Align::Center);

        let name_row = gtk::Box::new(gtk::Orientation::Horizontal, 8);
        let name_lbl = gtk::Label::new(Some(&name));
        name_lbl.set_xalign(0.0);
        name_lbl.set_ellipsize(pango::EllipsizeMode::End);
        name_lbl.add_css_class("cs-row-title");
        name_row.append(&name_lbl);

        let src_tag = gtk::Label::new(Some(adapter_label(&adapter)));
        src_tag.add_css_class("cs-chip");
        src_tag.set_valign(gtk::Align::Center);
        name_row.append(&src_tag);
        left.append(&name_row);

        let sub_text = build_subtitle(item, &status);
        if !sub_text.is_empty() {
            let sub_lbl = gtk::Label::new(Some(&sub_text));
            sub_lbl.set_xalign(0.0);
            sub_lbl.set_ellipsize(pango::EllipsizeMode::End);
            sub_lbl.add_css_class("cs-muted");
            left.append(&sub_lbl);
        }

        row.append(&left);

        let right = gtk::Box::new(gtk::Orientation::Horizontal, 8);
        right.set_valign(gtk::Align::Center);

        let (badge_text, badge_class) = status_badge(&status);
        let pill = gtk::Label::new(Some(badge_text));
        pill.add_css_class(badge_class);
        pill.set_valign(gtk::Align::Center);
        right.append(&pill);

        let dd = gtk::DropDown::from_strings(POLICY_LABELS);
        dd.set_valign(gtk::Align::Center);
        dd.set_tooltip_text(Some("更新策略"));
        dd.set_selected(policy_to_idx(&policy));
        {
            let st = self.clone();
            let id_s = id.clone();
            let name_s = name.clone();
            let active_policy = Rc::new(RefCell::new(policy.clone()));
            dd.connect_selected_notify(move |dd| {
                if st.syncing_controls.get() {
                    return;
                }
                let next = idx_to_policy(dd.selected()).to_string();
                if next == *active_policy.borrow() {
                    return;
                }
                *active_policy.borrow_mut() = next.clone();
                st.upd_set_policy(id_s.clone(), name_s.clone(), next);
            });
        }
        right.append(&dd);

        if can_apply_staged {
            let apply_btn = gtk::Button::with_label("立即应用");
            apply_btn.add_css_class("cs-btn-primary");
            let st = self.clone();
            let id_s = id.clone();
            let name_s = name.clone();
            apply_btn.connect_clicked(move |_| st.upd_apply_staged(id_s.clone(), name_s.clone()));
            right.append(&apply_btn);
        } else if can_upgrade {
            let upg_btn = gtk::Button::with_label("更新");
            upg_btn.add_css_class("cs-btn-primary");
            let st = self.clone();
            let id_s = id.clone();
            let name_s = name.clone();
            upg_btn.connect_clicked(move |_| st.upd_upgrade_one(id_s.clone(), name_s.clone()));
            right.append(&upg_btn);
        }

        if can_rollback {
            let rb_btn = gtk::Button::with_label("回滚");
            rb_btn.add_css_class("cs-btn");
            let st = self.clone();
            let id_s = id.clone();
            let name_s = name.clone();
            rb_btn.connect_clicked(move |_| st.upd_rollback(id_s.clone(), name_s.clone()));
            right.append(&rb_btn);
        }

        row.append(&right);
        row
    }
}
