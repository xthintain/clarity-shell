//! Data model for clarity-files: scanned directory entries, the `GListModel`
//! row wrapper, effective POSIX permission calculation, icon/kind labels,
//! URI parsing, conflict-free naming, and the persisted `PlaceStore`.

use std::cell::RefCell;
use std::collections::HashSet;
use std::ffi::CString;
use std::fs;
use std::os::unix::ffi::OsStrExt;
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};
use std::rc::Rc;
use std::time::{SystemTime, UNIX_EPOCH};

use serde::Serialize;

use clarity_common::env;
use clarity_common::glib;
use clarity_common::glib::subclass::prelude::*;

pub const MAX_RECENT_DIRS: usize = 5;
pub const IMAGE_EXTS: [&str; 7] = [".png", ".jpg", ".jpeg", ".webp", ".gif", ".bmp", ".ico"];

// =============================================================================
// Path helpers (matching Python pathlib semantics)
// =============================================================================

/// Final path component as a lossy UTF-8 string (`""` when there is none).
pub fn file_name_lossy(path: &Path) -> String {
    path.file_name()
        .map(|name| name.to_string_lossy().into_owned())
        .unwrap_or_default()
}

/// Python `Path(name).suffix` semantics: leading dots are ignored before
/// looking for the last dot.
pub fn python_suffix(name: &str) -> String {
    let stripped = name.trim_start_matches('.');
    match stripped.rfind('.') {
        Some(idx) => stripped[idx..].to_string(),
        None => String::new(),
    }
}

/// Python `Path(name).stem` semantics.
pub fn python_stem(name: &str) -> String {
    if let Some(idx) = name.rfind('.') {
        let stem = &name[..idx];
        if !stem.trim_start_matches('.').is_empty() {
            return stem.to_string();
        }
    }
    name.to_string()
}

/// Python `Path.as_uri()`-equivalent encoding for an absolute path.
pub fn path_to_uri(path: &Path) -> String {
    let mut out = String::from("file://");
    for byte in path.as_os_str().as_bytes() {
        match *byte {
            b'A'..=b'Z'
            | b'a'..=b'z'
            | b'0'..=b'9'
            | b'-'
            | b'.'
            | b'_'
            | b'~'
            | b'/'
            | b'!' => out.push(*byte as char),
            b => out.push_str(&format!("%{b:02X}")),
        }
    }
    out
}

