//! Clarity Files — native GTK4 + Libadwaita file manager for Clarity Shell.
//!
//! Implements the `org.freedesktop.FileManager1` D-Bus service directly on
//! `gio::DBusConnection` via an `adw::Application` `ObjectSubclass`
//! (`dbus_register` / `dbus_unregister`), keeping everything integrated with
//! the GTK main loop (A-09).

mod actions;
mod css;
mod model;
mod ops;
mod sidebar;
mod thumbs;
mod ui;
mod window;

use std::cell::{Cell, RefCell};
use std::ffi::OsString;
use std::path::PathBuf;

use clarity_common::adw;
use clarity_common::env;
use clarity_common::gio;
use clarity_common::glib;
use clarity_common::adw::prelude::*;
use clarity_common::adw::subclass::prelude::*;

use crate::window::{python_parent, ClarityFilesWindow};

pub const APP_ID: &str = "io.clarity.Files";

const FILE_MANAGER_1_NAME: &str = "org.freedesktop.FileManager1";
const FILE_MANAGER_1_PATH: &str = "/org/freedesktop/FileManager1";
const SERVICE_HOLD_SECONDS: u32 = 8;

pub const FILE_MANAGER_1_XML: &str = r#"
<node>
  <interface name='org.freedesktop.FileManager1'>
    <method name='ShowFolders'>
      <arg type='as' name='URIs' direction='in'/>
      <arg type='s' name='StartupId' direction='in'/>
    </method>
    <method name='ShowItems'>
      <arg type='as' name='URIs' direction='in'/>
      <arg type='s' name='StartupId' direction='in'/>
    </method>
    <method name='ShowItemProperties'>
      <arg type='as' name='URIs' direction='in'/>
      <arg type='s' name='StartupId' direction='in'/>
    </method>
  </interface>
</node>
"#;

/// Parse positional file paths / `file://` URIs from an argv slice
/// (skipping argv[0] and any `-` options, mirroring the Python reference).
pub fn parse_cli_paths(argv: &[String]) -> Vec<PathBuf> {
    let mut out: Vec<PathBuf> = Vec::new();
    for arg in argv.iter().skip(1) {
        if arg.is_empty() || arg.starts_with('-') {
            continue;
        }
        if let Some(path) = model::uri_to_path(arg) {
            out.push(path);
        }
    }
    out
}

fn has_service_flag(argv: &[String]) -> bool {
    argv.iter()
        .any(|arg| arg == "--dbus-service" || arg == "--gapplication-service")
}

#[derive(Debug, Clone, PartialEq, Eq)]
enum Fm1CallError {
    UnknownMethod(String),
    InvalidArgs(String),
}

impl Fm1CallError {
    fn dbus_name(&self) -> &'static str {
        match self {
            Fm1CallError::UnknownMethod(_) => "org.freedesktop.DBus.Error.UnknownMethod",
            Fm1CallError::InvalidArgs(_) => "org.freedesktop.DBus.Error.InvalidArgs",
        }
    }

    fn message(&self) -> String {
        match self {
            Fm1CallError::UnknownMethod(method) => format!("Unknown method: {method}"),
            Fm1CallError::InvalidArgs(message) => message.clone(),
        }
    }
}

/// Validate a `FileManager1` method call before touching `parameters`,
/// returning a D-Bus-shaped error for unknown methods or malformed arguments
/// instead of risking a GLib assertion abort in `child_value(0)`.
fn parse_fm1_call(
    method_name: &str,
    parameters: &glib::Variant,
) -> Result<(String, Vec<PathBuf>), Fm1CallError> {
    if !matches!(
        method_name,
        "ShowFolders" | "ShowItems" | "ShowItemProperties"
    ) {
        return Err(Fm1CallError::UnknownMethod(method_name.to_string()));
    }
    if !parameters.is_container() || parameters.n_children() < 1 {
        return Err(Fm1CallError::InvalidArgs(format!(
            "Method {method_name} expects (as, s) parameters"
        )));
    }
    let Some(uris) = parameters.child_value(0).get::<Vec<String>>() else {
        return Err(Fm1CallError::InvalidArgs(format!(
            "Method {method_name} expects a string array (as) as its first parameter"
        )));
    };
    let paths: Vec<PathBuf> = uris
        .iter()
        .filter_map(|uri| model::uri_to_path(uri))
        .collect();
    Ok((method_name.to_string(), paths))
}

mod imp {
    use super::*;

