//! Filesystem and clipboard helpers used by the file manager UI.

use std::collections::HashSet;
use std::ffi::{CString, OsString};
use std::fs;
use std::io::{self, Write};
use std::os::unix::ffi::OsStrExt;
use std::os::unix::fs::{FileTypeExt, MetadataExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

use clarity_common::env;
use clarity_common::fmt;
use clarity_common::gio;

use crate::model::{self, filemode};

/// Resolve a user-supplied path similarly to `Path.expanduser().resolve()`,
/// tolerating non-existent targets.
pub fn resolve_path(path: &Path) -> PathBuf {
    let expanded = env::expand_user(&path.to_string_lossy());
    if let Ok(canon) = fs::canonicalize(&expanded) {
        return canon;
    }
    if expanded.is_absolute() {
        expanded
    } else {
        std::env::current_dir()
            .map(|cwd| cwd.join(&expanded))
            .unwrap_or(expanded)
    }
}

pub fn trash_dir() -> PathBuf {
    env::data_dir().join("Trash").join("files")
}

/// Paths that are never recorded in the LFU recent-directory list.
pub fn builtin_place_paths() -> HashSet<String> {
    let home = env::home_dir();
    let mut out = HashSet::new();
    let push = |p: PathBuf, set: &mut HashSet<String>| {
        set.insert(p.to_string_lossy().into_owned());
    };
    push(home.clone(), &mut out);
    push(home.join("Desktop"), &mut out);
    push(home.join("Documents"), &mut out);
    push(home.join("Downloads"), &mut out);
    push(home.join("Pictures"), &mut out);
    push(trash_dir(), &mut out);
    out.insert("/".to_string());
    out
}

/// Format a non-negative integer with comma thousands separators (Python
/// `f"{n:,}"`).
pub fn commas(mut n: u64) -> String {
    let digits = n.to_string();
    let mut out = String::with_capacity(digits.len() + digits.len() / 3);
    let len = digits.len();
    for (i, ch) in digits.chars().enumerate() {
        if i > 0 && (len - i) % 3 == 0 {
            out.push(',');
        }
        out.push(ch);
    }
    if n == 0 {
        return "0".to_string();
    }
    n = 0;
    let _ = n;
    out
}

/// Full local timestamp `YYYY-MM-DD HH:MM:SS`.
pub fn format_full_mtime(secs: f64) -> String {
    if !secs.is_finite() {
        return "--".to_string();
    }
    let mut tm: libc::tm = unsafe { std::mem::zeroed() };
    let timestamp = secs.trunc() as libc::time_t;
    let converted = unsafe { libc::localtime_r(&timestamp, &mut tm) };
    if converted.is_null() {
        return "--".to_string();
    }
    format!(
        "{:04}-{:02}-{:02} {:02}:{:02}:{:02}",
        tm.tm_year + 1900,
        tm.tm_mon + 1,
        tm.tm_mday,
        tm.tm_hour,
        tm.tm_min,
        tm.tm_sec
    )
}

/// Best-effort MIME type guess matching `mimetypes.guess_type` for the common
/// cases (empty string when unknown).
pub fn mime_guess(path: &Path) -> String {
    let (content_type, _uncertain) =
        gio::content_type_guess(Some(path.to_path_buf()), None::<&[u8]>);
    let Some(mime) = gio::content_type_get_mime_type(content_type.as_str()) else {
        return String::new();
    };
    let mime = mime.to_string();
    if mime == "application/octet-stream" {
        String::new()
    } else {
        mime
    }
}

fn set_times(path: &Path, meta: &fs::Metadata, follow: bool) -> io::Result<()> {
    let c_path = CString::new(path.as_os_str().as_bytes())
        .map_err(|_| io::Error::new(io::ErrorKind::InvalidInput, "path contains NUL"))?;
    let times = [
        libc::timespec {
            tv_sec: meta.atime() as libc::time_t,
            tv_nsec: meta.atime_nsec() as libc::c_long,
        },
        libc::timespec {
            tv_sec: meta.mtime() as libc::time_t,
            tv_nsec: meta.mtime_nsec() as libc::c_long,
        },
    ];
    let flags = if follow { 0 } else { libc::AT_SYMLINK_NOFOLLOW };
    // SAFETY: valid C path and two initialized timespec values.
    let rc = unsafe { libc::utimensat(libc::AT_FDCWD, c_path.as_ptr(), times.as_ptr(), flags) };
    if rc == 0 {
        Ok(())
    } else {
        Err(io::Error::last_os_error())
    }
}

fn copy_permissions_and_times(dst: &Path, meta: &fs::Metadata, follow: bool) -> io::Result<()> {
    let mode = meta.permissions().mode() & 0o7777;
    fs::set_permissions(dst, fs::Permissions::from_mode(mode))?;
    set_times(dst, meta, follow)
}

fn ensure_regular_file(path: &Path, meta: &fs::Metadata) -> io::Result<()> {
    let ft = meta.file_type();
    if ft.is_file() {
        return Ok(());
    }
    let kind = if ft.is_fifo() {
        "FIFO"
    } else if ft.is_socket() {
        "socket"
    } else if ft.is_char_device() {
        "character device"
    } else if ft.is_block_device() {
        "block device"
    } else {
        "non-regular file"
    };
    Err(io::Error::new(
        io::ErrorKind::InvalidInput,
        format!("refusing to copy {kind}: {}", path.display()),
    ))
}

fn copy_regular_file(src: &Path, dst: &Path, meta: &fs::Metadata) -> io::Result<()> {
    ensure_regular_file(src, meta)?;
    let _ = fs::copy(src, dst)?;
    copy_permissions_and_times(dst, meta, true)?;
    Ok(())
}

fn copy_symlink(src: &Path, dst: &Path, meta: &fs::Metadata) -> io::Result<()> {
    let target = fs::read_link(src)?;
    std::os::unix::fs::symlink(&target, dst)?;
    let _ = set_times(dst, meta, false);
    Ok(())
}

/// Canonicalize `path`, tolerating paths that do not exist yet by resolving
/// the nearest existing ancestor and appending the remaining components.
fn canonicalize_for_containment(path: &Path) -> io::Result<PathBuf> {
    if let Ok(canon) = fs::canonicalize(path) {
        return Ok(canon);
    }
    let mut suffix: Vec<OsString> = Vec::new();
    let mut cur = path.to_path_buf();
    loop {
        match cur.parent() {
            Some(parent) if !parent.as_os_str().is_empty() && parent != cur => {
                if let Some(name) = cur.file_name() {
                    suffix.push(name.to_os_string());
                }
                cur = parent.to_path_buf();
            }
            _ => break,
        }
        if let Ok(canon) = fs::canonicalize(&cur) {
            let mut out = canon;
            for part in suffix.iter().rev() {
                out.push(part);
            }
            return Ok(out);
        }
    }
    // Last resort: anchor relative paths at the canonicalized current dir.
    let cwd = std::env::current_dir()?;
    let base = fs::canonicalize(&cwd).unwrap_or(cwd);
    if path.is_absolute() {
        Ok(path.to_path_buf())
    } else {
        Ok(base.join(path))
    }
}

/// Reject copying/moving a directory into itself or any descendant.
fn ensure_not_into_descendant(src: &Path, dst: &Path) -> io::Result<()> {
    let src_canon = canonicalize_for_containment(src)?;
    let dst_canon = canonicalize_for_containment(dst)?;
    if dst_canon == src_canon || dst_canon.starts_with(&src_canon) {
        return Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            format!(
                "cannot copy or move directory '{}' into itself or its descendant '{}'",
                src.display(),
                dst.display()
            ),
        ));
    }
    Ok(())
}

