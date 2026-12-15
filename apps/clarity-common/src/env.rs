//! Pre-GTK environment setup, XDG paths and small filesystem helpers.

use std::ffi::{CStr, OsString};
use std::fs;
use std::io::{self, Write};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};

/// Environment defaults required before GTK/Adwaita initialization.
///
/// * `GSK_RENDERER=cairo` avoids loading the full OpenGL/Vulkan/LLVM driver
///   stack (large RSS savings per app).
/// * `ADW_DISABLE_PORTAL=1` and `GDK_DEBUG=no-portals` prevent the 25 second
///   portal activation deadlock when `xdg-desktop-portal` activates
///   `org.freedesktop.FileManager1`.
pub const ENV_DEFAULTS: [(&str, &str); 3] = [
    ("GSK_RENDERER", "cairo"),
    ("ADW_DISABLE_PORTAL", "1"),
    ("GDK_DEBUG", "no-portals"),
];

/// Set the Clarity GTK environment defaults only when they are not already
/// present in the environment.
///
/// Must be called on the very first line of `main()` in every binary, before
/// any threads are spawned or any GTK/Adwaita API is touched.
pub fn init_env() {
    for (key, value) in ENV_DEFAULTS {
        if std::env::var_os(key).is_none() {
            // SAFETY: contractually invoked before any threads or GTK calls.
            // In Rust 2024 `set_var` is unsafe because concurrent env access is
            // unsound; this helper is the single early-process writer.
            unsafe {
                std::env::set_var(key, value);
            }
        }
    }
}

fn env_path(var: &str, fallback: impl FnOnce() -> PathBuf) -> PathBuf {
    match std::env::var_os(var) {
        Some(value) if !value.is_empty() => PathBuf::from(value),
        _ => fallback(),
    }
}

#[cfg(unix)]
fn passwd_home_dir() -> Option<PathBuf> {
    use std::os::unix::ffi::OsStrExt;

    let mut buf = vec![0u8; 4096];
    let mut passwd: libc::passwd = unsafe { std::mem::zeroed() };
    let mut result: *mut libc::passwd = std::ptr::null_mut();
    let rc = unsafe {
        libc::getpwuid_r(
            libc::getuid(),
            &mut passwd,
            buf.as_mut_ptr() as *mut libc::c_char,
            buf.len(),
            &mut result,
        )
    };
    if rc != 0 || result.is_null() || passwd.pw_dir.is_null() {
        return None;
    }
    let bytes = unsafe { CStr::from_ptr(passwd.pw_dir) }.to_bytes();
    if bytes.is_empty() {
        None
    } else {
        Some(PathBuf::from(std::ffi::OsStr::from_bytes(bytes)))
    }
}

/// User home directory (`$HOME`, falling back to the passwd database).
pub fn home_dir() -> PathBuf {
    env_path("HOME", || {
        #[cfg(unix)]
        if let Some(path) = passwd_home_dir() {
            return path;
        }
        PathBuf::from("/")
    })
}

/// XDG config base (`$XDG_CONFIG_HOME` or `~/.config`).
pub fn config_dir() -> PathBuf {
    env_path("XDG_CONFIG_HOME", || home_dir().join(".config"))
}

/// XDG state base (`$XDG_STATE_HOME` or `~/.local/state`).
pub fn state_dir() -> PathBuf {
    env_path("XDG_STATE_HOME", || {
        home_dir().join(".local").join("state")
    })
}

/// XDG cache base (`$XDG_CACHE_HOME` or `~/.cache`).
pub fn cache_dir() -> PathBuf {
    env_path("XDG_CACHE_HOME", || home_dir().join(".cache"))
}

/// XDG data base (`$XDG_DATA_HOME` or `~/.local/share`).
pub fn data_dir() -> PathBuf {
    env_path("XDG_DATA_HOME", || {
        home_dir().join(".local").join("share")
    })
}

/// Directory containing Clarity Shell's `settings.json`.
pub fn settings_dir() -> PathBuf {
    config_dir().join("clarity-shell")
}

/// Full path to Clarity Shell's `settings.json`.
pub fn settings_file() -> PathBuf {
    settings_dir().join("settings.json")
}

/// Expand a leading `~` or `~/` to the user's home directory.
pub fn expand_user(raw: &str) -> PathBuf {
    if raw == "~" {
        home_dir()
    } else if let Some(rest) = raw.strip_prefix("~/") {
        home_dir().join(rest)
    } else {
        PathBuf::from(raw)
    }
}

static TMP_SEQ: AtomicU64 = AtomicU64::new(0);

