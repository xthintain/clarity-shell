//! Shared card/row widget builders matching the Clarity native design.

use gtk4::prelude::*;
use gtk4::{self as gtk, pango};

pub fn make_section_label(text: &str) -> gtk::Label {
    let lbl = gtk::Label::new(Some(text));
    lbl.set_xalign(0.0);
    lbl.add_css_class("cs-section-hdr");
    lbl
}

pub fn make_card() -> gtk::Box {
    let box_ = gtk::Box::new(gtk::Orientation::Vertical, 0);
    box_.add_css_class("cs-card");
    box_
}

pub fn add_divider(card: &gtk::Box) {
    let sep = gtk::Separator::new(gtk::Orientation::Horizontal);
    sep.add_css_class("cs-sep");
    card.append(&sep);
}

pub fn make_row_full(
    title: &str,
    subtitle: Option<&str>,
    right_widget: Option<&gtk::Widget>,
    mono_title: bool,
) -> (gtk::Box, Option<gtk::Label>) {
    let row = gtk::Box::new(gtk::Orientation::Horizontal, 12);
    row.add_css_class("cs-row");

    let left = gtk::Box::new(gtk::Orientation::Vertical, 2);
    left.set_hexpand(true);
    left.set_valign(gtk::Align::Center);

    let t_lbl = gtk::Label::new(Some(title));
    t_lbl.set_xalign(0.0);
    t_lbl.set_ellipsize(pango::EllipsizeMode::End);
    t_lbl.add_css_class(if mono_title { "cs-mono" } else { "cs-row-title" });
    left.append(&t_lbl);

    let mut sub_label = None;
    if let Some(subtitle) = subtitle {
        if !subtitle.is_empty() {
            let s_lbl = gtk::Label::new(Some(subtitle));
            s_lbl.set_xalign(0.0);
            s_lbl.set_ellipsize(pango::EllipsizeMode::Middle);
            s_lbl.add_css_class("cs-muted");
            left.append(&s_lbl);
            sub_label = Some(s_lbl);
        }
    }

    row.append(&left);
    if let Some(right) = right_widget {
        right.set_valign(gtk::Align::Center);
        row.append(right);
    }
    (row, sub_label)
}

pub fn make_row(title: &str, subtitle: &str) -> gtk::Box {
    make_row_full(
        title,
        if subtitle.is_empty() {
            None
        } else {
            Some(subtitle)
        },
        None,
        false,
    )
    .0
}

pub fn make_row_w(title: &str, subtitle: &str, right: &impl IsA<gtk::Widget>) -> gtk::Box {
    make_row_full(
        title,
        if subtitle.is_empty() {
            None
        } else {
            Some(subtitle)
        },
        Some(right.upcast_ref::<gtk::Widget>()),
        false,
    )
    .0
}

#[allow(dead_code)]
pub fn make_row_full_w(
    title: &str,
    subtitle: &str,
    right: &impl IsA<gtk::Widget>,
    mono_title: bool,
) -> (gtk::Box, Option<gtk::Label>) {
    make_row_full(
        title,
        if subtitle.is_empty() {
            None
        } else {
            Some(subtitle)
        },
        Some(right.upcast_ref::<gtk::Widget>()),
        mono_title,
    )
}

pub fn make_field_row_base(
    label_text: &str,
    placeholder: &str,
    mono: bool,
    extra_widget: Option<&gtk::Widget>,
) -> (gtk::Box, gtk::Entry) {
    let row = gtk::Box::new(gtk::Orientation::Horizontal, 10);
    row.add_css_class("cs-row");

    let lbl = gtk::Label::new(Some(label_text));
    lbl.set_xalign(0.0);
    lbl.set_size_request(126, -1);
    lbl.add_css_class("cs-row-title");
    row.append(&lbl);

    let entry = gtk::Entry::new();
    entry.set_hexpand(true);
    entry.set_placeholder_text(Some(placeholder));
    if mono {
        entry.add_css_class("cs-mono");
    }
    row.append(&entry);

    if let Some(extra) = extra_widget {
        extra.set_valign(gtk::Align::Center);
        row.append(extra);
    }

    (row, entry)
}

