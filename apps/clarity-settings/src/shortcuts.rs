//! Hyprland shortcut model helpers, capture-phase key recorder and the
//! keyboard shortcuts management page + custom shortcut modal.

use std::rc::Rc;

use clarity_common::glib;
use gtk4 as gtk;
use gtk4::gdk;
use gtk4::pango;
use gtk4::prelude::*;
use libadwaita as adw;
use libadwaita::prelude::AdwWindowExt;
use serde_json::Value;

use crate::async_util::spawn_async;
use crate::prefs::{run_keybinds_json, str_args};
use crate::widgets::{
    add_divider, clear_box, make_card, make_row_w,
};
use crate::window::SettingsWindow;

const GDK_MOD_KEYS: [&str; 15] = [
    "Control_L",
    "Control_R",
    "Shift_L",
    "Shift_R",
    "Alt_L",
    "Alt_R",
    "Super_L",
    "Super_R",
    "Meta_L",
    "Meta_R",
    "Hyper_L",
    "Hyper_R",
    "ISO_Level3_Shift",
    "Caps_Lock",
    "Num_Lock",
];

fn is_gdk_mod_key(name: &str) -> bool {
    GDK_MOD_KEYS.contains(&name)
}

fn map_gdk_key(raw_name: &str) -> Option<&'static str> {
    Some(match raw_name {
        "space" => "Space",
        "Return" => "Return",
        "KP_Enter" => "Return",
        "Escape" => "Escape",
        "Tab" => "Tab",
        "ISO_Left_Tab" => "Tab",
        "BackSpace" => "BackSpace",
        "Delete" => "Delete",
        "Insert" => "Insert",
        "Home" => "Home",
        "End" => "End",
        "Page_Up" => "Page_Up",
        "Page_Down" => "Page_Down",
        "Left" => "Left",
        "Right" => "Right",
        "Up" => "Up",
        "Down" => "Down",
        "Print" => "Print",
        "comma" => "comma",
        "period" => "period",
        "slash" => "slash",
        "backslash" => "backslash",
        "minus" => "minus",
        "equal" => "equal",
        "grave" => "grave",
        "semicolon" => "semicolon",
        "apostrophe" => "apostrophe",
        "bracketleft" => "bracketleft",
        "bracketright" => "bracketright",
        _ => return None,
    })
}

fn keycap_display(tok: &str) -> String {
    match tok {
        "SUPER" => "⌘ Super".to_string(),
        "CTRL" => "⌃ Ctrl".to_string(),
        "ALT" => "⌥ Alt".to_string(),
        "SHIFT" => "⇧ Shift".to_string(),
        "Space" => "Space".to_string(),
        "Return" => "↵ Enter".to_string(),
        "Escape" => "Esc".to_string(),
        "Left" => "←".to_string(),
        "Right" => "→".to_string(),
        "Up" => "↑".to_string(),
        "Down" => "↓".to_string(),
        "comma" => ",".to_string(),
        "period" => ".".to_string(),
        "BackSpace" => "⌫".to_string(),
        "Delete" => "Del".to_string(),
        _ => match tok.to_uppercase().as_str() {
            "SUPER" => "⌘ Super".to_string(),
            "CTRL" => "⌃ Ctrl".to_string(),
            "ALT" => "⌥ Alt".to_string(),
            "SHIFT" => "⇧ Shift".to_string(),
            "SPACE" => "Space".to_string(),
            "RETURN" => "↵ Enter".to_string(),
            "ESCAPE" => "Esc".to_string(),
            "LEFT" => "←".to_string(),
            "RIGHT" => "→".to_string(),
            "UP" => "↑".to_string(),
            "DOWN" => "↓".to_string(),
            "COMMA" => ",".to_string(),
            "PERIOD" => ".".to_string(),
            "BACKSPACE" => "⌫".to_string(),
            "DELETE" => "Del".to_string(),
            _ => tok.to_string(),
        },
    }
}

/// Convert a GTK4 key-pressed event into a canonical Hyprland combo string.
pub fn gdk_event_to_hypr_combo(keyval: gdk::Key, state: gdk::ModifierType) -> String {
    let raw_name = keyval.name().map(|s| s.to_string()).unwrap_or_default();
    if raw_name.is_empty() || is_gdk_mod_key(&raw_name) {
        return String::new();
    }
    let mut key = match map_gdk_key(&raw_name) {
        Some(mapped) => mapped.to_string(),
        None => raw_name,
    };
    let mut chars = key.chars();
    if let (Some(first), None) = (chars.next(), chars.next()) {
        if first.is_alphabetic() {
            key = first.to_uppercase().to_string();
        }
    }
    if key.starts_with("KP_") && key.len() == 4 {
        let last = key.as_bytes()[3] as char;
        if last.is_ascii_digit() {
            key = last.to_string();
        }
    }

    let mut mods: Vec<&str> = Vec::new();
    if state.contains(gdk::ModifierType::CONTROL_MASK) {
        mods.push("CTRL");
    }
    if state.contains(gdk::ModifierType::SUPER_MASK)
        || state.contains(gdk::ModifierType::META_MASK)
    {
        mods.push("SUPER");
    }
    if state.contains(gdk::ModifierType::ALT_MASK) {
        mods.push("ALT");
    }
    if state.contains(gdk::ModifierType::SHIFT_MASK) {
        mods.push("SHIFT");
    }
    let pieces: Vec<String> = mods
        .into_iter()
        .map(str::to_string)
        .chain(std::iter::once(key))
        .collect();
    pieces.join(" + ")
}

pub fn build_keycap_box(combo: &str) -> gtk::Box {
    let row = gtk::Box::new(gtk::Orientation::Horizontal, 4);
    row.set_valign(gtk::Align::Center);
    let tokens: Vec<&str> = combo
        .trim()
        .split('+')
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .collect();
    for (idx, tok) in tokens.iter().enumerate() {
        if idx > 0 {
            let plus = gtk::Label::new(Some("+"));
            plus.add_css_class("cs-muted");
            row.append(&plus);
        }
        let cap = gtk::Label::new(Some(&keycap_display(tok)));
        cap.add_css_class("cs-keycap");
        row.append(&cap);
    }
    row
}