    #[derive(Default)]
    pub struct ClarityFilesApp {
        pub(crate) win: RefCell<Option<ClarityFilesWindow>>,
        pub(crate) fm_reg_id: RefCell<Option<gio::RegistrationId>>,
        pub(crate) fm_name_id: RefCell<Option<gio::OwnerId>>,
        /// Keeps the D-Bus node/interface metadata alive for the registered
        /// object's entire lifetime.
        pub(crate) fm_iface: RefCell<Option<(gio::DBusNodeInfo, gio::DBusInterfaceInfo)>>,
        pub(crate) service_hold: Cell<bool>,
        pub(crate) hold_guard: RefCell<Option<gio::ApplicationHoldGuard>>,
    }

    #[glib::object_subclass]
    impl ObjectSubclass for ClarityFilesApp {
        const NAME: &'static str = "ClarityFilesApp";
        type Type = super::ClarityFilesApp;
        type ParentType = adw::Application;
    }

    impl ObjectImpl for ClarityFilesApp {}

    impl ApplicationImpl for ClarityFilesApp {
        fn startup(&self) {
            self.parent_startup();
            self.register_filemanager1(None);
        }

        fn activate(&self) {
            let app = self.obj();
            let win = app.ensure_window(None);
            win.present();
        }

        fn command_line(&self, command_line: &gio::ApplicationCommandLine) -> glib::ExitCode {
            let argv: Vec<String> = command_line
                .arguments()
                .into_iter()
                .map(|arg| arg.to_string_lossy().into_owned())
                .collect();
            let app = self.obj();

            if has_service_flag(&argv) {
                // Stay alive briefly to receive the incoming
                // org.freedesktop.FileManager1 D-Bus activation call; exits
                // automatically if nothing arrives or after the window closes.
                if !self.service_hold.get() && self.win.borrow().is_none() {
                    app.start_service_hold();
                }
                return glib::ExitCode::SUCCESS;
            }

            let paths = parse_cli_paths(&argv);
            if paths.first().map(|p| p.is_file()).unwrap_or(false) {
                let parent = python_parent(&paths[0]);
                let win = app.ensure_window(Some(parent));
                win.reveal_items(&paths, false);
                win.present();
            } else {
                let target = paths.first().filter(|p| p.is_dir()).cloned();
                let existed = self.win.borrow().is_some();
                let win = app.ensure_window(target.clone());
                if existed {
                    if let Some(target) = target {
                        win.navigate(&target);
                    }
                }
                win.present();
            }
            glib::ExitCode::SUCCESS
        }

        fn dbus_register(
            &self,
            connection: &gio::DBusConnection,
            object_path: &str,
        ) -> Result<(), glib::Error> {
            let result = self.parent_dbus_register(connection, object_path);
            if result.is_ok() {
                self.register_filemanager1(Some(connection));
            }
            result
        }

        fn dbus_unregister(&self, connection: &gio::DBusConnection, object_path: &str) {
            self.unregister_filemanager1(Some(connection));
            self.parent_dbus_unregister(connection, object_path);
        }

        fn shutdown(&self) {
            let conn = self.obj().dbus_connection();
            self.unregister_filemanager1(conn.as_ref());
            self.parent_shutdown();
        }
    }

    impl GtkApplicationImpl for ClarityFilesApp {}
    impl AdwApplicationImpl for ClarityFilesApp {}