pub fn make_field_row(label_text: &str, placeholder: &str, mono: bool) -> (gtk::Box, gtk::Entry) {
    make_field_row_base(label_text, placeholder, mono, None)
}

pub fn make_field_row_extra(
    label_text: &str,
    placeholder: &str,
    mono: bool,
    extra_widget: &impl IsA<gtk::Widget>,
) -> (gtk::Box, gtk::Entry) {
    make_field_row_base(
        label_text,
        placeholder,
        mono,
        Some(extra_widget.upcast_ref::<gtk::Widget>()),
    )
}

pub fn clear_box(box_: &gtk::Box) {
    while let Some(child) = box_.first_child() {
        box_.remove(&child);
    }
}

pub fn clear_flow(flow: &gtk::FlowBox) {
    flow.remove_all();
}

/// Build a GTK4 DropDown backed by a `gtk::StringList` with substring search
/// enabled so long lists (locales, timezones, fonts, keyboard layouts) can be
/// filtered interactively.
pub fn make_searchable_dropdown(items: &[String], min_width: i32) -> gtk::DropDown {
    let refs: Vec<&str> = items.iter().map(String::as_str).collect();
    let model = gtk::StringList::new(&refs);
    let expr = gtk::PropertyExpression::new(
        gtk::StringObject::static_type(),
        gtk::Expression::NONE,
        "string",
    );
    let dd = gtk::DropDown::new(Some(model), Some(expr));
    dd.set_enable_search(true);
    dd.set_search_match_mode(gtk::StringFilterMatchMode::Substring);
    if min_width > 0 {
        dd.set_size_request(min_width, -1);
    }
    dd
}

/// Replace all options in a `gtk::DropDown` and optionally select an index.
pub fn set_dropdown_items(dd: &gtk::DropDown, items: &[String], selected: Option<u32>) {
    let refs: Vec<&str> = items.iter().map(String::as_str).collect();
    let model = gtk::StringList::new(&refs);
    dd.set_model(Some(&model));
    if let Some(idx) = selected {
        if (idx as usize) < items.len() {
            dd.set_selected(idx);
        }
    }
}

/// Build a standard bottom action/status banner matching the Clarity style.
pub fn make_status_bar(initial_text: &str) -> (gtk::Box, gtk::Label) {
    let bar = gtk::Box::new(gtk::Orientation::Horizontal, 8);
    bar.add_css_class("cs-action-bar");
    let lbl = gtk::Label::new(Some(initial_text));
    lbl.set_xalign(0.0);
    lbl.set_hexpand(true);
    lbl.set_ellipsize(pango::EllipsizeMode::End);
    lbl.add_css_class("cs-muted");
    bar.append(&lbl);
    (bar, lbl)
}

/// Update status bar appearance (`"info"`, `"success"`, `"error"`).
pub fn set_status_bar(bar: &gtk::Box, lbl: &gtk::Label, kind: &str, text: &str) {
    bar.remove_css_class("success");
    bar.remove_css_class("error");
    lbl.remove_css_class("cs-muted");
    lbl.remove_css_class("cs-ok-text");
    lbl.remove_css_class("cs-err-text");
    match kind {
        "success" => {
            bar.add_css_class("success");
            lbl.add_css_class("cs-ok-text");
        }
        "error" => {
            bar.add_css_class("error");
            lbl.add_css_class("cs-err-text");
        }
        _ => {
            lbl.add_css_class("cs-muted");
        }
    }
    lbl.set_text(text);
}

/// File size formatter used by the desktop app creator:
/// `B`/`KiB`/`MiB` matching the Python `format_size` helper.
pub fn format_size(size_bytes: i64) -> String {
    let b = size_bytes.max(0);
    if b <= 0 {
        return String::new();
    }
    if b < 1024 {
        return format!("{b} B");
    }
    if b < 1024 * 1024 {
        return format!("{:.1} KiB", b as f64 / 1024.0);
    }
    format!("{:.1} MiB", b as f64 / (1024.0 * 1024.0))
}