fn held_mods_label(
    state: gdk::ModifierType,
    extra_key: Option<&str>,
    drop_key: Option<&str>,
) -> String {
    let mod_of = |name: &str| -> Option<&'static str> {
        match name {
            "Control_L" | "Control_R" => Some("CTRL"),
            "Super_L" | "Super_R" | "Meta_L" | "Meta_R" => Some("SUPER"),
            "Alt_L" | "Alt_R" => Some("ALT"),
            "Shift_L" | "Shift_R" => Some("SHIFT"),
            _ => None,
        }
    };
    let mut held: Vec<&'static str> = Vec::new();
    if state.contains(gdk::ModifierType::CONTROL_MASK) {
        held.push("CTRL");
    }
    if state.contains(gdk::ModifierType::SUPER_MASK)
        || state.contains(gdk::ModifierType::META_MASK)
    {
        held.push("SUPER");
    }
    if state.contains(gdk::ModifierType::ALT_MASK) {
        held.push("ALT");
    }
    if state.contains(gdk::ModifierType::SHIFT_MASK) {
        held.push("SHIFT");
    }
    if let Some(key) = extra_key {
        if let Some(m) = mod_of(key) {
            if !held.contains(&m) {
                held.push(m);
            }
        }
    }
    if let Some(key) = drop_key {
        if let Some(m) = mod_of(key) {
            held.retain(|x| *x != m);
        }
    }
    let ordered: Vec<&str> = ["CTRL", "SUPER", "ALT", "SHIFT"]
        .into_iter()
        .filter(|m| held.contains(m))
        .collect();
    if ordered.is_empty() {
        return String::new();
    }
    let parts: Vec<String> = ordered.iter().map(|m| keycap_display(m)).collect();
    format!("{} + …", parts.join(" + "))
}

impl SettingsWindow {
    // ---- Keyboard shortcuts page -------------------------------------------
    pub(crate) fn build_shortcuts_page(self: &Rc<Self>) -> gtk::Box {
        let box_ = gtk::Box::new(gtk::Orientation::Vertical, 12);
        let top_card = make_card();

        let search_row = gtk::Box::new(gtk::Orientation::Horizontal, 8);
        search_row.add_css_class("cs-row");

        let search_entry = gtk::SearchEntry::new();
        search_entry.set_placeholder_text(Some(
            "搜索快捷键功能、英文关键词或按键组合（如：截图 / 终端 / SUPER+Space / Tab）…",
        ));
        search_entry.set_hexpand(true);
        {
            let st = self.clone();
            search_entry.connect_search_changed(move |_e| st.kb_render_list());
        }
        {
            let st = self.clone();
            let focus = gtk::EventControllerFocus::new();
            focus.connect_enter(move |_c| st.kb_cancel_recording(false));
            search_entry.add_controller(focus);
        }
        search_row.append(&search_entry);
        let _ = self.kb_search_entry.set(search_entry.clone());

        let count_pill = gtk::Label::new(Some("0 项"));
        count_pill.add_css_class("cs-pill-off");
        search_row.append(&count_pill);
        let _ = self.kb_count_pill.set(count_pill);

        let add_btn = gtk::Button::with_label("+ 新增自定义");
        add_btn.add_css_class("cs-btn-primary");
        {
            let st = self.clone();
            add_btn.connect_clicked(move |_| st.kb_open_add_dialog());
        }
        search_row.append(&add_btn);

        let reset_all_btn = gtk::Button::with_label("全部恢复默认");
        reset_all_btn.add_css_class("cs-btn");
        {
            let st = self.clone();
            reset_all_btn.connect_clicked(move |_| st.kb_reset_all());
        }
        search_row.append(&reset_all_btn);
        top_card.append(&search_row);
        add_divider(&top_card);

        let cat_wrap = gtk::Box::new(gtk::Orientation::Vertical, 6);
        cat_wrap.add_css_class("cs-row");

        let cat_flow = gtk::FlowBox::new();
        cat_flow.set_selection_mode(gtk::SelectionMode::None);
        cat_flow.set_column_spacing(6);
        cat_flow.set_row_spacing(6);
        self.kb_cat_buttons.borrow_mut().clear();
        for (ckey, clabel) in [
            ("all", "全部分类"),
            ("apps", "应用启动"),
            ("window", "窗口管理"),
            ("workspace", "工作区"),
            ("system", "系统与面板"),
            ("editing", "文本编辑"),
            ("media", "媒体与硬件"),
            ("custom", "自定义"),
        ] {
            let cb = gtk::Button::with_label(clabel);
            cb.add_css_class("cs-chip");
            if ckey == self.kb_cat_filter.borrow().as_str() {
                cb.add_css_class("active");
            }
            {
                let st = self.clone();
                let key = ckey.to_string();
                cb.connect_clicked(move |_| st.kb_set_cat_filter(&key));
            }
            self.kb_cat_buttons
                .borrow_mut()
                .insert(ckey.to_string(), cb.clone());
            cat_flow.append(&cb);
        }
        cat_wrap.append(&cat_flow);

        let mod_flow = gtk::FlowBox::new();
        mod_flow.set_selection_mode(gtk::SelectionMode::None);
        mod_flow.set_column_spacing(6);
        mod_flow.set_row_spacing(6);
        self.kb_mod_buttons.borrow_mut().clear();
        for (mkey, mlabel) in [
            ("all", "不限修饰键/状态"),
            ("SUPER", "⌘ SUPER"),
            ("CTRL", "⌃ CTRL"),
            ("ALT", "⌥ ALT"),
            ("SHIFT", "⇧ SHIFT"),
            ("MEDIA", "媒体 / Print 键"),
            ("MODIFIED", "已修改"),
            ("DISABLED", "已禁用"),
            ("CONFLICT", "仅冲突"),
        ] {
            let mb = gtk::Button::with_label(mlabel);
            mb.add_css_class("cs-chip");
            if mkey == self.kb_mod_filter.borrow().as_str() {
                mb.add_css_class("active");
            }
            {
                let st = self.clone();
                let key = mkey.to_string();
                mb.connect_clicked(move |_| st.kb_set_mod_filter(&key));
            }
            self.kb_mod_buttons
                .borrow_mut()
                .insert(mkey.to_string(), mb.clone());
            mod_flow.append(&mb);
        }
        cat_wrap.append(&mod_flow);
        top_card.append(&cat_wrap);
        box_.append(&top_card);

        let status_bar = gtk::Box::new(gtk::Orientation::Horizontal, 8);
        status_bar.add_css_class("cs-action-bar");
        let status_lbl = gtk::Label::new(Some(
            "直接点击任意快捷键的按键区域即可监听键盘录入新组合键（Esc 取消），按下即保存并热重载生效",
        ));
        status_lbl.set_xalign(0.0);
        status_lbl.set_hexpand(true);
        status_lbl.set_ellipsize(pango::EllipsizeMode::End);
        status_lbl.add_css_class("cs-muted");
        status_bar.append(&status_lbl);

        let force_btn = gtk::Button::with_label("忽略冲突并覆盖");
        force_btn.add_css_class("cs-btn-danger");
        force_btn.set_visible(false);
        {
            let st = self.clone();
            force_btn.connect_clicked(move |_| st.kb_apply_pending_conflict());
        }
        status_bar.append(&force_btn);

        let ref_btn = gtk::Button::with_label("刷新");
        ref_btn.add_css_class("cs-btn");
        {
            let st = self.clone();
            ref_btn.connect_clicked(move |_| st.kb_refresh());
        }
        status_bar.append(&ref_btn);
        box_.append(&status_bar);

        let list_card = make_card();
        box_.append(&list_card);

        let _ = self.kb_status_bar.set(status_bar);
        let _ = self.kb_status_lbl.set(status_lbl);
        let _ = self.kb_force_btn.set(force_btn);
        let _ = self.kb_list_card.set(list_card);
        box_
    }