fn percent_decode(input: &str) -> String {
    let bytes = input.as_bytes();
    let mut out: Vec<u8> = Vec::with_capacity(bytes.len());
    let mut i = 0usize;
    while i < bytes.len() {
        if bytes[i] == b'%' && i + 2 < bytes.len() {
            let hi = (bytes[i + 1] as char).to_digit(16);
            let lo = (bytes[i + 2] as char).to_digit(16);
            if let (Some(hi), Some(lo)) = (hi, lo) {
                out.push(((hi << 4) | lo) as u8);
                i += 3;
                continue;
            }
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

fn parent_exists(path: &Path) -> bool {
    match path.parent() {
        Some(parent) if parent.as_os_str().is_empty() => Path::new(".").exists(),
        Some(parent) => parent.exists(),
        None => false,
    }
}

/// Convert a plain path, `file://` URI or `~`-prefixed path into a `PathBuf`,
/// returning `None` when the target (or its parent) does not exist.
pub fn uri_to_path(raw: &str) -> Option<PathBuf> {
    let s = raw.trim();
    if s.is_empty() {
        return None;
    }
    let owned;
    let candidate = if let Some(rest) = s.strip_prefix("file://") {
        let path_part = match rest.find('/') {
            Some(idx) => &rest[idx..],
            None => "",
        };
        let path_part = path_part
            .split(['?', '#'])
            .next()
            .unwrap_or("");
        owned = percent_decode(path_part);
        owned.as_str()
    } else {
        s
    };
    let p = env::expand_user(candidate);
    if p.exists() || parent_exists(&p) {
        Some(p)
    } else {
        None
    }
}

// =============================================================================
// Permissions
// =============================================================================

const DIR_PERM_TEXT: [(&str, &str); 8] = [
    ("rwx", "完全控制"),
    ("r-x", "只读浏览"),
    ("rw-", "读写(禁入)"),
    ("r--", "仅列目录"),
    ("-wx", "可写可进"),
    ("-w-", "仅可写"),
    ("--x", "仅可进入"),
    ("---", "无权限"),
];

const FILE_PERM_TEXT: [(&str, &str); 8] = [
    ("rwx", "读写执行"),
    ("rw-", "可读写"),
    ("r-x", "只读执行"),
    ("r--", "只读"),
    ("-wx", "写与执行"),
    ("-w-", "仅可写"),
    ("--x", "仅执行"),
    ("---", "无权限"),
];

fn perm_text_for(sym: &str, is_dir: bool) -> &'static str {
    let table = if is_dir {
        &DIR_PERM_TEXT
    } else {
        &FILE_PERM_TEXT
    };
    for (key, label) in table {
        if *key == sym {
            return label;
        }
    }
    "无权限"
}

/// `stat.filemode()` equivalent supporting type characters and
/// setuid/setgid/sticky bits.
pub fn filemode(mode: u32) -> String {
    let file_type = mode & 0o170000;
    let type_char = match file_type {
        0o040000 => 'd',
        0o120000 => 'l',
        0o020000 => 'c',
        0o060000 => 'b',
        0o010000 => 'p',
        0o140000 => 's',
        0o100000 => '-',
        _ => '?',
    };
    let mut chars: Vec<char> = Vec::with_capacity(10);
    chars.push(type_char);
    let triples = [
        (0o400, 0o200, 0o100, 0o4000, 's', 'S'),
        (0o040, 0o020, 0o010, 0o2000, 's', 'S'),
        (0o004, 0o002, 0o001, 0o1000, 't', 'T'),
    ];
    for (r_bit, w_bit, x_bit, special_bit, special_lower, special_upper) in triples {
        chars.push(if mode & r_bit != 0 { 'r' } else { '-' });
        chars.push(if mode & w_bit != 0 { 'w' } else { '-' });
        let has_x = mode & x_bit != 0;
        if mode & special_bit != 0 {
            chars.push(if has_x { special_lower } else { special_upper });
        } else {
            chars.push(if has_x { 'x' } else { '-' });
        }
    }
    chars.into_iter().collect()
}

pub fn current_euid() -> u32 {
    // SAFETY: geteuid is always safe to call.
    unsafe { libc::geteuid() as u32 }
}

pub fn current_gids() -> HashSet<u32> {
    let mut gids = HashSet::new();
    // SAFETY: getegid takes no arguments and cannot fail.
    gids.insert(unsafe { libc::getegid() as u32 });
    // SAFETY: querying the group count with a null buffer is permitted.
    let count = unsafe { libc::getgroups(0, std::ptr::null_mut()) };
    if count > 0 {
        let mut buf = vec![0 as libc::gid_t; count as usize];
        // SAFETY: buf has room for `count` gids.
        let got = unsafe { libc::getgroups(count, buf.as_mut_ptr()) };
        if got >= 0 {
            for gid in buf.into_iter().take(got as usize) {
                gids.insert(gid as u32);
            }
        }
    }
    gids
}

/// Snapshot of the process credentials used for effective-permission checks.
#[derive(Debug, Clone)]
pub struct UserCreds {
    pub uid: u32,
    pub gids: HashSet<u32>,
}

/// Query `geteuid()`/`getgroups()` once so batch scans can reuse the result.
pub fn current_user_creds() -> UserCreds {
    UserCreds {
        uid: current_euid(),
        gids: current_gids(),
    }
}

/// Compute effective permissions for an explicit uid/gid set. Returns
/// `(symbolic, text, rank, full_mode)`.
pub fn effective_user_perms_for(
    st_mode: u32,
    st_uid: u32,
    st_gid: u32,
    is_dir: bool,
    my_uid: u32,
    my_gids: &HashSet<u32>,
) -> (String, String, u8, String) {
    if st_mode == 0 {
        return (
            "---".to_string(),
            "无权限".to_string(),
            0,
            "---------- (0000)".to_string(),
        );
    }
    let (can_r, can_w, can_x) = if my_uid == 0 {
        (true, true, is_dir || (st_mode & 0o111) != 0)
    } else if st_uid == my_uid {
        (
            (st_mode & 0o400) != 0,
            (st_mode & 0o200) != 0,
            (st_mode & 0o100) != 0,
        )
    } else if my_gids.contains(&st_gid) {
        (
            (st_mode & 0o040) != 0,
            (st_mode & 0o020) != 0,
            (st_mode & 0o010) != 0,
        )
    } else {
        (
            (st_mode & 0o004) != 0,
            (st_mode & 0o002) != 0,
            (st_mode & 0o001) != 0,
        )
    };
    let sym = format!(
        "{}{}{}",
        if can_r { 'r' } else { '-' },
        if can_w { 'w' } else { '-' },
        if can_x { 'x' } else { '-' }
    );
    let txt = perm_text_for(&sym, is_dir).to_string();
    let rank = (if can_r { 4 } else { 0 })
        + (if can_w { 2 } else { 0 })
        + (if can_x { 1 } else { 0 });
    let full = format!("{} ({:04o})", filemode(st_mode), st_mode & 0o7777);
    (sym, txt, rank, full)
}

/// Compute effective POSIX permissions using cached credentials.
pub fn effective_user_perms_with_creds(
    st_mode: u32,
    st_uid: u32,
    st_gid: u32,
    is_dir: bool,
    creds: &UserCreds,
) -> (String, String, u8, String) {
    effective_user_perms_for(st_mode, st_uid, st_gid, is_dir, creds.uid, &creds.gids)
}

/// Compute current user's effective POSIX permissions: `(sym, text, rank, full_mode)`.
#[cfg(test)]
pub fn effective_user_perms(
    st_mode: u32,
    st_uid: u32,
    st_gid: u32,
    is_dir: bool,
) -> (String, String, u8, String) {
    let creds = current_user_creds();
    effective_user_perms_with_creds(st_mode, st_uid, st_gid, is_dir, &creds)
}

// =============================================================================
// FileEntry + FileRow GObject
// =============================================================================

#[derive(Debug, Clone)]
pub struct FileEntry {
    pub name: String,
    pub path: PathBuf,
    pub is_dir: bool,
    pub is_link: bool,
    pub size: u64,
    pub mtime: f64,
    pub icon_name: String,
    pub kind_label: String,
    pub is_image: bool,
    pub perm_sym: String,
    pub perm_text: String,
    pub perm_rank: u8,
    pub full_mode: String,
}

pub fn ext_is_image(ext_lower: &str) -> bool {
    IMAGE_EXTS.contains(&ext_lower)
}

pub fn icon_name_for_entry(path: &Path, is_dir: bool) -> String {
    if is_dir {
        if path == env::home_dir() {
            return "user-home".to_string();
        }
        let name = file_name_lossy(path).to_lowercase();
        let icon = match name.as_str() {
            "desktop" => "user-desktop",
            "documents" => "folder-documents",
            "downloads" => "folder-download",
            "pictures" => "folder-pictures",
            "music" => "folder-music",
            "videos" => "folder-videos",
            _ => "folder",
        };
        return icon.to_string();
    }
    let ext = python_suffix(&file_name_lossy(path)).to_lowercase();
    if ext_is_image(&ext) || ext == ".svg" {
        return "image-x-generic".to_string();
    }
    match ext.as_str() {
        ".mp4" | ".mkv" | ".webm" | ".avi" | ".mov" => "video-x-generic",
        ".mp3" | ".flac" | ".ogg" | ".wav" | ".m4a" => "audio-x-generic",
        ".zip" | ".tar" | ".gz" | ".tgz" | ".xz" | ".bz2" | ".zst" | ".7z" | ".rar"
        | ".deb" | ".rpm" | ".apk" => "package-x-generic",
        ".pdf" => "application-pdf",
        ".py" | ".js" | ".ts" | ".rs" | ".go" | ".c" | ".cpp" | ".h" | ".hpp" | ".lua"
        | ".qml" | ".sh" | ".json" | ".yaml" | ".yml" | ".toml" | ".xml" | ".html"
        | ".css" | ".java" | ".kt" => "text-x-script",
        ".md" | ".txt" | ".log" | ".csv" | ".ini" | ".conf" => "text-x-generic",
        _ => "text-x-generic",
    }
    .to_string()
}

pub fn type_label_for_entry(path: &Path, is_dir: bool, is_link: bool) -> String {
    if is_dir {
        return if is_link {
            "符号链接目录".to_string()
        } else {
            "文件夹".to_string()
        };
    }
    let ext = python_suffix(&file_name_lossy(path))
        .trim_start_matches('.')
        .to_lowercase();
    if is_link {
        return if ext.is_empty() {
            "符号链接".to_string()
        } else {
            format!("链接 ({})", ext.to_uppercase())
        };
    }
    if !ext.is_empty() {
        return format!("{} 文件", ext.to_uppercase());
    }
    "文件".to_string()
}

mod imp {
    use super::*;

    #[derive(Default)]
    pub struct FileRow {
        pub entry: RefCell<Option<Rc<FileEntry>>>,
    }

    #[glib::object_subclass]
    impl ObjectSubclass for FileRow {
        const NAME: &'static str = "ClarityFileRow";
        type Type = super::FileRow;
        type ParentType = glib::Object;
    }

    impl ObjectImpl for FileRow {}
}

glib::wrapper! {
    pub struct FileRow(ObjectSubclass<imp::FileRow>);
}

impl FileRow {
    pub fn new(entry: Rc<FileEntry>) -> Self {
        let row: Self = glib::Object::builder().build();
        *row.imp().entry.borrow_mut() = Some(entry);
        row
    }

    pub fn entry(&self) -> Option<Rc<FileEntry>> {
        self.imp().entry.borrow().clone()
    }
}

// =============================================================================
// Directory scanning
// =============================================================================

pub type DirPerm = (String, String, u8, String);

pub struct ScanData {
    pub entries: Vec<FileEntry>,
    pub free_bytes: i64,
    pub dir_perm: DirPerm,
}

#[derive(Debug)]
pub enum ScanError {
    PermissionDenied(PathBuf),
    Io(String),
}

fn statvfs_free_bytes(target: &Path) -> Option<i64> {
    let Ok(c_path) = CString::new(target.as_os_str().as_bytes()) else {
        return None;
    };
    // SAFETY: statvfs zeroed struct + valid C string path.
    let mut vfs: libc::statvfs = unsafe { std::mem::zeroed() };
    let rc = unsafe { libc::statvfs(c_path.as_ptr(), &mut vfs) };
    if rc != 0 {
        return None;
    }
    let free = (vfs.f_bavail as u128).saturating_mul(vfs.f_frsize as u128);
    Some(if free > i64::MAX as u128 {
        i64::MAX
    } else {
        free as i64
    })
}

fn meta_mtime(meta: &fs::Metadata) -> f64 {
    meta.mtime() as f64 + (meta.mtime_nsec() as f64 / 1_000_000_000.0)
}

pub fn scan_directory(target: &Path) -> Result<ScanData, ScanError> {
    let free_bytes = statvfs_free_bytes(target).unwrap_or(-1);
    // Query credentials once per scan rather than per directory entry.
    let creds = current_user_creds();
    let mut dir_perm: DirPerm = (
        "rwx".to_string(),
        "完全控制".to_string(),
        7,
        String::new(),
    );
    if let Ok(dst) = fs::metadata(target) {
        dir_perm =
            effective_user_perms_with_creds(dst.mode(), dst.uid(), dst.gid(), true, &creds);
    }

    let rd = match fs::read_dir(target) {
        Ok(rd) => rd,
        Err(err) => {
            return Err(match err.kind() {
                std::io::ErrorKind::PermissionDenied => {
                    ScanError::PermissionDenied(target.to_path_buf())
                }
                _ => ScanError::Io(err.to_string()),
            });
        }
    };

    let mut entries: Vec<FileEntry> = Vec::new();
    for de_result in rd {
        let de = match de_result {
            Ok(de) => de,
            Err(err) => {
                return Err(match err.kind() {
                    std::io::ErrorKind::PermissionDenied => {
                        ScanError::PermissionDenied(target.to_path_buf())
                    }
                    _ => ScanError::Io(err.to_string()),
                });
            }
        };
        let name = de.file_name().to_string_lossy().into_owned();
        let path = de.path();
        let mut is_link = de
            .file_type()
            .map(|ft| ft.is_symlink())
            .unwrap_or(false);
        let mut is_dir = false;
        let mut size: u64 = 0;
        let mut mtime = 0.0f64;
        let mut st_mode: u32 = 0;
        let mut st_uid: u32 = u32::MAX;
        let mut st_gid: u32 = u32::MAX;

        match fs::metadata(&path) {
            Ok(st) => {
                is_dir = st.is_dir();
                size = if is_dir { 0 } else { st.len() };
                mtime = meta_mtime(&st);
                st_mode = st.mode();
                st_uid = st.uid();
                st_gid = st.gid();
            }
            Err(_) => {
                if let Ok(lst) = fs::symlink_metadata(&path) {
                    is_link = lst.file_type().is_symlink();
                    mtime = meta_mtime(&lst);
                    st_mode = lst.mode();
                    st_uid = lst.uid();
                    st_gid = lst.gid();
                }
            }
        }

        let (perm_sym, perm_text, perm_rank, full_mode) =
            effective_user_perms_with_creds(st_mode, st_uid, st_gid, is_dir, &creds);
        let ext = python_suffix(&name).to_lowercase();
        entries.push(FileEntry {
            name,
            path: path.clone(),
            is_dir,
            is_link,
            size,
            mtime,
            icon_name: icon_name_for_entry(&path, is_dir),
            kind_label: type_label_for_entry(&path, is_dir, is_link),
            is_image: !is_dir && ext_is_image(&ext),
            perm_sym,
            perm_text,
            perm_rank,
            full_mode,
        });
    }

    Ok(ScanData {
        entries,
        free_bytes,
        dir_perm,
    })
}

// =============================================================================
// Conflict-free target naming
// =============================================================================

fn path_occupied(path: &Path) -> bool {
    // `symlink_metadata` detects dangling symlinks that `Path::exists` misses.
    fs::symlink_metadata(path).is_ok()
}

/// Return `dest_dir/name`, or `dest_dir/stem (1).suffix`, `stem (2).suffix`, ...
/// until a free path is found.
pub fn unique_dest(dest_dir: &Path, name: &str) -> PathBuf {
    let cand = dest_dir.join(name);
    if !path_occupied(&cand) {
        return cand;
    }
    let stem = python_stem(name);
    let suffix = python_suffix(name);
    let mut idx: u64 = 1;
    loop {
        let cand = dest_dir.join(format!("{stem} ({idx}){suffix}"));
        if !path_occupied(&cand) {
            return cand;
        }
        idx += 1;
    }
}

// =============================================================================
// PlaceStore (pins + LFU-bounded recent + UI prefs)
// =============================================================================

#[derive(Debug, Clone, PartialEq)]
pub struct RecentEntry {
    pub path: String,
    pub count: u32,
    pub last_visited: f64,
}

impl RecentEntry {
    fn to_json(&self) -> serde_json::Value {
        serde_json::json!({
            "path": self.path,
            "count": self.count,
            "last_visited": self.last_visited,
        })
    }
}

pub struct PlaceStore {
    path: PathBuf,
    pub pinned: Vec<String>,
    pub recent: Vec<RecentEntry>,
    pub sidebar_width: i32,
    pub perm_style: String,
}

fn value_as_pythonish_string(value: &serde_json::Value) -> Option<String> {
    match value {
        serde_json::Value::String(s) => Some(s.clone()),
        serde_json::Value::Number(n) => Some(n.to_string()),
        serde_json::Value::Bool(b) => Some(if *b { "True".to_string() } else { "False".to_string() }),
        serde_json::Value::Null => Some("None".to_string()),
        _ => None,
    }
}

fn value_as_i64(value: &serde_json::Value) -> Option<i64> {
    match value {
        serde_json::Value::Number(n) => n
            .as_i64()
            .or_else(|| n.as_f64().map(|f| {
                if f.is_finite() {
                    f.trunc() as i64
                } else {
                    1
                }
            })),
        serde_json::Value::String(s) => s.trim().parse::<i64>().ok(),
        serde_json::Value::Bool(b) => Some(if *b { 1 } else { 0 }),
        _ => None,
    }
}

fn value_as_f64(value: &serde_json::Value) -> Option<f64> {
    match value {
        serde_json::Value::Number(n) => n.as_f64(),
        serde_json::Value::String(s) => s.trim().parse::<f64>().ok(),
        serde_json::Value::Bool(b) => Some(if *b { 1.0 } else { 0.0 }),
        _ => None,
    }
}

impl PlaceStore {
    pub fn default_state_file() -> PathBuf {
        env::state_dir().join("clarity-files").join("state.json")
    }

    pub fn load_default() -> Self {
        Self::new(Self::default_state_file())
    }

    pub fn new(state_file: PathBuf) -> Self {
        let mut store = Self {
            path: state_file,
            pinned: Vec::new(),
            recent: Vec::new(),
            sidebar_width: 188,
            perm_style: "symbolic".to_string(),
        };
        store.load();
        store
    }

    fn load(&mut self) {
        let text = match fs::read_to_string(&self.path) {
            Ok(t) => t,
            Err(_) => return,
        };
        let data: serde_json::Value = match serde_json::from_str(&text) {
            Ok(v) => v,
            Err(_) => return,
        };
        let Some(obj) = data.as_object() else {
            return;
        };

        if let Some(sw) = obj.get("sidebar_width") {
            if sw.is_number() {
                if let Some(f) = sw.as_f64() {
                    if f.is_finite() {
                        let val = f.trunc() as i64;
                        let clamped = val.clamp(110, 420) as i32;
                        self.sidebar_width = clamped;
                    }
                }
            }
        }
        if let Some(ps_val) = obj.get("perm_style") {
            if let Some(ps) = ps_val.as_str() {
                let ps = ps.trim().to_lowercase();
                if ps == "symbolic" || ps == "text" {
                    self.perm_style = ps;
                }
            }
        }
        if let Some(serde_json::Value::Array(raw_pins)) = obj.get("pinned") {
            let mut seen: HashSet<String> = HashSet::new();
            for p in raw_pins {
                let Some(raw) = value_as_pythonish_string(p) else {
                    continue;
                };
                let s = raw.trim().to_string();
                if !s.is_empty() && seen.insert(s.clone()) {
                    self.pinned.push(s);
                }
            }
        }
        if let Some(serde_json::Value::Array(raw_rec)) = obj.get("recent") {
            let mut seen_r: HashSet<String> = self.pinned.iter().cloned().collect();
            for item in raw_rec {
                let Some(item_obj) = item.as_object() else {
                    continue;
                };
                let s = item_obj
                    .get("path")
                    .and_then(value_as_pythonish_string)
                    .unwrap_or_default()
                    .trim()
                    .to_string();
                if s.is_empty() || !seen_r.insert(s.clone()) {
                    continue;
                }
                let count_raw = item_obj
                    .get("count")
                    .and_then(value_as_i64)
                    .unwrap_or(1);
                let count = if count_raw <= 0 { 1 } else { count_raw as u32 };
                let last_visited = item_obj
                    .get("last_visited")
                    .and_then(value_as_f64)
                    .unwrap_or(0.0);
                self.recent.push(RecentEntry {
                    path: s,
                    count,
                    last_visited,
                });
            }
            self.enforce_limit();
        }
    }

    fn save(&self) {
        #[derive(Serialize)]
        struct Persist<'a> {
            pinned: &'a [String],
            recent: Vec<serde_json::Value>,
            sidebar_width: i32,
            perm_style: &'a str,
        }
        let payload = Persist {
            pinned: &self.pinned,
            recent: self.recent.iter().map(RecentEntry::to_json).collect(),
            sidebar_width: self.sidebar_width,
            perm_style: &self.perm_style,
        };
        if let Ok(text) = serde_json::to_string_pretty(&payload) {
            let _ = env::write_text_atomic(&self.path, &text);
        }
    }

    pub fn set_sidebar_width(&mut self, width: i32) {
        let clamped = width.clamp(110, 420);
        if clamped != self.sidebar_width {
            self.sidebar_width = clamped;
            self.save();
        }
    }

    pub fn set_perm_style(&mut self, style: &str) {
        if (style == "symbolic" || style == "text") && style != self.perm_style {
            self.perm_style = style.to_string();
            self.save();
        }
    }

    fn enforce_limit(&mut self) {
        while self.recent.len() > MAX_RECENT_DIRS {
            let mut victim_idx = 0usize;
            let mut victim_key = (
                self.recent[0].count,
                self.recent[0].last_visited,
            );
            for (i, r) in self.recent.iter().enumerate().skip(1) {
                let key = (r.count, r.last_visited);
                let less = match (key.0.cmp(&victim_key.0), key.1.partial_cmp(&victim_key.1)) {
                    (std::cmp::Ordering::Less, _) => true,
                    (std::cmp::Ordering::Equal, Some(std::cmp::Ordering::Less)) => true,
                    _ => false,
                };
                if less {
                    victim_idx = i;
                    victim_key = key;
                }
            }
            self.recent.remove(victim_idx);
        }
    }

    pub fn is_pinned(&self, path: &Path) -> bool {
        let s = path.to_string_lossy();
        self.pinned.iter().any(|p| p == s.as_ref())
    }

    pub fn pin(&mut self, path: &Path) -> bool {
        let s = path.to_string_lossy().into_owned();
        if self.pinned.iter().any(|p| *p == s) {
            return false;
        }
        self.pinned.push(s.clone());
        self.recent.retain(|r| r.path != s);
        self.save();
        true
    }

    pub fn unpin(&mut self, path: &Path) -> bool {
        let s = path.to_string_lossy().into_owned();
        let before = self.pinned.len();
        self.pinned.retain(|p| *p != s);
        if self.pinned.len() != before {
            self.save();
            return true;
        }
        false
    }

    pub fn remove_recent(&mut self, path: &Path) -> bool {
        let s = path.to_string_lossy().into_owned();
        let before = self.recent.len();
        self.recent.retain(|r| r.path != s);
        if self.recent.len() != before {
            self.save();
            return true;
        }
        false
    }

    fn now_epoch() -> f64 {
        SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_secs_f64())
            .unwrap_or(0.0)
    }

    pub fn record_visit(&mut self, path: &Path, excluded: &HashSet<String>) {
        let now = Self::now_epoch();
        self.record_visit_at(path, excluded, now);
    }

    pub fn record_visit_at(&mut self, path: &Path, excluded: &HashSet<String>, now: f64) {
        let s = path.to_string_lossy().into_owned();
        if excluded.contains(&s) || self.pinned.iter().any(|p| *p == s) {
            return;
        }
        if let Some(entry) = self.recent.iter_mut().find(|r| r.path == s) {
            entry.count = entry.count.saturating_add(1);
            entry.last_visited = now;
            self.save();
            return;
        }
        if self.recent.len() >= MAX_RECENT_DIRS {
            let mut victim_idx = 0usize;
            let mut victim_key = (self.recent[0].count, self.recent[0].last_visited);
            for (i, r) in self.recent.iter().enumerate().skip(1) {
                let key = (r.count, r.last_visited);
                let less = match (key.0.cmp(&victim_key.0), key.1.partial_cmp(&victim_key.1)) {
                    (std::cmp::Ordering::Less, _) => true,
                    (std::cmp::Ordering::Equal, Some(std::cmp::Ordering::Less)) => true,
                    _ => false,
                };
                if less {
                    victim_idx = i;
                    victim_key = key;
                }
            }
            self.recent[victim_idx] = RecentEntry {
                path: s,
                count: 1,
                last_visited: now,
            };
        } else {
            self.recent.push(RecentEntry {
                path: s,
                count: 1,
                last_visited: now,
            });
        }
        self.save();
    }

    pub fn recent_sorted(&self) -> Vec<RecentEntry> {
        let mut out = self.recent.clone();
        out.sort_by(|a, b| {
            b.count
                .cmp(&a.count)
                .then_with(|| b.last_visited.partial_cmp(&a.last_visited).unwrap_or(std::cmp::Ordering::Equal))
        });
        out
    }
}

