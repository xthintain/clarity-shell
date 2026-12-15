//! Shared runtime for the native Clarity Shell desktop applications.
//!
//! The crate re-exports the single, workspace-locked GTK4 stack so every
//! binary crate compiles against the exact same GTK/GLib/Adwaita crate
//! versions (and never needs to pin sub-crates directly).

pub use gtk4;
pub use libadwaita as adw;
pub use gtk4::{cairo, gdk, gdk_pixbuf, gio, glib, pango};

pub mod env;
pub mod fmt;
pub mod proc_util;
pub mod theme;
pub mod ui;

pub use env::init_env;