    fn kb_set_status(&self, kind: &str, text: &str) {
        let bar = self.kb_status_bar.get().unwrap().clone();
        let lbl = self.kb_status_lbl.get().unwrap().clone();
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

    fn kb_clear_conflict_action(&self) {
        *self.kb_pending_conflict.borrow_mut() = None;
        if let Some(btn) = self.kb_force_btn.get() {
            btn.set_visible(false);
            btn.set_sensitive(true);
        }
    }

    pub(crate) fn kb_set_cat_filter(self: &Rc<Self>, key: &str) {
        self.kb_cancel_recording(false);
        *self.kb_cat_filter.borrow_mut() = key.to_string();
        let buttons: Vec<(String, gtk::Button)> = self
            .kb_cat_buttons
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
        self.kb_render_list();
    }

    pub(crate) fn kb_set_mod_filter(self: &Rc<Self>, key: &str) {
        self.kb_cancel_recording(false);
        *self.kb_mod_filter.borrow_mut() = key.to_string();
        let buttons: Vec<(String, gtk::Button)> = self
            .kb_mod_buttons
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
        self.kb_render_list();
    }

    pub(crate) fn kb_refresh(self: &Rc<Self>) {
        self.kb_cancel_recording(false);
        let st = self.clone();
        let args = str_args(&["list"]);
        spawn_async(
            move || run_keybinds_json(&args, 10_000),
            move |res| {
                if !res.get("ok").and_then(Value::as_bool).unwrap_or(false) {
                    let err = res
                        .get("error")
                        .and_then(Value::as_str)
                        .unwrap_or("无法读取快捷键列表");
                    st.kb_set_status("error", err);
                    return;
                }
                let items: Vec<Value> = res
                    .get("items")
                    .and_then(Value::as_array)
                    .cloned()
                    .unwrap_or_default();
                *st.kb_items.borrow_mut() = items;
                let conflicts = res
                    .get("stats")
                    .and_then(|s| s.get("conflicts"))
                    .and_then(Value::as_i64)
                    .unwrap_or(0);
                if conflicts > 0 {
                    st.kb_set_status(
                        "error",
                        &format!("检测到 {conflicts} 条存在按键冲突的快捷键，可点「仅冲突」筛选查看"),
                    );
                }
                st.kb_render_list();
            },
        );
    }

    fn kb_matches_filter(&self, it: &Value, q: &str) -> bool {
        let cat_filter = self.kb_cat_filter.borrow().clone();
        if cat_filter != "all" && it.get("category").and_then(Value::as_str) != Some(cat_filter.as_str())
        {
            return false;
        }
        let mod_filter = self.kb_mod_filter.borrow().clone();
        let mods: Vec<String> = it
            .get("modifiers")
            .and_then(Value::as_array)
            .map(|arr| {
                arr.iter()
                    .filter_map(Value::as_str)
                    .map(|s| s.to_uppercase())
                    .collect()
            })
            .unwrap_or_default();
        match mod_filter.as_str() {
            "SUPER" | "CTRL" | "ALT" | "SHIFT" => {
                if !mods.iter().any(|m| m == &mod_filter) {
                    return false;
                }
            }
            "MEDIA" => {
                if !it.get("isMediaKey").and_then(Value::as_bool).unwrap_or(false) {
                    return false;
                }
            }
            "MODIFIED" => {
                if !it.get("modified").and_then(Value::as_bool).unwrap_or(false) {
                    return false;
                }
            }
            "DISABLED" => {
                if it.get("enabled").and_then(Value::as_bool).unwrap_or(true) {
                    return false;
                }
            }
            "CONFLICT" => {
                let has_conflict = it
                    .get("conflictWith")
                    .and_then(Value::as_array)
                    .map(|a| !a.is_empty())
                    .unwrap_or(false);
                if !has_conflict {
                    return false;
                }
            }
            _ => {}
        }
        if q.is_empty() {
            return true;
        }
        let s = |k: &str| it.get(k).and_then(Value::as_str).unwrap_or("").to_string();
        let combo = s("combo");
        let hay = [
            s("name"),
            s("en"),
            s("categoryLabel"),
            combo.clone(),
            combo.replace(' ', ""),
            s("defaultCombo"),
            s("actionHint"),
            s("exec"),
        ]
        .join(" ")
        .to_lowercase();
        q.split_whitespace().all(|tok| hay.contains(tok))
    }

    fn kb_sync_keycap_btn(&self, btn: &gtk::Button, item: &Value, rec_text: &str) {
        let bid = item.get("id").and_then(Value::as_str).unwrap_or("");
        if *self.kb_recording_id.borrow() == bid {
            btn.add_css_class("recording");
            let text = if rec_text.is_empty() {
                "按下新组合键… (Esc 取消)"
            } else {
                rec_text
            };
            let lbl = gtk::Label::new(Some(text));
            lbl.add_css_class("cs-keycap-rec-lbl");
            btn.set_child(Some(&lbl));
        } else {
            btn.remove_css_class("recording");
            let combo = item.get("combo").and_then(Value::as_str).unwrap_or("");
            let caps = build_keycap_box(combo);
            if !item.get("enabled").and_then(Value::as_bool).unwrap_or(true) {
                caps.set_opacity(0.45);
            }
            btn.set_child(Some(&caps));
        }
    }

    pub(crate) fn kb_render_list(&self) {
        let card = self.kb_list_card.get().unwrap().clone();
        clear_box(&card);
        self.kb_keycap_btns.borrow_mut().clear();
        let q = self
            .kb_search_entry
            .get()
            .map(|e| e.text().trim().to_lowercase())
            .unwrap_or_default();
        let items = self.kb_items.borrow().clone();
        let filtered: Vec<Value> = items
            .iter()
            .filter(|it| self.kb_matches_filter(it, &q))
            .cloned()
            .collect();
        if let Some(pill) = self.kb_count_pill.get() {
            pill.set_text(&format!("显示 {} / {} 项", filtered.len(), items.len()));
        }

        if filtered.is_empty() {
            let clear_btn = gtk::Button::with_label("清除筛选条件");
            clear_btn.add_css_class("cs-btn");
            let st = self_rc_for_widgets(self);
            clear_btn.connect_clicked(move |_| st.kb_clear_filters());
            let row = make_row_w(
                "没有匹配的快捷键",
                "尝试更换搜索关键词或重置分类与修饰键筛选",
                &clear_btn,
            );
            card.append(&row);
            return;
        }

        let st = self_rc_for_widgets(self);
        for (idx, it) in filtered.iter().enumerate() {
            if idx > 0 {
                add_divider(&card);
            }
            let row = gtk::Box::new(gtk::Orientation::Horizontal, 10);
            row.add_css_class("cs-row");

            let left = gtk::Box::new(gtk::Orientation::Vertical, 3);
            left.set_hexpand(true);
            left.set_valign(gtk::Align::Center);

            let title_line = gtk::Box::new(gtk::Orientation::Horizontal, 6);
            let name = it.get("name").and_then(Value::as_str).unwrap_or("");
            let t_lbl = gtk::Label::new(Some(name));
            t_lbl.set_xalign(0.0);
            t_lbl.set_ellipsize(pango::EllipsizeMode::End);
            t_lbl.add_css_class("cs-row-title");
            let enabled = it.get("enabled").and_then(Value::as_bool).unwrap_or(true);
            if !enabled {
                t_lbl.set_opacity(0.55);
            }
            title_line.append(&t_lbl);

            let cat_pill = gtk::Label::new(Some(
                it.get("categoryLabel").and_then(Value::as_str).unwrap_or(""),
            ));
            cat_pill.add_css_class("cs-pill-off");
            title_line.append(&cat_pill);

            let custom = it.get("custom").and_then(Value::as_bool).unwrap_or(false);
            let modified = it.get("modified").and_then(Value::as_bool).unwrap_or(false);
            if custom {
                let cp = gtk::Label::new(Some("自定义"));
                cp.add_css_class("cs-badge-custom");
                title_line.append(&cp);
            } else if modified {
                let mp = gtk::Label::new(Some("已修改"));
                mp.add_css_class("cs-badge-mod");
                title_line.append(&mp);
            }

            let conflicts: Vec<String> = it
                .get("conflictWith")
                .and_then(Value::as_array)
                .map(|arr| {
                    arr.iter()
                        .filter_map(Value::as_str)
                        .map(str::to_string)
                        .collect()
                })
                .unwrap_or_default();
            if let Some(first) = conflicts.first() {
                let cf = gtk::Label::new(Some(&format!("冲突: {first}")));
                cf.add_css_class("cs-pill-err");
                title_line.append(&cf);
            }
            left.append(&title_line);

            let mut sub_parts: Vec<String> = Vec::new();
            if let Some(hint) = it.get("actionHint").and_then(Value::as_str) {
                if !hint.is_empty() {
                    sub_parts.push(hint.to_string());
                }
            }
            if modified && !custom {
                sub_parts.push(format!(
                    "默认：{}",
                    it.get("defaultCombo").and_then(Value::as_str).unwrap_or("")
                ));
            }
            let sub_lbl = gtk::Label::new(Some(&sub_parts.join(" · ")));
            sub_lbl.set_xalign(0.0);
            sub_lbl.set_ellipsize(pango::EllipsizeMode::End);
            sub_lbl.add_css_class("cs-muted");
            left.append(&sub_lbl);
            row.append(&left);

            let right = gtk::Box::new(gtk::Orientation::Horizontal, 8);
            right.set_valign(gtk::Align::Center);

            let bid = it
                .get("id")
                .and_then(Value::as_str)
                .unwrap_or("")
                .to_string();
            let cap_btn = gtk::Button::new();
            cap_btn.add_css_class("cs-keycap-btn");
            cap_btn.set_tooltip_text(Some("点击后直接按下新快捷键组合（Esc 取消）"));
            self.kb_sync_keycap_btn(&cap_btn, it, "");
            {
                let st2 = st.clone();
                let item = it.clone();
                cap_btn.connect_clicked(move |_| st2.kb_toggle_record(&item));
            }
            self.kb_keycap_btns
                .borrow_mut()
                .insert(bid.clone(), cap_btn.clone());
            right.append(&cap_btn);

            if modified && !custom {
                let rst_btn = gtk::Button::with_label("还原");
                rst_btn.add_css_class("cs-btn");
                let st2 = st.clone();
                let bid2 = bid.clone();
                let nm = name.to_string();
                rst_btn.connect_clicked(move |_| st2.kb_reset_one(&bid2, &nm));
                right.append(&rst_btn);
            }
            if custom {
                let del_btn = gtk::Button::with_label("删除");
                del_btn.add_css_class("cs-btn-danger");
                let st2 = st.clone();
                let bid2 = bid.clone();
                let nm = name.to_string();
                del_btn.connect_clicked(move |_| st2.kb_remove_custom(&bid2, &nm));
                right.append(&del_btn);
            }

            let sw = gtk::Switch::new();
            sw.set_active(enabled);
            sw.set_valign(gtk::Align::Center);
            {
                let st2 = st.clone();
                let bid2 = bid.clone();
                let nm = name.to_string();
                sw.connect_state_set(move |_s, state| {
                    st2.kb_toggle(&bid2, &nm, state);
                    glib::Propagation::Proceed
                });
            }
            right.append(&sw);
            row.append(&right);
            card.append(&row);
        }
    }

    fn kb_toggle_record(self: &Rc<Self>, item: &Value) {
        let bid = item.get("id").and_then(Value::as_str).unwrap_or("").to_string();
        if *self.kb_recording_id.borrow() == bid {
            self.kb_cancel_recording(true);
            return;
        }
        if !self.kb_recording_id.borrow().is_empty() {
            self.kb_cancel_recording(false);
        }
        self.kb_clear_conflict_action();
        *self.kb_recording_id.borrow_mut() = bid.clone();
        *self.kb_recording_item.borrow_mut() = Some(item.clone());
        let btn = self.kb_keycap_btns.borrow().get(&bid).cloned();
        if let Some(btn) = btn {
            self.kb_sync_keycap_btn(&btn, item, "");
            let _ = btn.grab_focus();
        }
        let name = item.get("name").and_then(Value::as_str).unwrap_or("");
        self.kb_set_status(
            "normal",
            &format!("正在监听「{name}」的新快捷键，请直接按下组合键（按 Esc 取消）"),
        );
    }

    pub(crate) fn kb_cancel_recording(&self, show_hint: bool) {
        let old_id = self.kb_recording_id.borrow().clone();
        if old_id.is_empty() {
            return;
        }
        let old_item = self.kb_recording_item.borrow().clone();
        *self.kb_recording_id.borrow_mut() = String::new();
        *self.kb_recording_item.borrow_mut() = None;
        if let (Some(btn), Some(item)) = (self.kb_keycap_btns.borrow().get(&old_id).cloned(), old_item) {
            self.kb_sync_keycap_btn(&btn, &item, "");
        }
        if show_hint {
            self.kb_set_status("normal", "已取消键盘录入");
        }
    }

    pub(crate) fn on_kb_capture_key_pressed(
        self: &Rc<Self>,
        _ctrl: &gtk::EventControllerKey,
        keyval: gdk::Key,
        _keycode: u32,
        state: gdk::ModifierType,
    ) -> glib::Propagation {
        if self.kb_recording_id.borrow().is_empty() || self.kb_recording_item.borrow().is_none() {
            return glib::Propagation::Proceed;
        }
        let has_mod = state.intersects(
            gdk::ModifierType::CONTROL_MASK
                | gdk::ModifierType::SUPER_MASK
                | gdk::ModifierType::META_MASK
                | gdk::ModifierType::ALT_MASK
                | gdk::ModifierType::SHIFT_MASK,
        );
        if keyval == gdk::Key::Escape && !has_mod {
            self.kb_cancel_recording(true);
            return glib::Propagation::Stop;
        }

        let raw_name = keyval.name().map(|s| s.to_string()).unwrap_or_default();
        if is_gdk_mod_key(&raw_name) {
            let hint = held_mods_label(state, Some(&raw_name), None);
            let bid = self.kb_recording_id.borrow().clone();
            let btn = self.kb_keycap_btns.borrow().get(&bid).cloned();
            let item = self.kb_recording_item.borrow().clone();
            if let (Some(btn), Some(item)) = (btn, item) {
                if !hint.is_empty() {
                    self.kb_sync_keycap_btn(&btn, &item, &hint);
                }
            }
            return glib::Propagation::Stop;
        }

        let combo = gdk_event_to_hypr_combo(keyval, state);
        if combo.is_empty() {
            return glib::Propagation::Stop;
        }
        let item = self.kb_recording_item.borrow().clone();
        *self.kb_recording_id.borrow_mut() = String::new();
        *self.kb_recording_item.borrow_mut() = None;
        if let Some(item) = item {
            self.kb_save_inline(&item, &combo, false);
        }
        glib::Propagation::Stop
    }

    pub(crate) fn on_kb_capture_key_released(
        &self,
        _ctrl: &gtk::EventControllerKey,
        keyval: gdk::Key,
        _keycode: u32,
        state: gdk::ModifierType,
    ) {
        if self.kb_recording_id.borrow().is_empty() || self.kb_recording_item.borrow().is_none() {
            return;
        }
        let raw_name = keyval.name().map(|s| s.to_string()).unwrap_or_default();
        if is_gdk_mod_key(&raw_name) {
            let hint = held_mods_label(state, None, Some(&raw_name));
            let bid = self.kb_recording_id.borrow().clone();
            let btn = self.kb_keycap_btns.borrow().get(&bid).cloned();
            let item = self.kb_recording_item.borrow().clone();
            if let (Some(btn), Some(item)) = (btn, item) {
                self.kb_sync_keycap_btn(&btn, &item, &hint);
            }
        }
    }

    fn kb_save_inline(self: &Rc<Self>, item: &Value, combo: &str, force: bool) {
        let bid = item.get("id").and_then(Value::as_str).unwrap_or("").to_string();
        let name = item.get("name").and_then(Value::as_str).unwrap_or("").to_string();
        if let Some(btn) = self.kb_keycap_btns.borrow().get(&bid).cloned() {
            btn.remove_css_class("recording");
            btn.set_sensitive(false);
            btn.set_child(Some(&build_keycap_box(combo)));
        }
        if force {
            if let Some(btn) = self.kb_force_btn.get() {
                btn.set_sensitive(false);
            }
        }
        self.kb_set_status(
            "normal",
            &format!("正在保存「{name}」为 {combo} 并重载 Hyprland…"),
        );

        let mut cmd = str_args(&["set", "--id", &bid, "--combo", combo]);
        if force {
            cmd.push("--force".to_string());
        }
        let st = self.clone();
        let item_owned = item.clone();
        let combo_owned = combo.to_string();
        spawn_async(
            move || run_keybinds_json(&cmd, 10_000),
            move |res| {
                let cur_btn = st.kb_keycap_btns.borrow().get(&bid).cloned();
                if let Some(btn) = &cur_btn {
                    btn.set_sensitive(true);
                }
                if res.get("ok").and_then(Value::as_bool).unwrap_or(false) {
                    st.kb_clear_conflict_action();
                    let final_combo = res
                        .get("combo")
                        .and_then(Value::as_str)
                        .unwrap_or(&combo_owned);
                    st.kb_set_status(
                        "success",
                        &format!("已将「{name}」修改为 {final_combo} 并热重载生效"),
                    );
                    st.kb_refresh();
                    return;
                }
                if let Some(btn) = &cur_btn {
                    st.kb_sync_keycap_btn(btn, &item_owned, "");
                }
                if res.get("conflict").and_then(Value::as_bool).unwrap_or(false) {
                    *st.kb_pending_conflict.borrow_mut() =
                        Some((item_owned.clone(), combo_owned.clone()));
                    if let Some(btn) = st.kb_force_btn.get() {
                        btn.set_sensitive(true);
                        btn.set_visible(true);
                    }
                } else {
                    st.kb_clear_conflict_action();
                }
                let err = res
                    .get("error")
                    .and_then(Value::as_str)
                    .unwrap_or("保存失败");
                st.kb_set_status("error", err);
            },
        );
    }

    fn kb_apply_pending_conflict(self: &Rc<Self>) {
        let pending = self.kb_pending_conflict.borrow().clone();
        if let Some((item, combo)) = pending {
            self.kb_save_inline(&item, &combo, true);
        }
    }

    fn kb_clear_filters(self: &Rc<Self>) {
        self.kb_cancel_recording(false);
        if let Some(entry) = self.kb_search_entry.get() {
            entry.set_text("");
        }
        self.kb_set_cat_filter("all");
        self.kb_set_mod_filter("all");
    }

    fn kb_toggle(self: &Rc<Self>, bid: &str, name: &str, enabled: bool) {
        self.kb_cancel_recording(false);
        self.kb_clear_conflict_action();
        let st = self.clone();
        let cmd = str_args(&[
            "toggle",
            "--id",
            bid,
            "--enabled",
            if enabled { "true" } else { "false" },
        ]);
        let nm = name.to_string();
        spawn_async(
            move || run_keybinds_json(&cmd, 10_000),
            move |res| {
                if res.get("ok").and_then(Value::as_bool).unwrap_or(false) {
                    st.kb_set_status(
                        "success",
                        &format!(
                            "已{}「{nm}」并重载 Hyprland",
                            if enabled { "启用" } else { "禁用" }
                        ),
                    );
                    st.kb_refresh();
                } else {
                    let err = res
                        .get("error")
                        .and_then(Value::as_str)
                        .unwrap_or("切换失败");
                    st.kb_set_status("error", err);
                    st.kb_refresh();
                }
            },
        );
    }

    fn kb_reset_one(self: &Rc<Self>, bid: &str, name: &str) {
        self.kb_cancel_recording(false);
        self.kb_clear_conflict_action();
        let st = self.clone();
        let cmd = str_args(&["reset", "--id", bid]);
        let nm = name.to_string();
        spawn_async(
            move || run_keybinds_json(&cmd, 10_000),
            move |res| {
                if res.get("ok").and_then(Value::as_bool).unwrap_or(false) {
                    st.kb_set_status(
                        "success",
                        &format!("已将「{nm}」恢复为默认快捷键"),
                    );
                    st.kb_refresh();
                } else {
                    let err = res
                        .get("error")
                        .and_then(Value::as_str)
                        .unwrap_or("恢复失败");
                    st.kb_set_status("error", err);
                }
            },
        );
    }

    fn kb_reset_all(self: &Rc<Self>) {
        self.kb_cancel_recording(false);
        self.kb_clear_conflict_action();
        let st = self.clone();
        let cmd = str_args(&["reset", "--all"]);
        spawn_async(
            move || run_keybinds_json(&cmd, 10_000),
            move |res| {
                if res.get("ok").and_then(Value::as_bool).unwrap_or(false) {
                    st.kb_set_status("success", "已将全部内置快捷键恢复默认并重载 Hyprland");
                    st.kb_refresh();
                } else {
                    let err = res
                        .get("error")
                        .and_then(Value::as_str)
                        .unwrap_or("重置失败");
                    st.kb_set_status("error", err);
                }
            },
        );
    }

    fn kb_remove_custom(self: &Rc<Self>, bid: &str, name: &str) {
        self.kb_cancel_recording(false);
        self.kb_clear_conflict_action();
        let st = self.clone();
        let cmd = str_args(&["remove", "--id", bid]);
        let nm = name.to_string();
        spawn_async(
            move || run_keybinds_json(&cmd, 10_000),
            move |res| {
                if res.get("ok").and_then(Value::as_bool).unwrap_or(false) {
                    st.kb_set_status("success", &format!("已删除自定义快捷键「{nm}」"));
                    st.kb_refresh();
                } else {
                    let err = res
                        .get("error")
                        .and_then(Value::as_str)
                        .unwrap_or("删除失败");
                    st.kb_set_status("error", err);
                }
            },
        );
    }

    fn kb_open_add_dialog(self: &Rc<Self>) {
        self.kb_cancel_recording(false);
        self.kb_clear_conflict_action();

        let win = adw::Window::new();
        win.set_transient_for(Some(&self.window));
        win.set_modal(true);
        win.set_title(Some("新增自定义快捷键"));
        win.set_default_size(520, 420);

        let root = gtk::Box::new(gtk::Orientation::Vertical, 12);
        root.set_margin_top(18);
        root.set_margin_bottom(18);
        root.set_margin_start(20);
        root.set_margin_end(20);

        let t_lbl = gtk::Label::new(Some("新增自定义快捷键"));
        t_lbl.set_xalign(0.0);
        t_lbl.add_css_class("cs-page-title");
        root.append(&t_lbl);

        let name_entry = gtk::Entry::new();
        name_entry.set_placeholder_text(Some("快捷键名称，例如：打开浏览器 / 打开笔记"));
        root.append(&name_entry);

        let cmd_entry = gtk::Entry::new();
        cmd_entry.set_placeholder_text(Some("执行命令，例如：google-chrome 或 clarity-term"));
        cmd_entry.add_css_class("cs-mono");
        root.append(&cmd_entry);

        let rec_box = gtk::Box::new(gtk::Orientation::Vertical, 6);
        rec_box.add_css_class("cs-recorder-box");
        rec_box.set_focusable(true);
        let rec_hint = gtk::Label::new(Some("点击此处并按下组合键进行录制，或在下方手动输入"));
        rec_hint.add_css_class("cs-muted");
        rec_box.append(&rec_hint);
        let cap_holder = gtk::Box::new(gtk::Orientation::Horizontal, 6);
        cap_holder.set_halign(gtk::Align::Center);
        rec_box.append(&cap_holder);
        root.append(&rec_box);

        let combo_entry = gtk::Entry::new();
        combo_entry.set_placeholder_text(Some("快捷键组合，例如：SUPER + SHIFT + B"));
        combo_entry.add_css_class("cs-mono");
        root.append(&combo_entry);

        let err_lbl = gtk::Label::new(Some(""));
        err_lbl.set_xalign(0.0);
        err_lbl.set_wrap(true);
        err_lbl.add_css_class("cs-err-text");
        err_lbl.set_visible(false);
        root.append(&err_lbl);

        {
            let cap_holder = cap_holder.clone();
            combo_entry.connect_changed(move |e| {
                clear_box(&cap_holder);
                let val = e.text();
                let trimmed = val.trim();
                if !trimmed.is_empty() {
                    cap_holder.append(&build_keycap_box(trimmed));
                }
            });
        }

        {
            let rec_box_c = rec_box.clone();
            let rec_hint_c = rec_hint.clone();
            let rec_click = gtk::GestureClick::new();
            rec_click.connect_pressed(move |_g, _n, _x, _y| {
                let _ = rec_box_c.grab_focus();
                rec_hint_c.set_text("正在录制… 请直接按下键盘组合键");
            });
            rec_box.add_controller(rec_click);
        }

        {
            let combo_entry_c = combo_entry.clone();
            let rec_hint_c = rec_hint.clone();
            let err_lbl_c = err_lbl.clone();
            let rec_ctrl = gtk::EventControllerKey::new();
            rec_ctrl.set_propagation_phase(gtk::PropagationPhase::Capture);
            rec_ctrl.connect_key_pressed(move |_c, keyval, _kc, state| {
                let combo = gdk_event_to_hypr_combo(keyval, state);
                if combo.is_empty() {
                    return glib::Propagation::Stop;
                }
                combo_entry_c.set_text(&combo);
                rec_hint_c.set_text(&format!("已捕获：{combo}"));
                err_lbl_c.set_visible(false);
                glib::Propagation::Stop
            });
            rec_box.add_controller(rec_ctrl);
        }

        let btn_row = gtk::Box::new(gtk::Orientation::Horizontal, 8);
        btn_row.set_halign(gtk::Align::End);

        let force_btn = gtk::Button::with_label("忽略冲突并添加");
        force_btn.add_css_class("cs-btn-danger");
        force_btn.set_visible(false);
        btn_row.append(&force_btn);

        let cancel_btn = gtk::Button::with_label("取消");
        cancel_btn.add_css_class("cs-btn");
        {
            let w = win.clone();
            cancel_btn.connect_clicked(move |_| w.close());
        }
        btn_row.append(&cancel_btn);

        let add_btn = gtk::Button::with_label("添加并生效");
        add_btn.add_css_class("cs-btn-primary");
        btn_row.append(&add_btn);
        root.append(&btn_row);

        let do_add: Rc<dyn Fn(bool)> = {
            let st = self.clone();
            let win = win.clone();
            let name_entry = name_entry.clone();
            let cmd_entry = cmd_entry.clone();
            let combo_entry = combo_entry.clone();
            let err_lbl = err_lbl.clone();
            let add_btn = add_btn.clone();
            let force_btn = force_btn.clone();
            Rc::new(move |force: bool| {
                let nm = name_entry.text().trim().to_string();
                let ex = cmd_entry.text().trim().to_string();
                let cb = combo_entry.text().trim().to_string();
                if nm.is_empty() || ex.is_empty() || cb.is_empty() {
                    err_lbl.set_text("请完整填写名称、执行命令与快捷键组合");
                    err_lbl.set_visible(true);
                    return;
                }
                add_btn.set_sensitive(false);
                force_btn.set_sensitive(false);
                let mut cmd = str_args(&["add", "--name", &nm, "--combo", &cb, "--exec", &ex]);
                if force {
                    cmd.push("--force".to_string());
                }
                let st2 = st.clone();
                let win2 = win.clone();
                let err_lbl2 = err_lbl.clone();
                let add_btn2 = add_btn.clone();
                let force_btn2 = force_btn.clone();
                let nm2 = nm.clone();
                let cb2 = cb.clone();
                spawn_async(
                    move || run_keybinds_json(&cmd, 10_000),
                    move |res| {
                        add_btn2.set_sensitive(true);
                        force_btn2.set_sensitive(true);
                        if res.get("ok").and_then(Value::as_bool).unwrap_or(false) {
                            win2.close();
                            st2.kb_set_status(
                                "success",
                                &format!("已添加自定义快捷键「{nm2}」({cb2}) 并重载生效"),
                            );
                            st2.kb_refresh();
                            return;
                        }
                        let err = res
                            .get("error")
                            .and_then(Value::as_str)
                            .unwrap_or("添加失败");
                        err_lbl2.set_text(err);
                        err_lbl2.set_visible(true);
                        if res.get("conflict").and_then(Value::as_bool).unwrap_or(false) {
                            force_btn2.set_visible(true);
                        }
                    },
                );
            })
        };

        {
            let do_add = do_add.clone();
            add_btn.connect_clicked(move |_| do_add(false));
        }
        {
            let do_add = do_add.clone();
            force_btn.connect_clicked(move |_| do_add(true));
        }

        win.set_content(Some(&root));
        win.present();
    }
}

/// Helper to recover the `Rc<SettingsWindow>` from `&self` inside methods that
/// only have `&self` on page rendering helpers. Rendering methods that need
/// `Rc` receive it via this thread-local anchor set by `window.rs` callbacks.
fn self_rc_for_widgets(_st: &SettingsWindow) -> Rc<SettingsWindow> {
    crate::window::current_settings_window()
}


#[cfg(test)]
mod tests {
    use super::*;

