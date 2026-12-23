//! Processes tab: reusable row pool, tree/flat list, filtering, sorting,
//! selection footer and signal actions.

use std::cell::{Cell, RefCell};
use std::collections::HashMap;
use std::rc::Rc;

use clarity_common::fmt::fmt_bytes_iec;
use clarity_common::gio;
use clarity_common::gio::prelude::*;
use clarity_common::glib;
use clarity_common::gtk4;
use clarity_common::pango;
use clarity_common::proc_util::spawn_detached;
use gtk4::prelude::*;

use crate::collector::{cpu_count, my_uid, proc_starttime_matches, ProcInfo};
use crate::proc_row::ProcRow;
use crate::tree::{
    build_flat_rows, build_tree_rows, collect_subtree_pids, ProcRowData, TreeBuildResult,
};
use crate::window::{MonitorWindow, WindowState};

pub struct ProcsWidgets {
    pub search_entry: gtk4::SearchEntry,
    pub scope_btns: HashMap<&'static str, gtk4::Button>,
    pub mode_btns: HashMap<bool, gtk4::Button>,
    pub btn_fold_all: gtk4::Button,
    pub col_btns: HashMap<&'static str, gtk4::Button>,
    pub proc_store: gio::ListStore,
    pub proc_sel: gtk4::SingleSelection,
    pub proc_list: gtk4::ListView,
    pub sel_info: gtk4::Label,
    pub btn_pause: gtk4::Button,
    pub btn_term_tree: gtk4::Button,
    pub btn_term: gtk4::Button,
    pub btn_kill: gtk4::Button,
}

pub(crate) const COL_SPECS: [(&str, &str, i32, bool, f32); 7] = [
    ("name", "进程名称", 280, true, 0.0),
    ("pid", "PID", 72, false, 1.0),
    ("state", "状态", 68, false, 0.5),
    ("cpu_pct", "CPU %", 78, false, 1.0),
    ("rss_bytes", "内存", 96, false, 1.0),
    ("threads", "线程", 54, false, 1.0),
    ("user", "用户", 92, false, 0.0),
];

const STATE_LABELS: [(&str, &str); 7] = [
    ("R", "运行中"),
    ("S", "休眠"),
    ("D", "磁盘等待"),
    ("T", "已暂停"),
    ("t", "调试暂停"),
    ("Z", "僵尸"),
    ("I", "空闲"),
];

fn state_label<'a>(state: &'a str) -> &'a str {
    STATE_LABELS
        .iter()
        .find(|(k, _)| *k == state)
        .map(|(_, v)| *v)
        .unwrap_or(state)
}

const ROW_WIDGETS_KEY: &str = "cm-row-widgets";

struct RowCache {
    indent: Option<i32>,
    exp_vis: Option<bool>,
    exp_txt: Option<String>,
    exp_leaf: Option<bool>,
    name_cls: Option<&'static str>,
    cnt_txt: Option<String>,
    role: Option<String>,
    agg: Option<bool>,
    tip: Option<String>,
    cpu_cls: Option<&'static str>,
    name_text: Option<String>,
    pid_text: Option<String>,
    state_text: Option<String>,
    cpu_text: Option<String>,
    rss_text: Option<String>,
    threads_text: Option<String>,
    user_text: Option<String>,
    role_text: Option<String>,
    cnt_label_text: Option<String>,
}

impl Default for RowCache {
    fn default() -> Self {
        Self {
            indent: None,
            exp_vis: None,
            exp_txt: None,
            exp_leaf: None,
            name_cls: None,
            cnt_txt: None,
            role: None,
            agg: None,
            tip: None,
            cpu_cls: None,
            name_text: None,
            pid_text: None,
            state_text: None,
            cpu_text: None,
            rss_text: None,
            threads_text: None,
            user_text: None,
            role_text: None,
            cnt_label_text: None,
        }
    }
}

struct RowWidgets {
    row: gtk4::Box,
    name: gtk4::Label,
    pid: gtk4::Label,
    state: gtk4::Label,
    cpu_pct: gtk4::Label,
    rss_bytes: gtk4::Label,
    threads: gtk4::Label,
    user: gtk4::Label,
    indent: gtk4::Box,
    exp_btn: gtk4::Button,
    role_lbl: gtk4::Label,
    cnt_lbl: gtk4::Label,
    bound_pid: Rc<Cell<Option<i32>>>,
    bound_handler: RefCell<Option<(glib::WeakRef<ProcRow>, glib::SignalHandlerId)>>,
    cache: RefCell<RowCache>,
}

fn set_row_widgets(list_item: &gtk4::ListItem, widgets: Rc<RowWidgets>) {
    // SAFETY: the data key is only ever used with Rc<RowWidgets>, and GLib
    // frees the stored value together with the ListItem.
    unsafe {
        list_item.set_data(ROW_WIDGETS_KEY, widgets);
    }
}

fn row_widgets(list_item: &gtk4::ListItem) -> Option<Rc<RowWidgets>> {
    // SAFETY: see set_row_widgets; the pointer is valid while list_item is alive.
    unsafe { list_item.data::<Rc<RowWidgets>>(ROW_WIDGETS_KEY) }
        .map(|ptr| unsafe { ptr.as_ref().clone() })
}

fn set_cached_text(label: &gtk4::Label, slot: &mut Option<String>, text: &str) {
    if slot.as_deref() != Some(text) {
        *slot = Some(text.to_string());
        label.set_text(text);
    }
}

