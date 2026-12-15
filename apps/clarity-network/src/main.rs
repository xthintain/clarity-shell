//! Clarity Network — native Wayland CSD Network Connection Manager for
//! Clarity Shell (GTK4 + Libadwaita + nmcli).

mod new_dialog;
mod nmcli;
mod window;

use std::cell::RefCell;
use std::rc::{Rc, Weak};

use clarity_common::adw;
use clarity_common::gio;
use clarity_common::glib;
use clarity_common::adw::prelude::*;

use window::WindowState;

const APP_ID: &str = "io.clarity.Network";

/// Detect `-h` / `--help` anywhere in the argument list so option parsing is
/// bypassed before GTK/GApplication sees the argv.
pub fn wants_help(argv: &[String]) -> bool {
    argv.iter()
        .skip(1)
        .any(|arg| arg == "-h" || arg == "--help")
}

/// Concise CLI usage printed for `-h` / `--help`.
pub fn usage_text() -> &'static str {
    concat!(
        "Usage: clarity-network [OPTIONS]\n",
        "\n",
        "Network connection manager for Clarity Shell.\n",
        "\n",
        "Options:\n",
        "  -e, --edit <UUID>   Open and select the connection with the given UUID\n",
        "  -h, --help          Show this help message and exit\n",
    )
}

/// Parse the edit UUID from a tolerant nm-connection-editor style argv.
///
/// Supports `--edit <uuid>`, `-e <uuid>` and `--edit=<uuid>` while ignoring
/// unknown flags such as `--show`, `--create`, `--type <t>` and `--help`.
pub fn parse_edit_uuid(argv: &[String]) -> String {
    for i in 1..argv.len() {
        let arg = &argv[i];
        if (arg == "--edit" || arg == "-e") && i + 1 < argv.len() {
            return argv[i + 1].trim().to_string();
        }
        if let Some(value) = arg.strip_prefix("--edit=") {
            return value.trim().to_string();
        }
    }
    String::new()
}

type WindowSlot = Rc<RefCell<Option<Weak<WindowState>>>>;

fn create_window(
    app: &adw::Application,
    uuid: String,
    slot: &WindowSlot,
) -> Rc<WindowState> {
    let st = WindowState::new(app, uuid);
    let weak_st = Rc::downgrade(&st);
    let slot_clone = slot.clone();
    let _ = st.window.connect_close_request(move |_| {
        if let Some(st) = weak_st.upgrade() {
            st.teardown();
        }
        *slot_clone.borrow_mut() = None;
        window::clear_active_state();
        glib::Propagation::Proceed
    });
    *slot.borrow_mut() = Some(Rc::downgrade(&st));
    st
}

fn main() -> glib::ExitCode {
    clarity_common::init_env();

    let args_os: Vec<std::ffi::OsString> = std::env::args_os().collect();
    let args: Vec<String> = args_os
        .iter()
        .map(|arg| arg.to_string_lossy().into_owned())
        .collect();
    if wants_help(&args) {
        print!("{}", usage_text());
        return glib::ExitCode::SUCCESS;
    }

    let app = adw::Application::builder()
        .application_id(APP_ID)
        .flags(gio::ApplicationFlags::HANDLES_COMMAND_LINE)
        .build();

    let win_slot: WindowSlot = Rc::new(RefCell::new(None));

    {
        let slot = win_slot.clone();
        app.connect_command_line(move |app, cmdline| {
            let args: Vec<String> = cmdline
                .arguments()
                .into_iter()
                .map(|arg| arg.to_string_lossy().into_owned())
                .collect();
            let edit_uuid = parse_edit_uuid(&args);
            let existing = slot.borrow().as_ref().and_then(|w| w.upgrade());
            if let Some(st) = existing {
                if !edit_uuid.is_empty() {
                    st.select_uuid(edit_uuid);
                } else {
                    st.reload_connections();
                }
                st.window.present();
            } else {
                let st = create_window(app, edit_uuid, &slot);
                st.window.present();
            }
            glib::ExitCode::SUCCESS
        });
    }
    {
        let slot = win_slot.clone();
        app.connect_activate(move |app| {
            let existing = slot.borrow().as_ref().and_then(|w| w.upgrade());
            if let Some(st) = existing {
                st.window.present();
            } else {
                let st = create_window(app, String::new(), &slot);
                st.window.present();
            }
        });
    }

    app.run_with_args_os(&args_os)
}

#[cfg(test)]
mod tests {
    use super::{parse_edit_uuid, usage_text, wants_help};

    fn argv(items: &[&str]) -> Vec<String> {
        items.iter().map(|s| (*s).to_string()).collect()
    }

    #[test]
    fn wants_help_intercepts_help_flags_anywhere() {
        assert!(wants_help(&argv(&["clarity-network", "--help"])));
        assert!(wants_help(&argv(&["clarity-network", "-h"])));
        assert!(wants_help(&argv(&[
            "clarity-network",
            "--unknown-flag",
            "--help"
        ])));
        assert!(wants_help(&argv(&[
            "clarity-network",
            "--show",
            "--create",
            "--type",
            "wifi",
            "-h"
        ])));
        assert!(!wants_help(&argv(&["clarity-network", "--helpful"])));
        assert!(!wants_help(&argv(&[
            "clarity-network",
            "--show",
            "--create",
            "--type",
            "wifi",
            "--edit",
            "uuid-123"
        ])));
        assert!(!wants_help(&argv(&[
            "clarity-network",
            "--edit",
            "uuid-123"
        ])));
    }

    #[test]
    fn usage_text_is_concise_and_documents_options() {
        let usage = usage_text();
        assert!(usage.starts_with("Usage: clarity-network"));
        assert!(usage.contains("--edit <UUID>"));
        assert!(usage.contains("-h, --help"));
    }

    #[test]
    fn parse_edit_uuid_accepts_all_supported_forms() {
        assert_eq!(
            parse_edit_uuid(&argv(&["clarity-network", "--edit", "uuid-123"])),
            "uuid-123"
        );
        assert_eq!(
            parse_edit_uuid(&argv(&["clarity-network", "-e", "  uuid-456  "])),
            "uuid-456"
        );
        assert_eq!(
            parse_edit_uuid(&argv(&["clarity-network", "--edit=uuid-789"])),
            "uuid-789"
        );
        assert_eq!(
            parse_edit_uuid(&argv(&[
                "nm-connection-editor",
                "--show",
                "--create",
                "--type",
                "wifi",
                "--edit",
                "after-flags"
            ])),
            "after-flags"
        );
        assert_eq!(
            parse_edit_uuid(&argv(&["clarity-network", "--edit=trimmed ", "extra"])),
            "trimmed"
        );
    }

    #[test]
    fn parse_edit_uuid_tolerates_unknown_and_missing_flags() {
        assert_eq!(parse_edit_uuid(&argv(&["clarity-network"])), "");
        assert_eq!(
            parse_edit_uuid(&argv(&[
                "clarity-network",
                "--unknown-flag",
                "--help",
                "--show",
                "--create",
                "--type",
                "ethernet"
            ])),
            ""
        );
        assert_eq!(parse_edit_uuid(&argv(&["clarity-network", "--edit"])), "");
        assert_eq!(parse_edit_uuid(&argv(&["clarity-network", "-e"])), "");
        assert_eq!(
            parse_edit_uuid(&argv(&["clarity-network", "--edit="])),
            ""
        );
    }
}