    fn key(name: &str) -> gdk::Key {
        gdk::Key::from_name(name).expect("valid key name")
    }

    #[test]
    fn gdk_event_to_hypr_combo_canonicalizes_keys_and_modifiers() {
        assert_eq!(gdk_event_to_hypr_combo(key("a"), gdk::ModifierType::empty()), "A");
        assert_eq!(
            gdk_event_to_hypr_combo(key("s"), gdk::ModifierType::CONTROL_MASK),
            "CTRL + S"
        );
        assert_eq!(
            gdk_event_to_hypr_combo(
                key("4"),
                gdk::ModifierType::SUPER_MASK | gdk::ModifierType::SHIFT_MASK
            ),
            "SUPER + SHIFT + 4"
        );
        assert_eq!(
            gdk_event_to_hypr_combo(
                key("b"),
                gdk::ModifierType::CONTROL_MASK
                    | gdk::ModifierType::META_MASK
                    | gdk::ModifierType::ALT_MASK
                    | gdk::ModifierType::SHIFT_MASK
            ),
            "CTRL + SUPER + ALT + SHIFT + B"
        );
        assert_eq!(
            gdk_event_to_hypr_combo(key("Return"), gdk::ModifierType::SUPER_MASK),
            "SUPER + Return"
        );
        assert_eq!(
            gdk_event_to_hypr_combo(key("space"), gdk::ModifierType::empty()),
            "Space"
        );
        assert_eq!(
            gdk_event_to_hypr_combo(key("Escape"), gdk::ModifierType::empty()),
            "Escape"
        );
        assert_eq!(
            gdk_event_to_hypr_combo(key("Escape"), gdk::ModifierType::SUPER_MASK),
            "SUPER + Escape"
        );
        assert_eq!(
            gdk_event_to_hypr_combo(key("comma"), gdk::ModifierType::empty()),
            "comma"
        );
        assert_eq!(
            gdk_event_to_hypr_combo(key("KP_1"), gdk::ModifierType::empty()),
            "1"
        );
        assert_eq!(
            gdk_event_to_hypr_combo(key("Control_L"), gdk::ModifierType::CONTROL_MASK),
            ""
        );
        assert_eq!(
            gdk_event_to_hypr_combo(key("Super_L"), gdk::ModifierType::SUPER_MASK),
            ""
        );
    }