// =============================================================================
// Unit tests
// =============================================================================

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::atomic::{AtomicU64, Ordering};

    static SEQ: AtomicU64 = AtomicU64::new(0);

    fn temp_dir(label: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!(
            "clarity-files-model-{}-{}-{}",
            label,
            std::process::id(),
            SEQ.fetch_add(1, Ordering::Relaxed)
        ));
        let _ = fs::create_dir_all(&dir);
        dir
    }

    #[test]
    fn python_suffix_and_stem_match_pathlib() {
        assert_eq!(python_suffix("foo"), "");
        assert_eq!(python_stem("foo"), "foo");
        assert_eq!(python_suffix("foo."), ".");
        assert_eq!(python_stem("foo."), "foo");
        assert_eq!(python_suffix(".bashrc"), "");
        assert_eq!(python_stem(".bashrc"), ".bashrc");
        assert_eq!(python_suffix("..foo"), "");
        assert_eq!(python_stem("..foo"), "..foo");
        assert_eq!(python_suffix("..foo.bar"), ".bar");
        assert_eq!(python_stem("..foo.bar"), "..foo");
        assert_eq!(python_suffix("a.tar.gz"), ".gz");
        assert_eq!(python_stem("a.tar.gz"), "a.tar");
        assert_eq!(python_suffix("."), "");
        assert_eq!(python_stem("."), ".");
        assert_eq!(python_suffix(".."), "");
        assert_eq!(python_stem(".."), "..");
        assert_eq!(python_suffix("..."), "");
        assert_eq!(python_stem("..."), "...");
    }

    #[test]
    fn uri_parsing_handles_plain_paths_file_uris_and_percent_encoding() {
        let dir = temp_dir("uri");
        let file = dir.join("hello world.txt");
        fs::write(&file, "x").unwrap();

        assert_eq!(uri_to_path(""), None);
        assert_eq!(uri_to_path("   "), None);
        assert_eq!(uri_to_path("/definitely/not/a/real/path/here"), None);

        let plain = dir.to_string_lossy().into_owned();
        assert_eq!(uri_to_path(&plain), Some(dir.clone()));
        assert_eq!(uri_to_path(&format!("{plain}/  ")), Some(dir.clone()));

        let uri = format!("file://{}", path_to_uri(&file).trim_start_matches("file://"));
        assert_eq!(uri_to_path(&uri), Some(file.clone()));
        let encoded = format!("file://{}/hello%20world.txt", dir.to_string_lossy());
        assert_eq!(uri_to_path(&encoded), Some(file.clone()));
        let with_query = format!("file://{}/hello%20world.txt?ignored=1#frag", dir.to_string_lossy());
        assert_eq!(uri_to_path(&with_query), Some(file.clone()));

        // Nonexistent child in an existing parent is accepted (rename/creation target).
        let missing = dir.join("not-yet.txt");
        let missing_uri = format!("file://{}/not-yet.txt", dir.to_string_lossy());
        assert_eq!(uri_to_path(&missing_uri), Some(missing));

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn effective_permissions_cover_owner_group_other_and_root() {
        let gids: HashSet<u32> = [100u32].into_iter().collect();

        let (sym, text, rank, full) =
            effective_user_perms_for(0o040755, 1000, 1000, true, 1000, &gids);
        assert_eq!(sym, "rwx");
        assert_eq!(text, "完全控制");
        assert_eq!(rank, 7);
        assert_eq!(full, "drwxr-xr-x (0755)");

        // Group bits apply when uid differs but gid matches.
        let (sym, text, rank, full) =
            effective_user_perms_for(0o100640, 2000, 100, false, 1000, &gids);
        assert_eq!(sym, "r--");
        assert_eq!(text, "只读");
        assert_eq!(rank, 4);
        assert_eq!(full, "-rw-r----- (0640)");

        // Other bits when neither uid nor gid matches.
        let (sym, text, rank, _) =
            effective_user_perms_for(0o100644, 2000, 200, false, 1000, &gids);
        assert_eq!(sym, "r--");
        assert_eq!(text, "只读");
        assert_eq!(rank, 4);

        // Directories with execute-only.
        let (sym, text, rank, _) =
            effective_user_perms_for(0o040111, 2000, 200, true, 1000, &gids);
        assert_eq!(sym, "--x");
        assert_eq!(text, "仅可进入");
        assert_eq!(rank, 1);

        // Root can read/write everything and execute directories.
        let (sym, text, rank, _) =
            effective_user_perms_for(0o040000, 2000, 200, true, 0, &gids);
        assert_eq!(sym, "rwx");
        assert_eq!(text, "完全控制");
        assert_eq!(rank, 7);
        let (sym, _, rank, _) =
            effective_user_perms_for(0o100000, 2000, 200, false, 0, &gids);
        assert_eq!(sym, "rw-");
        assert_eq!(rank, 6);

        // Zero mode has the fixed fallback tuple.
        let (sym, text, rank, full) =
            effective_user_perms_for(0, 0, 0, false, 0, &HashSet::new());
        assert_eq!(sym, "---");
        assert_eq!(text, "无权限");
        assert_eq!(rank, 0);
        assert_eq!(full, "---------- (0000)");

        // setuid/setgid/sticky formatting.
        assert_eq!(filemode(0o104755), "-rwsr-xr-x");
        assert_eq!(filemode(0o102750), "-rwxr-s---");
        assert_eq!(filemode(0o041777), "drwxrwxrwt");
        assert_eq!(filemode(0o040755), "drwxr-xr-x");
        assert_eq!(filemode(0o120777), "lrwxrwxrwx");
    }

    #[test]
    fn unique_dest_renames_collisions_with_python_stem_suffix() {
        let dir = temp_dir("unique");
        let first = dir.join("report.txt");
        fs::write(&first, "a").unwrap();
        assert_eq!(unique_dest(&dir, "report.txt"), dir.join("report (1).txt"));

        fs::write(dir.join("report (1).txt"), "b").unwrap();
        assert_eq!(unique_dest(&dir, "report.txt"), dir.join("report (2).txt"));

        // Dotfile: Python stem/suffix keeps the leading dot in the stem.
        fs::write(dir.join(".bashrc"), "x").unwrap();
        assert_eq!(unique_dest(&dir, ".bashrc"), dir.join(".bashrc (1)"));

        // No collision returns the base name.
        assert_eq!(unique_dest(&dir, "fresh.txt"), dir.join("fresh.txt"));

        // Multi-suffix files keep only the final suffix.
        fs::write(dir.join("a.tar.gz"), "x").unwrap();
        assert_eq!(unique_dest(&dir, "a.tar.gz"), dir.join("a.tar (1).gz"));

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn place_store_lfu_eviction_and_json_persistence() {
        let dir = temp_dir("places");
        let state_file = dir.join("clarity-files").join("state.json");
        let excluded: HashSet<String> = HashSet::new();
        let mut store = PlaceStore::new(state_file.clone());
        assert_eq!(store.sidebar_width, 188);
        assert_eq!(store.perm_style, "symbolic");

        let p = |n: &str| PathBuf::from(format!("/tmp/clarity-test-{n}"));
        // Fill to capacity with distinct visit counts.
        store.record_visit_at(&p("a"), &excluded, 10.0);
        store.record_visit_at(&p("b"), &excluded, 20.0);
        store.record_visit_at(&p("b"), &excluded, 21.0);
        store.record_visit_at(&p("c"), &excluded, 30.0);
        store.record_visit_at(&p("d"), &excluded, 40.0);
        store.record_visit_at(&p("e"), &excluded, 50.0);
        assert_eq!(store.recent.len(), 5);

        // Adding a sixth evicts the least-frequently visited (a, count 1, oldest).
        store.record_visit_at(&p("f"), &excluded, 60.0);
        assert_eq!(store.recent.len(), 5);
        assert!(!store.recent.iter().any(|r| r.path == "/tmp/clarity-test-a"));
        assert!(store.recent.iter().any(|r| r.path == "/tmp/clarity-test-f"));
        // b has count 2 and must survive.
        let b = store
            .recent
            .iter()
            .find(|r| r.path == "/tmp/clarity-test-b")
            .unwrap();
        assert_eq!(b.count, 2);
        assert_eq!(b.last_visited, 21.0);

        // recent_sorted orders by (-count, -last_visited).
        let sorted = store.recent_sorted();
        assert_eq!(sorted[0].path, "/tmp/clarity-test-b");
        assert_eq!(sorted[1].path, "/tmp/clarity-test-f");

        // Pin removes from recent; unpin restores normal behavior.
        assert!(store.pin(&p("f")));
        assert!(!store.is_pinned(&p("a")));
        assert!(store.is_pinned(&p("f")));
        assert!(!store.recent.iter().any(|r| r.path == "/tmp/clarity-test-f"));
        assert!(store.unpin(&p("f")));

        // Excluded and pinned paths are not recorded.
        let mut excluded2 = HashSet::new();
        excluded2.insert("/tmp/clarity-test-g".to_string());
        store.record_visit_at(&p("g"), &excluded2, 70.0);
        assert!(!store.recent.iter().any(|r| r.path == "/tmp/clarity-test-g"));

        store.set_sidebar_width(999);
        assert_eq!(store.sidebar_width, 420);
        store.set_sidebar_width(5);
        assert_eq!(store.sidebar_width, 110);
        store.set_sidebar_width(200);
        store.set_perm_style("text");
        assert_eq!(store.perm_style, "text");

        // Reload from disk and verify persistence.
        let reloaded = PlaceStore::new(state_file.clone());
        assert_eq!(reloaded.sidebar_width, 200);
        assert_eq!(reloaded.perm_style, "text");
        assert_eq!(reloaded.pinned, store.pinned);
        assert_eq!(reloaded.recent.len(), store.recent.len());
        assert!(reloaded.recent.iter().any(|r| r.path == "/tmp/clarity-test-b"));
        let raw = fs::read_to_string(&state_file).unwrap();
        let v: serde_json::Value = serde_json::from_str(&raw).unwrap();
        assert_eq!(v["sidebar_width"], 200);
        assert_eq!(v["perm_style"], "text");
        assert!(v["pinned"].is_array());
        assert!(v["recent"].is_array());

        // Tolerant load clamps values, dedupes, and skips pinned duplicates in recent.
        let bad_file = dir.join("bad.json");
        fs::write(
            &bad_file,
            r#"{
                "pinned": ["/x", "/x", "  "],
                "recent": [
                    {"path": "/x", "count": 3, "last_visited": 1.0},
                    {"path": "/y", "count": 0, "last_visited": 2.0},
                    {"path": "/y", "count": 9, "last_visited": 3.0},
                    {"path": "/z"},
                    {"path": "/1", "count": 5, "last_visited": 1.0},
                    {"path": "/2", "count": 4, "last_visited": 1.0},
                    {"path": "/3", "count": 3, "last_visited": 1.0},
                    {"path": "/4", "count": 2, "last_visited": 1.0},
                    {"path": "/5", "count": 1, "last_visited": 1.0},
                    {"path": "/6", "count": 1, "last_visited": 0.5}
                ],
                "sidebar_width": 50,
                "perm_style": " TEXT "
            }"#,
        )
        .unwrap();
        let tolerant = PlaceStore::new(bad_file);
        assert_eq!(tolerant.sidebar_width, 110);
        assert_eq!(tolerant.perm_style, "text");
        assert_eq!(tolerant.pinned, vec!["/x".to_string()]);
        assert_eq!(tolerant.recent.len(), 5);
        assert!(tolerant.recent.iter().all(|r| r.path != "/x"));
        assert!(!tolerant.recent.iter().any(|r| r.path == "/6"));
        let y = tolerant
            .recent
            .iter()
            .find(|r| r.path == "/y")
            .unwrap();
        assert_eq!(y.count, 1);
        assert_eq!(y.last_visited, 2.0);

        // Malformed / non-object files fall back to defaults.
        let invalid_file = dir.join("invalid.json");
        fs::write(&invalid_file, "not json").unwrap();
        let invalid = PlaceStore::new(invalid_file);
        assert_eq!(invalid.sidebar_width, 188);
        assert!(invalid.pinned.is_empty());

        // Ensure writes are atomic (no leftover temp artifacts next to state.json).
        let parent = state_file.parent().unwrap();
        let leftovers: Vec<_> = fs::read_dir(parent)
            .unwrap()
            .filter_map(|e| e.ok())
            .map(|e| e.file_name().to_string_lossy().into_owned())
            .filter(|n| n.contains(".tmp."))
            .collect();
        assert!(leftovers.is_empty(), "leftover temp files: {leftovers:?}");

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn cached_credentials_match_direct_permission_calculation() {
        use std::os::unix::fs::PermissionsExt;

        let creds = current_user_creds();
        let cases = [
            (0o040755, 0u32, 0u32, true),
            (0o100640, 1000, 1000, false),
            (0o100644, 2000, 100, false),
            (0o040111, 2000, 200, true),
            (0o100000, 2000, 200, false),
            (0, 0, 0, false),
        ];
        for (mode, uid, gid, is_dir) in cases {
            let with = effective_user_perms_with_creds(mode, uid, gid, is_dir, &creds);
            let direct = effective_user_perms_for(mode, uid, gid, is_dir, creds.uid, &creds.gids);
            assert_eq!(with, direct);
            assert_eq!(effective_user_perms(mode, uid, gid, is_dir), direct);
        }

        let dir = temp_dir("creds");
        let file = dir.join("mode.txt");
        fs::write(&file, "x").unwrap();
        fs::set_permissions(&file, fs::Permissions::from_mode(0o640)).unwrap();
        fs::set_permissions(&dir, fs::Permissions::from_mode(0o750)).unwrap();

        let data = scan_directory(&dir).unwrap();
        let dst = fs::metadata(&dir).unwrap();
        let expected_dir =
            effective_user_perms_with_creds(dst.mode(), dst.uid(), dst.gid(), true, &creds);
        assert_eq!(data.dir_perm, expected_dir);

        let entry = data.entries.iter().find(|e| e.name == "mode.txt").unwrap();
        let st = fs::metadata(&file).unwrap();
        let expected_file =
            effective_user_perms_with_creds(st.mode(), st.uid(), st.gid(), false, &creds);
        assert_eq!(entry.perm_sym, expected_file.0);
        assert_eq!(entry.perm_text, expected_file.1);
        assert_eq!(entry.perm_rank, expected_file.2);
        assert_eq!(entry.full_mode, expected_file.3);

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn icon_and_kind_labels_match_reference() {
        assert_eq!(icon_name_for_entry(Path::new("/tmp/foo.png"), false), "image-x-generic");
        assert_eq!(icon_name_for_entry(Path::new("/tmp/foo.rs"), false), "text-x-script");
        assert_eq!(icon_name_for_entry(Path::new("/tmp/foo.pdf"), false), "application-pdf");
        assert_eq!(icon_name_for_entry(Path::new("/tmp/Downloads"), true), "folder-download");
        assert_eq!(icon_name_for_entry(Path::new("/tmp/unknown"), true), "folder");
        assert_eq!(
            type_label_for_entry(Path::new("/tmp/foo.rs"), false, false),
            "RS 文件"
        );
        assert_eq!(
            type_label_for_entry(Path::new("/tmp/foo"), false, true),
            "符号链接"
        );
        assert_eq!(
            type_label_for_entry(Path::new("/tmp/foo.png"), false, true),
            "链接 (PNG)"
        );
        assert_eq!(
            type_label_for_entry(Path::new("/tmp/dir"), true, true),
            "符号链接目录"
        );
        assert_eq!(type_label_for_entry(Path::new("/tmp/dir"), true, false), "文件夹");
    }
}
