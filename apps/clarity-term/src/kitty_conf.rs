//! `kitty.conf` inheritance: font, palette, shell and background image.
//!
//! Mirrors the Python reference implementation's `read_kitty_profile()` and
//! `TerminalTab._spawn()` shell resolution rules.

use std::collections::BTreeMap;
use std::ffi::CString;
use std::fs;
use std::os::unix::ffi::OsStrExt;
use std::path::Path;

use clarity_common::env;
use clarity_common::proc_util::which;

#[derive(Clone, Debug, Default, PartialEq)]
pub struct KittyProfile {
    pub font_family: Option<String>,
    pub font_size: Option<f64>,
    pub shell: Option<String>,
    pub foreground: Option<String>,
    pub background: Option<String>,
    pub cursor: Option<String>,
    pub selection_foreground: Option<String>,
    pub selection_background: Option<String>,
    pub background_image: Option<String>,
    pub colors: BTreeMap<u8, String>,
}

impl KittyProfile {
    /// Parse `kitty.conf` text, probing candidate background image paths with
    /// `probe` (which returns `Some(path)` only when the image exists).
    pub fn parse_text_with_probe<F>(text: &str, probe: F) -> Self
    where
        F: Fn(&str) -> Option<String>,
    {
        let mut profile = Self::default();
        for raw_line in text.lines() {
            let line = raw_line.trim();
            if line.is_empty() || line.starts_with('#') {
                continue;
            }
            let mut parts = line.splitn(2, char::is_whitespace);
            let Some(key) = parts.next() else {
                continue;
            };
            let Some(rest) = parts.next() else {
                continue;
            };
            let key = key.trim();
            let val = rest.trim();
            match key {
                "font_family" => profile.font_family = Some(val.to_string()),
                "foreground" => profile.foreground = Some(val.to_string()),
                "background" => profile.background = Some(val.to_string()),
                "cursor" => profile.cursor = Some(val.to_string()),
                "selection_foreground" => {
                    profile.selection_foreground = Some(val.to_string());
                }
                "selection_background" => {
                    profile.selection_background = Some(val.to_string());
                }
                "shell" => {
                    if !val.is_empty() && val != "." {
                        profile.shell = Some(val.to_string());
                    }
                }
                "font_size" => {
                    if let Ok(size) = val.parse::<f64>() {
                        if size.is_finite() && size > 0.0 {
                            profile.font_size = Some(size);
                        }
                    }
                }
                "background_image" => {
                    let lower = val.to_ascii_lowercase();
                    if !lower.is_empty() && lower != "none" {
                        if let Some(path) = probe(val) {
                            profile.background_image = Some(path);
                        }
                    }
                }
                _ => {
                    if let Some(rest) = key.strip_prefix("color") {
                        if !rest.is_empty() && rest.chars().all(|c| c.is_ascii_digit()) {
                            if let Ok(idx) = rest.parse::<u32>() {
                                if idx < 16 {
                                    profile.colors.insert(idx as u8, val.to_string());
                                }
                            }
                        }
                    }
                }
            }
        }
        profile
    }

    /// Parse `kitty.conf` text with filesystem-backed background image checks.
    pub fn parse_text(text: &str) -> Self {
        Self::parse_text_with_probe(text, |raw| {
            let path = env::expand_user(raw);
            if path.is_file() {
                Some(path.to_string_lossy().into_owned())
            } else {
                None
            }
        })
    }

    /// Read a specific `kitty.conf` file.
    pub fn read_from(path: &Path) -> Self {
        if !path.is_file() {
            return Self::default();
        }
        match fs::read(path) {
            Ok(bytes) => Self::parse_text(&String::from_utf8_lossy(&bytes)),
            Err(_) => Self::default(),
        }
    }
}

/// Read the active `~/.config/kitty/kitty.conf` (honoring `$XDG_CONFIG_HOME`).
pub fn read_kitty_profile() -> KittyProfile {
    KittyProfile::read_from(&env::config_dir().join("kitty").join("kitty.conf"))
}