fn update_sort_headers_map(
    col_btns: &HashMap<&'static str, gtk4::Button>,
    sort_key: &str,
    sort_desc: bool,
) {
    let arrow = if sort_desc { " ↓" } else { " ↑" };
    for (key, label, _w, _e, _a) in COL_SPECS {
        let Some(btn) = col_btns.get(key) else {
            continue;
        };
        let Some(child) = btn.child() else {
            continue;
        };
        let Some(lbl) = child.downcast_ref::<gtk4::Label>() else {
            continue;
        };
        if key == sort_key {
            btn.add_css_class("sorted");
            lbl.set_text(&format!("{label}{arrow}"));
        } else {
            btn.remove_css_class("sorted");
            lbl.set_text(label);
        }
    }
}

pub(crate) fn build_procs_page(
    weak: &glib::WeakRef<MonitorWindow>,
) -> (gtk4::Box, ProcsWidgets) {
    let page = gtk4::Box::new(gtk4::Orientation::Vertical, 0);

    let bar = gtk4::Box::new(gtk4::Orientation::Horizontal, 8);
    bar.set_margin_start(14);
    bar.set_margin_end(14);
    bar.set_margin_bottom(8);

    let search_entry = gtk4::SearchEntry::new();
    search_entry.set_placeholder_text(Some("搜索进程名、PID、命令或用户 (Ctrl+F)"));
    search_entry.set_hexpand(true);
    search_entry.add_css_class("cm-search");
    {
        let weak_cb = weak.clone();
        search_entry.connect_search_changed(move |entry| {
            if let Some(mon) = weak_cb.upgrade() {
                let st = mon.state();
                let text = entry.text();
                st.set_search_text(text.as_str());
            }
        });
    }
    bar.append(&search_entry);

    let mut scope_btns = HashMap::new();
    for (skey, slabel) in [("all", "全部"), ("mine", "我的进程"), ("active", "活跃")] {
        let sb = gtk4::Button::new();
        sb.set_label(slabel);
        sb.add_css_class("cm-pill");
        if skey == "all" {
            sb.add_css_class("active");
        }
        let weak_cb = weak.clone();
        sb.connect_clicked(move |_| {
            if let Some(mon) = weak_cb.upgrade() {
                let st = mon.state();
                st.set_scope(skey);
            }
        });
        scope_btns.insert(skey, sb.clone());
        bar.append(&sb);
    }

    let mut mode_btns = HashMap::new();
    for (is_tree, mlabel) in [(true, "进程树"), (false, "平铺")] {
        let mb = gtk4::Button::new();
        mb.set_label(mlabel);
        mb.add_css_class("cm-pill");
        if is_tree {
            mb.add_css_class("active");
        }
        let weak_cb = weak.clone();
        mb.connect_clicked(move |_| {
            if let Some(mon) = weak_cb.upgrade() {
                let st = mon.state();
                st.set_tree_mode(is_tree);
            }
        });
        mode_btns.insert(is_tree, mb.clone());
        bar.append(&mb);
    }

    let btn_fold_all = gtk4::Button::new();
    btn_fold_all.set_label("全部展开");
    btn_fold_all.add_css_class("cm-pill");
    btn_fold_all.set_tooltip_text(Some("展开或折叠所有父进程节点"));
    {
        let weak_cb = weak.clone();
        btn_fold_all.connect_clicked(move |_| {
            if let Some(mon) = weak_cb.upgrade() {
                let st = mon.state();
                st.toggle_expand_all();
            }
        });
    }
    bar.append(&btn_fold_all);
    page.append(&bar);

    let table_card = gtk4::Box::new(gtk4::Orientation::Vertical, 0);
    table_card.set_margin_start(14);
    table_card.set_margin_end(14);
    table_card.set_margin_bottom(8);
    table_card.set_vexpand(true);
    table_card.add_css_class("cm-card");
    table_card.set_overflow(gtk4::Overflow::Hidden);
    page.append(&table_card);

    let hdr = gtk4::Box::new(gtk4::Orientation::Horizontal, 8);
    hdr.add_css_class("cm-table-header");
    let mut col_btns = HashMap::new();
    for (key, label, width, expand, xalign) in COL_SPECS {
        let cb = gtk4::Button::new();
        cb.add_css_class("cm-col-btn");
        cb.set_size_request(width, -1);
        cb.set_hexpand(expand);
        let lbl = gtk4::Label::new(Some(label));
        lbl.set_xalign(xalign);
        lbl.set_hexpand(true);
        cb.set_child(Some(&lbl));
        let weak_cb = weak.clone();
        cb.connect_clicked(move |_| {
            if let Some(mon) = weak_cb.upgrade() {
                let st = mon.state();
                st.toggle_sort(key);
            }
        });
        col_btns.insert(key, cb.clone());
        hdr.append(&cb);
    }
    update_sort_headers_map(&col_btns, "rss_bytes", true);
    table_card.append(&hdr);

    let proc_store = gio::ListStore::new::<ProcRow>();
    let proc_sel = gtk4::SingleSelection::new(Some(proc_store.clone()));
    proc_sel.set_autoselect(false);
    proc_sel.set_can_unselect(true);
    {
        let weak_cb = weak.clone();
        proc_sel.connect_selection_changed(move |_, _, _| {
            if let Some(mon) = weak_cb.upgrade() {
                let st = mon.state();
                st.on_proc_selected();
            }
        });
    }

    let factory = gtk4::SignalListItemFactory::new();
    {
        let weak_cb = weak.clone();
        factory.connect_setup(move |_, obj| {
            if let Some(list_item) = obj.downcast_ref::<gtk4::ListItem>() {
                on_proc_setup(&weak_cb, list_item);
            }
        });
    }
    factory.connect_bind(|_, obj| {
        if let Some(list_item) = obj.downcast_ref::<gtk4::ListItem>() {
            on_proc_bind(list_item);
        }
    });
    factory.connect_unbind(|_, obj| {
        if let Some(list_item) = obj.downcast_ref::<gtk4::ListItem>() {
            on_proc_unbind(list_item);
        }
    });

    let proc_list = gtk4::ListView::new(Some(proc_sel.clone()), Some(factory));
    proc_list.add_css_class("cm-list");
    {
        let weak_cb = weak.clone();
        proc_list.connect_activate(move |_, position| {
            if let Some(mon) = weak_cb.upgrade() {
                let st = mon.state();
                st.on_proc_activated(position);
            }
        });
    }

    let scroller = gtk4::ScrolledWindow::new();
    scroller.set_vexpand(true);
    scroller.set_hexpand(true);
    scroller.set_policy(gtk4::PolicyType::Never, gtk4::PolicyType::Automatic);
    scroller.set_child(Some(&proc_list));
    table_card.append(&scroller);

    let footer = gtk4::Box::new(gtk4::Orientation::Horizontal, 8);
    footer.add_css_class("cm-footer");

    let sel_info = gtk4::Label::new(Some("选择一个进程以查看命令行或执行管理操作"));
    sel_info.set_xalign(0.0);
    sel_info.add_css_class("cm-muted");
    sel_info.add_css_class("cm-mono");
    sel_info.set_hexpand(true);
    sel_info.set_ellipsize(pango::EllipsizeMode::End);
    footer.append(&sel_info);

    let btn_pause = gtk4::Button::new();
    btn_pause.set_label("暂停");
    btn_pause.add_css_class("cm-btn-sec");
    btn_pause.set_sensitive(false);
    {
        let weak_cb = weak.clone();
        btn_pause.connect_clicked(move |_| {
            if let Some(mon) = weak_cb.upgrade() {
                let st = mon.state();
                st.toggle_pause_selected();
            }
        });
    }
    footer.append(&btn_pause);

    let btn_term_tree = gtk4::Button::new();
    btn_term_tree.set_label("结束进程树");
    btn_term_tree.add_css_class("cm-btn-sec");
    btn_term_tree.set_visible(false);
    btn_term_tree.set_tooltip_text(Some("向该进程及其全部子进程发送 SIGTERM"));
    {
        let weak_cb = weak.clone();
        btn_term_tree.connect_clicked(move |_| {
            if let Some(mon) = weak_cb.upgrade() {
                let st = mon.state();
                st.send_signal_tree(libc::SIGTERM);
            }
        });
    }
    footer.append(&btn_term_tree);

    let btn_term = gtk4::Button::new();
    btn_term.set_label("结束进程");
    btn_term.add_css_class("cm-btn-danger");
    btn_term.set_sensitive(false);
    {
        let weak_cb = weak.clone();
        btn_term.connect_clicked(move |_| {
            if let Some(mon) = weak_cb.upgrade() {
                let st = mon.state();
                st.send_signal_single(libc::SIGTERM);
            }
        });
    }
    footer.append(&btn_term);

    let btn_kill = gtk4::Button::new();
    btn_kill.set_label("强制结束");
    btn_kill.add_css_class("cm-btn-sec");
    btn_kill.set_sensitive(false);
    {
        let weak_cb = weak.clone();
        btn_kill.connect_clicked(move |_| {
            if let Some(mon) = weak_cb.upgrade() {
                let st = mon.state();
                st.send_signal_single(libc::SIGKILL);
            }
        });
    }
    footer.append(&btn_kill);

    page.append(&footer);

    (
        page,
        ProcsWidgets {
            search_entry,
            scope_btns,
            mode_btns,
            btn_fold_all,
            col_btns,
            proc_store,
            proc_sel,
            proc_list,
            sel_info,
            btn_pause,
            btn_term_tree,
            btn_term,
            btn_kill,
        },
    )
}

