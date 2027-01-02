//! Settings persistence, Quickshell IPC bridge and Python helper invocation.

use std::collections::HashMap;
use std::path::{Path, PathBuf};

use clarity_common::env::{self, write_text_atomic};
use clarity_common::proc_util::{run_cmd_timeout, run_python_helper_json, which};
use serde_json::{json, Value};

pub fn settings_file() -> PathBuf {
    env::settings_file()
}

pub fn default_wallpaper_dir() -> PathBuf {
    env::config_dir().join("hypr").join("wallpapers")
}

pub fn wallpaper_dir() -> PathBuf {
    let custom = json_string_or_empty(&read_settings(), "wallpaperDir");
    let trimmed = custom.trim();
    if trimmed.is_empty() {
        default_wallpaper_dir()
    } else {
        env::expand_user(trimmed)
    }
}

pub fn user_locale_env_file() -> PathBuf {
    env::config_dir().join("environment.d").join("99-locale.conf")
}

pub fn read_user_locale_env_at(path: &Path) -> Option<String> {
    let text = std::fs::read_to_string(path).ok()?;
    for line in text.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty() || trimmed.starts_with('#') {
            continue;
        }
        if let Some(rest) = trimmed.strip_prefix("LANG=") {
            let val = rest.trim().trim_matches('"').trim_matches('\'').trim();
            if !val.is_empty() {
                return Some(val.to_string());
            }
        }
    }
    None
}

pub fn read_user_locale_env() -> Option<String> {
    read_user_locale_env_at(&user_locale_env_file())
}

pub fn write_user_locale_env_at(path: &Path, locale: &str) -> std::io::Result<()> {
    let loc = locale.trim();
    if loc.is_empty()
        || !loc
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '_' | '-' | '.' | '@'))
    {
        return Err(std::io::Error::new(
            std::io::ErrorKind::InvalidInput,
            "invalid locale identifier",
        ));
    }
    let existing = std::fs::read_to_string(path).unwrap_or_default();
    let mut lines: Vec<String> = Vec::new();
    let mut replaced = false;
    for line in existing.lines() {
        if line.trim_start().starts_with("LANG=") {
            if !replaced {
                lines.push(format!("LANG={loc}"));
                replaced = true;
            }
        } else {
            lines.push(line.to_string());
        }
    }
    if !replaced {
        lines.push(format!("LANG={loc}"));
    }
    let mut content = lines.join("\n");
    content.push('\n');
    write_text_atomic(path, &content)
}

pub fn write_user_locale_env(locale: &str) -> std::io::Result<()> {
    write_user_locale_env_at(&user_locale_env_file(), locale)
}

#[derive(Clone, Debug, PartialEq)]
pub struct MonitorDropinEntry {
    pub output: String,
    pub mode: String,
    pub position: String,
    pub scale: f64,
    pub transform: i64,
    pub vrr: Option<i64>,
}

pub fn monitors_dropin_file() -> PathBuf {
    env::config_dir().join("hypr").join("monitors.lua")
}

fn lua_escape_str(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for ch in s.chars() {
        match ch {
            '\\' => out.push_str("\\\\"),
            '"' => out.push_str("\\\""),
            '\n' | '\r' | '\0' => {}
            other => out.push(other),
        }
    }
    out
}

pub fn format_scale_lua(scale: f64) -> String {
    let clamped = if scale.is_finite() {
        scale.clamp(0.5, 4.0)
    } else {
        1.0
    };
    let s = format!("{clamped:.4}");
    let s = s.trim_end_matches('0').trim_end_matches('.');
    if s.is_empty() {
        "1".to_string()
    } else {
        s.to_string()
    }
}

