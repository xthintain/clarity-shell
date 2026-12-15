//! Window widget construction and Grid/List item factories.

use std::cell::RefCell;
use std::collections::HashMap;
use std::rc::{Rc, Weak};

use clarity_common::fmt;
use clarity_common::gdk;
use clarity_common::gio;
use clarity_common::gio::prelude::*;
use clarity_common::glib;
use clarity_common::pango;
use gtk4 as gtk;
use gtk4::prelude::*;
use libadwaita as adw;
use libadwaita::prelude::*;

use crate::model::FileRow;
use crate::thumbs::ThumbKey;
use crate::window::{Inner, SortKey, ViewMode, LIST_COLS};

pub(crate) const GRID_QDATA: &str = "cf-grid-widgets";
pub(crate) const LIST_QDATA: &str = "cf-list-widgets";

pub(crate) struct GridWidgets {
    pub img: gtk::Image,
    pub pic: gtk::Picture,
    pub badge: gtk::Label,
    pub pbadge: gtk::Label,
    pub lbl: gtk::Label,
    pub bound_key: RefCell<Option<ThumbKey>>,
}

pub(crate) struct ListWidgets {
    pub icon: gtk::Image,
    pub name: gtk::Label,
    pub perm: gtk::Label,
    pub mtime: gtk::Label,
    pub size: gtk::Label,
    pub kind: gtk::Label,
}

pub(crate) fn set_qdata<T: 'static>(obj: &impl IsA<glib::Object>, key: &str, value: T) {
    let object: &glib::Object = obj.upcast_ref();
    // SAFETY: QData is only retrieved with the same concrete type `T` and the
    // widget remains alive for the duration of the bind callback.
    unsafe {
        let _ = object.set_data(key, value);
    }
}

pub(crate) fn get_qdata<T: Clone + 'static>(
    obj: &impl IsA<glib::Object>,
    key: &str,
) -> Option<T> {
    let object: &glib::Object = obj.upcast_ref();
    // SAFETY: same key/type pairing as `set_qdata`.
    let ptr = unsafe { object.data::<T>(key) };
    match ptr {
        Some(non_null) => {
            // SAFETY: non-null pointer returned by `ObjectExt::data` for a live object.
            let value: &T = unsafe { non_null.as_ref() };
            Some(value.clone())
        }
        None => None,
    }
}

pub(crate) struct UiParts {
    pub btn_back: gtk::Button,
    pub btn_fwd: gtk::Button,
    pub btn_up: gtk::Button,
    pub btn_perm: gtk::Button,
    pub btn_pin: gtk::Button,
    pub btn_grid: gtk::Button,
    pub btn_list: gtk::Button,
    pub btn_hidden: gtk::Button,
    pub path_stack: gtk::Stack,
    pub path_entry: gtk::Entry,
    pub crumb_box: gtk::Box,
    pub search_entry: gtk::SearchEntry,
    pub paned: gtk::Paned,
    pub sidebar_box: gtk::Box,
    pub store: gio::ListStore,
    pub sel: gtk::MultiSelection,
    pub view_stack: gtk::Stack,
    pub grid_view: gtk::GridView,
    pub list_view: gtk::ListView,
    pub empty_label: gtk::Label,
    pub col_btns: HashMap<SortKey, (gtk::Button, gtk::Label)>,
    pub status_left: gtk::Label,
    pub status_right: gtk::Label,
}

fn make_icon_btn(icon_name: &str, tooltip: &str) -> gtk::Button {
    let b = gtk::Button::new();
    b.set_icon_name(icon_name);
    b.set_tooltip_text(Some(tooltip));
    b.add_css_class("cf-nav-btn");
    b
}