fn on_proc_setup(weak: &glib::WeakRef<MonitorWindow>, list_item: &gtk4::ListItem) {
    let row = gtk4::Box::new(gtk4::Orientation::Horizontal, 8);
    let mut cols: HashMap<&'static str, gtk4::Label> = HashMap::new();
    let mut indent_opt: Option<gtk4::Box> = None;
    let mut exp_btn_opt: Option<gtk4::Button> = None;
    let mut role_lbl_opt: Option<gtk4::Label> = None;
    let mut cnt_lbl_opt: Option<gtk4::Label> = None;
    let bound_pid: Rc<Cell<Option<i32>>> = Rc::new(Cell::new(None));

    for (key, _label, width, expand, xalign) in COL_SPECS {
        if key == "name" {
            let name_box = gtk4::Box::new(gtk4::Orientation::Horizontal, 5);
            name_box.set_size_request(width, -1);
            name_box.set_hexpand(expand);
            name_box.set_valign(gtk4::Align::Center);

            let indent = gtk4::Box::new(gtk4::Orientation::Horizontal, 0);
            indent.set_size_request(0, 1);
            name_box.append(&indent);

            let exp_btn = gtk4::Button::new();
            exp_btn.set_label("▸");
            exp_btn.add_css_class("cm-tree-exp");
            exp_btn.set_valign(gtk4::Align::Center);
            exp_btn.set_focusable(false);
            {
                let weak_cb = weak.clone();
                let bound_pid_cb = bound_pid.clone();
                exp_btn.connect_clicked(move |_| {
                    if let Some(pid) = bound_pid_cb.get() {
                        if let Some(mon) = weak_cb.upgrade() {
                            let st = mon.state();
                            st.toggle_expand(pid);
                        }
                    }
                });
            }
            name_box.append(&exp_btn);

            let lbl = gtk4::Label::new(None);
            lbl.set_xalign(0.0);
            lbl.set_ellipsize(pango::EllipsizeMode::End);
            lbl.set_valign(gtk4::Align::Center);
            name_box.append(&lbl);

            let role_lbl = gtk4::Label::new(None);
            role_lbl.set_xalign(0.0);
            role_lbl.add_css_class("cm-role-tag");
            role_lbl.set_valign(gtk4::Align::Center);
            role_lbl.set_visible(false);
            name_box.append(&role_lbl);

            let cnt_lbl = gtk4::Label::new(None);
            cnt_lbl.set_xalign(0.5);
            cnt_lbl.add_css_class("cm-count-badge");
            cnt_lbl.set_valign(gtk4::Align::Center);
            cnt_lbl.set_visible(false);
            name_box.append(&cnt_lbl);

            let spacer = gtk4::Box::new(gtk4::Orientation::Horizontal, 0);
            spacer.set_hexpand(true);
            name_box.append(&spacer);

            row.append(&name_box);
            cols.insert("name", lbl);
            indent_opt = Some(indent);
            exp_btn_opt = Some(exp_btn);
            role_lbl_opt = Some(role_lbl);
            cnt_lbl_opt = Some(cnt_lbl);
        } else {
            let lbl = gtk4::Label::new(None);
            lbl.set_xalign(xalign);
            lbl.set_size_request(width, -1);
            lbl.set_hexpand(expand);
            lbl.set_ellipsize(pango::EllipsizeMode::End);
            if matches!(key, "pid" | "cpu_pct" | "rss_bytes" | "threads") {
                lbl.add_css_class("cm-mono");
            }
            row.append(&lbl);
            cols.insert(key, lbl);
        }
    }

    let name = cols.remove("name").expect("name column label");
    let pid = cols.remove("pid").expect("pid column label");
    let state = cols.remove("state").expect("state column label");
    let cpu_pct = cols.remove("cpu_pct").expect("cpu column label");
    let rss_bytes = cols.remove("rss_bytes").expect("rss column label");
    let threads = cols.remove("threads").expect("threads column label");
    let user = cols.remove("user").expect("user column label");

    let widgets = Rc::new(RowWidgets {
        row,
        name,
        pid,
        state,
        cpu_pct,
        rss_bytes,
        threads,
        user,
        indent: indent_opt.expect("indent widget"),
        exp_btn: exp_btn_opt.expect("expander widget"),
        role_lbl: role_lbl_opt.expect("role widget"),
        cnt_lbl: cnt_lbl_opt.expect("count widget"),
        bound_pid,
        bound_handler: RefCell::new(None),
        cache: RefCell::new(RowCache::default()),
    });
    list_item.set_child(Some(&widgets.row));
    set_row_widgets(list_item, widgets);
}

