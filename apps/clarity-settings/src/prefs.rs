//! Settings persistence, Quickshell IPC bridge and Python helper invocation.

use std::collections::{HashMap, VecDeque};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Condvar, Mutex, Once, OnceLock};
use std::time::{Duration, Instant};

use clarity_common::env::{self, write_text_atomic};
use clarity_common::proc_util::{run_cmd_timeout, run_python_helper_json, which, CmdResult};
use serde_json::{json, Value};

pub const CLARITY_MANAGED_MARKER: &str = "clarity-settings-managed";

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
    let existing = match std::fs::read_to_string(path) {
        Ok(text) => text,
        Err(err) if err.kind() == std::io::ErrorKind::NotFound => String::new(),
        Err(err) => return Err(err),
    };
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
            c if c.is_control() => {}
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

fn backup_path_for(path: &Path) -> PathBuf {
    let mut os = path.as_os_str().to_os_string();
    os.push(".bak.pre-clarity");
    PathBuf::from(os)
}

/// If `path` exists and lacks the `clarity-settings-managed` marker, create a
/// one-time backup at `<path>.bak.pre-clarity` (without overwriting an existing
/// backup). Returns `Ok(Some(bak_path))` only when a new backup was created.
fn backup_unmanaged_file(path: &Path) -> std::io::Result<Option<PathBuf>> {
    use std::io::Write;
    let text = match std::fs::read_to_string(path) {
        Ok(t) => t,
        Err(err) if err.kind() == std::io::ErrorKind::NotFound => return Ok(None),
        Err(err) => return Err(err),
    };
    if text.contains(CLARITY_MANAGED_MARKER) {
        return Ok(None);
    }
    let bak = backup_path_for(path);
    let mut file = match std::fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(&bak)
    {
        Ok(f) => f,
        Err(err) if err.kind() == std::io::ErrorKind::AlreadyExists => return Ok(None),
        Err(err) => return Err(err),
    };
    if let Err(err) = file
        .write_all(text.as_bytes())
        .and_then(|()| file.sync_all())
    {
        let _ = std::fs::remove_file(&bak);
        return Err(err);
    }
    Ok(Some(bak))
}

/// Remove `path` only if it contains `clarity-settings-managed`. Returns `Ok(())`
/// when missing, and `Err` when the file exists without the managed marker.
fn remove_managed_file(path: &Path) -> std::io::Result<()> {
    let text = match std::fs::read_to_string(path) {
        Ok(t) => t,
        Err(err) if err.kind() == std::io::ErrorKind::NotFound => return Ok(()),
        Err(err) => return Err(err),
    };
    if !text.contains(CLARITY_MANAGED_MARKER) {
        return Err(std::io::Error::new(
            std::io::ErrorKind::PermissionDenied,
            format!(
                "拒绝删除非 Clarity 管理的文件：{}（缺少 {CLARITY_MANAGED_MARKER} 标记）",
                path.display()
            ),
        ));
    }
    match std::fs::remove_file(path) {
        Ok(()) => Ok(()),
        Err(err) if err.kind() == std::io::ErrorKind::NotFound => Ok(()),
        Err(err) => Err(err),
    }
}

fn unescape_lua_str(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    let mut chars = s.chars();
    while let Some(ch) = chars.next() {
        if ch == '\\' {
            match chars.next() {
                Some('\\') => out.push('\\'),
                Some('"') => out.push('"'),
                Some('\'') => out.push('\''),
                Some('n') => out.push('\n'),
                Some('r') => out.push('\r'),
                Some('t') => out.push('\t'),
                Some(other) => {
                    out.push(other);
                }
                None => {}
            }
        } else {
            out.push(ch);
        }
    }
    out
}

/// Parse a Lua quoted string starting at `input[0]` (must be `"` or `'`).
/// Returns `(unescaped_value, bytes_consumed)`.
fn parse_lua_quoted(input: &str) -> Option<(String, usize)> {
    let mut iter = input.char_indices();
    let (_, quote) = iter.next()?;
    if quote != '"' && quote != '\'' {
        return None;
    }
    let start = quote.len_utf8();
    let mut escaped = false;
    for (idx, ch) in iter {
        if escaped {
            escaped = false;
            continue;
        }
        if ch == '\\' {
            escaped = true;
            continue;
        }
        if ch == quote {
            let inner = &input[start..idx];
            return Some((unescape_lua_str(inner), idx + ch.len_utf8()));
        }
    }
    None
}

/// Parse top-level `key = value` pairs from the body of a Lua table `{ ... }`,
/// ignoring comments and never matching inside quoted string literals.
fn parse_lua_table_fields(body: &str) -> HashMap<String, (String, bool)> {
    let mut fields = HashMap::new();
    let bytes = body.as_bytes();
    let len = bytes.len();
    let mut i = 0usize;

    let skip_ws_and_comments = |mut pos: usize| -> usize {
        while pos < len {
            let b = bytes[pos];
            if b.is_ascii_whitespace() || b == b',' || b == b';' {
                pos += 1;
            } else if b == b'-' && pos + 1 < len && bytes[pos + 1] == b'-' {
                pos += 2;
                if pos + 1 < len && bytes[pos] == b'[' && bytes[pos + 1] == b'[' {
                    pos += 2;
                    while pos + 1 < len && !(bytes[pos] == b']' && bytes[pos + 1] == b']') {
                        pos += 1;
                    }
                    pos = (pos + 2).min(len);
                } else {
                    while pos < len && bytes[pos] != b'\n' {
                        pos += 1;
                    }
                }
            } else {
                break;
            }
        }
        pos
    };

    while i < len {
        i = skip_ws_and_comments(i);
        if i >= len {
            break;
        }
        // Parse identifier key
        let key_start = i;
        while i < len && (bytes[i].is_ascii_alphanumeric() || bytes[i] == b'_') {
            i += 1;
        }
        if i == key_start {
            // Skip unexpected token (including string literals or nested braces)
            if bytes[i] == b'"' || bytes[i] == b'\'' {
                if let Some((_, consumed)) = parse_lua_quoted(&body[i..]) {
                    i += consumed;
                    continue;
                }
            }
            i += 1;
            continue;
        }
        let key = &body[key_start..i];
        i = skip_ws_and_comments(i);
        if i >= len || bytes[i] != b'=' {
            continue;
        }
        i += 1;
        while i < len && bytes[i].is_ascii_whitespace() {
            i += 1;
        }
        if i >= len {
            break;
        }
        if bytes[i] == b'"' || bytes[i] == b'\'' {
            if let Some((val, consumed)) = parse_lua_quoted(&body[i..]) {
                fields.insert(key.to_string(), (val, true));
                i += consumed;
            } else {
                break;
            }
        } else {
            let val_start = i;
            let mut depth = 0usize;
            while i < len {
                let b = bytes[i];
                if b == b'"' || b == b'\'' {
                    if let Some((_, consumed)) = parse_lua_quoted(&body[i..]) {
                        i += consumed;
                        continue;
                    }
                    break;
                }
                if b == b'-' && i + 1 < len && bytes[i + 1] == b'-' {
                    break;
                }
                if b == b'{' {
                    depth += 1;
                } else if b == b'}' {
                    if depth == 0 {
                        break;
                    }
                    depth -= 1;
                } else if depth == 0 && (b == b',' || b == b';') {
                    break;
                }
                i += 1;
            }
            let raw = body[val_start..i].trim();
            if !raw.is_empty() {
                fields.insert(key.to_string(), (raw.to_string(), false));
            }
        }
    }
    fields
}