pub fn format_monitor_lua_call(entry: &MonitorDropinEntry) -> String {
    let out = lua_escape_str(entry.output.trim());
    let mode = lua_escape_str(if entry.mode.trim().is_empty() {
        "preferred"
    } else {
        entry.mode.trim()
    });
    let pos = lua_escape_str(if entry.position.trim().is_empty() {
        "auto"
    } else {
        entry.position.trim()
    });
    let scale = format_scale_lua(entry.scale);
    let transform = entry.transform.clamp(0, 7);
    let mut fields = vec![
        format!("output=\"{out}\""),
        format!("mode=\"{mode}\""),
        format!("position=\"{pos}\""),
        format!("scale={scale}"),
        format!("transform={transform}"),
    ];
    if let Some(vrr) = entry.vrr {
        fields.push(format!("vrr={}", vrr.clamp(0, 3)));
    }
    format!("hl.monitor({{{}}})", fields.join(", "))
}

pub fn format_monitors_lua(entries: &[MonitorDropinEntry]) -> String {
    let mut out = String::from(
        "-- clarity-settings-managed: display layout & scaling overrides\n",
    );
    for entry in entries {
        if entry.output.trim().is_empty() {
            continue;
        }
        out.push_str(&format_monitor_lua_call(entry));
        out.push('\n');
    }
    out
}

pub fn parse_monitors_lua_vrr(content: &str) -> HashMap<String, i64> {
    let mut map = HashMap::new();
    for line in content.lines() {
        let trimmed = line.trim();
        if !trimmed.starts_with("hl.monitor(") {
            continue;
        }
        let Some(out_pos) = trimmed.find("output=\"") else {
            continue;
        };
        let rest = &trimmed[out_pos + "output=\"".len()..];
        let Some(end_q) = rest.find('"') else {
            continue;
        };
        let output = &rest[..end_q];
        if let Some(vrr_pos) = trimmed.find("vrr=") {
            let vrest = &trimmed[vrr_pos + "vrr=".len()..];
            let digits: String = vrest
                .chars()
                .take_while(|c| c.is_ascii_digit())
                .collect();
            if let Ok(v) = digits.parse::<i64>() {
                map.insert(output.to_string(), v.clamp(0, 3));
            }
        }
    }
    map
}

pub fn read_monitors_dropin_vrr() -> HashMap<String, i64> {
    std::fs::read_to_string(monitors_dropin_file())
        .map(|text| parse_monitors_lua_vrr(&text))
        .unwrap_or_default()
}

pub fn write_monitors_dropin(entries: &[MonitorDropinEntry]) -> std::io::Result<()> {
    let content = format_monitors_lua(entries);
    write_text_atomic(monitors_dropin_file(), &content)
}

pub fn remove_monitors_dropin() -> std::io::Result<()> {
    match std::fs::remove_file(monitors_dropin_file()) {
        Ok(()) => Ok(()),
        Err(err) if err.kind() == std::io::ErrorKind::NotFound => Ok(()),
        Err(err) => Err(err),
    }
}

pub fn cjk_fontconfig_file() -> PathBuf {
    env::config_dir()
        .join("fontconfig")
        .join("conf.d")
        .join("65-clarity-fonts.conf")
}

fn xml_escape(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for ch in s.chars() {
        match ch {
            '&' => out.push_str("&amp;"),
            '<' => out.push_str("&lt;"),
            '>' => out.push_str("&gt;"),
            '"' => out.push_str("&quot;"),
            '\'' => out.push_str("&apos;"),
            '\n' | '\r' | '\0' => {}
            other => out.push(other),
        }
    }
    out
}