fn on_proc_bind(list_item: &gtk4::ListItem) {
    let Some(item) = list_item
        .item()
        .and_then(|obj| obj.downcast::<ProcRow>().ok())
    else {
        return;
    };
    let Some(widgets) = row_widgets(list_item) else {
        return;
    };
    if let Some((prev_row, prev_handler)) = widgets.bound_handler.borrow_mut().take() {
        if let Some(prev_row) = prev_row.upgrade() {
            prev_row.disconnect(prev_handler);
        }
    }
    render_row_widgets(&widgets, &item);
    let widgets_cb = widgets.clone();
    let item_weak = item.downgrade();
    let item_weak_cb = item_weak.clone();
    let handler = item.connect_local("changed", false, move |_values| {
        if let Some(item) = item_weak_cb.upgrade() {
            render_row_widgets(&widgets_cb, &item);
        }
        None
    });
    *widgets.bound_handler.borrow_mut() = Some((item_weak, handler));
}

fn on_proc_unbind(list_item: &gtk4::ListItem) {
    let Some(widgets) = row_widgets(list_item) else {
        return;
    };
    let handler = widgets.bound_handler.borrow_mut().take();
    if let Some((prev_row, handler)) = handler {
        if let Some(item) = prev_row.upgrade() {
            item.disconnect(handler);
        }
    }
    widgets.bound_pid.set(None);
}

fn render_row_widgets(widgets: &RowWidgets, item: &ProcRow) {
    let Some(()) = item.with_data(|d| render_row_data(widgets, d)) else {
        return;
    };
}