fn is_cross_device_error(err: &io::Error) -> bool {
    err.raw_os_error() == Some(libc::EXDEV)
}

fn copy_dir_recursive(src: &Path, dst: &Path, src_meta: &fs::Metadata) -> io::Result<()> {
    fs::create_dir(dst)?;
    for entry in fs::read_dir(src)? {
        let entry = entry?;
        let child_src = entry.path();
        let child_dst = dst.join(entry.file_name());
        let lm = fs::symlink_metadata(&child_src)?;
        let ft = lm.file_type();
        if ft.is_symlink() {
            copy_symlink(&child_src, &child_dst, &lm)?;
        } else if ft.is_dir() {
            copy_dir_recursive(&child_src, &child_dst, &lm)?;
        } else {
            ensure_regular_file(&child_src, &lm)?;
            copy_regular_file(&child_src, &child_dst, &lm)?;
        }
    }
    copy_permissions_and_times(dst, src_meta, true)?;
    Ok(())
}

/// Copy a file or directory tree, preserving symlinks and metadata
/// (`shutil.copytree(..., symlinks=True)` / `shutil.copy2` semantics).
pub fn copy_path(src: &Path, dst: &Path) -> io::Result<()> {
    let lm = fs::symlink_metadata(src)?;
    let ft = lm.file_type();
    if ft.is_symlink() {
        return copy_symlink(src, dst, &lm);
    }
    if ft.is_dir() {
        ensure_not_into_descendant(src, dst)?;
        return copy_dir_recursive(src, dst, &lm);
    }
    ensure_regular_file(src, &lm)?;
    copy_regular_file(src, dst, &lm)
}