pub fn format_cjk_fontconfig_xml(ui_font: &str, mono_font: &str, cjk_font: &str) -> String {
    let ui = xml_escape(if ui_font.trim().is_empty() {
        "Inter"
    } else {
        ui_font.trim()
    });
    let mono = xml_escape(if mono_font.trim().is_empty() {
        "JetBrains Mono"
    } else {
        mono_font.trim()
    });
    let cjk = xml_escape(cjk_font.trim());
    format!(
        "<?xml version=\"1.0\"?>\n\
<!DOCTYPE fontconfig SYSTEM \"urn:fontconfig:fonts.dtd\">\n\
<!-- clarity-settings-managed: CJK fallback font preference -->\n\
<fontconfig>\n\
  <match target=\"pattern\">\n\
    <test qual=\"any\" name=\"family\">\n\
      <string>sans-serif</string>\n\
    </test>\n\
    <edit name=\"family\" mode=\"prepend\" binding=\"strong\">\n\
      <string>{ui}</string>\n\
      <string>{cjk}</string>\n\
    </edit>\n\
  </match>\n\
  <match target=\"pattern\">\n\
    <test qual=\"any\" name=\"family\">\n\
      <string>serif</string>\n\
    </test>\n\
    <edit name=\"family\" mode=\"prepend\" binding=\"strong\">\n\
      <string>{cjk}</string>\n\
    </edit>\n\
  </match>\n\
  <match target=\"pattern\">\n\
    <test qual=\"any\" name=\"family\">\n\
      <string>monospace</string>\n\
    </test>\n\
    <edit name=\"family\" mode=\"prepend\" binding=\"strong\">\n\
      <string>{mono}</string>\n\
      <string>{cjk}</string>\n\
    </edit>\n\
  </match>\n\
</fontconfig>\n"
    )
}

pub fn write_cjk_fontconfig_at(
    path: &Path,
    ui_font: &str,
    mono_font: &str,
    cjk_font: &str,
) -> std::io::Result<()> {
    if cjk_font.trim().is_empty() {
        return match std::fs::remove_file(path) {
            Ok(()) => Ok(()),
            Err(err) if err.kind() == std::io::ErrorKind::NotFound => Ok(()),
            Err(err) => Err(err),
        };
    }
    let xml = format_cjk_fontconfig_xml(ui_font, mono_font, cjk_font);
    write_text_atomic(path, &xml)
}

pub fn write_cjk_fontconfig(ui_font: &str, mono_font: &str, cjk_font: &str) -> std::io::Result<()> {
    write_cjk_fontconfig_at(&cjk_fontconfig_file(), ui_font, mono_font, cjk_font)
}

pub fn touchpad_script() -> PathBuf {
    env::config_dir()
        .join("hypr")
        .join("scripts")
        .join("touchpad-toggle.sh")
}

pub fn touchpad_state() -> PathBuf {
    env::cache_dir().join("hypr_touchpad_state")
}

fn local_bin(name: &str) -> PathBuf {
    env::home_dir().join(".local").join("bin").join(name)
}

pub fn desktop_helper_path() -> PathBuf {
    local_bin("clarity-desktop-helper")
}

pub fn autostart_helper_path() -> PathBuf {
    local_bin("clarity-autostart-helper")
}

pub fn keybinds_helper_path() -> PathBuf {
    local_bin("clarity-keybinds-helper")
}

pub fn network_app_path() -> PathBuf {
    local_bin("clarity-network")
}

pub fn clarity_updater_path() -> PathBuf {
    local_bin("clarity-updater")
}

fn read_settings_result_at(path: &Path) -> Result<Value, String> {
    let text = match std::fs::read_to_string(path) {
        Ok(text) => text,
        Err(err) if err.kind() == std::io::ErrorKind::NotFound => return Ok(json!({})),
        Err(err) => return Err(format!("read failed: {err}")),
    };
    let value: Value = serde_json::from_str(&text).map_err(|err| format!("invalid JSON: {err}"))?;
    if value.is_object() {
        Ok(value)
    } else {
        Err("root JSON value is not an object".to_string())
    }
}

fn read_settings_at(path: &Path) -> Value {
    read_settings_result_at(path).unwrap_or_else(|_| json!({}))
}

pub fn read_settings() -> Value {
    read_settings_at(&settings_file())
}

static SETTINGS_DISK_LOCK: std::sync::Mutex<()> = std::sync::Mutex::new(());

struct FileLockGuard {
    file: std::fs::File,
}