fn render_row_data(w: &RowWidgets, d: &ProcRowData) {
    let p = &d.proc;
    w.bound_pid.set(Some(p.pid));
    let cache_cell = w.cache.borrow_mut();
    let mut cache_guard = cache_cell;
    let c: &mut RowCache = &mut cache_guard;

    set_cached_text(&w.name, &mut c.name_text, &p.name);

    let indent_w: i32;
    let exp_vis: bool;
    let mut exp_txt = String::new();
    let exp_leaf: bool;
    let name_cls: &'static str;
    let mut cnt_txt = String::new();
    if d.tree_mode {
        indent_w = d.depth.min(6) * 18;
        exp_vis = true;
        if d.has_children {
            exp_txt = if d.expanded { "▾" } else { "▸" }.to_string();
            exp_leaf = false;
            name_cls = "parent";
            cnt_txt = d.subtree_count.to_string();
        } else {
            exp_txt = if d.depth > 0 { "└" } else { "·" }.to_string();
            exp_leaf = true;
            name_cls = if d.depth > 0 { "child" } else { "" };
        }
    } else {
        indent_w = 0;
        exp_vis = false;
        exp_leaf = false;
        name_cls = "";
    }

    if c.indent != Some(indent_w) {
        c.indent = Some(indent_w);
        w.indent.set_size_request(indent_w, 1);
    }
    if c.exp_vis != Some(exp_vis) {
        c.exp_vis = Some(exp_vis);
        w.exp_btn.set_visible(exp_vis);
    }
    if exp_vis {
        if c.exp_txt.as_deref() != Some(exp_txt.as_str()) {
            c.exp_txt = Some(exp_txt.clone());
            w.exp_btn.set_label(&exp_txt);
        }
        if c.exp_leaf != Some(exp_leaf) {
            c.exp_leaf = Some(exp_leaf);
            if exp_leaf {
                w.exp_btn.add_css_class("leaf");
                w.exp_btn.set_sensitive(false);
            } else {
                w.exp_btn.remove_css_class("leaf");
                w.exp_btn.set_sensitive(true);
            }
        }
    }
    if c.name_cls != Some(name_cls) {
        c.name_cls = Some(name_cls);
        if name_cls == "parent" {
            w.name.add_css_class("cm-parent-name");
            w.name.remove_css_class("cm-child-name");
        } else if name_cls == "child" {
            w.name.remove_css_class("cm-parent-name");
            w.name.add_css_class("cm-child-name");
        } else {
            w.name.remove_css_class("cm-parent-name");
            w.name.remove_css_class("cm-child-name");
        }
    }
    if c.cnt_txt.as_deref() != Some(cnt_txt.as_str()) {
        c.cnt_txt = Some(cnt_txt.clone());
        if !cnt_txt.is_empty() {
            set_cached_text(&w.cnt_lbl, &mut c.cnt_label_text, &cnt_txt);
            w.cnt_lbl.set_visible(true);
        } else {
            w.cnt_lbl.set_visible(false);
        }
    }
    if c.role.as_deref() != Some(p.role.as_str()) {
        c.role = Some(p.role.clone());
        if !p.role.is_empty() {
            set_cached_text(&w.role_lbl, &mut c.role_text, &p.role);
            w.role_lbl.set_visible(true);
        } else {
            w.role_lbl.set_visible(false);
        }
    }

    let pid_text = p.pid.to_string();
    set_cached_text(&w.pid, &mut c.pid_text, &pid_text);
    set_cached_text(&w.state, &mut c.state_text, state_label(&p.state));
    let cpu_text = format!("{:.1}%", d.display_cpu);
    set_cached_text(&w.cpu_pct, &mut c.cpu_text, &cpu_text);
    let rss_text = fmt_bytes_iec(d.display_mem);
    set_cached_text(&w.rss_bytes, &mut c.rss_text, &rss_text);
    let threads_text = d.display_threads.to_string();
    set_cached_text(&w.threads, &mut c.threads_text, &threads_text);
    set_cached_text(&w.user, &mut c.user_text, &p.user);

    let is_agg_parent = d.tree_mode && d.has_children;
    if c.agg != Some(is_agg_parent) {
        c.agg = Some(is_agg_parent);
        for lbl in [&w.cpu_pct, &w.rss_bytes, &w.threads] {
            if is_agg_parent {
                lbl.add_css_class("cm-parent-metric");
            } else {
                lbl.remove_css_class("cm-parent-metric");
            }
        }
    }

    let tip: Option<String> = if is_agg_parent {
        Some(format!(
            "{} (PID {}) · 共 {} 个进程\n进程树合计：CPU {:.1}% · 内存 {} · 线程 {}\n主进程自身：CPU {:.1}% · 内存 {} · 线程 {}",
            p.name,
            p.pid,
            d.subtree_count,
            d.subtree_cpu,
            fmt_bytes_iec(d.subtree_mem),
            d.subtree_threads,
            p.cpu_pct,
            fmt_bytes_iec(p.rss_bytes),
            p.threads
        ))
    } else {
        None
    };
    if c.tip != tip {
        c.tip = tip.clone();
        w.row.set_tooltip_text(tip.as_deref());
    }

    let cpu_cls: &'static str = if d.display_cpu >= 50.0 {
        "fail"
    } else if d.display_cpu >= 15.0 {
        "warn"
    } else {
        ""
    };
    if c.cpu_cls != Some(cpu_cls) {
        c.cpu_cls = Some(cpu_cls);
        if cpu_cls == "fail" {
            w.cpu_pct.remove_css_class("cm-badge-warn");
            w.cpu_pct.add_css_class("cm-badge-fail");
        } else if cpu_cls == "warn" {
            w.cpu_pct.remove_css_class("cm-badge-fail");
            w.cpu_pct.add_css_class("cm-badge-warn");
        } else {
            w.cpu_pct.remove_css_class("cm-badge-fail");
            w.cpu_pct.remove_css_class("cm-badge-warn");
        }
    }
}

impl WindowState {
    pub(crate) fn set_search_text(&self, text: &str) {
        *self.search_text.borrow_mut() = text.trim().to_lowercase();
        self.rebuild_proc_list();
    }