/// Extract all `hl.monitor({ ... })` table bodies from Lua source, supporting
/// single-line and multi-line calls, escaped quotes inside strings, and comments.
fn extract_hl_monitor_tables(content: &str) -> Vec<&str> {
    let mut tables = Vec::new();
    let bytes = content.as_bytes();
    let len = bytes.len();
    let mut i = 0usize;

    while i < len {
        // Skip comments
        if bytes[i] == b'-' && i + 1 < len && bytes[i + 1] == b'-' {
            i += 2;
            if i + 1 < len && bytes[i] == b'[' && bytes[i + 1] == b'[' {
                i += 2;
                while i + 1 < len && !(bytes[i] == b']' && bytes[i + 1] == b']') {
                    i += 1;
                }
                i = (i + 2).min(len);
            } else {
                while i < len && bytes[i] != b'\n' {
                    i += 1;
                }
            }
            continue;
        }
        // Skip string literals
        if bytes[i] == b'"' || bytes[i] == b'\'' {
            if let Some((_, consumed)) = parse_lua_quoted(&content[i..]) {
                i += consumed;
                continue;
            }
            i += 1;
            continue;
        }
        // Match `hl.monitor` at identifier boundary
        if content[i..].starts_with("hl.monitor") {
            let prev_is_ident = i > 0
                && (bytes[i - 1].is_ascii_alphanumeric() || bytes[i - 1] == b'_');
            if !prev_is_ident {
                let mut j = i + "hl.monitor".len();
                while j < len && bytes[j].is_ascii_whitespace() {
                    j += 1;
                }
                if j < len && bytes[j] == b'(' {
                    j += 1;
                    while j < len && bytes[j].is_ascii_whitespace() {
                        j += 1;
                    }
                    if j < len && bytes[j] == b'{' {
                        let body_start = j + 1;
                        let mut k = body_start;
                        let mut depth = 1usize;
                        while k < len && depth > 0 {
                            let b = bytes[k];
                            if b == b'"' || b == b'\'' {
                                if let Some((_, consumed)) = parse_lua_quoted(&content[k..]) {
                                    k += consumed;
                                    continue;
                                }
                                k += 1;
                                continue;
                            }
                            if b == b'-' && k + 1 < len && bytes[k + 1] == b'-' {
                                k += 2;
                                if k + 1 < len && bytes[k] == b'[' && bytes[k + 1] == b'[' {
                                    k += 2;
                                    while k + 1 < len
                                        && !(bytes[k] == b']' && bytes[k + 1] == b']')
                                    {
                                        k += 1;
                                    }
                                    k = (k + 2).min(len);
                                } else {
                                    while k < len && bytes[k] != b'\n' {
                                        k += 1;
                                    }
                                }
                                continue;
                            }
                            if b == b'{' {
                                depth += 1;
                            } else if b == b'}' {
                                depth -= 1;
                                if depth == 0 {
                                    tables.push(&content[body_start..k]);
                                    k += 1;
                                    break;
                                }
                            }
                            k += 1;
                        }
                        i = k;
                        continue;
                    }
                }
            }
        }
        // Advance safely to the next char boundary
        let ch_len = content[i..].chars().next().map(|c| c.len_utf8()).unwrap_or(1);
        i += ch_len;
    }
    tables
}

pub fn parse_monitors_lua_entries(content: &str) -> Vec<MonitorDropinEntry> {
    let mut entries = Vec::new();
    for table in extract_hl_monitor_tables(content) {
        let fields = parse_lua_table_fields(table);
        let Some((output, _)) = fields.get("output") else {
            continue;
        };
        if output.trim().is_empty() {
            continue;
        }
        let mode = fields
            .get("mode")
            .map(|(v, _)| v.clone())
            .filter(|s| !s.trim().is_empty())
            .unwrap_or_else(|| "preferred".to_string());
        let position = fields
            .get("position")
            .map(|(v, _)| v.clone())
            .filter(|s| !s.trim().is_empty())
            .unwrap_or_else(|| "auto".to_string());
        let scale = fields
            .get("scale")
            .and_then(|(v, is_str)| if *is_str { None } else { v.parse::<f64>().ok() })
            .filter(|f| f.is_finite())
            .map(|f| f.clamp(0.5, 4.0))
            .unwrap_or(1.0);
        let transform = fields
            .get("transform")
            .and_then(|(v, is_str)| if *is_str { None } else { v.parse::<i64>().ok() })
            .map(|t| t.clamp(0, 7))
            .unwrap_or(0);
        let vrr = fields.get("vrr").and_then(|(v, is_str)| {
            if *is_str {
                None
            } else {
                v.parse::<i64>().ok().map(|n| n.clamp(0, 3))
            }
        });
        let entry = MonitorDropinEntry {
            output: output.clone(),
            mode,
            position,
            scale,
            transform,
            vrr,
        };
        if let Some(slot) = entries
            .iter_mut()
            .find(|e: &&mut MonitorDropinEntry| e.output == entry.output)
        {
            *slot = entry;
        } else {
            entries.push(entry);
        }
    }
    entries
}

pub fn parse_monitors_lua_vrr(content: &str) -> HashMap<String, i64> {
    let mut map = HashMap::new();
    for entry in parse_monitors_lua_entries(content) {
        if let Some(vrr) = entry.vrr {
            map.insert(entry.output, vrr);
        }
    }
    map
}

pub fn merge_monitor_entries(
    existing: &[MonitorDropinEntry],
    updates: &[MonitorDropinEntry],
) -> Vec<MonitorDropinEntry> {
    let mut merged = existing.to_vec();
    for upd in updates {
        if upd.output.trim().is_empty() {
            continue;
        }
        if let Some(slot) = merged.iter_mut().find(|e| e.output == upd.output) {
            *slot = upd.clone();
        } else {
            merged.push(upd.clone());
        }
    }
    merged
}

pub fn read_monitors_dropin_vrr() -> HashMap<String, i64> {
    std::fs::read_to_string(monitors_dropin_file())
        .map(|text| parse_monitors_lua_vrr(&text))
        .unwrap_or_default()
}

struct MonitorsDropinState {
    output_gen: HashMap<String, u64>,
    min_reset_gen: u64,
}

impl MonitorsDropinState {
    fn new() -> Self {
        Self {
            output_gen: HashMap::new(),
            min_reset_gen: 0,
        }
    }

    fn fence_reset(&mut self, reset_gen: u64) {
        self.min_reset_gen = self.min_reset_gen.max(reset_gen);
        for v in self.output_gen.values_mut() {
            *v = (*v).max(reset_gen);
        }
    }

    fn floor_for(&self, output: &str) -> u64 {
        self.output_gen
            .get(output)
            .copied()
            .unwrap_or(0)
            .max(self.min_reset_gen)
    }
}

pub enum MonitorApplyResult {
    Applied { backup: Option<PathBuf> },
    Stale,
    HyprFailed(CmdResult),
    SaveFailed { err: String },
}

static MONITORS_DROPIN_STATE: OnceLock<Mutex<MonitorsDropinState>> = OnceLock::new();
static MONITORS_WRITE_GEN: AtomicU64 = AtomicU64::new(1);

fn monitors_dropin_state() -> &'static Mutex<MonitorsDropinState> {
    MONITORS_DROPIN_STATE.get_or_init(|| Mutex::new(MonitorsDropinState::new()))
}

pub fn next_monitors_write_gen() -> u64 {
    MONITORS_WRITE_GEN.fetch_add(1, Ordering::Relaxed)
}

#[cfg(test)]
pub fn write_monitors_dropin_at(
    path: &Path,
    entries: &[MonitorDropinEntry],
) -> std::io::Result<Option<PathBuf>> {
    let backup = backup_unmanaged_file(path)?;
    let content = format_monitors_lua(entries);
    write_text_atomic(path, &content)?;
    Ok(backup)
}

fn write_monitor_dropin_merged_locked(
    state: &mut MonitorsDropinState,
    path: &Path,
    changed: &MonitorDropinEntry,
    connected_snapshot: &[MonitorDropinEntry],
    seq: u64,
) -> std::io::Result<(bool, Option<PathBuf>)> {
    if seq < state.floor_for(&changed.output) {
        return Ok((false, None));
    }
    let existing_text = match std::fs::read_to_string(path) {
        Ok(t) => Some(t),
        Err(err) if err.kind() == std::io::ErrorKind::NotFound => None,
        Err(err) => return Err(err),
    };
    let backup = backup_unmanaged_file(path)?;
    let existing_entries = match existing_text {
        Some(ref t) if t.contains(CLARITY_MANAGED_MARKER) => parse_monitors_lua_entries(t),
        _ => Vec::new(),
    };
    // Preserve disconnected/disabled entries already in monitors.lua; seed any
    // connected outputs missing from the file, and always update `changed`.
    let mut merged = existing_entries;
    for snap in connected_snapshot {
        if snap.output.trim().is_empty() || snap.output == changed.output {
            continue;
        }
        if !merged.iter().any(|e| e.output == snap.output) {
            merged.push(snap.clone());
        }
    }
    merged = merge_monitor_entries(&merged, std::slice::from_ref(changed));
    let content = format_monitors_lua(&merged);
    write_text_atomic(path, &content)?;
    state.output_gen.insert(changed.output.clone(), seq);
    Ok((true, backup))
}