fn move_path_exdev_fallback(src: &Path, dst: &Path, lm: &fs::Metadata) -> io::Result<()> {
    let ft = lm.file_type();
    if ft.is_symlink() {
        copy_symlink(src, dst, lm)?;
        fs::remove_file(src)?;
    } else if ft.is_dir() {
        ensure_not_into_descendant(src, dst)?;
        copy_dir_recursive(src, dst, lm)?;
        fs::remove_dir_all(src)?;
    } else {
        ensure_regular_file(src, lm)?;
        copy_regular_file(src, dst, lm)?;
        fs::remove_file(src)?;
    }
    Ok(())
}

/// Move a file or directory, falling back to copy + remove only across
/// devices (`EXDEV`). All other rename errors propagate without touching the
/// source.
pub fn move_path(src: &Path, dst: &Path) -> io::Result<()> {
    let lm = fs::symlink_metadata(src)?;
    if lm.file_type().is_dir() {
        ensure_not_into_descendant(src, dst)?;
    }
    match fs::rename(src, dst) {
        Ok(()) => return Ok(()),
        Err(err) => {
            if !is_cross_device_error(&err) {
                return Err(err);
            }
        }
    }
    move_path_exdev_fallback(src, dst, &lm)
}

pub struct PasteOutcome {
    pub ok_count: usize,
    pub error: String,
}

/// Execute one paste batch on a background thread.
pub fn run_paste(sources: Vec<PathBuf>, dest_dir: PathBuf, cut: bool) -> PasteOutcome {
    let mut ok_count = 0usize;
    let mut error = String::new();
    for src in sources {
        // `symlink_metadata` succeeds for dangling symlinks, unlike `exists()`.
        if fs::symlink_metadata(&src).is_err() {
            continue;
        }
        let name = model::file_name_lossy(&src);
        let dst = model::unique_dest(&dest_dir, &name);
        let result = if cut {
            if src.parent() == Some(dest_dir.as_path()) {
                continue;
            }
            move_path(&src, &dst)
        } else {
            copy_path(&src, &dst)
        };
        match result {
            Ok(()) => ok_count += 1,
            Err(err) => error = err.to_string(),
        }
    }
    PasteOutcome { ok_count, error }
}