    pub(crate) fn set_scope(&self, scope: &'static str) {
        self.scope.set(scope);
        for (k, b) in &self.procs.scope_btns {
            if *k == scope {
                b.add_css_class("active");
            } else {
                b.remove_css_class("active");
            }
        }
        self.rebuild_proc_list();
    }

    pub(crate) fn set_tree_mode(&self, enabled: bool) {
        let was_tree = self.tree_mode.get();
        self.tree_mode.set(enabled);
        self.shared.with_control(|g| g.tree_mode = enabled);
        for (k, b) in &self.procs.mode_btns {
            if *k == enabled {
                b.add_css_class("active");
            } else {
                b.remove_css_class("active");
            }
        }
        self.procs.btn_fold_all.set_visible(enabled);
        self.rebuild_proc_list();
        if enabled && !was_tree {
            self.shared.with_control(|g| g.force_procs = true);
            self.shared.wake();
        }
    }

    pub(crate) fn toggle_expand(&self, pid: i32) {
        {
            let mut expanded = self.expanded_pids.borrow_mut();
            if !expanded.remove(&pid) {
                expanded.insert(pid);
                let children = self.latest_children.borrow();
                let procs = self.latest_procs.borrow();
                let mut cur_kids: Vec<i32> =
                    children.get(&pid).cloned().unwrap_or_default();
                for _ in 0..4 {
                    let mut next_pass: Vec<i32> = Vec::new();
                    for &cpid in &cur_kids {
                        let ckids: Vec<i32> =
                            children.get(&cpid).cloned().unwrap_or_default();
                        if let Some(cp) = procs.get(&cpid) {
                            if !ckids.is_empty()
                                && (cp.role == "Zygote"
                                    || (cur_kids.len() == 1 && !ckids.is_empty()))
                            {
                                expanded.insert(cpid);
                                next_pass.extend(ckids);
                            }
                        }
                    }
                    if next_pass.is_empty() {
                        break;
                    }
                    cur_kids = next_pass;
                }
            }
        }
        self.update_fold_button();
        self.rebuild_proc_list();
    }

    pub(crate) fn toggle_expand_all(&self) {
        {
            let mut expanded = self.expanded_pids.borrow_mut();
            if !expanded.is_empty() {
                expanded.clear();
            } else {
                for (pid, kids) in self.latest_children.borrow().iter() {
                    if !kids.is_empty() {
                        expanded.insert(*pid);
                    }
                }
            }
        }
        self.update_fold_button();
        self.rebuild_proc_list();
    }

    pub(crate) fn update_fold_button(&self) {
        self.procs.btn_fold_all.set_label(
            if self.expanded_pids.borrow().is_empty() {
                "全部展开"
            } else {
                "全部折叠"
            },
        );
    }

    pub(crate) fn toggle_sort(&self, key: &'static str) {
        if self.sort_key.get() == key {
            self.sort_desc.set(!self.sort_desc.get());
        } else {
            self.sort_key.set(key);
            self.sort_desc.set(matches!(
                key,
                "cpu_pct" | "rss_bytes" | "threads" | "pid"
            ));
        }
        self.update_sort_headers();
        self.rebuild_proc_list();
    }

    pub(crate) fn update_sort_headers(&self) {
        update_sort_headers_map(
            &self.procs.col_btns,
            self.sort_key.get(),
            self.sort_desc.get(),
        );
    }

    pub(crate) fn on_proc_selected(&self) {
        let item = self
            .procs
            .proc_sel
            .selected_item()
            .and_then(|obj| obj.downcast::<ProcRow>().ok());
        let (pid, starttime) = match item.and_then(|row| row.data()) {
            Some(d) => (Some(d.proc.pid), Some(d.proc.starttime.clone())),
            None => (None, None),
        };
        self.selected_pid.set(pid);
        *self.selected_starttime.borrow_mut() = starttime;
        self.refresh_selection_footer();
    }

    pub(crate) fn on_proc_activated(&self, position: u32) {
        if !self.tree_mode.get() {
            return;
        }
        let item = self.procs.proc_store.item(position);
        if let Some(row) = item.and_then(|obj| obj.downcast::<ProcRow>().ok()) {
            if let Some(d) = row.data() {
                if d.has_children {
                    self.toggle_expand(d.proc.pid);
                }
            }
        }
    }

