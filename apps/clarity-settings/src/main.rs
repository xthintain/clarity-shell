//! Clarity Settings — native GTK4 + Libadwaita system settings suite.

mod async_util;
mod pages_core;
mod pages_managers;
mod pages_updates;
mod prefs;
mod shortcuts;
mod sound;
mod widgets;
mod window;

use std::cell::RefCell;
use std::ffi::OsString;
use std::rc::Rc;

use clarity_common::gio::{self, prelude::*};
use clarity_common::glib;
use gtk4::prelude::GtkWindowExt;
use libadwaita as adw;

use crate::window::SettingsWindow;

/// Extract `--page <key>` / `--page=<key>` from command-line arguments after
/// the program name. Later occurrences override earlier ones, matching the
/// reference Python implementation.
pub fn parse_page_arg(args: &[String]) -> Option<String> {
    let mut page: Option<String> = None;
    for (i, arg) in args.iter().enumerate() {
        if arg == "--page" && i + 1 < args.len() {
            page = Some(args[i + 1].clone());
        } else if let Some(rest) = arg.strip_prefix("--page=") {
            page = Some(rest.to_string());
        }
    }
    page.filter(|p| !p.is_empty())
}

fn main() {
    clarity_common::init_env();

    let app = adw::Application::new(
        Some(window::APP_ID),
        gio::ApplicationFlags::HANDLES_COMMAND_LINE,
    );
    let win_slot: Rc<RefCell<Option<Rc<SettingsWindow>>>> = Rc::new(RefCell::new(None));

    {
        let slot = win_slot.clone();
        app.connect_command_line(move |app, cmdline| {
            let args_os = cmdline.arguments();
            let args: Vec<String> = args_os
                .iter()
                .skip(1)
                .map(|s| s.to_string_lossy().into_owned())
                .collect();
            let page_opt = parse_page_arg(&args);
            let mut slot_ref = slot.borrow_mut();
            if let Some(win) = slot_ref.as_ref() {
                if let Some(page) = page_opt.as_deref() {
                    win.select_page(page);
                }
                win.window.present();
            } else {
                let initial = page_opt.unwrap_or_else(|| "appearance".to_string());
                let win = SettingsWindow::new(app, &initial);
                win.window.present();
                *slot_ref = Some(win);
            }
            glib::ExitCode::SUCCESS
        });
    }

    {
        let slot = win_slot.clone();
        app.connect_activate(move |app| {
            let mut slot_ref = slot.borrow_mut();
            if slot_ref.is_none() {
                let win = SettingsWindow::new(app, "appearance");
                win.window.present();
                *slot_ref = Some(win);
            } else if let Some(win) = slot_ref.as_ref() {
                win.window.present();
            }
        });
    }

    let args: Vec<OsString> = std::env::args_os().collect();
    let code = app.run_with_args_os(&args);
    std::process::exit(i32::from(code.get()));
}

#[cfg(test)]
mod tests {
    use super::parse_page_arg;

    fn args(items: &[&str]) -> Vec<String> {
        items.iter().map(|s| (*s).to_string()).collect()
    }

    #[test]
    fn parses_page_space_and_equals_forms() {
        assert_eq!(
            parse_page_arg(&args(&["--page", "sound"])),
            Some("sound".to_string())
        );
        assert_eq!(
            parse_page_arg(&args(&["--page=network"])),
            Some("network".to_string())
        );
        assert_eq!(
            parse_page_arg(&args(&["--page", "dock", "--page=power"])),
            Some("power".to_string())
        );
        assert_eq!(parse_page_arg(&args(&[])), None);
        assert_eq!(parse_page_arg(&args(&["--page"])), None);
        assert_eq!(parse_page_arg(&args(&["--page", ""])), None);
        assert_eq!(parse_page_arg(&args(&["--page="])), None);
        assert_eq!(
            parse_page_arg(&args(&["--unknown", "--page", "shortcuts"])),
            Some("shortcuts".to_string())
        );
    }
}