    impl ClarityFilesApp {
        /// Register `/org/freedesktop/FileManager1` and own
        /// `org.freedesktop.FileManager1` on the application's D-Bus
        /// connection. Mirrors the Python `_register_filemanager1` best-effort
        /// behavior (errors are logged, never fatal).
        pub(crate) fn register_filemanager1(&self, connection: Option<&gio::DBusConnection>) {
            if self.fm_name_id.borrow().is_some() {
                return;
            }
            let app = self.obj();
            let owned_conn: gio::DBusConnection;
            let conn = match connection {
                Some(conn) => conn,
                None => match app.dbus_connection() {
                    Some(conn) => {
                        owned_conn = conn;
                        &owned_conn
                    }
                    None => return,
                },
            };
            let node = match gio::DBusNodeInfo::for_xml(FILE_MANAGER_1_XML) {
                Ok(node) => node,
                Err(err) => {
                    eprintln!("clarity-files: invalid FileManager1 XML: {err}");
                    return;
                }
            };
            let Some(iface) = node.lookup_interface(FILE_MANAGER_1_NAME) else {
                return;
            };

            let weak = app.downgrade();
            let registration = conn
                .register_object(FILE_MANAGER_1_PATH, &iface)
                .method_call(
                    move |_conn,
                          _sender,
                          _object_path,
                          _interface_name,
                          method_name,
                          parameters,
                          invocation| {
                        let (method, paths) = match parse_fm1_call(method_name, &parameters) {
                            Ok(parsed) => parsed,
                            Err(err) => {
                                invocation.return_dbus_error(err.dbus_name(), &err.message());
                                return;
                            }
                        };
                        // Keep the application alive from the immediate D-Bus
                        // reply until the scheduled idle handler runs, so a
                        // `--dbus-service` instance cannot exit in between.
                        let hold = weak.upgrade().map(|app| app.hold());
                        // Reply to D-Bus (e.g. xdg-desktop-portal) immediately
                        // so callers never block while the GTK window
                        // constructs and scans directories.
                        invocation.return_value(None);
                        let weak_idle = weak.clone();
                        glib::idle_add_local_once(move || {
                            if let Some(app) = weak_idle.upgrade() {
                                app.handle_fm1_action(&method, &paths);
                            }
                            drop(hold);
                        });
                    },
                )
                .build();

            match registration {
                Ok(reg_id) => {
                    *self.fm_reg_id.borrow_mut() = Some(reg_id);
                    *self.fm_iface.borrow_mut() = Some((node, iface));
                    let owner_id = gio::bus_own_name_on_connection(
                        conn,
                        FILE_MANAGER_1_NAME,
                        gio::BusNameOwnerFlags::ALLOW_REPLACEMENT
                            | gio::BusNameOwnerFlags::REPLACE,
                        |_conn, _name| {},
                        |_conn, _name| {},
                    );
                    *self.fm_name_id.borrow_mut() = Some(owner_id);
                }
                Err(err) => {
                    eprintln!("clarity-files: failed to register FileManager1: {err}");
                }
            }
        }

        pub(crate) fn unregister_filemanager1(
            &self,
            connection: Option<&gio::DBusConnection>,
        ) {
            if let Some(owner_id) = self.fm_name_id.borrow_mut().take() {
                gio::bus_unown_name(owner_id);
            }
            if let Some(reg_id) = self.fm_reg_id.borrow_mut().take() {
                let app = self.obj();
                let conn = connection
                    .cloned()
                    .or_else(|| app.dbus_connection());
                if let Some(conn) = conn {
                    let _ = conn.unregister_object(reg_id);
                }
            }
            self.fm_iface.borrow_mut().take();
        }

        pub(crate) fn release_service_hold(&self) {
            if self.service_hold.replace(false) {
                self.hold_guard.borrow_mut().take();
            }
        }

        pub(crate) fn on_window_closed(&self) {
            self.win.borrow_mut().take();
            self.release_service_hold();
        }
    }
}

glib::wrapper! {
    pub struct ClarityFilesApp(ObjectSubclass<imp::ClarityFilesApp>)
        @extends adw::Application, gtk4::Application, gio::Application,
        @implements gio::ActionGroup, gio::ActionMap;
}

impl ClarityFilesApp {
    pub(crate) fn ensure_window(&self, initial_dir: Option<PathBuf>) -> ClarityFilesWindow {
        let imp = self.imp();
        if imp.win.borrow().is_none() {
            let app_ref = self.upcast_ref::<adw::Application>();
            let win = ClarityFilesWindow::new(app_ref, initial_dir);
            let weak_app: glib::WeakRef<ClarityFilesApp> = self.downgrade();
            win.connect_closed(move || {
                if let Some(app) = weak_app.upgrade() {
                    app.imp().on_window_closed();
                }
            });
            *imp.win.borrow_mut() = Some(win);
        }
        imp.win
            .borrow()
            .as_ref()
            .expect("window must exist after ensure_window")
            .clone()
    }

    pub(crate) fn start_service_hold(&self) {
        let imp = self.imp();
        if imp.service_hold.get() || imp.win.borrow().is_some() {
            return;
        }
        imp.service_hold.set(true);
        *imp.hold_guard.borrow_mut() = Some(self.hold());
        let weak: glib::WeakRef<ClarityFilesApp> = self.downgrade();
        glib::timeout_add_seconds_local_once(SERVICE_HOLD_SECONDS, move || {
            if let Some(app) = weak.upgrade() {
                app.imp().release_service_hold();
            }
        });
    }