    pub(crate) fn refresh_selection_footer(&self) {
        let pid = self.selected_pid.get();
        let p: Option<ProcInfo> =
            pid.and_then(|pid| self.latest_procs.borrow().get(&pid).cloned());
        let Some(p) = p else {
            self.procs
                .sel_info
                .set_text("选择一个进程以查看命令行或执行管理操作");
            self.procs.btn_term.set_sensitive(false);
            self.procs.btn_kill.set_sensitive(false);
            self.procs.btn_pause.set_sensitive(false);
            self.procs.btn_term_tree.set_visible(false);
            return;
        };
        let rd: Option<Rc<ProcRowData>> = self
            .latest_row_data
            .borrow()
            .get(&p.pid)
            .cloned();
        let is_self = p.pid == std::process::id() as i32;
        if let Some(rd) = &rd {
            if rd.has_children && rd.subtree_count > 1 {
                self.procs.sel_info.set_text(&format!(
                    "PID {} · 进程树 {} 进程 · 合计 {:.1}% / {} / {} 线程 (自身 {:.1}% / {} / {} 线程) · {}",
                    p.pid,
                    rd.subtree_count,
                    rd.subtree_cpu,
                    fmt_bytes_iec(rd.subtree_mem),
                    rd.subtree_threads,
                    p.cpu_pct,
                    fmt_bytes_iec(p.rss_bytes),
                    p.threads,
                    p.cmdline
                ));
                self.procs.btn_term_tree.set_visible(true);
                self.procs.btn_term_tree.set_sensitive(!is_self);
            } else {
                self.procs.sel_info.set_text(&format!(
                    "PID {} (PPID {}) · nice {} · {} · {}",
                    p.pid, p.ppid, p.nice, p.user, p.cmdline
                ));
                self.procs.btn_term_tree.set_visible(false);
            }
        } else {
            self.procs.sel_info.set_text(&format!(
                "PID {} (PPID {}) · nice {} · {} · {}",
                p.pid, p.ppid, p.nice, p.user, p.cmdline
            ));
            self.procs.btn_term_tree.set_visible(false);
        }
        self.procs.sel_info.set_tooltip_text(Some(p.cmdline.as_str()));
        self.procs.btn_term.set_sensitive(!is_self);
        self.procs.btn_kill.set_sensitive(!is_self);
        self.procs.btn_pause.set_sensitive(!is_self);
        self.procs.btn_pause.set_label(if p.state == "T" || p.state == "t" {
            "恢复"
        } else {
            "暂停"
        });
    }

    pub(crate) fn toggle_pause_selected(&self) {
        let Some(pid) = self.selected_pid.get() else {
            return;
        };
        let state = self
            .latest_procs
            .borrow()
            .get(&pid)
            .map(|p| p.state.clone());
        let Some(state) = state else {
            return;
        };
        let sig = if state == "T" || state == "t" {
            libc::SIGCONT
        } else {
            libc::SIGSTOP
        };
        self.send_signal_single(sig);
    }

    pub(crate) fn send_signal_single(&self, sig: i32) {
        let Some(pid) = self.selected_pid.get() else {
            return;
        };
        let my_pid = std::process::id() as i32;
        if pid == my_pid {
            return;
        }
        let expected_start = self
            .selected_starttime
            .borrow()
            .clone()
            .filter(|st| !st.is_empty())
            .or_else(|| {
                self.latest_procs
                    .borrow()
                    .get(&pid)
                    .map(|p| p.starttime.clone())
                    .filter(|st| !st.is_empty())
            });
        let Some(expected_start) = expected_start else {
            self.selected_pid.set(None);
            *self.selected_starttime.borrow_mut() = None;
            self.set_force_procs(true);
            self.shared.wake();
            self.procs
                .sel_info
                .set_text("目标进程已退出或 PID 已被复用，已取消操作");
            return;
        };
        if !proc_starttime_matches(pid, &expected_start) {
            self.selected_pid.set(None);
            *self.selected_starttime.borrow_mut() = None;
            self.set_force_procs(true);
            self.shared.wake();
            self.procs
                .sel_info
                .set_text("目标进程已退出或 PID 已被复用，已取消操作");
            return;
        }
        let rc = unsafe { libc::kill(pid, sig) };
        if rc == 0 {
            self.set_force_procs(true);
            self.schedule_wake_after(200);
            return;
        }
        let err = std::io::Error::last_os_error();
        let code = err.raw_os_error().unwrap_or(0);
        if code == libc::EPERM {
            if !proc_starttime_matches(pid, &expected_start) {
                self.selected_pid.set(None);
                *self.selected_starttime.borrow_mut() = None;
                self.set_force_procs(true);
                self.shared.wake();
                self.procs
                    .sel_info
                    .set_text("目标进程已退出或 PID 已被复用，已取消操作");
                return;
            }
            let argv = vec![
                "pkexec".to_string(),
                "kill".to_string(),
                format!("-{sig}"),
                pid.to_string(),
            ];
            match spawn_detached(&argv, None) {
                Ok(()) => {
                    self.set_force_procs(true);
                    self.schedule_wake_after(650);
                }
                Err(e) => {
                    self.procs
                        .sel_info
                        .set_text(&format!("无法操作 PID {pid}: {e}"));
                }
            }
        } else if code == libc::ESRCH {
            self.selected_pid.set(None);
            *self.selected_starttime.borrow_mut() = None;
            self.set_force_procs(true);
            self.shared.wake();
        } else {
            self.procs
                .sel_info
                .set_text(&format!("信号发送失败 (PID {pid}): {err}"));
        }
    }