/// Atomically write UTF-8 text to `path` by writing a sibling temp file and
/// renaming it into place. Parent directories are created as needed.
pub fn write_text_atomic(path: impl AsRef<Path>, content: &str) -> io::Result<()> {
    let path = path.as_ref();
    let parent = path
        .parent()
        .filter(|p| !p.as_os_str().is_empty())
        .unwrap_or_else(|| Path::new("."));
    fs::create_dir_all(parent)?;

    let file_name = path
        .file_name()
        .ok_or_else(|| io::Error::new(io::ErrorKind::InvalidInput, "path has no file name"))?;

    let mut tmp_name = OsString::from(".");
    tmp_name.push(file_name);
    tmp_name.push(format!(
        ".tmp.{}.{}",
        std::process::id(),
        TMP_SEQ.fetch_add(1, Ordering::Relaxed)
    ));
    let tmp_path = parent.join(tmp_name);

    let result = (|| -> io::Result<()> {
        let mut file = fs::File::create(&tmp_path)?;
        file.write_all(content.as_bytes())?;
        let _ = file.sync_all();
        drop(file);
        fs::rename(&tmp_path, path)?;
        Ok(())
    })();

    if result.is_err() {
        let _ = fs::remove_file(&tmp_path);
    }
    result
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::Mutex;

    // Environment mutation is process-global; serialize env-touching tests.
    static ENV_LOCK: Mutex<()> = Mutex::new(());

    struct EnvGuard {
        saved: Vec<(String, Option<OsString>)>,
    }

    impl EnvGuard {
        fn new(keys: &[&str]) -> Self {
            let saved = keys
                .iter()
                .map(|k| {
                    (
                        (*k).to_string(),
                        std::env::var_os(k),
                    )
                })
                .collect();
            Self { saved }
        }
    }

    impl Drop for EnvGuard {
        fn drop(&mut self) {
            for (key, value) in &self.saved {
                // SAFETY: env tests are serialized by ENV_LOCK.
                unsafe {
                    match value {
                        Some(v) => std::env::set_var(key, v),
                        None => std::env::remove_var(key),
                    }
                }
            }
        }
    }

    #[test]
    fn init_env_sets_missing_defaults_without_overwriting() {
        let _lock = ENV_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        let _guard = EnvGuard::new(&["GSK_RENDERER", "ADW_DISABLE_PORTAL", "GDK_DEBUG"]);

        // SAFETY: serialized env mutation in test.
        unsafe {
            std::env::remove_var("GSK_RENDERER");
            std::env::set_var("ADW_DISABLE_PORTAL", "keep-me");
            std::env::remove_var("GDK_DEBUG");
        }

        init_env();

        assert_eq!(std::env::var("GSK_RENDERER").as_deref(), Ok("cairo"));
        assert_eq!(std::env::var("ADW_DISABLE_PORTAL").as_deref(), Ok("keep-me"));
        assert_eq!(std::env::var("GDK_DEBUG").as_deref(), Ok("no-portals"));

        // Calling it again keeps existing values intact.
        init_env();
        assert_eq!(std::env::var("ADW_DISABLE_PORTAL").as_deref(), Ok("keep-me"));
    }

    #[test]
    fn xdg_paths_and_expand_user_respect_overrides() {
        let _lock = ENV_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        let _guard = EnvGuard::new(&[
            "HOME",
            "XDG_CONFIG_HOME",
            "XDG_STATE_HOME",
            "XDG_CACHE_HOME",
            "XDG_DATA_HOME",
        ]);

        // SAFETY: serialized env mutation in test.
        unsafe {
            std::env::set_var("HOME", "/home/tester");
            std::env::remove_var("XDG_CONFIG_HOME");
            std::env::remove_var("XDG_STATE_HOME");
            std::env::remove_var("XDG_CACHE_HOME");
            std::env::remove_var("XDG_DATA_HOME");
        }

        assert_eq!(home_dir(), PathBuf::from("/home/tester"));
        assert_eq!(config_dir(), PathBuf::from("/home/tester/.config"));
        assert_eq!(state_dir(), PathBuf::from("/home/tester/.local/state"));
        assert_eq!(cache_dir(), PathBuf::from("/home/tester/.cache"));
        assert_eq!(data_dir(), PathBuf::from("/home/tester/.local/share"));
        assert_eq!(
            settings_dir(),
            PathBuf::from("/home/tester/.config/clarity-shell")
        );
        assert_eq!(
            settings_file(),
            PathBuf::from("/home/tester/.config/clarity-shell/settings.json")
        );

        // SAFETY: serialized env mutation in test.
        unsafe {
            std::env::set_var("XDG_CONFIG_HOME", "/x/config");
            std::env::set_var("XDG_STATE_HOME", "/x/state");
            std::env::set_var("XDG_CACHE_HOME", "/x/cache");
            std::env::set_var("XDG_DATA_HOME", "/x/data");
        }
        assert_eq!(config_dir(), PathBuf::from("/x/config"));
        assert_eq!(state_dir(), PathBuf::from("/x/state"));
        assert_eq!(cache_dir(), PathBuf::from("/x/cache"));
        assert_eq!(data_dir(), PathBuf::from("/x/data"));
        assert_eq!(
            settings_dir(),
            PathBuf::from("/x/config/clarity-shell")
        );

        assert_eq!(expand_user("~/docs"), PathBuf::from("/home/tester/docs"));
        assert_eq!(expand_user("~"), PathBuf::from("/home/tester"));
        assert_eq!(expand_user("/abs/path"), PathBuf::from("/abs/path"));
        assert_eq!(expand_user("relative"), PathBuf::from("relative"));
    }

    #[test]
    fn write_text_atomic_creates_parents_and_replaces_content() {
        let dir = std::env::temp_dir().join(format!(
            "clarity-common-env-test-{}-{}",
            std::process::id(),
            TMP_SEQ.fetch_add(1, Ordering::Relaxed)
        ));
        let _ = fs::remove_dir_all(&dir);
        let target = dir.join("nested").join("file.txt");

        write_text_atomic(&target, "first").expect("first write");
        assert_eq!(fs::read_to_string(&target).unwrap(), "first");

        write_text_atomic(&target, "second\n").expect("second write");
        assert_eq!(fs::read_to_string(&target).unwrap(), "second\n");

        // No temp files should remain next to the target.
        let parent = target.parent().unwrap();
        let entries: Vec<_> = fs::read_dir(parent)
            .unwrap()
            .map(|e| e.unwrap().file_name())
            .collect();
        assert_eq!(entries, vec![OsString::from("file.txt")]);

        let _ = fs::remove_dir_all(&dir);
    }
}