impl FileLockGuard {
    fn acquire(path: &Path) -> std::io::Result<Self> {
        use std::os::unix::io::AsRawFd;
        let lock_path = {
            let mut os = path.as_os_str().to_os_string();
            os.push(".lock");
            PathBuf::from(os)
        };
        if let Some(parent) = lock_path.parent() {
            if !parent.as_os_str().is_empty() {
                std::fs::create_dir_all(parent)?;
            }
        }
        let file = std::fs::OpenOptions::new()
            .create(true)
            .write(true)
            .open(&lock_path)?;
        let fd = file.as_raw_fd();
        loop {
            let rc = unsafe { libc::flock(fd, libc::LOCK_EX) };
            if rc == 0 {
                return Ok(Self { file });
            }
            let err = std::io::Error::last_os_error();
            if err.kind() == std::io::ErrorKind::Interrupted {
                continue;
            }
            return Err(err);
        }
    }
}

impl Drop for FileLockGuard {
    fn drop(&mut self) {
        use std::os::unix::io::AsRawFd;
        unsafe {
            let _ = libc::flock(self.file.as_raw_fd(), libc::LOCK_UN);
        }
    }
}

fn write_setting_disk_at(path: &Path, key: &str, value: &Value) {
    let _guard = SETTINGS_DISK_LOCK
        .lock()
        .unwrap_or_else(|e| e.into_inner());
    let _file_lock = match FileLockGuard::acquire(path) {
        Ok(guard) => guard,
        Err(err) => {
            eprintln!(
                "clarity-settings: refusing to update {} without lock: {err}",
                path.display()
            );
            return;
        }
    };
    let mut data = match read_settings_result_at(path) {
        Ok(value) => value,
        Err(reason) => {
            eprintln!(
                "clarity-settings: refusing to overwrite unreadable/corrupt {}: {reason}",
                path.display()
            );
            return;
        }
    };
    let Some(obj) = data.as_object_mut() else {
        return;
    };
    obj.insert(key.to_string(), value.clone());
    let content = match serde_json::to_string_pretty(&data) {
        Ok(text) => format!("{text}\n"),
        Err(_) => return,
    };
    let _ = write_text_atomic(path, &content);
}

pub fn write_setting_disk(key: &str, value: &Value) {
    write_setting_disk_at(&settings_file(), key, value);
}

fn pref_raw(value: &Value) -> String {
    match value {
        Value::Bool(b) => {
            if *b {
                "true".to_string()
            } else {
                "false".to_string()
            }
        }
        Value::String(s) => s.clone(),
        Value::Number(n) => n.to_string(),
        Value::Null => "null".to_string(),
        other => other.to_string(),
    }
}

/// Update live Quickshell state via IPC and fall back to disk persistence.
pub fn push_shell_pref(key: &str, value: Value) {
    let raw = pref_raw(&value);
    let key_owned = key.to_string();
    std::thread::spawn(move || {
        let mut ok = false;
        if let Some(qs_path) = which("qs") {
            let qs = qs_path.to_string_lossy().into_owned();
            let argv = vec![
                qs,
                "-c".to_string(),
                "clarity-shell".to_string(),
                "ipc".to_string(),
                "call".to_string(),
                "settings".to_string(),
                "applyPref".to_string(),
                key_owned.clone(),
                raw,
            ];
            let result = run_cmd_timeout(&argv, 3000, None);
            let out = result.stdout.trim().trim_matches('"');
            ok = result.success() && out == "ok";
        }
        if !ok {
            write_setting_disk(&key_owned, &value);
        }
    });
}

pub fn str_args(items: &[&str]) -> Vec<String> {
    items.iter().map(|s| (*s).to_string()).collect()
}

fn resolve_helper(explicit: &Path, name: &str) -> Option<String> {
    if explicit.is_file() {
        return Some(explicit.to_string_lossy().into_owned());
    }
    which(name).map(|p| p.to_string_lossy().into_owned())
}

