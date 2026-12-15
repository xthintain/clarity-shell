//! Lazily constructed systemd Services tab with generation-guarded fetch.

use std::collections::HashMap;
use std::sync::atomic::Ordering;
use std::time::Duration;

use clarity_common::glib;
use clarity_common::gtk4;
use clarity_common::pango;
use clarity_common::proc_util::{run_cmd_timeout, spawn_detached};
use gtk4::prelude::*;

use crate::window::{MonitorWindow, WindowState};

pub struct ServicesWidgets {
    pub svc_btns: HashMap<&'static str, gtk4::Button>,
    pub svc_box: gtk4::Box,
}

type ServiceRow = (String, String, String, String, bool);

pub(crate) fn build_services_page(
    weak: &glib::WeakRef<MonitorWindow>,
) -> (gtk4::Box, ServicesWidgets) {
    let page = gtk4::Box::new(gtk4::Orientation::Vertical, 8);
    page.set_margin_start(14);
    page.set_margin_end(14);
    page.set_margin_bottom(12);

    let top = gtk4::Box::new(gtk4::Orientation::Horizontal, 8);
    let mut svc_btns = HashMap::new();
    for (key, label) in [("user", "用户服务"), ("failed", "异常服务 (Failed)")] {
        let b = gtk4::Button::new();
        b.set_label(label);
        b.add_css_class("cm-pill");
        if key == "user" {
            b.add_css_class("active");
        }
        let weak_cb = weak.clone();
        b.connect_clicked(move |_| {
            if let Some(mon) = weak_cb.upgrade() {
                let st = mon.state();
                st.set_service_scope(key);
            }
        });
        svc_btns.insert(key, b.clone());
        top.append(&b);
    }

    let spacer = gtk4::Box::new(gtk4::Orientation::Horizontal, 0);
    spacer.set_hexpand(true);
    top.append(&spacer);

    let ref_btn = gtk4::Button::new();
    ref_btn.set_label("刷新");
    ref_btn.add_css_class("cm-btn-sec");
    let weak_cb = weak.clone();
    ref_btn.connect_clicked(move |_| {
        if let Some(mon) = weak_cb.upgrade() {
            let st = mon.state();
            st.refresh_services();
        }
    });
    top.append(&ref_btn);
    page.append(&top);

    let scroller = gtk4::ScrolledWindow::new();
    scroller.set_vexpand(true);
    scroller.set_hexpand(true);
    scroller.add_css_class("cm-card");

    let svc_box = gtk4::Box::new(gtk4::Orientation::Vertical, 6);
    scroller.set_child(Some(&svc_box));
    page.append(&scroller);
    (
        page,
        ServicesWidgets {
            svc_btns,
            svc_box,
        },
    )
}

fn split_ws_n(line: &str, max_parts: usize) -> Vec<&str> {
    let mut parts = Vec::with_capacity(max_parts);
    let mut rest = line.trim_start();
    while !rest.is_empty() && parts.len() < max_parts {
        if parts.len() + 1 == max_parts {
            parts.push(rest);
            break;
        }
        let end = rest
            .find(|c: char| c.is_whitespace())
            .unwrap_or(rest.len());
        parts.push(&rest[..end]);
        rest = rest[end..].trim_start();
    }
    parts
}

fn parse_svc_rows(stdout: &str, is_user: bool, rows: &mut Vec<ServiceRow>) {
    for line in stdout.lines() {
        let parts = split_ws_n(line, 5);
        if parts.len() >= 4 {
            let desc = if parts.len() > 4 {
                parts[4].to_string()
            } else {
                String::new()
            };
            rows.push((
                parts[0].to_string(),
                parts[2].to_string(),
                parts[3].to_string(),
                desc,
                is_user,
            ));
        }
    }
}

impl WindowState {
    pub(crate) fn ensure_services_built(&self) {
        let (page, widgets) = build_services_page(&self.weak_self);
        self.stack.add_named(&page, Some("services"));
        *self.services.borrow_mut() = Some(widgets);
    }

    pub(crate) fn set_service_scope(&self, scope: &'static str) {
        self.service_scope.set(scope);
        if let Some(svc) = self.services.borrow().as_ref() {
            for (k, b) in &svc.svc_btns {
                if *k == scope {
                    b.add_css_class("active");
                } else {
                    b.remove_css_class("active");
                }
            }
        }
        self.refresh_services();
    }

    pub(crate) fn refresh_services(&self) {
        let generation = self.svc_gen.get() + 1;
        self.svc_gen.set(generation);
        let scope = self.service_scope.get();
        let closed = self.shared.closed.clone();
        let send_weak = glib::SendWeakRef::from(self.weak_self.clone());

        let _ = std::thread::Builder::new()
            .name("clarity-svc-fetch".to_string())
            .spawn(move || {
                let mut rows: Vec<ServiceRow> = Vec::new();
                if scope == "user" {
                    let cmd = [
                        "systemctl",
                        "--user",
                        "list-units",
                        "--type=service",
                        "--all",
                        "--no-pager",
                        "--no-legend",
                        "--plain",
                    ];
                    let res = run_cmd_timeout(&cmd, 3000, None);
                    if res.success() {
                        parse_svc_rows(&res.stdout, true, &mut rows);
                    }
                } else {
                    for is_user in [true, false] {
                        let cmd: Vec<&str> = if is_user {
                            vec![
                                "systemctl",
                                "--user",
                                "--failed",
                                "--type=service",
                                "--no-pager",
                                "--no-legend",
                                "--plain",
                            ]
                        } else {
                            vec![
                                "systemctl",
                                "--failed",
                                "--type=service",
                                "--no-pager",
                                "--no-legend",
                                "--plain",
                            ]
                        };
                        let res = run_cmd_timeout(&cmd, 3000, None);
                        if !res.success() {
                            continue;
                        }
                        parse_svc_rows(&res.stdout, is_user, &mut rows);
                    }
                }
                if !closed.load(Ordering::SeqCst) {
                    let context = glib::MainContext::default();
                    context.invoke(move || {
                        let weak_ref = send_weak.into_weak_ref();
                        if let Some(mon) = weak_ref.upgrade() {
                            let st = mon.state();
                            if !st.shared.closed.load(Ordering::SeqCst) {
                                st.render_services(generation, scope, rows);
                            }
                        }
                    });
                }
            });
    }