    #[test]
    fn keycap_display_matches_python_labels() {
        assert_eq!(keycap_display("SUPER"), "⌘ Super");
        assert_eq!(keycap_display("CTRL"), "⌃ Ctrl");
        assert_eq!(keycap_display("ALT"), "⌥ Alt");
        assert_eq!(keycap_display("SHIFT"), "⇧ Shift");
        assert_eq!(keycap_display("Return"), "↵ Enter");
        assert_eq!(keycap_display("Escape"), "Esc");
        assert_eq!(keycap_display("Left"), "←");
        assert_eq!(keycap_display("comma"), ",");
        assert_eq!(keycap_display("BackSpace"), "⌫");
        assert_eq!(keycap_display("Delete"), "Del");
        assert_eq!(keycap_display("unknown"), "unknown");
    }

    #[test]
    fn held_modifiers_preview_orders_and_drops_keys() {
        let state = gdk::ModifierType::CONTROL_MASK | gdk::ModifierType::SUPER_MASK;
        assert_eq!(
            held_mods_label(state, Some("Alt_L"), None),
            "⌃ Ctrl + ⌘ Super + ⌥ Alt + …"
        );
        assert_eq!(
            held_mods_label(state, None, Some("Control_L")),
            "⌘ Super + …"
        );
        assert_eq!(held_mods_label(gdk::ModifierType::empty(), None, None), "");
    }
}
