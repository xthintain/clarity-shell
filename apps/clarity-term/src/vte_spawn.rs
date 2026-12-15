//! Audited `vte_terminal_spawn_async` wrapper (guardrail A-01).
//!
//! `vte4-0.10.0`'s safe `TerminalExtManual::spawn_async` wraps `child_setup`
//! in `Box<ThreadGuard<Q>>`, unpacks that box inside the forked child
//! (panicking / touching non-async-signal-safe state post-fork) and frees the
//! pointer as `*mut Q` instead of `*mut ThreadGuard<Q>` (UB).
//!
//! We therefore call the C API directly and always pass `None` for
//! `child_setup`, `child_setup_data` and `child_setup_data_destroy`.

use std::ptr;

use gtk4::gio;
use gtk4::glib;
use gtk4::glib::translate::{FromGlib, FromGlibPtrNone, IntoGlib, ToGlibPtr};
use gtk4::prelude::IsA;

pub fn vte_spawn_async_no_child_setup<F>(
    terminal: &vte4::Terminal,
    pty_flags: vte4::PtyFlags,
    working_directory: Option<&str>,
    argv: &[&str],
    envv: Option<&[&str]>,
    spawn_flags: glib::SpawnFlags,
    timeout: i32,
    cancellable: Option<&impl IsA<gio::Cancellable>>,
    callback: F,
) where
    F: FnOnce(Result<glib::Pid, glib::Error>) + 'static,
{
    assert!(!argv.is_empty(), "argv must not be empty");
    unsafe extern "C" fn trampoline<F: FnOnce(Result<glib::Pid, glib::Error>) + 'static>(
        _terminal: *mut vte4::ffi::VteTerminal,
        pid: glib::ffi::GPid,
        error: *mut glib::ffi::GError,
        user_data: glib::ffi::gpointer,
    ) {
        let result = unsafe {
            if let Some(err) = Option::<glib::Error>::from_glib_none(error) {
                Err(err)
            } else {
                Ok(glib::Pid::from_glib(pid))
            }
        };
        let cb: Box<F> = unsafe { Box::from_raw(user_data as *mut F) };
        cb(result);
    }
    let user_data = Box::into_raw(Box::new(callback)) as glib::ffi::gpointer;
    let wd_stash = working_directory.to_glib_none();
    let argv_stash = argv.to_glib_none();
    let envv_stash = envv.map(|e| e.to_glib_none());
    let envv_ptr = envv_stash.as_ref().map_or(ptr::null_mut(), |s| s.0);
    let cancellable = cancellable.map(|c| c.as_ref());
    let cancellable_stash = cancellable.to_glib_none();
    unsafe {
        vte4::ffi::vte_terminal_spawn_async(
            terminal.to_glib_none().0,
            pty_flags.into_glib(),
            wd_stash.0,
            argv_stash.0,
            envv_ptr,
            spawn_flags.into_glib(),
            None,
            ptr::null_mut(),
            None,
            timeout,
            cancellable_stash.0,
            Some(trampoline::<F>),
            user_data,
        );
    }
}