pub(crate) fn build_ui(
    weak: &Weak<Inner>,
    window: &adw::ApplicationWindow,
    sidebar_width: i32,
) -> UiParts {
    let root = gtk::Box::new(gtk::Orientation::Vertical, 0);
    window.set_content(Some(&root));

    // CSD HeaderBar
    let handle = gtk::WindowHandle::new();
    let header = gtk::Box::new(gtk::Orientation::Horizontal, 8);
    header.add_css_class("cf-header");
    handle.set_child(Some(&header));
    root.append(&handle);

    // Traffic lights
    let dots = gtk::Box::new(gtk::Orientation::Horizontal, 7);
    dots.set_valign(gtk::Align::Center);
    let dot_specs: [(&str, &str); 3] = [
        ("cf-dot-close", "关闭 (Ctrl+W)"),
        ("cf-dot-min", "最小化"),
        ("cf-dot-max", "最大化/还原"),
    ];
    for (idx, (cls, tip)) in dot_specs.iter().enumerate() {
        let b = gtk::Button::new();
        b.add_css_class("cf-dot");
        b.add_css_class(cls);
        b.set_tooltip_text(Some(tip));
        b.set_valign(gtk::Align::Center);
        let weak_dot = weak.clone();
        match idx {
            0 => {
                b.connect_clicked(move |_| {
                    if let Some(inner) = weak_dot.upgrade() {
                        inner.window.close();
                    }
                });
            }
            1 => {
                b.connect_clicked(move |_| {
                    if let Some(inner) = weak_dot.upgrade() {
                        inner.window.minimize();
                    }
                });
            }
            _ => {
                b.connect_clicked(move |_| {
                    if let Some(inner) = weak_dot.upgrade() {
                        inner.toggle_max();
                    }
                });
            }
        }
        dots.append(&b);
    }
    header.append(&dots);

    // Back / Forward / Up
    let nav = gtk::Box::new(gtk::Orientation::Horizontal, 4);
    nav.set_margin_start(6);
    let btn_back = make_icon_btn("go-previous-symbolic", "后退 (Alt+←)");
    let btn_fwd = make_icon_btn("go-next-symbolic", "前进 (Alt+→)");
    let btn_up = make_icon_btn("go-up-symbolic", "上级目录 (Alt+↑)");
    {
        let w = weak.clone();
        btn_back.connect_clicked(move |_| {
            if let Some(inner) = w.upgrade() {
                inner.go_back();
            }
        });
        let w = weak.clone();
        btn_fwd.connect_clicked(move |_| {
            if let Some(inner) = w.upgrade() {
                inner.go_forward();
            }
        });
        let w = weak.clone();
        btn_up.connect_clicked(move |_| {
            if let Some(inner) = w.upgrade() {
                inner.go_up();
            }
        });
    }
    nav.append(&btn_back);
    nav.append(&btn_fwd);
    nav.append(&btn_up);
    header.append(&nav);

    // Path bar stack: clickable breadcrumbs OR editable path entry (Ctrl+L)
    let path_stack = gtk::Stack::new();
    path_stack.set_hexpand(true);
    path_stack.set_valign(gtk::Align::Center);

    let crumb_scroll = gtk::ScrolledWindow::new();
    crumb_scroll.set_policy(gtk::PolicyType::Automatic, gtk::PolicyType::Never);
    crumb_scroll.set_hexpand(true);
    crumb_scroll.add_css_class("cf-crumb-bar");
    let crumb_box = gtk::Box::new(gtk::Orientation::Horizontal, 2);
    crumb_box.set_valign(gtk::Align::Center);
    crumb_scroll.set_child(Some(&crumb_box));

    let crumb_click = gtk::GestureClick::new();
    {
        let w = weak.clone();
        crumb_click.connect_pressed(move |_gesture, n_press, _x, _y| {
            if n_press == 2 {
                if let Some(inner) = w.upgrade() {
                    inner.begin_path_edit();
                }
            }
        });
    }
    crumb_scroll.add_controller(crumb_click);
    path_stack.add_named(&crumb_scroll, Some("crumbs"));

    let path_entry = gtk::Entry::new();
    path_entry.add_css_class("cf-path-entry");
    {
        let w = weak.clone();
        path_entry.connect_activate(move |entry| {
            if let Some(inner) = w.upgrade() {
                inner.on_path_entry_activate(entry);
            }
        });
    }
    let pe_key = gtk::EventControllerKey::new();
    {
        let w = weak.clone();
        pe_key.connect_key_pressed(move |_ctrl, key, _keycode, _state| {
            if key == gdk::Key::Escape {
                if let Some(inner) = w.upgrade() {
                    inner.ui.path_stack.set_visible_child_name("crumbs");
                }
                return glib::Propagation::Stop;
            }
            glib::Propagation::Proceed
        });
    }
    path_entry.add_controller(pe_key);
    path_stack.add_named(&path_entry, Some("edit"));
    header.append(&path_stack);

    // Inline Search
    let search_entry = gtk::SearchEntry::new();
    search_entry.set_placeholder_text(Some("过滤文件..."));
    search_entry.set_size_request(165, -1);
    search_entry.add_css_class("cf-search");
    {
        let w = weak.clone();
        search_entry.connect_search_changed(move |entry| {
            if let Some(inner) = w.upgrade() {
                inner.on_search_changed(entry);
            }
        });
    }
    header.append(&search_entry);

    // Toolbar actions
    let btn_perm = gtk::Button::with_label("rwx");
    btn_perm.add_css_class("cf-perm-toggle");
    btn_perm.set_tooltip_text(Some(
        "切换权限显示模式：符号 (rwx / r-x / ---) ↔ 文字表述",
    ));
    {
        let w = weak.clone();
        btn_perm.connect_clicked(move |_| {
            if let Some(inner) = w.upgrade() {
                inner.toggle_perm_style();
            }
        });
    }
    let btn_pin = make_icon_btn("non-starred-symbolic", "固定/取消固定到快捷访问 (Ctrl+D)");
    {
        let w = weak.clone();
        btn_pin.connect_clicked(move |_| {
            if let Some(inner) = w.upgrade() {
                inner.toggle_pin_current();
            }
        });
    }
    let btn_grid = make_icon_btn("view-grid-symbolic", "网格视图");
    {
        let w = weak.clone();
        btn_grid.connect_clicked(move |_| {
            if let Some(inner) = w.upgrade() {
                inner.set_view_mode(ViewMode::Grid);
            }
        });
    }
    let btn_list = make_icon_btn("view-list-symbolic", "列表视图");
    {
        let w = weak.clone();
        btn_list.connect_clicked(move |_| {
            if let Some(inner) = w.upgrade() {
                inner.set_view_mode(ViewMode::List);
            }
        });
    }
    let btn_hidden = make_icon_btn("view-reveal-symbolic", "显示/隐藏文件 (Ctrl+H)");
    {
        let w = weak.clone();
        btn_hidden.connect_clicked(move |_| {
            if let Some(inner) = w.upgrade() {
                inner.toggle_hidden();
            }
        });
    }
    let btn_mkdir = make_icon_btn("folder-new-symbolic", "新建文件夹 (Ctrl+Shift+N)");
    {
        let w = weak.clone();
        btn_mkdir.connect_clicked(move |_| {
            if let Some(inner) = w.upgrade() {
                inner.prompt_new_folder();
            }
        });
    }
    let btn_term = make_icon_btn(
        "utilities-terminal-symbolic",
        "在 Clarity 终端中打开 (Ctrl+T)",
    );
    {
        let w = weak.clone();
        btn_term.connect_clicked(move |_| {
            if let Some(inner) = w.upgrade() {
                inner.open_in_terminal_current();
            }
        });
    }
    for b in [
        &btn_perm,
        &btn_pin,
        &btn_grid,
        &btn_list,
        &btn_hidden,
        &btn_mkdir,
        &btn_term,
    ] {
        header.append(b);
    }

    // Main body: Resizable Left Sidebar + Right Content
    let paned = gtk::Paned::new(gtk::Orientation::Horizontal);
    paned.add_css_class("cf-paned");
    paned.set_vexpand(true);
    paned.set_hexpand(true);
    paned.set_wide_handle(true);
    paned.set_resize_start_child(false);
    paned.set_shrink_start_child(true);
    paned.set_resize_end_child(true);
    paned.set_shrink_end_child(false);
    paned.set_position(sidebar_width);
    {
        let w = weak.clone();
        paned.connect_position_notify(move |paned| {
            if let Some(inner) = w.upgrade() {
                inner.on_paned_position_changed(paned);
            }
        });
    }
    root.append(&paned);

    // Left sidebar
    let side_scroll = gtk::ScrolledWindow::new();
    side_scroll.set_policy(gtk::PolicyType::Never, gtk::PolicyType::Automatic);
    side_scroll.set_size_request(110, -1);
    side_scroll.add_css_class("cf-sidebar");
    let sidebar_box = gtk::Box::new(gtk::Orientation::Vertical, 2);
    side_scroll.set_child(Some(&sidebar_box));
    paned.set_start_child(Some(&side_scroll));

    // Right content area
    let content = gtk::Box::new(gtk::Orientation::Vertical, 0);
    content.set_vexpand(true);
    content.set_hexpand(true);
    content.set_size_request(360, -1);
    content.add_css_class("cf-main");
    paned.set_end_child(Some(&content));

    // Shared ListStore & MultiSelection
    let store = gio::ListStore::new::<FileRow>();
    let sel = gtk::MultiSelection::new(Some(store.clone()));
    {
        let w = weak.clone();
        sel.connect_selection_changed(move |_s, _pos, _n| {
            if let Some(inner) = w.upgrade() {
                inner.update_status_bar();
            }
        });
    }

    let view_stack = gtk::Stack::new();
    view_stack.set_vexpand(true);
    view_stack.set_hexpand(true);
    content.append(&view_stack);

    // ---- Grid View ----
    let grid_factory = gtk::SignalListItemFactory::new();
    grid_factory.connect_setup(|_factory, item| {
        let Some(list_item) = item.downcast_ref::<gtk::ListItem>() else {
            return;
        };
        let box_ = gtk::Box::new(gtk::Orientation::Vertical, 5);
        box_.set_size_request(112, 104);
        box_.set_halign(gtk::Align::Center);
        box_.set_valign(gtk::Align::Start);

        let overlay = gtk::Overlay::new();
        overlay.set_size_request(62, 62);
        overlay.set_halign(gtk::Align::Center);

        let img = gtk::Image::new();
        img.set_pixel_size(52);
        img.set_halign(gtk::Align::Center);
        img.set_valign(gtk::Align::Center);
        overlay.set_child(Some(&img));

        let pic = gtk::Picture::new();
        pic.set_size_request(58, 58);
        pic.set_can_shrink(true);
        pic.set_content_fit(gtk::ContentFit::Cover);
        pic.add_css_class("cf-thumb-box");
        pic.set_halign(gtk::Align::Center);
        pic.set_valign(gtk::Align::Center);
        pic.set_visible(false);
        overlay.add_overlay(&pic);

        let badge = gtk::Label::new(Some("↗"));
        badge.add_css_class("cf-link-badge");
        badge.set_halign(gtk::Align::End);
        badge.set_valign(gtk::Align::End);
        badge.set_margin_end(2);
        badge.set_margin_bottom(2);
        badge.set_visible(false);
        overlay.add_overlay(&badge);

        let pbadge = gtk::Label::new(Some(""));
        pbadge.add_css_class("cf-perm-badge-grid");
        pbadge.set_halign(gtk::Align::Start);
        pbadge.set_valign(gtk::Align::End);
        pbadge.set_margin_start(1);
        pbadge.set_margin_bottom(2);
        pbadge.set_visible(false);
        overlay.add_overlay(&pbadge);

        let lbl = gtk::Label::new(None);
        lbl.add_css_class("cf-grid-name");
        lbl.set_justify(gtk::Justification::Center);
        lbl.set_wrap(true);
        lbl.set_wrap_mode(pango::WrapMode::WordChar);
        lbl.set_lines(2);
        lbl.set_ellipsize(pango::EllipsizeMode::End);
        lbl.set_max_width_chars(14);

        box_.append(&overlay);
        box_.append(&lbl);
        let widgets = Rc::new(GridWidgets {
            img,
            pic,
            badge,
            pbadge,
            lbl,
            bound_key: RefCell::new(None),
        });
        set_qdata(&box_, GRID_QDATA, widgets);
        list_item.set_child(Some(&box_));
    });
    {
        let weak_bind = weak.clone();
        grid_factory.connect_bind(move |_factory, item| {
            let Some(list_item) = item.downcast_ref::<gtk::ListItem>() else {
                return;
            };
            let Some(inner) = weak_bind.upgrade() else {
                return;
            };
            let Some(row) = list_item.item().and_downcast::<FileRow>() else {
                return;
            };
            let Some(e) = row.entry() else {
                return;
            };
            let Some(child) = list_item.child() else {
                return;
            };
            let Some(gw) = get_qdata::<Rc<GridWidgets>>(&child, GRID_QDATA) else {
                return;
            };

            gw.lbl.set_text(&e.name);
            let size_part = if e.is_dir {
                String::new()
            } else {
                format!(" · {}", fmt::fmt_size(e.size))
            };
            let tooltip = format!(
                "{}\n{}{}\n我的权限: {} ({}) · {}",
                e.name, e.kind_label, size_part, e.perm_sym, e.perm_text, e.full_mode
            );
            child.set_tooltip_text(Some(&tooltip));
            gw.badge.set_visible(e.is_link);
            for cls in ["cf-perm-none", "cf-perm-ro", "cf-perm-rw"] {
                gw.pbadge.remove_css_class(cls);
            }
            let perm_style_text = inner.places.borrow().perm_style == "text";
            if e.perm_rank == 0 {
                gw.pbadge
                    .set_text(if perm_style_text { "无权" } else { "---" });
                gw.pbadge.add_css_class("cf-perm-none");
                gw.pbadge.set_visible(true);
            } else if !e.perm_sym.contains('w') {
                let disp = if perm_style_text {
                    e.perm_text.clone()
                } else {
                    e.perm_sym.clone()
                };
                gw.pbadge.set_text(&disp);
                gw.pbadge.add_css_class("cf-perm-ro");
                gw.pbadge.set_visible(true);
            } else {
                gw.pbadge.set_visible(false);
            }
            gw.img.set_icon_name(Some(&e.icon_name));
            gw.img.set_visible(true);
            gw.pic.set_visible(false);
            gw.pic.set_paintable(None::<&gdk::MemoryTexture>);

            let key = ThumbKey::new(&e.path, e.mtime);
            *gw.bound_key.borrow_mut() = Some(key.clone());

            if e.is_image {
                let (hit, tex) = inner.thumbs.get_cached(&e.path, e.mtime);
                if hit {
                    if let Some(tex) = tex {
                        gw.pic.set_paintable(Some(&tex));
                        gw.pic.set_visible(true);
                        gw.img.set_visible(false);
                    }
                } else {
                    let box_weak = child.downgrade();
                    let requested_key = key.clone();
                    inner.thumbs.request(&e.path, e.mtime, move |tex| {
                        let Some(tex) = tex else {
                            return;
                        };
                        let Some(widget) = box_weak.upgrade() else {
                            return;
                        };
                        let Some(gw) = get_qdata::<Rc<GridWidgets>>(&widget, GRID_QDATA) else {
                            return;
                        };
                        if gw.bound_key.borrow().as_ref() != Some(&requested_key) {
                            return;
                        }
                        gw.pic.set_paintable(Some(&tex));
                        gw.pic.set_visible(true);
                        gw.img.set_visible(false);
                    });
                }
            }
        });
    }
    let grid_view = gtk::GridView::new(Some(sel.clone()), Some(grid_factory));
    grid_view.add_css_class("cf-grid");
    grid_view.set_min_columns(3);
    grid_view.set_max_columns(12);
    grid_view.set_enable_rubberband(true);
    {
        let w = weak.clone();
        grid_view.connect_activate(move |_view, pos| {
            if let Some(inner) = w.upgrade() {
                inner.on_item_activate(pos);
            }
        });
    }
    attach_context_menu(&grid_view, weak);

    let grid_scroll = gtk::ScrolledWindow::new();
    grid_scroll.set_vexpand(true);
    grid_scroll.set_hexpand(true);
    grid_scroll.set_child(Some(&grid_view));
    view_stack.add_named(&grid_scroll, Some("grid"));

    // ---- List View ----
    let list_page = gtk::Box::new(gtk::Orientation::Vertical, 0);
    let list_hdr = gtk::Box::new(gtk::Orientation::Horizontal, 8);
    list_hdr.add_css_class("cf-list-hdr");
    let mut col_btns: HashMap<SortKey, (gtk::Button, gtk::Label)> = HashMap::new();
    for col in LIST_COLS.iter() {
        let cb = gtk::Button::new();
        cb.add_css_class("cf-col-btn");
        cb.set_size_request(col.width, -1);
        cb.set_hexpand(col.expand);
        let lbl = gtk::Label::new(Some(col.label));
        lbl.set_xalign(col.xalign);
        lbl.set_hexpand(true);
        cb.set_child(Some(&lbl));
        let key = col.key;
        let w = weak.clone();
        cb.connect_clicked(move |_| {
            if let Some(inner) = w.upgrade() {
                inner.toggle_sort(key);
            }
        });
        col_btns.insert(key, (cb.clone(), lbl));
        list_hdr.append(&cb);
    }
    list_page.append(&list_hdr);

    let list_factory = gtk::SignalListItemFactory::new();
    list_factory.connect_setup(|_factory, item| {
        let Some(list_item) = item.downcast_ref::<gtk::ListItem>() else {
            return;
        };
        let row = gtk::Box::new(gtk::Orientation::Horizontal, 8);
        let name_box = gtk::Box::new(gtk::Orientation::Horizontal, 8);
        name_box.set_size_request(260, -1);
        name_box.set_hexpand(true);
        let icon = gtk::Image::new();
        icon.set_pixel_size(20);
        let name_lbl = gtk::Label::new(None);
        name_lbl.set_xalign(0.0);
        name_lbl.set_hexpand(true);
        name_lbl.set_ellipsize(pango::EllipsizeMode::End);
        name_box.append(&icon);
        name_box.append(&name_lbl);
        row.append(&name_box);

        let perm_lbl = gtk::Label::new(None);
        perm_lbl.set_xalign(0.5);
        perm_lbl.set_size_request(96, -1);
        perm_lbl.set_ellipsize(pango::EllipsizeMode::End);
        row.append(&perm_lbl);

        let mtime_lbl = gtk::Label::new(None);
        mtime_lbl.set_xalign(1.0);
        mtime_lbl.set_size_request(112, -1);
        mtime_lbl.add_css_class("cf-mono");
        row.append(&mtime_lbl);

        let size_lbl = gtk::Label::new(None);
        size_lbl.set_xalign(1.0);
        size_lbl.set_size_request(84, -1);
        size_lbl.add_css_class("cf-mono");
        row.append(&size_lbl);

        let kind_lbl = gtk::Label::new(None);
        kind_lbl.set_xalign(0.0);
        kind_lbl.set_size_request(96, -1);
        kind_lbl.add_css_class("cf-muted");
        kind_lbl.set_ellipsize(pango::EllipsizeMode::End);
        row.append(&kind_lbl);

        let widgets = Rc::new(ListWidgets {
            icon,
            name: name_lbl,
            perm: perm_lbl,
            mtime: mtime_lbl,
            size: size_lbl,
            kind: kind_lbl,
        });
        set_qdata(&row, LIST_QDATA, widgets);
        list_item.set_child(Some(&row));
    });
    {
        let weak_bind = weak.clone();
        list_factory.connect_bind(move |_factory, item| {
            let Some(list_item) = item.downcast_ref::<gtk::ListItem>() else {
                return;
            };
            let Some(inner) = weak_bind.upgrade() else {
                return;
            };
            let Some(row) = list_item.item().and_downcast::<FileRow>() else {
                return;
            };
            let Some(e) = row.entry() else {
                return;
            };
            let Some(child) = list_item.child() else {
                return;
            };
            let Some(lw) = get_qdata::<Rc<ListWidgets>>(&child, LIST_QDATA) else {
                return;
            };

            lw.icon.set_icon_name(Some(&e.icon_name));
            if e.is_link {
                lw.name.set_text(&format!("{}  ↗", e.name));
            } else {
                lw.name.set_text(&e.name);
            }
            let perm_style = inner.places.borrow().perm_style.clone();
            let perm_display = if perm_style == "text" {
                e.perm_text.clone()
            } else {
                e.perm_sym.clone()
            };
            lw.perm.set_text(&perm_display);
            for cls in ["cf-mono", "cf-perm-none", "cf-perm-rw", "cf-perm-ro"] {
                lw.perm.remove_css_class(cls);
            }
            if perm_style == "symbolic" {
                lw.perm.add_css_class("cf-mono");
            }
            if e.perm_rank == 0 {
                lw.perm.add_css_class("cf-perm-none");
            } else if e.perm_sym.contains('w') {
                lw.perm.add_css_class("cf-perm-rw");
            } else {
                lw.perm.add_css_class("cf-perm-ro");
            }
            lw.perm.set_tooltip_text(Some(&format!(
                "我的权限: {} ({})\n完整权限: {}",
                e.perm_sym, e.perm_text, e.full_mode
            )));
            child.set_tooltip_text(Some(&format!(
                "{} · 我的权限: {} ({}) · {}",
                e.name, e.perm_sym, e.perm_text, e.full_mode
            )));
            lw.mtime.set_text(&fmt::fmt_mtime(e.mtime));
            lw.size.set_text(&if e.is_dir {
                "--".to_string()
            } else {
                fmt::fmt_size(e.size)
            });
            lw.kind.set_text(&e.kind_label);
        });
    }
    let list_view = gtk::ListView::new(Some(sel.clone()), Some(list_factory));
    list_view.add_css_class("cf-list");
    list_view.set_enable_rubberband(true);
    {
        let w = weak.clone();
        list_view.connect_activate(move |_view, pos| {
            if let Some(inner) = w.upgrade() {
                inner.on_item_activate(pos);
            }
        });
    }
    attach_context_menu(&list_view, weak);

    let list_scroll = gtk::ScrolledWindow::new();
    list_scroll.set_vexpand(true);
    list_scroll.set_hexpand(true);
    list_scroll.set_child(Some(&list_view));
    list_page.append(&list_scroll);
    view_stack.add_named(&list_page, Some("list"));

    // Empty state overlay label
    let empty_label = gtk::Label::new(Some("此文件夹为空"));
    empty_label.add_css_class("cf-muted");
    empty_label.set_vexpand(true);
    empty_label.set_halign(gtk::Align::Center);
    empty_label.set_valign(gtk::Align::Center);
    view_stack.add_named(&empty_label, Some("empty"));

    // Footer status bar
    let footer = gtk::Box::new(gtk::Orientation::Horizontal, 10);
    footer.add_css_class("cf-footer");
    let status_left = gtk::Label::new(Some(""));
    status_left.set_xalign(0.0);
    status_left.add_css_class("cf-muted");
    status_left.set_hexpand(true);
    status_left.set_ellipsize(pango::EllipsizeMode::End);
    let status_right = gtk::Label::new(Some(""));
    status_right.set_xalign(1.0);
    status_right.add_css_class("cf-mono");
    footer.append(&status_left);
    footer.append(&status_right);
    root.append(&footer);

    UiParts {
        btn_back,
        btn_fwd,
        btn_up,
        btn_perm,
        btn_pin,
        btn_grid,
        btn_list,
        btn_hidden,
        path_stack,
        path_entry,
        crumb_box,
        search_entry,
        paned,
        sidebar_box,
        store,
        sel,
        view_stack,
        grid_view,
        list_view,
        empty_label,
        col_btns,
        status_left,
        status_right,
    }
}

fn attach_context_menu(view: &impl IsA<gtk::Widget>, weak: &Weak<Inner>) {
    let click = gtk::GestureClick::new();
    click.set_button(3);
    let w = weak.clone();
    click.connect_pressed(move |gesture, _n_press, x, y| {
        if let Some(inner) = w.upgrade() {
            if let Some(parent_widget) = gesture.widget() {
                inner.on_right_click(&parent_widget, x, y);
            }
        }
    });
    view.add_controller(click);
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn column_table_matches_reference() {
        assert_eq!(LIST_COLS.len(), 5);
        assert_eq!(LIST_COLS[0].key, SortKey::Name);
        assert_eq!(LIST_COLS[0].label, "名称");
        assert_eq!(LIST_COLS[0].width, 260);
        assert_eq!(LIST_COLS[1].label, "我的权限");
        assert_eq!(LIST_COLS[2].label, "修改时间");
        assert_eq!(LIST_COLS[3].label, "大小");
        assert_eq!(LIST_COLS[4].label, "类型");
    }
}