#[cfg(test)]
pub fn write_monitor_dropin_merged_at(
    path: &Path,
    changed: &MonitorDropinEntry,
    connected_snapshot: &[MonitorDropinEntry],
    seq: u64,
) -> std::io::Result<(bool, Option<PathBuf>)> {
    let mut state = monitors_dropin_state()
        .lock()
        .unwrap_or_else(|e| e.into_inner());
    write_monitor_dropin_merged_locked(&mut state, path, changed, connected_snapshot, seq)
}

/// Serialize the generation fence check, live `hyprctl eval`, and atomic
/// `monitors.lua` merge under `state_lock` so overlapping edits or resets
/// cannot apply out of order or persist rejected configurations.
fn apply_and_persist_monitor_dropin_with_state(
    state_lock: &Mutex<MonitorsDropinState>,
    dropin_path: &Path,
    entry: &MonitorDropinEntry,
    connected_snapshot: &[MonitorDropinEntry],
    seq: u64,
    hypr_timeout_ms: u64,
) -> MonitorApplyResult {
    let mut state = state_lock.lock().unwrap_or_else(|e| e.into_inner());
    if seq < state.floor_for(&entry.output) {
        return MonitorApplyResult::Stale;
    }
    let lua_call = format_monitor_lua_call(entry);
    let rc = run_cmd_timeout(&["hyprctl", "eval", &lua_call], hypr_timeout_ms, None);
    if !rc.success() {
        return MonitorApplyResult::HyprFailed(rc);
    }
    match write_monitor_dropin_merged_locked(
        &mut state,
        dropin_path,
        entry,
        connected_snapshot,
        seq,
    ) {
        Ok((true, backup)) => MonitorApplyResult::Applied { backup },
        Ok((false, _)) => MonitorApplyResult::Stale,
        Err(err) => MonitorApplyResult::SaveFailed {
            err: err.to_string(),
        },
    }
}

pub fn apply_and_persist_monitor_dropin(
    entry: &MonitorDropinEntry,
    connected_snapshot: &[MonitorDropinEntry],
    seq: u64,
    hypr_timeout_ms: u64,
) -> MonitorApplyResult {
    apply_and_persist_monitor_dropin_with_state(
        monitors_dropin_state(),
        &monitors_dropin_file(),
        entry,
        connected_snapshot,
        seq,
        hypr_timeout_ms,
    )
}

pub fn remove_monitors_dropin_at(path: &Path) -> std::io::Result<()> {
    remove_managed_file(path)
}

pub enum MonitorResetResult {
    Reset { eval_errs: Vec<String> },
    Stale,
    RemoveFailed(String),
}

/// Check the reset generation fence under the caller-held lock, remove
/// `monitors.lua`, advance the fence, and run the live `hyprctl eval` default
/// reset loop for all `outputs`. Returns `MonitorResetResult::Stale` without
/// touching disk or Hyprland when a newer write generation exists.
fn reset_and_remove_monitors_dropin_with_state(
    state: &mut MonitorsDropinState,
    path: &Path,
    outputs: &[(String, Option<i64>)],
    reset_gen: u64,
    hypr_timeout_ms: u64,
) -> MonitorResetResult {
    let max_gen = state
        .output_gen
        .values()
        .copied()
        .fold(state.min_reset_gen, u64::max);
    if reset_gen < max_gen {
        return MonitorResetResult::Stale;
    }
    if let Err(err) = remove_monitors_dropin_at(path) {
        return MonitorResetResult::RemoveFailed(err.to_string());
    }
    state.fence_reset(reset_gen);
    let mut eval_errs: Vec<String> = Vec::new();
    for (out, vrr_reset) in outputs {
        let call = format_monitor_lua_call(&MonitorDropinEntry {
            output: out.clone(),
            mode: "preferred".to_string(),
            position: "auto".to_string(),
            scale: 1.0,
            transform: 0,
            vrr: *vrr_reset,
        });
        let res = run_cmd_timeout(&["hyprctl", "eval", &call], hypr_timeout_ms, None);
        if !res.success() {
            eval_errs.push(format!("{out}: {}", format_cmd_failure(&res)));
        }
    }
    MonitorResetResult::Reset { eval_errs }
}

/// Remove `monitors.lua`, advance the reset generation fence, and run the
/// live `hyprctl eval` default reset loop for all `outputs` while holding
/// `MONITORS_DROPIN_STATE` so concurrent edits cannot be clobbered after
/// persisting.
pub fn reset_and_remove_monitors_dropin(
    outputs: &[(String, Option<i64>)],
    reset_gen: u64,
    hypr_timeout_ms: u64,
) -> MonitorResetResult {
    let mut state = monitors_dropin_state()
        .lock()
        .unwrap_or_else(|e| e.into_inner());
    reset_and_remove_monitors_dropin_with_state(
        &mut state,
        &monitors_dropin_file(),
        outputs,
        reset_gen,
        hypr_timeout_ms,
    )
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
            c if c.is_control() => {}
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
    <edit name=\"family\" mode=\"append\">\n\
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
) -> std::io::Result<Option<PathBuf>> {
    if cjk_font.trim().is_empty() {
        remove_managed_file(path)?;
        return Ok(None);
    }
    let backup = backup_unmanaged_file(path)?;
    let xml = format_cjk_fontconfig_xml(ui_font, mono_font, cjk_font);
    write_text_atomic(path, &xml)?;
    Ok(backup)
}

pub fn write_cjk_fontconfig(
    ui_font: &str,
    mono_font: &str,
    cjk_font: &str,
) -> std::io::Result<Option<PathBuf>> {
    write_cjk_fontconfig_at(&cjk_fontconfig_file(), ui_font, mono_font, cjk_font)
}

const CLARITY_DBUS_EXEC_MARKER: &str = "clarity-files --dbus-service";

