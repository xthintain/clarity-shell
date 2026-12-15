//! Clarity Monitor — native GTK4 + Libadwaita process/task manager.

mod collector;
mod nvml;
mod perf;
mod proc_row;
mod procs;
mod services;
mod spark;
mod theme;
mod tree;
mod window;

use std::cell::RefCell;
use std::rc::Rc;

use clarity_common::adw;
use clarity_common::adw::prelude::*;
use clarity_common::gio;
use clarity_common::glib;

const APP_ID: &str = "io.clarity.Monitor";

fn main() -> glib::ExitCode {
    clarity_common::init_env();

    let app = adw::Application::builder()
        .application_id(APP_ID)
        .flags(gio::ApplicationFlags::FLAGS_NONE)
        .build();

    let win_slot: Rc<RefCell<Option<window::MonitorWindow>>> =
        Rc::new(RefCell::new(None));
    {
        let slot = win_slot.clone();
        app.connect_activate(move |app| {
            let existing = slot.borrow().clone();
            if let Some(win) = existing {
                win.present();
            } else {
                let win = window::MonitorWindow::new(app);
                win.present();
                *slot.borrow_mut() = Some(win);
            }
        });
    }

    let args: Vec<_> = std::env::args_os().collect();
    app.run_with_args_os(&args)
}