    pub(crate) fn handle_fm1_action(&self, method: &str, paths: &[PathBuf]) {
        match method {
            "ShowFolders" => {
                let mut target = paths.first().cloned().unwrap_or_else(env::home_dir);
                if target.is_file() {
                    target = python_parent(&target);
                }
                let win = self.ensure_window(Some(target.clone()));
                win.navigate(&target);
                win.present();
            }
            "ShowItems" => {
                let first = paths.first().cloned();
                let init_dir = first.as_ref().map(|first| {
                    let parent = python_parent(first);
                    if parent.is_dir() {
                        parent
                    } else {
                        env::home_dir()
                    }
                });
                let win = self.ensure_window(init_dir);
                if !paths.is_empty() {
                    win.reveal_items(paths, false);
                }
                win.present();
            }
            "ShowItemProperties" => {
                let first = paths.first().cloned();
                let init_dir = first.as_ref().map(|first| {
                    let parent = python_parent(first);
                    if parent.is_dir() {
                        parent
                    } else {
                        env::home_dir()
                    }
                });
                let win = self.ensure_window(init_dir);
                if !paths.is_empty() {
                    win.reveal_items(paths, true);
                }
                win.present();
            }
            _ => {}
        }
        self.imp().release_service_hold();
    }
}

fn main() {
    clarity_common::init_env();

    let app: ClarityFilesApp = glib::Object::builder()
        .property("application-id", APP_ID)
        .property(
            "flags",
            gio::ApplicationFlags::HANDLES_COMMAND_LINE,
        )
        .build();
    let args: Vec<OsString> = std::env::args_os().collect();
    let code = app.run_with_args_os(&args);
    std::process::exit(i32::from(code.get()));
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;

    #[test]
    fn parse_cli_paths_skips_flags_and_accepts_uris() {
        let dir = std::env::temp_dir().join(format!(
            "clarity-files-main-test-{}",
            std::process::id()
        ));
        let _ = fs::remove_dir_all(&dir);
        let _ = fs::create_dir_all(&dir);
        let file = dir.join("a b.txt");
        fs::write(&file, "x").unwrap();

        let dir_str = dir.to_string_lossy().into_owned();
        let uri = format!("file://{}/a%20b.txt", dir_str.replace(' ', "%20"));
        let argv: Vec<String> = vec![
            "clarity-files".to_string(),
            "--dbus-service".to_string(),
            dir_str.clone(),
            uri.clone(),
            "/definitely/missing/path".to_string(),
        ];
        let parsed = parse_cli_paths(&argv);
        assert_eq!(parsed, vec![dir.clone(), file.clone()]);

        assert!(has_service_flag(&["clarity-files".to_string(), "--dbus-service".to_string()]));
        assert!(has_service_flag(&[
            "clarity-files".to_string(),
            "--gapplication-service".to_string()
        ]));
        assert!(!has_service_flag(&["clarity-files".to_string(), dir_str]));

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn fm1_argument_validation_never_touches_malformed_variants() {
        use clarity_common::glib::prelude::ToVariant;

        // Unknown method is diagnosed before touching parameters, even when
        // parameters are not a container.
        let scalar = glib::Variant::from(7i32);
        assert_eq!(
            parse_fm1_call("NoSuchMethod", &scalar),
            Err(Fm1CallError::UnknownMethod("NoSuchMethod".to_string()))
        );
        // Known method with non-container args -> InvalidArgs, no GLib abort.
        assert_eq!(
            parse_fm1_call("ShowItems", &scalar),
            Err(Fm1CallError::InvalidArgs(
                "Method ShowItems expects (as, s) parameters".to_string()
            ))
        );
        // Empty tuple: zero children.
        let empty = ().to_variant();
        assert_eq!(
            parse_fm1_call("ShowFolders", &empty),
            Err(Fm1CallError::InvalidArgs(
                "Method ShowFolders expects (as, s) parameters".to_string()
            ))
        );
        // Wrong first child type (string instead of array of strings).
        let wrong_type = ("not-an-array", "").to_variant();
        assert!(matches!(
            parse_fm1_call("ShowItemProperties", &wrong_type),
            Err(Fm1CallError::InvalidArgs(_))
        ));

        // Valid (as, s) tuple converts URIs into paths.
        let dir = std::env::temp_dir().join(format!(
            "clarity-files-fm1-test-{}",
            std::process::id()
        ));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let uri = model::path_to_uri(&dir);
        let valid = (vec![uri], String::new()).to_variant();
        let (method, paths) = parse_fm1_call("ShowItems", &valid).unwrap();
        assert_eq!(method, "ShowItems");
        assert_eq!(paths, vec![dir.clone()]);
        let _ = fs::remove_dir_all(&dir);
    }
}