/// Synchronize user-level `org.freedesktop.FileManager1.service` and
/// `xfce4/helpers.rc` when the default file manager changes.
///
/// - When switching away from `io.clarity.Files.desktop`, removes the user
///   D-Bus service file ONLY if it contains `clarity-files --dbus-service`,
///   and removes `FileManager=clarity-files` from `xfce4/helpers.rc`.
/// - When switching back to `io.clarity.Files.desktop`, restores the user
///   D-Bus service file and updates `xfce4/helpers.rc`.
pub fn sync_file_manager_dbus_service_at(
    desktop_id: &str,
    dbus_svc: &Path,
    xfce_helpers: &Path,
    clarity_files_bin: &Path,
    create_xfce_if_missing: bool,
) -> std::io::Result<bool> {
    let mut changed = false;
    let is_clarity = desktop_id.trim() == "io.clarity.Files.desktop";
    if is_clarity {
        let desired = format!(
            "[D-BUS Service]\nName=org.freedesktop.FileManager1\nExec={} --dbus-service\n",
            clarity_files_bin.to_string_lossy()
        );
        let needs_write = match std::fs::read_to_string(dbus_svc) {
            Ok(existing) => existing != desired,
            Err(err) if err.kind() == std::io::ErrorKind::NotFound => true,
            Err(err) => return Err(err),
        };
        if needs_write {
            write_text_atomic(dbus_svc, &desired)?;
            changed = true;
        }
        if xfce_helpers.is_file() || create_xfce_if_missing {
            let existing = match std::fs::read_to_string(xfce_helpers) {
                Ok(t) => t,
                Err(err) if err.kind() == std::io::ErrorKind::NotFound => String::new(),
                Err(err) => return Err(err),
            };
            let mut lines: Vec<String> = Vec::new();
            let mut replaced = false;
            for line in existing.lines() {
                if line.trim_start().starts_with("FileManager=") {
                    if !replaced {
                        lines.push("FileManager=clarity-files".to_string());
                        replaced = true;
                    }
                } else {
                    lines.push(line.to_string());
                }
            }
            if !replaced {
                lines.push("FileManager=clarity-files".to_string());
            }
            let content = format!("{}\n", lines.join("\n"));
            if content != existing {
                write_text_atomic(xfce_helpers, &content)?;
                changed = true;
            }
        }
    } else {
        match std::fs::read_to_string(dbus_svc) {
            Ok(existing) if existing.contains(CLARITY_DBUS_EXEC_MARKER) => {
                match std::fs::remove_file(dbus_svc) {
                    Ok(()) => changed = true,
                    Err(err) if err.kind() == std::io::ErrorKind::NotFound => {}
                    Err(err) => return Err(err),
                }
            }
            Ok(_) => {}
            Err(err) if err.kind() == std::io::ErrorKind::NotFound => {}
            Err(err) => return Err(err),
        }
        match std::fs::read_to_string(xfce_helpers) {
            Ok(existing) => {
                let remaining: Vec<&str> = existing
                    .lines()
                    .filter(|line| line.trim() != "FileManager=clarity-files")
                    .collect();
                if remaining.len() != existing.lines().count() {
                    if remaining.iter().all(|l| l.trim().is_empty()) {
                        match std::fs::remove_file(xfce_helpers) {
                            Ok(()) => changed = true,
                            Err(err) if err.kind() == std::io::ErrorKind::NotFound => {}
                            Err(err) => return Err(err),
                        }
                    } else {
                        let content = format!("{}\n", remaining.join("\n"));
                        write_text_atomic(xfce_helpers, &content)?;
                        changed = true;
                    }
                }
            }
            Err(err) if err.kind() == std::io::ErrorKind::NotFound => {}
            Err(err) => return Err(err),
        }
    }
    Ok(changed)
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ThunarMaskAction {
    Mask,
    Unmask,
    Noop,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
struct ThunarMaskFlags {
    persistent: bool,
    runtime: bool,
}

impl ThunarMaskFlags {
    fn any(self) -> bool {
        self.persistent || self.runtime
    }
}

pub fn classify_thunar_mask_action(desktop_id: &str) -> ThunarMaskAction {
    match desktop_id.trim() {
        "io.clarity.Files.desktop" => ThunarMaskAction::Mask,
        "thunar.desktop" | "org.xfce.Thunar.desktop" => ThunarMaskAction::Unmask,
        _ => ThunarMaskAction::Noop,
    }
}

fn classify_thunar_mask_flags(
    is_enabled_stdout: &str,
    persistent_symlink_is_dev_null: bool,
    runtime_symlink_is_dev_null: bool,
) -> ThunarMaskFlags {
    let state = is_enabled_stdout.trim();
    ThunarMaskFlags {
        persistent: state == "masked" || persistent_symlink_is_dev_null,
        runtime: state == "masked-runtime" || runtime_symlink_is_dev_null,
    }
}

fn thunar_mask_symlink_exists() -> (bool, bool) {
    let persistent_link = env::config_dir()
        .join("systemd")
        .join("user")
        .join("thunar.service");
    let persistent = std::fs::read_link(persistent_link)
        .is_ok_and(|target| target == Path::new("/dev/null"));
    let runtime = std::env::var_os("XDG_RUNTIME_DIR")
        .filter(|v| !v.is_empty())
        .map(|dir| {
            PathBuf::from(dir)
                .join("systemd")
                .join("user")
                .join("thunar.service")
        })
        .is_some_and(|link| {
            std::fs::read_link(link).is_ok_and(|target| target == Path::new("/dev/null"))
        });
    (persistent, runtime)
}

fn format_cmd_failure(res: &CmdResult) -> String {
    if res.timed_out {
        return "timed out".to_string();
    }
    let stderr = res.stderr.trim();
    if !stderr.is_empty() {
        return stderr.lines().next().unwrap_or(stderr).to_string();
    }
    let stdout = res.stdout.trim();
    if !stdout.is_empty() {
        return stdout.lines().next().unwrap_or(stdout).to_string();
    }
    format!("exit code {}", res.code)
}

fn unit_files_contains_thunar(stdout: &str) -> bool {
    stdout.lines().any(|line| {
        line.split_whitespace()
            .next()
            .is_some_and(|unit| unit == "thunar.service")
    })
}

fn thunar_service_mask_flags() -> ThunarMaskFlags {
    let enabled = run_cmd_timeout(
        &["systemctl", "--user", "is-enabled", "thunar.service"],
        3000,
        None,
    );
    let (persistent, runtime) = thunar_mask_symlink_exists();
    classify_thunar_mask_flags(&enabled.stdout, persistent, runtime)
}

pub fn sync_file_manager_dbus_service(desktop_id: &str) -> std::io::Result<()> {
    let dbus_svc = env::data_dir()
        .join("dbus-1")
        .join("services")
        .join("org.freedesktop.FileManager1.service");
    let xfce_helpers = env::config_dir().join("xfce4").join("helpers.rc");
    let clarity_files_bin = local_bin("clarity-files");
    let create_xfce = which("exo-open").is_some();
    let mut changed = sync_file_manager_dbus_service_at(
        desktop_id,
        &dbus_svc,
        &xfce_helpers,
        &clarity_files_bin,
        create_xfce,
    )?;
    let mask_action = classify_thunar_mask_action(desktop_id);
    if mask_action != ThunarMaskAction::Noop {
        let (persistent_link, runtime_link) = thunar_mask_symlink_exists();
        let has_mask_symlink = persistent_link || runtime_link;
        if which("systemctl").is_none() {
            match mask_action {
                ThunarMaskAction::Mask => {
                    return Err(std::io::Error::other(
                        "未找到 systemctl，无法屏蔽 thunar.service",
                    ));
                }
                ThunarMaskAction::Unmask if has_mask_symlink => {
                    return Err(std::io::Error::other(
                        "未找到 systemctl，无法解除 thunar.service 屏蔽",
                    ));
                }
                _ => {}
            }
        } else {
            let list_units =
                run_cmd_timeout(&["systemctl", "--user", "list-units"], 3000, None);
            if !list_units.success() {
                match mask_action {
                    ThunarMaskAction::Mask => {
                        return Err(std::io::Error::other(format!(
                            "systemctl --user 不可用，无法屏蔽 thunar.service：{}",
                            format_cmd_failure(&list_units)
                        )));
                    }
                    ThunarMaskAction::Unmask if has_mask_symlink => {
                        return Err(std::io::Error::other(format!(
                            "systemctl --user 不可用，无法解除 thunar.service 屏蔽：{}",
                            format_cmd_failure(&list_units)
                        )));
                    }
                    _ => {}
                }
            } else {
                match mask_action {
                    ThunarMaskAction::Mask => {
                        let list = run_cmd_timeout(
                            &["systemctl", "--user", "list-unit-files", "thunar.service"],
                            3000,
                            None,
                        );
                        if list.success() && unit_files_contains_thunar(&list.stdout) {
                            let was_masked = thunar_service_mask_flags().any();
                            let res = run_cmd_timeout(
                                &["systemctl", "--user", "mask", "--now", "thunar.service"],
                                5000,
                                None,
                            );
                            if !res.success() {
                                return Err(std::io::Error::other(format!(
                                    "mask thunar.service 失败：{}",
                                    format_cmd_failure(&res)
                                )));
                            }
                            if !was_masked {
                                changed = true;
                            }
                        }
                    }
                    ThunarMaskAction::Unmask => {
                        let flags = thunar_service_mask_flags();
                        if flags.persistent {
                            let res = run_cmd_timeout(
                                &["systemctl", "--user", "unmask", "thunar.service"],
                                5000,
                                None,
                            );
                            if !res.success() {
                                return Err(std::io::Error::other(format!(
                                    "unmask thunar.service 失败：{}",
                                    format_cmd_failure(&res)
                                )));
                            }
                            changed = true;
                        }
                        if flags.runtime {
                            let res = run_cmd_timeout(
                                &[
                                    "systemctl",
                                    "--user",
                                    "unmask",
                                    "--runtime",
                                    "thunar.service",
                                ],
                                5000,
                                None,
                            );
                            if !res.success() {
                                return Err(std::io::Error::other(format!(
                                    "unmask --runtime thunar.service 失败：{}",
                                    format_cmd_failure(&res)
                                )));
                            }
                            changed = true;
                        }
                    }
                    ThunarMaskAction::Noop => {}
                }
            }
        }
    }
    if changed && which("busctl").is_some() {
        let res = run_cmd_timeout(
            &[
                "busctl",
                "--user",
                "call",
                "org.freedesktop.DBus",
                "/org/freedesktop/DBus",
                "org.freedesktop.DBus",
                "ReloadConfig",
            ],
            3000,
            None,
        );
        if !res.success() {
            eprintln!(
                "clarity-settings: busctl ReloadConfig failed: {}",
                format_cmd_failure(&res)
            );
        }
    }
    Ok(())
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

pub fn read_settings_result() -> Result<Value, String> {
    read_settings_result_at(&settings_file())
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

fn write_settings_disk_batch_at(path: &Path, entries: &[(&str, Value)]) {
    if entries.is_empty() {
        return;
    }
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
    for (k, v) in entries {
        obj.insert((*k).to_string(), v.clone());
    }
    let content = match serde_json::to_string_pretty(&data) {
        Ok(text) => format!("{text}\n"),
        Err(_) => return,
    };
    let _ = write_text_atomic(path, &content);
}

#[cfg(test)]
fn write_setting_disk_at(path: &Path, key: &str, value: &Value) {
    write_settings_disk_batch_at(path, &[(key, value.clone())]);
}

pub fn write_settings_disk_batch(entries: &[(&str, Value)]) {
    write_settings_disk_batch_at(&settings_file(), entries);
}

pub fn write_setting_disk(key: &str, value: &Value) {
    write_settings_disk_batch(&[(key, value.clone())]);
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

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum IpcPrefOutcome {
    Ok,
    Rejected,
    TransportError,
}

pub(crate) fn classify_ipc_pref_result(success: bool, stdout: &str) -> IpcPrefOutcome {
    if !success {
        return IpcPrefOutcome::TransportError;
    }
    let out = stdout.trim().trim_matches('"');
    if out == "ok" {
        IpcPrefOutcome::Ok
    } else if out == "invalid" || out == "invalid-theme" || out.starts_with("unknown-key:") {
        IpcPrefOutcome::Rejected
    } else {
        IpcPrefOutcome::TransportError
    }
}

const TOUCHPAD_BATCH_KEYS: &[&str] = &[
    "touchpadNaturalScroll",
    "touchpadTapToClick",
    "touchpadDisableWhileTyping",
    "pointerSensitivity",
    "hasCustomTouchpad",
];

fn normalize_sensitivity(sens: f64) -> f64 {
    let clamped = if sens.is_finite() {
        sens.clamp(-1.0, 1.0)
    } else {
        0.0
    };
    let rounded = (clamped * 100.0).round() / 100.0;
    if rounded == 0.0 {
        0.0
    } else {
        rounded
    }
}

#[derive(Debug, Clone, PartialEq)]
enum PrefQueueItem {
    Single(String, Value),
    TouchpadBatch {
        nat: bool,
        tap: bool,
        dwt: bool,
        sens: f64,
    },
}

impl PrefQueueItem {
    fn for_each_key(&self, mut f: impl FnMut(&str)) {
        match self {
            PrefQueueItem::Single(key, _) => f(key),
            PrefQueueItem::TouchpadBatch { .. } => {
                for key in TOUCHPAD_BATCH_KEYS {
                    f(key);
                }
            }
        }
    }
}

struct PrefQueueState {
    queue: VecDeque<PrefQueueItem>,
    pending_counts: HashMap<String, usize>,
    last_completed_at: HashMap<String, Instant>,
}

struct PrefQueue {
    state: Mutex<PrefQueueState>,
    cv: Condvar,
}

static PREF_QUEUE: OnceLock<PrefQueue> = OnceLock::new();
static PREF_WORKER_ONCE: Once = Once::new();

fn pref_queue() -> &'static PrefQueue {
    let pq = PREF_QUEUE.get_or_init(|| PrefQueue {
        state: Mutex::new(PrefQueueState {
            queue: VecDeque::new(),
            pending_counts: HashMap::new(),
            last_completed_at: HashMap::new(),
        }),
        cv: Condvar::new(),
    });
    PREF_WORKER_ONCE.call_once(|| {
        std::thread::Builder::new()
            .name("clarity-pref-ipc".to_string())
            .spawn(move || pref_worker_loop(pq))
            .expect("spawn pref IPC worker");
    });
    pq
}

fn enqueue_pref_queue_item(state: &mut PrefQueueState, item: PrefQueueItem) {
    if let Some(back) = state.queue.back_mut() {
        match (back, &item) {
            (PrefQueueItem::Single(bk, bv), PrefQueueItem::Single(ik, iv)) if bk == ik => {
                *bv = iv.clone();
                return;
            }
            (
                PrefQueueItem::TouchpadBatch {
                    nat: bn,
                    tap: bt,
                    dwt: bd,
                    sens: bs,
                },
                PrefQueueItem::TouchpadBatch {
                    nat,
                    tap,
                    dwt,
                    sens,
                },
            ) => {
                *bn = *nat;
                *bt = *tap;
                *bd = *dwt;
                *bs = *sens;
                return;
            }
            _ => {}
        }
    }
    item.for_each_key(|k| {
        *state.pending_counts.entry(k.to_string()).or_insert(0) += 1;
    });
    state.queue.push_back(item);
}

#[cfg(test)]
fn enqueue_pref_item(state: &mut PrefQueueState, key: String, value: Value) {
    enqueue_pref_queue_item(state, PrefQueueItem::Single(key, value));
}

fn apply_pref_item(key: &str, value: &Value) {
    let raw = pref_raw(value);
    let outcome = if let Some(qs_path) = which("qs") {
        let qs = qs_path.to_string_lossy().into_owned();
        let argv = vec![
            qs,
            "-c".to_string(),
            "clarity-shell".to_string(),
            "ipc".to_string(),
            "call".to_string(),
            "settings".to_string(),
            "applyPref".to_string(),
            key.to_string(),
            raw.clone(),
        ];
        let result = run_cmd_timeout(&argv, 3000, None);
        let outcome = classify_ipc_pref_result(result.success(), &result.stdout);
        if outcome == IpcPrefOutcome::Rejected {
            let out = result.stdout.trim().trim_matches('"');
            eprintln!("clarity-settings: IPC rejected pref {key}={raw}: {out}");
        }
        outcome
    } else {
        IpcPrefOutcome::TransportError
    };
    if outcome == IpcPrefOutcome::TransportError {
        write_setting_disk(key, value);
    }
}

fn apply_touchpad_batch_item(nat: bool, tap: bool, dwt: bool, sens: f64) {
    let sens = normalize_sensitivity(sens);
    let payload = json!({
        "touchpadNaturalScroll": nat,
        "touchpadTapToClick": tap,
        "touchpadDisableWhileTyping": dwt,
        "pointerSensitivity": sens,
    })
    .to_string();
    let outcome = if let Some(qs_path) = which("qs") {
        let qs = qs_path.to_string_lossy().into_owned();
        let argv = vec![
            qs,
            "-c".to_string(),
            "clarity-shell".to_string(),
            "ipc".to_string(),
            "call".to_string(),
            "settings".to_string(),
            "applyTouchpad".to_string(),
            payload.clone(),
        ];
        let result = run_cmd_timeout(&argv, 3000, None);
        let outcome = classify_ipc_pref_result(result.success(), &result.stdout);
        if outcome == IpcPrefOutcome::Rejected {
            let out = result.stdout.trim().trim_matches('"');
            eprintln!("clarity-settings: IPC rejected applyTouchpad {payload}: {out}");
        }
        outcome
    } else {
        IpcPrefOutcome::TransportError
    };
    if outcome == IpcPrefOutcome::TransportError {
        write_settings_disk_batch(&[
            ("touchpadNaturalScroll", Value::Bool(nat)),
            ("touchpadTapToClick", Value::Bool(tap)),
            ("touchpadDisableWhileTyping", Value::Bool(dwt)),
            ("pointerSensitivity", json!(sens)),
            ("hasCustomTouchpad", Value::Bool(true)),
        ]);
    }
}

fn pref_worker_loop(pq: &'static PrefQueue) {
    loop {
        let item = {
            let mut state = pq.state.lock().unwrap_or_else(|e| e.into_inner());
            while state.queue.is_empty() {
                state = pq.cv.wait(state).unwrap_or_else(|e| e.into_inner());
            }
            state.queue.pop_front().expect("non-empty queue")
        };
        match item {
            PrefQueueItem::Single(ref key, ref value) => apply_pref_item(key, value),
            PrefQueueItem::TouchpadBatch {
                nat,
                tap,
                dwt,
                sens,
            } => {
                apply_touchpad_batch_item(nat, tap, dwt, sens);
            }
        }
        {
            let mut state = pq.state.lock().unwrap_or_else(|e| e.into_inner());
            let now = Instant::now();
            item.for_each_key(|k| {
                if let Some(cnt) = state.pending_counts.get_mut(k) {
                    if *cnt <= 1 {
                        state.pending_counts.remove(k);
                    } else {
                        *cnt -= 1;
                    }
                }
                state.last_completed_at.insert(k.to_string(), now);
            });
            pq.cv.notify_all();
        }
    }
}

/// Return true if `key` is currently queued/in-flight or completed within `grace`.
pub fn is_pref_in_flight_or_recent(key: &str, grace: Duration) -> bool {
    let Some(pq) = PREF_QUEUE.get() else {
        return false;
    };
    let state = pq.state.lock().unwrap_or_else(|e| e.into_inner());
    if state.pending_counts.get(key).copied().unwrap_or(0) > 0 {
        return true;
    }
    if let Some(done_at) = state.last_completed_at.get(key) {
        return done_at.elapsed() < grace;
    }
    false
}

/// Wait up to `timeout` for queued/in-flight preference updates to drain.
pub fn flush_pref_queue(timeout: Duration) {
    let Some(pq) = PREF_QUEUE.get() else {
        return;
    };
    let deadline = Instant::now() + timeout;
    let mut state = pq.state.lock().unwrap_or_else(|e| e.into_inner());
    while !state.queue.is_empty() || !state.pending_counts.is_empty() {
        let now = Instant::now();
        if now >= deadline {
            break;
        }
        let (next_state, _) = pq
            .cv
            .wait_timeout(state, deadline - now)
            .unwrap_or_else(|e| e.into_inner());
        state = next_state;
    }
}

/// Update live Quickshell state via a serialized FIFO IPC worker, coalescing
/// consecutive queued updates for the same key and falling back to disk only on
/// transport failure (never when IPC explicitly rejects the value).
pub fn push_shell_pref(key: &str, value: Value) {
    let pq = pref_queue();
    let mut state = pq.state.lock().unwrap_or_else(|e| e.into_inner());
    enqueue_pref_queue_item(&mut state, PrefQueueItem::Single(key.to_string(), value));
    pq.cv.notify_one();
}

/// Atomically push all 4 touchpad/pointer settings in a single IPC call
/// (`settings.applyTouchpad`) so Quickshell's apply timer cannot observe a
/// partial batch. Falls back to a single locked multi-key disk write (including
/// `hasCustomTouchpad: true`) only on IPC transport error.
pub fn push_touchpad_prefs_batch(nat: bool, tap: bool, dwt: bool, sens: f64) {
    let pq = pref_queue();
    let mut state = pq.state.lock().unwrap_or_else(|e| e.into_inner());
    enqueue_pref_queue_item(
        &mut state,
        PrefQueueItem::TouchpadBatch {
            nat,
            tap,
            dwt,
            sens: normalize_sensitivity(sens),
        },
    );
    pq.cv.notify_one();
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

    #[test]
    fn classify_ipc_pref_result_distinguishes_rejection_and_transport() {
        assert_eq!(classify_ipc_pref_result(true, "ok\n"), IpcPrefOutcome::Ok);
        assert_eq!(classify_ipc_pref_result(true, "\"ok\""), IpcPrefOutcome::Ok);
        assert_eq!(
            classify_ipc_pref_result(true, "invalid\n"),
            IpcPrefOutcome::Rejected
        );
        assert_eq!(
            classify_ipc_pref_result(true, "\"invalid-theme\""),
            IpcPrefOutcome::Rejected
        );
        assert_eq!(
            classify_ipc_pref_result(true, "unknown-key:fooBar\n"),
            IpcPrefOutcome::Rejected
        );
        assert_eq!(
            classify_ipc_pref_result(false, "ok"),
            IpcPrefOutcome::TransportError
        );
        assert_eq!(
            classify_ipc_pref_result(true, ""),
            IpcPrefOutcome::TransportError
        );
        assert_eq!(
            classify_ipc_pref_result(true, "unexpected error text"),
            IpcPrefOutcome::TransportError
        );
    }

    #[test]
    fn enqueue_pref_item_coalesces_consecutive_same_key_and_preserves_order() {
        let mut st = PrefQueueState {
            queue: VecDeque::new(),
            pending_counts: HashMap::new(),
            last_completed_at: HashMap::new(),
        };
        enqueue_pref_item(&mut st, "dockIconSize".to_string(), json!(24));
        enqueue_pref_item(&mut st, "dockIconSize".to_string(), json!(32));
        enqueue_pref_item(&mut st, "toastCount".to_string(), json!(5));
        enqueue_pref_item(&mut st, "dockIconSize".to_string(), json!(40));
        assert_eq!(st.queue.len(), 3);
        assert_eq!(
            st.queue[0],
            PrefQueueItem::Single("dockIconSize".to_string(), json!(32))
        );
        assert_eq!(
            st.queue[1],
            PrefQueueItem::Single("toastCount".to_string(), json!(5))
        );
        assert_eq!(
            st.queue[2],
            PrefQueueItem::Single("dockIconSize".to_string(), json!(40))
        );
        assert_eq!(st.pending_counts.get("dockIconSize"), Some(&2));
        assert_eq!(st.pending_counts.get("toastCount"), Some(&1));
    }

    #[test]
    fn touchpad_batch_coalesces_and_disk_batch_writes_all_keys_atomically() {
        let mut st = PrefQueueState {
            queue: VecDeque::new(),
            pending_counts: HashMap::new(),
            last_completed_at: HashMap::new(),
        };
        enqueue_pref_queue_item(
            &mut st,
            PrefQueueItem::TouchpadBatch {
                nat: true,
                tap: false,
                dwt: true,
                sens: 0.25,
            },
        );
        enqueue_pref_queue_item(
            &mut st,
            PrefQueueItem::TouchpadBatch {
                nat: false,
                tap: true,
                dwt: false,
                sens: -0.5,
            },
        );
        assert_eq!(st.queue.len(), 1);
        assert_eq!(
            st.queue[0],
            PrefQueueItem::TouchpadBatch {
                nat: false,
                tap: true,
                dwt: false,
                sens: -0.5,
            }
        );
        for k in TOUCHPAD_BATCH_KEYS {
            assert_eq!(st.pending_counts.get(*k), Some(&1));
        }

        let dir = temp_dir("disk-batch");
        let path = dir.join("settings.json");
        write_settings_disk_batch_at(
            &path,
            &[
                ("touchpadNaturalScroll", Value::Bool(false)),
                ("touchpadTapToClick", Value::Bool(true)),
                ("touchpadDisableWhileTyping", Value::Bool(false)),
                ("pointerSensitivity", json!(-0.5)),
                ("hasCustomTouchpad", Value::Bool(true)),
            ],
        );
        let data = read_settings_at(&path);
        assert_eq!(data["touchpadNaturalScroll"], json!(false));
        assert_eq!(data["touchpadTapToClick"], json!(true));
        assert_eq!(data["touchpadDisableWhileTyping"], json!(false));
        assert_eq!(data["pointerSensitivity"], json!(-0.5));
        assert_eq!(data["hasCustomTouchpad"], json!(true));
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn min_reset_gen_fences_unseen_output_after_reset() {
        let dir = temp_dir("reset-floor");
        let path = dir.join("monitors.lua");
        let mut state = MonitorsDropinState::new();
        // Simulate Reset completing with generation 10 before any edit for HDMI-A-1.
        state.fence_reset(10);
        let unseen = MonitorDropinEntry {
            output: "HDMI-A-1".to_string(),
            mode: "1920x1080@60.00".to_string(),
            position: "auto".to_string(),
            scale: 1.0,
            transform: 0,
            vrr: None,
        };
        let (written, bak) = write_monitor_dropin_merged_locked(
            &mut state,
            &path,
            &unseen,
            std::slice::from_ref(&unseen),
            1,
        )
        .expect("fence check succeeds");
        assert!(!written);
        assert!(bak.is_none());
        assert!(!path.exists(), "stale unseen output must not recreate monitors.lua");

        // A newer edit at gen >= 10 is allowed.
        let (written2, _) = write_monitor_dropin_merged_locked(
            &mut state,
            &path,
            &unseen,
            std::slice::from_ref(&unseen),
            10,
        )
        .expect("new write succeeds");
        assert!(written2);
        assert!(path.exists());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[cfg(unix)]
    #[test]
    fn backup_unmanaged_file_refuses_symlink_target() {
        use std::os::unix::fs::symlink;
        let dir = temp_dir("backup-symlink");
        let target = dir.join("monitors.lua");
        let victim = dir.join("victim.txt");
        let bak = backup_path_for(&target);
        std::fs::write(&target, "-- unmanaged user config\n").expect("write target");
        std::fs::write(&victim, "DO NOT OVERWRITE").expect("write victim");
        symlink(&victim, &bak).expect("create symlink at backup path");

        let res = backup_unmanaged_file(&target).expect("backup returns Ok(None)");
        assert!(res.is_none());
        assert_eq!(std::fs::read_to_string(&victim).unwrap(), "DO NOT OVERWRITE");

        // Also test dangling symlink target.
        let missing = dir.join("never_created.txt");
        let _ = std::fs::remove_file(&bak);
        symlink(&missing, &bak).expect("create dangling symlink at backup path");
        let res2 = backup_unmanaged_file(&target).expect("backup returns Ok(None)");
        assert!(res2.is_none());
        assert!(!missing.exists(), "must not follow dangling symlink");

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn classify_thunar_mask_action_covers_all_manager_classes() {
        assert_eq!(
            classify_thunar_mask_action("io.clarity.Files.desktop"),
            ThunarMaskAction::Mask
        );
        assert_eq!(
            classify_thunar_mask_action("IO.CLARITY.FILES.DESKTOP"),
            ThunarMaskAction::Noop
        );
        assert_eq!(
            classify_thunar_mask_action("THUNAR.DESKTOP"),
            ThunarMaskAction::Noop
        );
        assert_eq!(
            classify_thunar_mask_action("thunar.desktop"),
            ThunarMaskAction::Unmask
        );
        assert_eq!(
            classify_thunar_mask_action("org.xfce.Thunar.desktop"),
            ThunarMaskAction::Unmask
        );
        assert_eq!(
            classify_thunar_mask_action("org.gnome.Nautilus.desktop"),
            ThunarMaskAction::Noop
        );
        assert_eq!(
            classify_thunar_mask_action("org.kde.dolphin.desktop"),
            ThunarMaskAction::Noop
        );
        assert_eq!(
            classify_thunar_mask_flags("masked\n", false, false),
            ThunarMaskFlags {
                persistent: true,
                runtime: false,
            }
        );
        assert_eq!(
            classify_thunar_mask_flags("masked-runtime\n", false, false),
            ThunarMaskFlags {
                persistent: false,
                runtime: true,
            }
        );
        assert_eq!(
            classify_thunar_mask_flags("static\n", true, false),
            ThunarMaskFlags {
                persistent: true,
                runtime: false,
            }
        );
        assert_eq!(
            classify_thunar_mask_flags("static\n", false, true),
            ThunarMaskFlags {
                persistent: false,
                runtime: true,
            }
        );
        let dual_via_state_and_link = classify_thunar_mask_flags("masked\n", false, true);
        assert_eq!(
            dual_via_state_and_link,
            ThunarMaskFlags {
                persistent: true,
                runtime: true,
            }
        );
        assert!(dual_via_state_and_link.any());
        assert_eq!(
            classify_thunar_mask_flags("masked-runtime\n", true, false),
            ThunarMaskFlags {
                persistent: true,
                runtime: true,
            }
        );
        assert_eq!(
            classify_thunar_mask_flags("static\n", true, true),
            ThunarMaskFlags {
                persistent: true,
                runtime: true,
            }
        );
        let not_masked = classify_thunar_mask_flags("enabled\n", false, false);
        assert_eq!(
            not_masked,
            ThunarMaskFlags {
                persistent: false,
                runtime: false,
            }
        );
        assert!(!not_masked.any());
        assert!(unit_files_contains_thunar("thunar.service   enabled\n"));
        assert!(!unit_files_contains_thunar("my-thunar.service   enabled\n"));
    }

    #[test]
    fn reset_and_remove_monitors_dropin_short_circuits_stale_gen() {
        let dir = temp_dir("mon-stale-reset");
        let path = dir.join("monitors.lua");
        let entry = MonitorDropinEntry {
            output: "eDP-1".to_string(),
            mode: "1920x1080@60.00".to_string(),
            position: "0x0".to_string(),
            scale: 1.25,
            transform: 0,
            vrr: Some(1),
        };
        write_monitors_dropin_at(&path, std::slice::from_ref(&entry))
            .expect("seed managed monitors.lua");
        let original = std::fs::read_to_string(&path).expect("read seeded monitors.lua");

        let mut state = MonitorsDropinState::new();
        state.output_gen.insert("eDP-1".to_string(), 10);
        let outputs = vec![("eDP-1".to_string(), Some(0))];
        let res = reset_and_remove_monitors_dropin_with_state(&mut state, &path, &outputs, 5, 0);
        assert!(matches!(res, MonitorResetResult::Stale));
        assert!(path.exists(), "stale reset must keep existing monitors.lua");
        assert_eq!(
            std::fs::read_to_string(&path).expect("read monitors.lua after stale reset"),
            original
        );
        assert_eq!(state.min_reset_gen, 0, "stale reset must not advance fence");

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn apply_and_persist_monitor_dropin_short_circuits_stale_gen() {
        let dir = temp_dir("mon-stale-gen");
        let path = dir.join("monitors.lua");
        let mut inner = MonitorsDropinState::new();
        inner.fence_reset(10);
        let state_lock = Mutex::new(inner);
        let entry = MonitorDropinEntry {
            output: "eDP-1".to_string(),
            mode: "1920x1080@60.00".to_string(),
            position: "0x0".to_string(),
            scale: 1.0,
            transform: 0,
            vrr: None,
        };
        let res = apply_and_persist_monitor_dropin_with_state(
            &state_lock,
            &path,
            &entry,
            &[],
            5,
            0,
        );
        assert!(matches!(res, MonitorApplyResult::Stale));
        assert!(!path.exists(), "stale write must not create monitors.lua");
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn escaping_strips_all_control_characters() {
        let evil = "Font\x00\x01\x07\x1b\x7fName\"\\&<>\n\r\t";
        let lua = lua_escape_str(evil);
        assert!(!lua.chars().any(|c| c.is_control()));
        assert!(lua.contains("\\\"\\\\"));
        let xml = xml_escape(evil);
        assert!(!xml.chars().any(|c| c.is_control()));
        assert!(xml.contains("&quot;"));
        assert!(xml.contains("&amp;&lt;&gt;"));
    }

    #[cfg(unix)]
    #[test]
    fn write_user_locale_env_propagates_non_notfound_errors() {
        let dir = temp_dir("locale-err");
        // Reading a directory returns EISDIR, not NotFound.
        let res = write_user_locale_env_at(&dir, "en_US.UTF-8");
        assert!(res.is_err());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn unmanaged_files_are_backed_up_on_write_and_refused_on_remove() {
        let dir = temp_dir("unmanaged");
        let mon = dir.join("monitors.lua");
        let orig_mon = "-- user authored monitor config\nhl.monitor({output=\"eDP-1\", mode=\"preferred\"})\n";
        std::fs::write(&mon, orig_mon).expect("write user monitors.lua");

        assert!(remove_monitors_dropin_at(&mon).is_err());
        assert_eq!(std::fs::read_to_string(&mon).unwrap(), orig_mon);

        let entry = MonitorDropinEntry {
            output: "eDP-1".to_string(),
            mode: "1920x1080@60.00".to_string(),
            position: "auto".to_string(),
            scale: 1.0,
            transform: 0,
            vrr: None,
        };
        let bak = write_monitors_dropin_at(&mon, std::slice::from_ref(&entry))
            .expect("write managed monitors.lua")
            .expect("backup created");
        assert_eq!(bak, dir.join("monitors.lua.bak.pre-clarity"));
        assert_eq!(std::fs::read_to_string(&bak).unwrap(), orig_mon);
        assert!(std::fs::read_to_string(&mon)
            .unwrap()
            .contains(CLARITY_MANAGED_MARKER));

        // Second write must not overwrite the existing backup.
        let bak2 = write_monitors_dropin_at(&mon, std::slice::from_ref(&entry)).unwrap();
        assert!(bak2.is_none());
        assert_eq!(std::fs::read_to_string(&bak).unwrap(), orig_mon);

        // Now remove succeeds because file is managed.
        remove_monitors_dropin_at(&mon).expect("remove managed monitors.lua");
        assert!(!mon.exists());

        let fc = dir.join("65-clarity-fonts.conf");
        let orig_fc = "<fontconfig><!-- custom user rules --></fontconfig>\n";
        std::fs::write(&fc, orig_fc).expect("write user fontconfig");
        assert!(write_cjk_fontconfig_at(&fc, "Inter", "JetBrains Mono", "").is_err());
        assert_eq!(std::fs::read_to_string(&fc).unwrap(), orig_fc);

        let fc_bak = write_cjk_fontconfig_at(&fc, "Inter", "JetBrains Mono", "Noto Sans CJK SC")
            .expect("write managed fontconfig")
            .expect("fc backup created");
        assert_eq!(fc_bak, dir.join("65-clarity-fonts.conf.bak.pre-clarity"));
        assert_eq!(std::fs::read_to_string(&fc_bak).unwrap(), orig_fc);
        assert!(std::fs::read_to_string(&fc)
            .unwrap()
            .contains(CLARITY_MANAGED_MARKER));

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn parse_monitors_lua_handles_multiline_escaped_quotes_and_quoted_vrr() {
        let lua = r#"-- clarity-settings-managed: display layout
hl.monitor({
    output = "DP-\"1\"",
    mode = "desc:foo vrr=3 bar",
    position = "0x0",
    scale = 1.5,
    transform = 2,
    -- vrr=1 commented out
})
hl.monitor({
    output = "eDP-1",
    mode = "1920x1080@60.00",
    position = "1920x0",
    scale = 1.25,
    transform = 0,
    vrr = 2,
})
"#;
        let entries = parse_monitors_lua_entries(lua);
        assert_eq!(entries.len(), 2);
        assert_eq!(entries[0].output, "DP-\"1\"");
        assert_eq!(entries[0].vrr, None);
        assert_eq!(entries[0].transform, 2);
        assert_eq!(entries[1].output, "eDP-1");
        assert_eq!(entries[1].vrr, Some(2));
        let vrr_map = parse_monitors_lua_vrr(lua);
        assert_eq!(vrr_map.get("DP-\"1\""), None);
        assert_eq!(vrr_map.get("eDP-1"), Some(&2));
    }

    #[test]
    fn write_monitor_dropin_merged_preserves_disconnected_outputs() {
        let dir = temp_dir("mon-merge");
        let path = dir.join("monitors.lua");
        let existing = vec![
            MonitorDropinEntry {
                output: "HDMI-A-1".to_string(),
                mode: "2560x1440@60.00".to_string(),
                position: "1920x0".to_string(),
                scale: 1.0,
                transform: 0,
                vrr: Some(1),
            },
            MonitorDropinEntry {
                output: "eDP-1".to_string(),
                mode: "1920x1080@60.00".to_string(),
                position: "0x0".to_string(),
                scale: 1.0,
                transform: 0,
                vrr: None,
            },
        ];
        write_monitors_dropin_at(&path, &existing).expect("seed monitors.lua");

        let updated_edp = MonitorDropinEntry {
            output: "eDP-1".to_string(),
            mode: "1920x1080@120.00".to_string(),
            position: "0x0".to_string(),
            scale: 1.25,
            transform: 0,
            vrr: Some(2),
        };
        let (written, _) = write_monitor_dropin_merged_at(
            &path,
            &updated_edp,
            std::slice::from_ref(&updated_edp),
            next_monitors_write_gen(),
        )
        .expect("merge update");
        assert!(written);

        let parsed = parse_monitors_lua_entries(&std::fs::read_to_string(&path).unwrap());
        assert_eq!(parsed.len(), 2);
        assert_eq!(parsed[0].output, "HDMI-A-1");
        assert_eq!(parsed[0].vrr, Some(1));
        assert_eq!(parsed[1].output, "eDP-1");
        assert_eq!(parsed[1].mode, "1920x1080@120.00");
        assert_eq!(parsed[1].vrr, Some(2));

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn format_cjk_fontconfig_xml_uses_append_for_serif() {
        let xml = format_cjk_fontconfig_xml("Inter", "JetBrains Mono", "Noto Sans CJK SC");
        let serif_idx = xml.find("<string>serif</string>").expect("serif rule");
        let serif_block = &xml[serif_idx..serif_idx + 120];
        assert!(serif_block.contains("mode=\"append\""));
        assert!(!serif_block.contains("binding=\"strong\""));
        let sans_idx = xml.find("<string>sans-serif</string>").expect("sans rule");
        let sans_block = &xml[sans_idx..sans_idx + 140];
        assert!(sans_block.contains("mode=\"prepend\" binding=\"strong\""));
        assert!(sans_block.contains("<string>Inter</string>"));
    }

    #[test]
    fn sync_file_manager_dbus_service_switches_and_preserves_foreign_service() {
        let dir = temp_dir("fm-dbus");
        let dbus = dir.join("org.freedesktop.FileManager1.service");
        let xfce = dir.join("helpers.rc");
        let bin = dir.join("clarity-files");

        // Switching to Clarity Files creates service + helper.
        let c1 = sync_file_manager_dbus_service_at(
            "io.clarity.Files.desktop",
            &dbus,
            &xfce,
            &bin,
            true,
        )
        .expect("enable clarity dbus");
        assert!(c1);
        assert!(std::fs::read_to_string(&dbus)
            .unwrap()
            .contains("clarity-files --dbus-service"));
        assert_eq!(
            std::fs::read_to_string(&xfce).unwrap(),
            "FileManager=clarity-files\n"
        );

        // Preserve unrelated xfce helper entries when switching away.
        std::fs::write(&xfce, "TerminalEmulator=kitty\nFileManager=clarity-files\n").unwrap();
        let c2 = sync_file_manager_dbus_service_at(
            "org.gnome.Nautilus.desktop",
            &dbus,
            &xfce,
            &bin,
            false,
        )
        .expect("switch away");
        assert!(c2);
        assert!(!dbus.exists());
        assert_eq!(
            std::fs::read_to_string(&xfce).unwrap(),
            "TerminalEmulator=kitty\n"
        );

        // Must NOT remove a foreign FileManager1.service.
        let foreign = "[D-BUS Service]\nName=org.freedesktop.FileManager1\nExec=/usr/bin/nautilus --gapplication-service\n";
        std::fs::write(&dbus, foreign).unwrap();
        let c3 = sync_file_manager_dbus_service_at("thunar.desktop", &dbus, &xfce, &bin, false)
            .expect("switch to thunar");
        assert!(!c3);
        assert_eq!(std::fs::read_to_string(&dbus).unwrap(), foreign);

        let _ = std::fs::remove_dir_all(&dir);
    }
}