/// Feed text to `wl-copy` over stdin (never argv) in a short-lived reaper
/// thread so clipboard contents do not leak via `/proc/<pid>/cmdline` or hit
/// `MAX_ARG_STRLEN`, and no zombie child is left behind.
pub fn wl_copy_text(text: &str, uri_list: bool) -> bool {
    let mut cmd = Command::new("wl-copy");
    if uri_list {
        cmd.arg("--type").arg("text/uri-list");
    }
    cmd.stdin(Stdio::piped())
        .stdout(Stdio::null())
        .stderr(Stdio::null());
    let mut child = match cmd.spawn() {
        Ok(child) => child,
        Err(_) => return false,
    };
    let Some(mut stdin) = child.stdin.take() else {
        let _ = child.wait();
        return false;
    };
    let data = text.as_bytes().to_vec();
    match std::thread::Builder::new()
        .name("clarity-files-wl-copy".to_string())
        .spawn(move || {
            let _ = stdin.write_all(&data);
            let _ = stdin.flush();
            drop(stdin);
            let _ = child.wait();
        })
    {
        Ok(_) => true,
        Err(_) => false,
    }
}

/// Build the body text shown in the Properties dialog.
pub fn properties_body(target: &Path) -> String {
    let result: io::Result<String> = (|| {
        let st = fs::metadata(target)?;
        let is_dir = st.is_dir();
        let mode_str = filemode(st.mode());
        let mtime_str = format_full_mtime(st.mtime() as f64);
        let type_str = if is_dir {
            "目录 (inode/directory)".to_string()
        } else {
            let mime = mime_guess(target);
            if mime.is_empty() {
                "普通文件".to_string()
            } else {
                mime
            }
        };
        let size_str = if is_dir {
            let mut count = 0usize;
            for entry in fs::read_dir(target)? {
                let _ = entry?;
                count += 1;
            }
            format!("{count} 项")
        } else {
            format!(
                "{} ({} 字节)",
                fmt::fmt_size(st.size()),
                commas(st.size())
            )
        };
        Ok(format!(
            "路径：{}\n类型：{}\n大小：{}\n权限：{}\n修改时间：{}",
            target.display(),
            type_str,
            size_str,
            mode_str,
            mtime_str
        ))
    })();
    match result {
        Ok(body) => body,
        Err(err) => format!("无法读取属性: {err}"),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn commas_and_full_mtime() {
        assert_eq!(commas(0), "0");
        assert_eq!(commas(999), "999");
        assert_eq!(commas(1000), "1,000");
        assert_eq!(commas(1234567), "1,234,567");
        assert_eq!(format_full_mtime(f64::NAN), "--");
        let now = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map(|d| d.as_secs_f64())
            .unwrap_or(0.0);
        let formatted = format_full_mtime(now);
        assert_eq!(formatted.len(), 19, "YYYY-MM-DD HH:MM:SS");
        assert_eq!(&formatted[4..5], "-");
        assert_eq!(&formatted[13..14], ":");
    }

    #[test]
    fn copy_move_preserve_content_and_symlinks() {
        let base = std::env::temp_dir().join(format!(
            "clarity-files-ops-test-{}",
            std::process::id()
        ));
        let _ = fs::remove_dir_all(&base);
        fs::create_dir_all(base.join("src/sub")).unwrap();
        fs::write(base.join("src/a.txt"), "hello").unwrap();
        fs::write(base.join("src/sub/b.txt"), "world").unwrap();
        std::os::unix::fs::symlink("a.txt", base.join("src/link")).unwrap();

        copy_path(&base.join("src"), &base.join("copy")).unwrap();
        assert_eq!(fs::read_to_string(base.join("copy/a.txt")).unwrap(), "hello");
        assert_eq!(fs::read_to_string(base.join("copy/sub/b.txt")).unwrap(), "world");
        let link_target = fs::read_link(base.join("copy/link")).unwrap();
        assert_eq!(link_target, PathBuf::from("a.txt"));

        move_path(&base.join("copy/sub/b.txt"), &base.join("moved.txt")).unwrap();
        assert!(!base.join("copy/sub/b.txt").exists());
        assert_eq!(fs::read_to_string(base.join("moved.txt")).unwrap(), "world");

        let _ = fs::remove_dir_all(&base);
    }

    #[test]
    fn paste_batch_uses_unique_names_and_counts_errors() {
        let base = std::env::temp_dir().join(format!(
            "clarity-files-paste-test-{}",
            std::process::id()
        ));
        let _ = fs::remove_dir_all(&base);
        let src = base.join("src");
        let dst = base.join("dst");
        fs::create_dir_all(&src).unwrap();
        fs::create_dir_all(&dst).unwrap();
        fs::write(src.join("note.txt"), "one").unwrap();
        fs::write(dst.join("note.txt"), "existing").unwrap();

        let outcome = run_paste(vec![src.join("note.txt")], dst.clone(), false);
        assert_eq!(outcome.ok_count, 1);
        assert!(outcome.error.is_empty());
        assert_eq!(fs::read_to_string(dst.join("note.txt")).unwrap(), "existing");
        assert_eq!(fs::read_to_string(dst.join("note (1).txt")).unwrap(), "one");

        // Cut within the same directory is skipped and not counted.
        let same = run_paste(vec![dst.join("note.txt")], dst.clone(), true);
        assert_eq!(same.ok_count, 0);
        assert!(dst.join("note.txt").exists());

        let _ = fs::remove_dir_all(&base);
    }

    fn temp_dir(label: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!(
            "clarity-files-ops-{}-{}",
            label,
            std::process::id()
        ));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn copy_and_move_reject_directory_into_itself_or_descendant() {
        let base = temp_dir("containment");
        let src = base.join("src");
        fs::create_dir_all(src.join("sub")).unwrap();
        fs::write(src.join("a.txt"), "a").unwrap();

        for dst in [src.clone(), src.join("child"), src.join("sub/child")] {
            let err = copy_path(&src, &dst).unwrap_err();
            assert_eq!(err.kind(), io::ErrorKind::InvalidInput);
            let msg = err.to_string();
            assert!(msg.contains("itself") || msg.contains("descendant"), "{msg}");
            let err = move_path(&src, &dst).unwrap_err();
            assert_eq!(err.kind(), io::ErrorKind::InvalidInput);
            assert!(src.join("a.txt").exists());
        }
        assert!(!src.join("child").exists());

        // Siblings sharing a name prefix are not descendants.
        copy_path(&src, &base.join("src-copy")).unwrap();
        assert!(base.join("src-copy/a.txt").exists());

        let _ = fs::remove_dir_all(&base);
    }

    #[test]
    fn move_falls_back_only_on_exdev_and_preserves_source_otherwise() {
        assert!(is_cross_device_error(&io::Error::from_raw_os_error(libc::EXDEV)));
        assert!(!is_cross_device_error(&io::Error::from_raw_os_error(libc::EACCES)));
        assert!(!is_cross_device_error(&io::Error::from_raw_os_error(libc::EISDIR)));

        let base = temp_dir("exdev");
        fs::create_dir_all(base.join("dst/nonempty")).unwrap();
        fs::write(base.join("dst/nonempty/keep"), "keep").unwrap();
        let src = base.join("src.txt");
        fs::write(&src, "payload").unwrap();

        // Rename onto a non-empty directory fails with a non-EXDEV error:
        // propagate it and leave the source untouched.
        let err = move_path(&src, &base.join("dst/nonempty")).unwrap_err();
        assert_ne!(err.raw_os_error(), Some(libc::EXDEV));
        assert_eq!(fs::read_to_string(&src).unwrap(), "payload");
        assert_eq!(fs::read_to_string(base.join("dst/nonempty/keep")).unwrap(), "keep");

        // EXDEV fallback helper copies + removes files.
        let lm = fs::symlink_metadata(&src).unwrap();
        let fallback_dst = base.join("fallback.txt");
        move_path_exdev_fallback(&src, &fallback_dst, &lm).unwrap();
        assert!(fs::symlink_metadata(&src).is_err());
        assert_eq!(fs::read_to_string(&fallback_dst).unwrap(), "payload");

        // Directory fallback preserves nested symlinks and removes source.
        let dir = base.join("dir");
        fs::create_dir_all(dir.join("sub")).unwrap();
        fs::write(dir.join("f"), "x").unwrap();
        std::os::unix::fs::symlink("../f", dir.join("sub/link")).unwrap();
        let dlm = fs::symlink_metadata(&dir).unwrap();
        let out = base.join("dir-out");
        move_path_exdev_fallback(&dir, &out, &dlm).unwrap();
        assert!(fs::symlink_metadata(&dir).is_err());
        assert_eq!(fs::read_to_string(out.join("sub/link")).unwrap(), "x");

        let _ = fs::remove_dir_all(&base);
    }

    #[test]
    fn dangling_symlinks_are_copied_moved_and_not_overwritten() {
        let base = temp_dir("dangling");
        let src_dir = base.join("src");
        let dst_dir = base.join("dst");
        fs::create_dir_all(&src_dir).unwrap();
        fs::create_dir_all(&dst_dir).unwrap();
        let link = src_dir.join("broken");
        std::os::unix::fs::symlink("missing-target", &link).unwrap();

        let copied = base.join("copied");
        copy_path(&link, &copied).unwrap();
        let meta = fs::symlink_metadata(&copied).unwrap();
        assert!(meta.file_type().is_symlink());
        assert_eq!(fs::read_link(&copied).unwrap(), PathBuf::from("missing-target"));

        let moved = base.join("moved");
        move_path(&link, &moved).unwrap();
        assert!(fs::symlink_metadata(&link).is_err());
        assert_eq!(fs::read_link(&moved).unwrap(), PathBuf::from("missing-target"));

        let outcome = run_paste(vec![moved.clone()], dst_dir.clone(), false);
        assert_eq!(outcome.ok_count, 1);
        assert!(outcome.error.is_empty());
        let pasted = dst_dir.join("moved");
        assert!(fs::symlink_metadata(&pasted).unwrap().file_type().is_symlink());

        let collided = dst_dir.join("collide");
        std::os::unix::fs::symlink("nowhere", &collided).unwrap();
        assert_eq!(
            model::unique_dest(&dst_dir, "collide"),
            dst_dir.join("collide (1)")
        );

        let _ = fs::remove_dir_all(&base);
    }

    #[test]
    fn fifo_sources_are_rejected_without_blocking() {
        let base = temp_dir("fifo");
        let fifo = base.join("pipe.fifo");
        let c_path = CString::new(fifo.as_os_str().as_bytes()).unwrap();
        let rc = unsafe { libc::mkfifo(c_path.as_ptr(), 0o644) };
        assert_eq!(rc, 0, "mkfifo failed: {}", io::Error::last_os_error());

        let err = copy_path(&fifo, &base.join("copy.fifo")).unwrap_err();
        assert_eq!(err.kind(), io::ErrorKind::InvalidInput);
        assert!(fs::symlink_metadata(base.join("copy.fifo")).is_err());

        // A FIFO nested in a directory must also fail rather than deadlock.
        let dir = base.join("tree");
        fs::create_dir_all(&dir).unwrap();
        fs::write(dir.join("ok.txt"), "ok").unwrap();
        let nested = dir.join("inner.fifo");
        let c_nested = CString::new(nested.as_os_str().as_bytes()).unwrap();
        assert_eq!(unsafe { libc::mkfifo(c_nested.as_ptr(), 0o644) }, 0);
        let err = copy_path(&dir, &base.join("tree-copy")).unwrap_err();
        assert_eq!(err.kind(), io::ErrorKind::InvalidInput);

        // EXDEV fallback refuses the FIFO before removing the source.
        let lm = fs::symlink_metadata(&fifo).unwrap();
        let err = move_path_exdev_fallback(&fifo, &base.join("fallback.fifo"), &lm).unwrap_err();
        assert_eq!(err.kind(), io::ErrorKind::InvalidInput);
        assert!(fs::symlink_metadata(&fifo).is_ok());

        let _ = fs::remove_dir_all(&base);
    }
}
