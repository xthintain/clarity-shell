//! Settings persistence, Quickshell IPC bridge and Python helper invocation.

use std::path::{Path, PathBuf};

use clarity_common::env::{self, write_text_atomic};
use clarity_common::proc_util::{run_cmd_timeout, run_python_helper_json, which};
use serde_json::{json, Value};

pub fn settings_file() -> PathBuf {
    env::settings_file()
}

pub fn wallpaper_dir() -> PathBuf {
    env::config_dir().join("hypr").join("wallpapers")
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

fn read_settings_at(path: &Path) -> Value {
    if let Ok(text) = std::fs::read_to_string(path) {
        if let Ok(value) = serde_json::from_str::<Value>(&text) {
            if value.is_object() {
                return value;
            }
        }
    }
    json!({})
}

pub fn read_settings() -> Value {
    read_settings_at(&settings_file())
}

static SETTINGS_DISK_LOCK: std::sync::Mutex<()> = std::sync::Mutex::new(());

fn write_setting_disk_at(path: &Path, key: &str, value: &Value) {
    let _guard = SETTINGS_DISK_LOCK
        .lock()
        .unwrap_or_else(|e| e.into_inner());
    let mut data = read_settings_at(path);
    if let Some(obj) = data.as_object_mut() {
        obj.insert(key.to_string(), value.clone());
    } else {
        let mut map = serde_json::Map::new();
        map.insert(key.to_string(), value.clone());
        data = Value::Object(map);
    }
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
            ok = result.success();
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
}
