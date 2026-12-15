//! Guided "+ 新建连接" dialog (Ethernet / Wi-Fi / PPPoE / Bridge / VPN import).

use std::cell::RefCell;
use std::collections::HashMap;
use std::path::Path;
use std::rc::{Rc, Weak};
use std::sync::atomic::{AtomicU64, Ordering};
use std::thread;

use clarity_common::adw;
use clarity_common::gio;
use clarity_common::glib;
use clarity_common::gtk4 as gtk;
use clarity_common::adw::prelude::*;

use crate::nmcli::{self, DeviceSummary};
use crate::window::WindowState;

const TYPE_KEYS: [&str; 5] = ["ethernet", "wifi", "pppoe", "bridge", "vpn-import"];

static NEXT_DIALOG_ID: AtomicU64 = AtomicU64::new(1);

thread_local! {
    static DIALOGS: RefCell<HashMap<u64, Rc<DialogState>>> = RefCell::new(HashMap::new());
}

struct DialogState {
    id: u64,
    window: adw::Window,
    parent: Weak<WindowState>,

    type_dd: gtk::DropDown,
    name_row: gtk::Box,
    name_entry: gtk::Entry,
    iface_row: gtk::Box,
    iface_entry: gtk::Entry,

    wifi_box: gtk::Box,
    ssid_entry: gtk::Entry,
    psk_entry: gtk::PasswordEntry,

    pppoe_box: gtk::Box,
    pppoe_user: gtk::Entry,
    pppoe_pass: gtk::PasswordEntry,
    pppoe_svc: gtk::Entry,

    vpn_box: gtk::Box,
    vpn_proto_dd: gtk::DropDown,
    vpn_file_entry: gtk::Entry,

    err_label: gtk::Label,
    create_btn: gtk::Button,

    eth_devs: Vec<String>,
    wifi_devs: Vec<String>,
}

fn add_entry_row(box_: &gtk::Box, label: &str, placeholder: &str) -> (gtk::Box, gtk::Entry) {
    let row = gtk::Box::new(gtk::Orientation::Horizontal, 10);
    let lbl = gtk::Label::new(Some(label));
    lbl.set_width_chars(10);
    lbl.set_xalign(0.0);
    lbl.add_css_class("cn-field-label");
    row.append(&lbl);
    let entry = gtk::Entry::new();
    entry.set_placeholder_text(Some(placeholder));
    entry.set_hexpand(true);
    row.append(&entry);
    box_.append(&row);
    (row, entry)
}

fn add_password_row(box_: &gtk::Box, label: &str, placeholder: &str) -> gtk::PasswordEntry {
    let row = gtk::Box::new(gtk::Orientation::Horizontal, 10);
    let lbl = gtk::Label::new(Some(label));
    lbl.set_width_chars(10);
    lbl.set_xalign(0.0);
    lbl.add_css_class("cn-field-label");
    row.append(&lbl);
    let entry = gtk::PasswordEntry::new();
    entry.set_show_peek_icon(true);
    entry.set_placeholder_text(Some(placeholder));
    entry.set_hexpand(true);
    row.append(&entry);
    box_.append(&row);
    entry
}

impl DialogState {
    fn on_type_changed(&self) {
        let idx = self.type_dd.selected() as usize;
        let key = TYPE_KEYS.get(idx).copied().unwrap_or("ethernet");
        self.wifi_box.set_visible(key == "wifi");
        self.pppoe_box.set_visible(key == "pppoe");
        self.vpn_box.set_visible(key == "vpn-import");
        self.iface_row.set_visible(key != "vpn-import");
        self.name_row.set_visible(key != "vpn-import");
        if key == "wifi" && !self.wifi_devs.is_empty() {
            self.iface_entry.set_text(&self.wifi_devs[0]);
        } else if (key == "ethernet" || key == "pppoe") && !self.eth_devs.is_empty() {
            self.iface_entry.set_text(&self.eth_devs[0]);
        } else if key == "bridge" {
            self.iface_entry.set_text("br0");
        }
    }

    fn on_pick_vpn_file(&self) {
        let dlg = gtk::FileDialog::new();
        dlg.set_title("选择 VPN 配置文件");
        let entry = self.vpn_file_entry.clone();
        dlg.open(
            Some(&self.window),
            None::<&gio::Cancellable>,
            move |res| {
                if let Ok(file) = res {
                    if let Some(path) = file.path() {
                        entry.set_text(&path.to_string_lossy());
                    }
                }
            },
        );
    }

    fn show_err(&self, msg: &str) {
        self.err_label.set_text(msg);
        self.err_label.set_visible(!msg.is_empty());
    }