/// Minimal POSIX-shell style tokenizer matching `shlex.split` for the cases
/// relevant to `shell` directives (quotes and backslash escapes, no comments).
pub fn shell_split(input: &str) -> Result<Vec<String>, ()> {
    let mut out = Vec::new();
    let mut cur = String::new();
    let mut has_token = false;
    let mut chars = input.chars().peekable();

    while let Some(c) = chars.next() {
        match c {
            c if c.is_whitespace() => {
                if has_token {
                    out.push(std::mem::take(&mut cur));
                    has_token = false;
                }
            }
            '\'' => {
                has_token = true;
                let mut closed = false;
                while let Some(ch) = chars.next() {
                    if ch == '\'' {
                        closed = true;
                        break;
                    }
                    cur.push(ch);
                }
                if !closed {
                    return Err(());
                }
            }
            '"' => {
                has_token = true;
                let mut closed = false;
                while let Some(ch) = chars.next() {
                    match ch {
                        '"' => {
                            closed = true;
                            break;
                        }
                        '\\' => match chars.peek() {
                            Some(&next) if matches!(next, '"' | '\\' | '$' | '`' | '\n') => {
                                chars.next();
                                if next != '\n' {
                                    cur.push(next);
                                }
                            }
                            _ => cur.push('\\'),
                        },
                        other => cur.push(other),
                    }
                }
                if !closed {
                    return Err(());
                }
            }
            '\\' => {
                has_token = true;
                match chars.next() {
                    Some(next) => cur.push(next),
                    None => return Err(()),
                }
            }
            other => {
                has_token = true;
                cur.push(other);
            }
        }
    }
    if has_token {
        out.push(cur);
    }
    Ok(out)
}

/// Resolve the shell argv from a `kitty.conf` profile with injectable
/// executable/`which` probes (kept pure for unit testing).
pub fn resolve_shell_argv(
    profile: &KittyProfile,
    is_exec: &dyn Fn(&Path) -> bool,
    lookup: &dyn Fn(&str) -> Option<String>,
    env_shell: Option<&str>,
) -> Vec<String> {
    if let Some(raw) = profile
        .shell
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty() && *s != ".")
    {
        let cand = shell_split(raw).unwrap_or_else(|_| vec![raw.to_string()]);
        if let Some(first) = cand.first() {
            let exe_path = env::expand_user(first);
            let exe = exe_path.to_string_lossy().into_owned();
            if Path::new(&exe).is_absolute() && is_exec(&exe_path) {
                let mut argv = vec![exe];
                argv.extend_from_slice(&cand[1..]);
                return argv;
            }
            if let Some(found) = lookup(first) {
                let mut argv = vec![found];
                argv.extend_from_slice(&cand[1..]);
                return argv;
            }
        }
    }
    vec![env_shell
        .filter(|s| !s.is_empty())
        .unwrap_or("/bin/bash")
        .to_string()]
}

fn is_executable_path(path: &Path) -> bool {
    let Ok(c_path) = CString::new(path.as_os_str().as_bytes()) else {
        return false;
    };
    unsafe { libc::access(c_path.as_ptr(), libc::X_OK) == 0 }
}