    pub(crate) fn render_services(
        &self,
        generation: u64,
        scope: &'static str,
        mut rows: Vec<ServiceRow>,
    ) {
        if self.shared.closed.load(Ordering::SeqCst) || generation != self.svc_gen.get() {
            return;
        }
        let services_b = self.services.borrow();
        let Some(svc) = services_b.as_ref() else {
            return;
        };
        while let Some(child) = svc.svc_box.first_child() {
            svc.svc_box.remove(&child);
        }
        if rows.is_empty() {
            let text = if scope == "failed" {
                "当前无异常服务"
            } else {
                "未发现用户级服务"
            };
            let empty = gtk4::Label::new(Some(text));
            empty.set_xalign(0.5);
            empty.add_css_class("cm-muted");
            empty.set_margin_top(24);
            svc.svc_box.append(&empty);
            return;
        }

        rows.sort_by(|a, b| {
            let rank = |active: &str| match active {
                "failed" => 0,
                "active" => 1,
                _ => 2,
            };
            rank(&a.1).cmp(&rank(&b.1)).then_with(|| a.0.cmp(&b.0))
        });

        for (unit, active, sub, desc, is_user) in rows.into_iter().take(80) {
            let hb = gtk4::Box::new(gtk4::Orientation::Horizontal, 10);
            hb.set_margin_top(2);
            hb.set_margin_bottom(2);

            let info = gtk4::Box::new(gtk4::Orientation::Vertical, 1);
            info.set_hexpand(true);
            let ul = gtk4::Label::new(Some(&format!(
                "{}  ({})",
                unit,
                if is_user { "user" } else { "system" }
            )));
            ul.set_xalign(0.0);
            ul.add_css_class("cm-mono");
            ul.set_ellipsize(pango::EllipsizeMode::End);
            let detail_text = if desc.is_empty() { sub.clone() } else { desc };
            let dl = gtk4::Label::new(Some(&detail_text));
            dl.set_xalign(0.0);
            dl.add_css_class("cm-muted");
            dl.set_ellipsize(pango::EllipsizeMode::End);
            info.append(&ul);
            info.append(&dl);
            hb.append(&info);

            let badge = gtk4::Label::new(Some(&format!("{active}/{sub}")));
            if active == "active" {
                badge.add_css_class("cm-badge-ok");
            } else if active == "failed" {
                badge.add_css_class("cm-badge-fail");
            } else {
                badge.add_css_class("cm-muted");
            }
            hb.append(&badge);

            let act_name: &'static str = if active == "active" { "stop" } else { "start" };
            let act_lbl = if active == "active" { "停止" } else { "启动" };
            let btn_toggle = gtk4::Button::new();
            btn_toggle.set_label(act_lbl);
            btn_toggle.add_css_class("cm-btn-sec");
            {
                let weak = self.weak_self.clone();
                let unit_cb = unit.clone();
                btn_toggle.connect_clicked(move |_| {
                    if let Some(mon) = weak.upgrade() {
                        let st = mon.state();
                        st.ctl_service(&unit_cb, act_name, is_user);
                    }
                });
            }
            hb.append(&btn_toggle);

            let btn_rst = gtk4::Button::new();
            btn_rst.set_label("重启");
            btn_rst.add_css_class("cm-btn-sec");
            {
                let weak = self.weak_self.clone();
                let unit_cb = unit.clone();
                btn_rst.connect_clicked(move |_| {
                    if let Some(mon) = weak.upgrade() {
                        let st = mon.state();
                        st.ctl_service(&unit_cb, "restart", is_user);
                    }
                });
            }
            hb.append(&btn_rst);
            svc.svc_box.append(&hb);
        }
    }

    pub(crate) fn ctl_service(&self, unit: &str, action: &'static str, is_user: bool) {
        let argv: Vec<String> = if is_user {
            vec![
                "systemctl".to_string(),
                "--user".to_string(),
                action.to_string(),
                unit.to_string(),
            ]
        } else {
            vec![
                "pkexec".to_string(),
                "systemctl".to_string(),
                action.to_string(),
                unit.to_string(),
            ]
        };
        let _ = spawn_detached(&argv, None);
        let weak = self.weak_self.clone();
        glib::timeout_add_local_once(Duration::from_millis(700), move || {
            if let Some(mon) = weak.upgrade() {
                let st = mon.state();
                st.refresh_services();
            }
        });
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn split_ws_n_matches_python_maxsplit() {
        assert_eq!(
            split_ws_n("foo.service loaded active running Some description here", 5),
            vec![
                "foo.service",
                "loaded",
                "active",
                "running",
                "Some description here"
            ]
        );
        assert_eq!(split_ws_n("  a  b   c d  ", 5), vec!["a", "b", "c", "d"]);
        assert_eq!(split_ws_n("", 5), Vec::<&str>::new());
        assert_eq!(split_ws_n("a b c", 5), vec!["a", "b", "c"]);
        assert_eq!(split_ws_n("a b c d e f", 5), vec!["a", "b", "c", "d", "e f"]);
    }
}