    fn on_create(&self) {
        let idx = self.type_dd.selected() as usize;
        let key = TYPE_KEYS.get(idx).copied().unwrap_or("ethernet");
        let mut name = self.name_entry.text().trim().to_string();
        let iface = self.iface_entry.text().trim().to_string();

        let args: Vec<String>;

        if key == "vpn-import" {
            let fpath = self.vpn_file_entry.text().trim().to_string();
            if fpath.is_empty() || !Path::new(&fpath).is_file() {
                self.show_err("请选择有效的配置文件路径。");
                return;
            }
            let proto = if self.vpn_proto_dd.selected() == 0 {
                "wireguard"
            } else {
                "openvpn"
            };
            args = vec![
                "con".to_string(),
                "import".to_string(),
                "type".to_string(),
                proto.to_string(),
                "file".to_string(),
                fpath,
            ];
        } else if key == "ethernet" {
            if name.is_empty() {
                name = if !iface.is_empty() {
                    format!("有线连接 ({iface})")
                } else {
                    "新建以太网".to_string()
                };
            }
            let mut a = vec![
                "con".to_string(),
                "add".to_string(),
                "type".to_string(),
                "ethernet".to_string(),
                "con-name".to_string(),
                name,
            ];
            if !iface.is_empty() {
                a.push("ifname".to_string());
                a.push(iface);
            }
            args = a;
        } else if key == "wifi" {
            let ssid = self.ssid_entry.text().trim().to_string();
            let psk = self.psk_entry.text().to_string();
            if ssid.is_empty() {
                self.show_err("请输入 Wi-Fi SSID 名称。");
                return;
            }
            if name.is_empty() {
                name = ssid.clone();
            }
            let mut a = vec![
                "con".to_string(),
                "add".to_string(),
                "type".to_string(),
                "wifi".to_string(),
                "con-name".to_string(),
                name,
                "ssid".to_string(),
                ssid,
            ];
            if !iface.is_empty() {
                a.push("ifname".to_string());
                a.push(iface);
            }
            if !psk.is_empty() {
                a.push("wifi-sec.key-mgmt".to_string());
                a.push("wpa-psk".to_string());
                a.push("wifi-sec.psk".to_string());
                a.push(psk);
            }
            args = a;
        } else if key == "pppoe" {
            let user = self.pppoe_user.text().trim().to_string();
            let pw = self.pppoe_pass.text().to_string();
            let svc = self.pppoe_svc.text().trim().to_string();
            if user.is_empty() {
                self.show_err("请输入 PPPoE 宽带账号。");
                return;
            }
            if name.is_empty() {
                name = format!("宽带连接 ({user})");
            }
            let mut a = vec![
                "con".to_string(),
                "add".to_string(),
                "type".to_string(),
                "pppoe".to_string(),
                "con-name".to_string(),
                name,
                "username".to_string(),
                user,
            ];
            if !pw.is_empty() {
                a.push("password".to_string());
                a.push(pw);
            }
            if !iface.is_empty() {
                a.push("pppoe.parent".to_string());
                a.push(iface);
            }
            if !svc.is_empty() {
                a.push("pppoe.service".to_string());
                a.push(svc);
            }
            args = a;
        } else if key == "bridge" {
            if name.is_empty() {
                name = if iface.is_empty() {
                    "br0".to_string()
                } else {
                    iface.clone()
                };
            }
            let mut a = vec![
                "con".to_string(),
                "add".to_string(),
                "type".to_string(),
                "bridge".to_string(),
                "con-name".to_string(),
                name,
            ];
            if !iface.is_empty() {
                a.push("ifname".to_string());
                a.push(iface);
            }
            args = a;
        } else {
            return;
        }

        self.show_err("");
        self.create_btn.set_sensitive(false);

        let id = self.id;
        thread::spawn(move || {
            let (rc, _out, err) = nmcli::run_nmcli(&args, true, 12);
            glib::idle_add_once(move || {
                let st = DIALOGS.with(|map| map.borrow().get(&id).cloned());
                if let Some(st) = st {
                    st.on_create_done(rc, err);
                }
            });
        });
    }

    fn on_create_done(&self, rc: i32, err: String) {
        self.create_btn.set_sensitive(true);
        if rc != 0 {
            let msg = format!(
                "创建失败：{}",
                if err.trim().is_empty() {
                    "nmcli 返回错误"
                } else {
                    err.trim()
                }
            );
            self.show_err(&msg);
            return;
        }
        if let Some(parent) = self.parent.upgrade() {
            parent.flash_status("已创建新网络连接", false);
            parent.reload_connections();
        }
        self.window.close();
    }
}