/// Resolve the shell argv used when spawning a tab without an explicit command.
pub fn resolve_default_shell(profile: &KittyProfile) -> Vec<String> {
    let env_shell = std::env::var("SHELL").ok();
    resolve_shell_argv(
        profile,
        &is_executable_path,
        &|name| which(name).map(|path| path.to_string_lossy().into_owned()),
        env_shell.as_deref(),
    )
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;
    use std::os::unix::fs::PermissionsExt;
    use std::path::PathBuf;
    use std::sync::atomic::{AtomicU64, Ordering};

    static SEQ: AtomicU64 = AtomicU64::new(0);

    fn temp_dir(tag: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!(
            "clarity-term-kitty-{tag}-{}-{}",
            std::process::id(),
            SEQ.fetch_add(1, Ordering::Relaxed)
        ));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn parses_supported_kitty_keys_and_ignores_noise() {
        let text = r#"
            # comment line
            font_family JetBrains Mono
            font_size 13.5
            shell /bin/fish -l
            foreground #ffffff
            background #000000
            cursor #5b9bf8
            selection_foreground #111111
            selection_background #222222
            color0 #1e2430
            color15 #ffffff
            color16 #999999
            colorfoo #888888
            background_image none
            malformed_line_without_value
        "#;
        let profile = KittyProfile::parse_text_with_probe(text, |_| panic!("no image probe"));
        assert_eq!(profile.font_family.as_deref(), Some("JetBrains Mono"));
        assert_eq!(profile.font_size, Some(13.5));
        assert_eq!(profile.shell.as_deref(), Some("/bin/fish -l"));
        assert_eq!(profile.foreground.as_deref(), Some("#ffffff"));
        assert_eq!(profile.background.as_deref(), Some("#000000"));
        assert_eq!(profile.cursor.as_deref(), Some("#5b9bf8"));
        assert_eq!(profile.selection_foreground.as_deref(), Some("#111111"));
        assert_eq!(profile.selection_background.as_deref(), Some("#222222"));
        assert_eq!(profile.colors.len(), 2);
        assert_eq!(profile.colors.get(&0).map(String::as_str), Some("#1e2430"));
        assert_eq!(profile.colors.get(&15).map(String::as_str), Some("#ffffff"));
        assert_eq!(profile.background_image, None);
    }

    #[test]
    fn ignores_invalid_font_size_and_dot_shell_and_probes_images() {
        let text = "font_size not-a-number\nshell .\nbackground_image ~/wall.png\n";
        let probed = KittyProfile::parse_text_with_probe(text, |raw| {
            assert_eq!(raw, "~/wall.png");
            Some("/home/u/wall.png".to_string())
        });
        assert_eq!(probed.font_size, None);
        assert_eq!(probed.shell, None);
        assert_eq!(probed.background_image.as_deref(), Some("/home/u/wall.png"));

        let missing = KittyProfile::parse_text_with_probe(text, |_| None);
        assert_eq!(missing.background_image, None);
    }

    #[test]
    fn rejects_non_finite_zero_and_negative_font_sizes() {
        for bad in ["NaN", "nan", "inf", "-inf", "infinity", "0", "0.0", "-0.0", "-12", "-0.5"] {
            let text = format!("font_size {bad}\n");
            let profile = KittyProfile::parse_text_with_probe(&text, |_| None);
            assert_eq!(profile.font_size, None, "font_size {bad:?} should be rejected");
        }
        let valid = KittyProfile::parse_text_with_probe("font_size 14.25\n", |_| None);
        assert_eq!(valid.font_size, Some(14.25));
    }

    #[test]
    fn read_from_reads_file_and_checks_real_background_image() {
        let dir = temp_dir("read");
        let wallpaper = dir.join("wall.png");
        fs::write(&wallpaper, b"png").unwrap();
        let conf = dir.join("kitty.conf");
        fs::write(
            &conf,
            format!(
                "font_family Fira Code\nfont_size 11\nbackground_image {}\ncolor3 #ff0000\n",
                wallpaper.display()
            ),
        )
        .unwrap();

        let profile = KittyProfile::read_from(&conf);
        assert_eq!(profile.font_family.as_deref(), Some("Fira Code"));
        assert_eq!(profile.font_size, Some(11.0));
        assert_eq!(
            profile.background_image.as_deref(),
            Some(wallpaper.to_string_lossy().as_ref())
        );
        assert_eq!(profile.colors.get(&3).map(String::as_str), Some("#ff0000"));

        assert_eq!(KittyProfile::read_from(&dir.join("missing.conf")), KittyProfile::default());
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn shell_split_handles_quotes_escapes_and_errors() {
        assert_eq!(
            shell_split("/bin/bash -c 'echo hello world'").unwrap(),
            vec!["/bin/bash", "-c", "echo hello world"]
        );
        assert_eq!(
            shell_split("  /usr/bin/fish\t-l  ").unwrap(),
            vec!["/usr/bin/fish", "-l"]
        );
        assert_eq!(
            shell_split(r#""my shell" arg\ with\ space"#).unwrap(),
            vec!["my shell", "arg with space"]
        );
        assert_eq!(shell_split("''").unwrap(), vec![""]);
        assert_eq!(shell_split("'unterminated"), Err(()));
        assert_eq!(shell_split("\"unterminated"), Err(()));
        assert_eq!(shell_split("trailing\\"), Err(()));
    }

    #[test]
    fn resolve_shell_prefers_kitty_absolute_then_path_then_env() {
        let dir = temp_dir("shell");
        let fake_shell = dir.join("fish");
        fs::write(&fake_shell, b"#!/bin/sh\n").unwrap();
        fs::set_permissions(&fake_shell, fs::Permissions::from_mode(0o755)).unwrap();

        let mut profile = KittyProfile::default();
        profile.shell = Some(format!("{} -l", fake_shell.display()));
        let argv = resolve_shell_argv(
            &profile,
            &|p| p == fake_shell,
            &|_| None,
            Some("/bin/bash"),
        );
        assert_eq!(
            argv,
            vec![fake_shell.to_string_lossy().into_owned(), "-l".into()]
        );

        profile.shell = Some("myfish --login".into());
        let argv = resolve_shell_argv(
            &profile,
            &|_| false,
            &|name| (name == "myfish").then(|| "/opt/bin/myfish".to_string()),
            Some("/bin/bash"),
        );
        assert_eq!(argv, vec!["/opt/bin/myfish", "--login"]);

        profile.shell = Some("unknown-shell".into());
        let argv = resolve_shell_argv(
            &profile,
            &|_| false,
            &|_| None,
            Some("/usr/bin/zsh"),
        );
        assert_eq!(argv, vec!["/usr/bin/zsh"]);

        profile.shell = None;
        let argv = resolve_shell_argv(&profile, &|_| false, &|_| None, None);
        assert_eq!(argv, vec!["/bin/bash"]);
        let argv = resolve_shell_argv(&profile, &|_| false, &|_| None, Some(""));
        assert_eq!(argv, vec!["/bin/bash"]);

        let _ = fs::remove_dir_all(&dir);
    }
}