fn invoke_helper(
    explicit: &Path,
    name: &str,
    missing_msg: &str,
    args: &[String],
    timeout_ms: u64,
) -> Value {
    let Some(helper) = resolve_helper(explicit, name) else {
        return json!({ "ok": false, "error": missing_msg });
    };
    match run_python_helper_json(&helper, args, timeout_ms) {
        Ok(value) => value,
        Err(err) => json!({ "ok": false, "error": err }),
    }
}

pub fn run_desktop_json(args: &[String], timeout_ms: u64) -> Value {
    invoke_helper(
        &desktop_helper_path(),
        "clarity-desktop-helper",
        "未找到 clarity-desktop-helper（请重新运行 install.sh）",
        args,
        timeout_ms,
    )
}

pub fn run_autostart_json(args: &[String], timeout_ms: u64) -> Value {
    invoke_helper(
        &autostart_helper_path(),
        "clarity-autostart-helper",
        "未找到 clarity-autostart-helper（请重新运行 install.sh）",
        args,
        timeout_ms,
    )
}

pub fn run_keybinds_json(args: &[String], timeout_ms: u64) -> Value {
    invoke_helper(
        &keybinds_helper_path(),
        "clarity-keybinds-helper",
        "未找到 clarity-keybinds-helper（请重新运行 install.sh）",
        args,
        timeout_ms,
    )
}

pub fn run_updater_json(args: &[String], timeout_ms: u64) -> Value {
    invoke_helper(
        &clarity_updater_path(),
        "clarity-updater",
        "未找到 clarity-updater（请重新运行 install.sh）",
        args,
        timeout_ms,
    )
}

/// Convenience accessors for JSON settings values.
pub fn json_bool(value: &Value, key: &str, default: bool) -> bool {
    value.get(key).and_then(Value::as_bool).unwrap_or(default)
}

pub fn json_i64(value: &Value, key: &str, default: i64) -> i64 {
    match value.get(key) {
        Some(Value::Number(n)) => {
            if let Some(i) = n.as_i64() {
                i
            } else if let Some(f) = n.as_f64() {
                f.round() as i64
            } else {
                default
            }
        }
        Some(Value::String(s)) => s.trim().parse::<f64>().map(|f| f.round() as i64).unwrap_or(default),
        Some(Value::Bool(b)) => {
            if *b {
                1
            } else {
                0
            }
        }
        _ => default,
    }
}

pub fn json_f64(value: &Value, key: &str, default: f64) -> f64 {
    match value.get(key) {
        Some(Value::Number(n)) => n.as_f64().unwrap_or(default),
        Some(Value::String(s)) => s.trim().parse::<f64>().unwrap_or(default),
        _ => default,
    }
}

pub fn json_str(value: &Value, key: &str, default: &str) -> String {
    match value.get(key) {
        Some(Value::String(s)) => s.clone(),
        Some(Value::Number(n)) => n.to_string(),
        Some(Value::Bool(b)) => {
            if *b {
                "true".to_string()
            } else {
                "false".to_string()
            }
        }
        _ => default.to_string(),
    }
}