/// Build, register and present a new connection dialog for `parent`.
pub fn present(parent: &Rc<WindowState>, devices: Vec<DeviceSummary>) {
    let window = adw::Window::new();
    window.set_transient_for(Some(&parent.window));
    window.set_modal(true);
    window.set_default_size(460, 420);
    window.set_resizable(false);
    window.set_decorated(false);
    window.add_css_class("clarity-net-win");

    let root = gtk::Box::new(gtk::Orientation::Vertical, 0);

    // Headerbar
    let handle = gtk::WindowHandle::new();
    let hbar = gtk::Box::new(gtk::Orientation::Horizontal, 8);
    hbar.add_css_class("cn-header");
    let close_dot = gtk::Button::new();
    close_dot.add_css_class("cn-dot");
    close_dot.add_css_class("cn-dot-close");
    close_dot.set_valign(gtk::Align::Center);
    {
        let weak_win = window.downgrade();
        close_dot.connect_clicked(move |_| {
            if let Some(win) = weak_win.upgrade() {
                win.close();
            }
        });
    }
    hbar.append(&close_dot);

    let title = gtk::Label::new(Some("新建网络连接"));
    title.add_css_class("cn-title");
    title.set_hexpand(true);
    title.set_halign(gtk::Align::Center);
    hbar.append(&title);

    let spacer = gtk::Box::new(gtk::Orientation::Horizontal, 0);
    spacer.set_size_request(14, 1);
    hbar.append(&spacer);
    handle.set_child(Some(&hbar));
    root.append(&handle);

    let body = gtk::Box::new(gtk::Orientation::Vertical, 12);
    body.set_margin_top(16);
    body.set_margin_bottom(16);
    body.set_margin_start(18);
    body.set_margin_end(18);

    // Type selector
    let type_row = gtk::Box::new(gtk::Orientation::Horizontal, 10);
    let tlbl = gtk::Label::new(Some("连接类型"));
    tlbl.set_width_chars(10);
    tlbl.set_xalign(0.0);
    tlbl.add_css_class("cn-field-label");
    type_row.append(&tlbl);
    let type_dd = gtk::DropDown::from_strings(&[
        "以太网 (Ethernet)",
        "Wi-Fi 无线网络",
        "PPPoE 宽带拨号",
        "网桥 (Bridge)",
        "导入 VPN 配置 (.conf / .ovpn)",
    ]);
    type_dd.set_hexpand(true);
    type_row.append(&type_dd);
    body.append(&type_row);

    // Common fields
    let (name_row, name_entry) =
        add_entry_row(&body, "连接名称", "例如：有线办公网 / 家庭宽带");

    let eth_devs: Vec<String> = devices
        .iter()
        .filter(|d| d.dev_type == "ethernet")
        .map(|d| d.name.clone())
        .collect();
    let wifi_devs: Vec<String> = devices
        .iter()
        .filter(|d| d.dev_type == "wifi")
        .map(|d| d.name.clone())
        .collect();

    let iface_row = gtk::Box::new(gtk::Orientation::Horizontal, 10);
    let ilbl = gtk::Label::new(Some("网络接口"));
    ilbl.set_width_chars(10);
    ilbl.set_xalign(0.0);
    ilbl.add_css_class("cn-field-label");
    iface_row.append(&ilbl);
    let iface_entry = gtk::Entry::new();
    iface_entry.set_hexpand(true);
    iface_entry.set_placeholder_text(Some("留空自动选择（如 eno1 / wlp4s0）"));
    if let Some(first) = eth_devs.first() {
        iface_entry.set_text(first);
    }
    iface_row.append(&iface_entry);
    body.append(&iface_row);

    // Wi-Fi fields
    let wifi_box = gtk::Box::new(gtk::Orientation::Vertical, 10);
    let (_ssid_row, ssid_entry) = add_entry_row(&wifi_box, "Wi-Fi 名称", "输入 SSID");
    let psk_entry = add_password_row(&wifi_box, "Wi-Fi 密码", "留空表示开放网络");
    body.append(&wifi_box);

    // PPPoE fields
    let pppoe_box = gtk::Box::new(gtk::Orientation::Vertical, 10);
    let (_user_row, pppoe_user) =
        add_entry_row(&pppoe_box, "宽带账号", "ISP 提供的拨号用户名");
    let pppoe_pass = add_password_row(&pppoe_box, "宽带密码", "拨号密码");
    let (_svc_row, pppoe_svc) =
        add_entry_row(&pppoe_box, "服务名", "可选，留空自动协商");
    body.append(&pppoe_box);

    // VPN import box
    let vpn_box = gtk::Box::new(gtk::Orientation::Vertical, 10);
    let vtype_row = gtk::Box::new(gtk::Orientation::Horizontal, 10);
    let vlbl = gtk::Label::new(Some("VPN 协议"));
    vlbl.set_width_chars(10);
    vlbl.set_xalign(0.0);
    vlbl.add_css_class("cn-field-label");
    vtype_row.append(&vlbl);
    let vpn_proto_dd = gtk::DropDown::from_strings(&["WireGuard (.conf)", "OpenVPN (.ovpn)"]);
    vpn_proto_dd.set_hexpand(true);
    vtype_row.append(&vpn_proto_dd);
    vpn_box.append(&vtype_row);

    let vfile_row = gtk::Box::new(gtk::Orientation::Horizontal, 8);
    let flbl = gtk::Label::new(Some("配置文件"));
    flbl.set_width_chars(10);
    flbl.set_xalign(0.0);
    flbl.add_css_class("cn-field-label");
    vfile_row.append(&flbl);
    let vpn_file_entry = gtk::Entry::new();
    vpn_file_entry.set_hexpand(true);
    vpn_file_entry.set_placeholder_text(Some("选择 .conf 或 .ovpn 文件路径"));
    vfile_row.append(&vpn_file_entry);
    let browse_btn = gtk::Button::with_label("浏览…");
    browse_btn.add_css_class("cn-btn");
    vfile_row.append(&browse_btn);
    vpn_box.append(&vfile_row);
    body.append(&vpn_box);

    let err_label = gtk::Label::new(Some(""));
    err_label.set_xalign(0.0);
    err_label.set_wrap(true);
    err_label.add_css_class("cn-error-text");
    err_label.set_visible(false);
    body.append(&err_label);

    let spacer2 = gtk::Box::new(gtk::Orientation::Horizontal, 0);
    spacer2.set_vexpand(true);
    body.append(&spacer2);

    // Footer buttons
    let foot = gtk::Box::new(gtk::Orientation::Horizontal, 8);
    foot.set_halign(gtk::Align::End);
    let cancel_btn = gtk::Button::with_label("取消");
    cancel_btn.add_css_class("cn-btn");
    {
        let weak_win = window.downgrade();
        cancel_btn.connect_clicked(move |_| {
            if let Some(win) = weak_win.upgrade() {
                win.close();
            }
        });
    }
    foot.append(&cancel_btn);

    let create_btn = gtk::Button::with_label("创建连接");
    create_btn.add_css_class("cn-btn-primary");
    foot.append(&create_btn);
    body.append(&foot);

    root.append(&body);
    window.set_content(Some(&root));

    let id = NEXT_DIALOG_ID.fetch_add(1, Ordering::Relaxed);
    let state = Rc::new(DialogState {
        id,
        window: window.clone(),
        parent: Rc::downgrade(parent),
        type_dd: type_dd.clone(),
        name_row,
        name_entry,
        iface_row,
        iface_entry,
        wifi_box,
        ssid_entry,
        psk_entry,
        pppoe_box,
        pppoe_user,
        pppoe_pass,
        pppoe_svc,
        vpn_box,
        vpn_proto_dd: vpn_proto_dd.clone(),
        vpn_file_entry: vpn_file_entry.clone(),
        err_label,
        create_btn: create_btn.clone(),
        eth_devs,
        wifi_devs,
    });

    {
        let weak = Rc::downgrade(&state);
        type_dd.connect_selected_notify(move |_| {
            if let Some(st) = weak.upgrade() {
                st.on_type_changed();
            }
        });
    }
    {
        let weak = Rc::downgrade(&state);
        browse_btn.connect_clicked(move |_| {
            if let Some(st) = weak.upgrade() {
                st.on_pick_vpn_file();
            }
        });
    }
    {
        let weak = Rc::downgrade(&state);
        create_btn.connect_clicked(move |_| {
            if let Some(st) = weak.upgrade() {
                st.on_create();
            }
        });
    }

    let close_id = state.id;
    state.window.connect_close_request(move |_| {
        DIALOGS.with(|map| {
            map.borrow_mut().remove(&close_id);
        });
        glib::Propagation::Proceed
    });

    DIALOGS.with(|map| {
        map.borrow_mut().insert(id, state.clone());
    });

    state.on_type_changed();
    state.window.present();
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::cell::Cell;

    #[test]
    fn dialog_registry_clearing_allows_state_to_drop() {
        #[derive(Debug)]
        struct FakeDialogState {
            closed: Cell<bool>,
        }

        let state = Rc::new(FakeDialogState {
            closed: Cell::new(false),
        });
        let registry: RefCell<HashMap<u64, Rc<FakeDialogState>>> =
            RefCell::new(HashMap::from([(7u64, state.clone())]));
        let weak_for_signal = Rc::downgrade(&state);
        let signal = move || {
            weak_for_signal.upgrade().map(|st| {
                st.closed.set(true);
                st.closed.get()
            })
        };

        assert_eq!(Rc::strong_count(&state), 2);
        assert_eq!(signal(), Some(true));

        drop(state);
        assert_eq!(Rc::strong_count(registry.borrow().get(&7).unwrap()), 1);
        // Mirrors `close-request` removing the dialog from the registry.
        registry.borrow_mut().remove(&7);
        assert_eq!(signal(), None);
    }
}