    pub(crate) fn send_signal_tree(&self, sig: i32) {
        let Some(pid) = self.selected_pid.get() else {
            return;
        };
        let my_pid = std::process::id() as i32;
        if pid == my_pid {
            return;
        }
        let root_reused = {
            let sel_start = self.selected_starttime.borrow();
            match sel_start.as_deref() {
                Some(st) if !st.is_empty() => self
                    .latest_procs
                    .borrow()
                    .get(&pid)
                    .map(|p| p.starttime.as_slice() != st)
                    .unwrap_or(true),
                _ => false,
            }
        };
        if root_reused {
            self.selected_pid.set(None);
            *self.selected_starttime.borrow_mut() = None;
            self.set_force_procs(true);
            self.shared.wake();
            self.procs
                .sel_info
                .set_text("目标进程已退出或 PID 已被复用，已取消操作");
            return;
        }
        let targets: Vec<(i32, Vec<u8>)> = {
            let procs = self.latest_procs.borrow();
            let children = self.latest_children.borrow();
            collect_subtree_pids(pid, my_pid, &procs, &children)
                .into_iter()
                .filter_map(|tpid| {
                    let st = procs.get(&tpid)?.starttime.clone();
                    if st.is_empty() {
                        None
                    } else {
                        Some((tpid, st))
                    }
                })
                .collect()
        };
        if targets.is_empty() {
            return;
        }
        let mut need_elevate: Vec<(i32, Vec<u8>)> = Vec::new();
        for (tpid, expected_start) in targets {
            if !proc_starttime_matches(tpid, &expected_start) {
                continue;
            }
            let rc = unsafe { libc::kill(tpid, sig) };
            if rc != 0 {
                let err = std::io::Error::last_os_error();
                if err.raw_os_error() == Some(libc::EPERM)
                    && proc_starttime_matches(tpid, &expected_start)
                {
                    need_elevate.push((tpid, expected_start));
                }
            }
        }
        let elevate_args: Vec<String> = need_elevate
            .into_iter()
            .filter_map(|(tpid, expected_start)| {
                if proc_starttime_matches(tpid, &expected_start) {
                    Some(tpid.to_string())
                } else {
                    None
                }
            })
            .collect();
        if !elevate_args.is_empty() {
            let mut argv = vec![
                "pkexec".to_string(),
                "kill".to_string(),
                format!("-{sig}"),
            ];
            argv.extend(elevate_args);
            if let Err(e) = spawn_detached(&argv, None) {
                self.procs
                    .sel_info
                    .set_text(&format!("无法结束进程树 (PID {pid}): {e}"));
            }
        }
        self.set_force_procs(true);
        self.schedule_wake_after(250);
    }

    pub(crate) fn rebuild_proc_list(&self) {
        let q = self.search_text.borrow().clone();
        let scope = self.scope.get();
        let sort_key = self.sort_key.get();
        let sort_desc = self.sort_desc.get();
        let uid = my_uid();
        let cpu_n = cpu_count();
        let rows: Vec<ProcRowData> = if self.tree_mode.get() {
            let procs = self.latest_procs.borrow();
            let mut expanded = self.expanded_pids.borrow_mut();
            let res = build_tree_rows(
                &procs,
                scope,
                &q,
                &mut expanded,
                sort_key,
                sort_desc,
                uid,
                cpu_n,
            );
            drop(expanded);
            drop(procs);
            let TreeBuildResult {
                rows,
                children,
                parent_map,
            } = res;
            *self.latest_children.borrow_mut() = children;
            *self.latest_parent.borrow_mut() = parent_map;
            rows
        } else {
            let procs = self.latest_procs.borrow();
            build_flat_rows(&procs, scope, &q, sort_key, sort_desc, uid)
        };

        let rc_rows: Vec<Rc<ProcRowData>> = rows.into_iter().map(Rc::new).collect();
        {
            let mut map = HashMap::with_capacity(rc_rows.len());
            for r in &rc_rows {
                map.insert(r.proc.pid, r.clone());
            }
            *self.latest_row_data.borrow_mut() = map;
        }

        let want = rc_rows.len();
        let cur = self.procs.proc_store.n_items() as usize;
        let sel_pid = self.selected_pid.get();
        let sel_start = self.selected_starttime.borrow().clone();
        if let (Some(sp), Some(st)) = (sel_pid, sel_start.as_deref()) {
            if !st.is_empty() {
                let reused = self
                    .latest_procs
                    .borrow()
                    .get(&sp)
                    .map(|p| p.starttime.as_slice() != st)
                    .unwrap_or(false);
                if reused {
                    self.selected_pid.set(None);
                    *self.selected_starttime.borrow_mut() = None;
                }
            }
        }
        let sel_pid = self.selected_pid.get();
        let sel_matches = |p: &ProcInfo| -> bool {
            sel_pid == Some(p.pid)
                && match sel_start.as_deref() {
                    Some(st) if !st.is_empty() => p.starttime.as_slice() == st,
                    _ => true,
                }
        };
        let mut sel_idx: Option<usize> = None;
        let mut added_opt: Option<Vec<ProcRow>> = None;
        {
            let mut pool = self.row_pool.borrow_mut();
            while pool.len() < want {
                pool.push(ProcRow::new());
            }
            let common = cur.min(want);
            for i in 0..common {
                pool[i].set_data(rc_rows[i].clone());
                if sel_matches(&rc_rows[i].proc) {
                    sel_idx = Some(i);
                }
            }
            if want > cur {
                let mut added = Vec::with_capacity(want - cur);
                for i in cur..want {
                    pool[i].set_data(rc_rows[i].clone());
                    added.push(pool[i].clone());
                    if sel_matches(&rc_rows[i].proc) {
                        sel_idx = Some(i);
                    }
                }
                added_opt = Some(added);
            }
        }
        if let Some(added) = added_opt {
            self.procs.proc_store.splice(cur as u32, 0, &added);
        } else if want < cur {
            let empty: [ProcRow; 0] = [];
            self.procs
                .proc_store
                .splice(want as u32, (cur - want) as u32, &empty);
        }
        if let Some(idx) = sel_idx {
            if self.procs.proc_sel.selected() != idx as u32 {
                self.procs.proc_sel.set_selected(idx as u32);
            }
        } else if self.procs.proc_sel.selected() != gtk4::INVALID_LIST_POSITION {
            // The previously selected PID exited or was filtered out: clear
            // the selection so the stale row index never highlights another
            // process.
            self.procs
                .proc_sel
                .set_selected(gtk4::INVALID_LIST_POSITION);
        }
        self.refresh_selection_footer();
    }
}