pub fn json_string_or_empty(value: &Value, key: &str) -> String {
    match value.get(key) {
        Some(Value::String(s)) => s.clone(),
        _ => String::new(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::atomic::{AtomicU64, Ordering};

    static TEST_SEQ: AtomicU64 = AtomicU64::new(0);

    fn temp_dir(tag: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!(
            "clarity-settings-prefs-{tag}-{}-{}",
            std::process::id(),
            TEST_SEQ.fetch_add(1, Ordering::Relaxed)
        ));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).expect("create temp dir");
        dir
    }

    #[test]
    fn write_setting_disk_creates_missing_and_preserves_existing_keys() {
        let dir = temp_dir("create-preserve");
        let path = dir.join("settings.json");

        write_setting_disk_at(&path, "theme", &json!("dark"));
        assert_eq!(read_settings_at(&path), json!({ "theme": "dark" }));

        write_setting_disk_at(&path, "fontSize", &json!(14));
        assert_eq!(
            read_settings_at(&path),
            json!({ "theme": "dark", "fontSize": 14 })
        );

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn write_setting_disk_refuses_to_overwrite_corrupt_or_non_object_json() {
        let dir = temp_dir("corrupt");
        let corrupt = dir.join("corrupt.json");
        let raw_corrupt = "{not valid json";
        std::fs::write(&corrupt, raw_corrupt).expect("write corrupt file");
        assert!(read_settings_result_at(&corrupt).is_err());

        write_setting_disk_at(&corrupt, "theme", &json!("light"));
        assert_eq!(
            std::fs::read_to_string(&corrupt).expect("read back corrupt file"),
            raw_corrupt
        );

        let array_file = dir.join("array.json");
        let raw_array = "[1, 2, 3]";
        std::fs::write(&array_file, raw_array).expect("write array file");
        assert!(read_settings_result_at(&array_file).is_err());

        write_setting_disk_at(&array_file, "theme", &json!("light"));
        assert_eq!(
            std::fs::read_to_string(&array_file).expect("read back array file"),
            raw_array
        );

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn file_lock_guard_excludes_independent_open() {
        use std::os::unix::io::AsRawFd;
        let dir = temp_dir("flock");
        let path = dir.join("settings.json");
        let guard = FileLockGuard::acquire(&path).expect("acquire lock");
        let lock_path = dir.join("settings.json.lock");
        let probe = std::fs::OpenOptions::new()
            .create(true)
            .write(true)
            .open(&lock_path)
            .expect("open lock probe");
        let rc = unsafe { libc::flock(probe.as_raw_fd(), libc::LOCK_EX | libc::LOCK_NB) };
        assert_ne!(rc, 0, "second LOCK_NB must fail while guard is held");
        assert_eq!(
            std::io::Error::last_os_error().kind(),
            std::io::ErrorKind::WouldBlock
        );
        drop(guard);
        let rc_after = unsafe { libc::flock(probe.as_raw_fd(), libc::LOCK_EX | libc::LOCK_NB) };
        assert_eq!(rc_after, 0, "second LOCK_NB must succeed after drop");
        unsafe {
            let _ = libc::flock(probe.as_raw_fd(), libc::LOCK_UN);
        }
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn concurrent_write_setting_disk_updates_are_serialized() {
        let dir = temp_dir("concurrent");
        let path = dir.join("settings.json");
        let threads: Vec<_> = (0..32)
            .map(|i| {
                let path = path.clone();
                std::thread::spawn(move || {
                    write_setting_disk_at(&path, &format!("key_{i}"), &json!(i));
                })
            })
            .collect();
        for handle in threads {
            handle.join().expect("writer thread panicked");
        }
        let data = read_settings_at(&path);
        let obj = data.as_object().expect("settings root is object");
        assert_eq!(obj.len(), 32, "no concurrent updates may be lost");
        for i in 0..32 {
            assert_eq!(
                obj.get(&format!("key_{i}")),
                Some(&json!(i)),
                "missing value for key_{i}"
            );
        }
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn invoke_helper_preserves_structured_json_on_exit_code_2() {
        let dir = temp_dir("helper");
        let script = dir.join("conflict_helper.py");
        std::fs::write(
            &script,
            "import json, sys\nprint(json.dumps({'ok': False, 'conflict': True, 'duplicate': True, 'detail': 'existing-entry', 'code': 2}))\nsys.exit(2)\n",
        )
        .expect("write helper script");

        let result = invoke_helper(&script, "nonexistent-helper", "missing", &[], 10_000);
        assert_eq!(result["ok"], json!(false));
        assert_eq!(result["conflict"], json!(true));
        assert_eq!(result["duplicate"], json!(true));
        assert_eq!(result["detail"], json!("existing-entry"));
        assert_eq!(result["code"], json!(2));
        assert!(result.get("error").is_none());

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn invoke_helper_maps_runner_error_to_ok_false() {
        let dir = temp_dir("helper-err");
        let script = dir.join("bad_helper.py");
        std::fs::write(&script, "import sys\nsys.stderr.write('boom\\n')\nsys.exit(3)\n")
            .expect("write helper script");

        let result = invoke_helper(&script, "nonexistent-helper", "missing", &[], 10_000);
        assert_eq!(result["ok"], json!(false));
        assert_eq!(result["error"], json!("boom"));

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn user_locale_env_read_write_preserves_other_lines_and_validates() {
        let dir = temp_dir("locale-env");
        let path = dir.join("99-locale.conf");

        write_user_locale_env_at(&path, "zh_CN.UTF-8").expect("write locale");
        assert_eq!(
            read_user_locale_env_at(&path).as_deref(),
            Some("zh_CN.UTF-8")
        );

        std::fs::write(&path, "# user comment\nLC_TIME=C.UTF-8\nLANG=zh_CN.UTF-8\n")
            .expect("seed file");
        write_user_locale_env_at(&path, "en_US.UTF-8").expect("update locale");
        let text = std::fs::read_to_string(&path).expect("read back");
        assert!(text.contains("# user comment\n"));
        assert!(text.contains("LC_TIME=C.UTF-8\n"));
        assert!(text.contains("LANG=en_US.UTF-8\n"));
        assert!(!text.contains("zh_CN.UTF-8"));
        assert_eq!(
            read_user_locale_env_at(&path).as_deref(),
            Some("en_US.UTF-8")
        );

        assert!(write_user_locale_env_at(&path, "en_US.UTF-8\nEVIL=1").is_err());
        assert!(write_user_locale_env_at(&path, "").is_err());

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn monitors_lua_format_and_vrr_roundtrip() {
        let entries = vec![
            MonitorDropinEntry {
                output: "eDP-1".to_string(),
                mode: "1920x1080@60.00".to_string(),
                position: "0x0".to_string(),
                scale: 1.25,
                transform: 0,
                vrr: Some(2),
            },
            MonitorDropinEntry {
                output: "DP-1".to_string(),
                mode: "2560x1440@144.00".to_string(),
                position: "1920x0".to_string(),
                scale: 1.0,
                transform: 1,
                vrr: None,
            },
        ];
        let lua = format_monitors_lua(&entries);
        assert!(lua.starts_with("-- clarity-settings-managed"));
        assert!(lua.contains(
            "hl.monitor({output=\"eDP-1\", mode=\"1920x1080@60.00\", position=\"0x0\", scale=1.25, transform=0, vrr=2})"
        ));
        assert!(lua.contains(
            "hl.monitor({output=\"DP-1\", mode=\"2560x1440@144.00\", position=\"1920x0\", scale=1, transform=1})"
        ));
        let vrr_map = parse_monitors_lua_vrr(&lua);
        assert_eq!(vrr_map.get("eDP-1"), Some(&2));
        assert_eq!(vrr_map.get("DP-1"), None);
    }

    #[test]
    fn cjk_fontconfig_write_escapes_xml_and_cleans_up_when_empty() {
        let dir = temp_dir("fontconfig");
        let path = dir.join("65-clarity-fonts.conf");

        write_cjk_fontconfig_at(&path, "Inter", "JetBrains Mono", "Noto Sans & <CJK>")
            .expect("write fontconfig");
        let xml = std::fs::read_to_string(&path).expect("read xml");
        assert!(xml.contains("<string>Inter</string>"));
        assert!(xml.contains("<string>JetBrains Mono</string>"));
        assert!(xml.contains("<string>Noto Sans &amp; &lt;CJK&gt;</string>"));

        write_cjk_fontconfig_at(&path, "Inter", "JetBrains Mono", "")
            .expect("remove fontconfig on empty");
        assert!(!path.exists());

        let _ = std::fs::remove_dir_all(&dir);
    }
}
