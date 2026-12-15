//! Shared UI helpers: macOS traffic-light CSD controls, active-window CSS
//! class tracking and safe executable-path resolution.

use std::path::{Path, PathBuf};

use gtk4 as gtk;
use gtk4::prelude::*;

use crate::env;

fn normalize_prefix(prefix: &str) -> &str {
    let trimmed = prefix.trim();
    let trimmed = trimmed.strip_suffix("-dot").unwrap_or(trimmed);
    if trimmed.is_empty() {
        "clarity"
    } else {
        trimmed
    }
}

/// Build the macOS-style traffic-light close/minimize/maximize controls.
///
/// Uses the shared `clarity-lights` / `clarity-dot` CSS classes; include
/// `traffic_light_css("clarity")` in the application stylesheet.
pub fn build_traffic_lights(window: &gtk4::Window) -> gtk::Box {
    build_traffic_lights_prefixed(window, "clarity")
}

/// Build traffic-light controls using a custom CSS class prefix (for example
/// `"cf"` produces `cf-dot`, `cf-dot-close`, ...).
pub fn build_traffic_lights_prefixed(window: &gtk4::Window, prefix: &str) -> gtk::Box {
    let prefix = normalize_prefix(prefix);
    let lights = gtk::Box::new(gtk::Orientation::Horizontal, 8);
    lights.set_valign(gtk::Align::Center);
    lights.add_css_class(&format!("{prefix}-lights"));

    let close_btn = make_dot_button(
        prefix,
        "close",
        "关闭",
        {
            let win = window.clone();
            move |_| win.close()
        },
    );
    lights.append(&close_btn);

    let min_btn = make_dot_button(
        prefix,
        "min",
        "最小化",
        {
            let win = window.clone();
            move |_| win.minimize()
        },
    );
    lights.append(&min_btn);

    let max_btn = make_dot_button(
        prefix,
        "max",
        "最大化 / 还原",
        {
            let win = window.clone();
            move |_| {
                if win.is_maximized() {
                    win.unmaximize();
                } else {
                    win.maximize();
                }
            }
        },
    );
    lights.append(&max_btn);

    lights
}

fn make_dot_button<F>(prefix: &str, kind: &str, tooltip: &str, on_click: F) -> gtk::Button
where
    F: Fn(&gtk::Button) + 'static,
{
    let button = gtk::Button::new();
    button.set_size_request(12, 12);
    button.set_valign(gtk::Align::Center);
    button.set_focusable(false);
    button.set_tooltip_text(Some(tooltip));
    button.add_css_class(&format!("{prefix}-dot"));
    button.add_css_class(&format!("{prefix}-dot-{kind}"));
    button.connect_clicked(move |btn| on_click(btn));
    button
}

/// CSS for the traffic-light controls using the given class prefix.
///
/// The prefix may be `"clarity"`, an app prefix such as `"cf"`, or a full
/// `"cf-dot"` class (the `-dot` suffix is normalized away).
pub fn traffic_light_css(prefix: &str) -> String {
    let p = normalize_prefix(prefix);
    format!(
        r#"
.{p}-lights {{
    padding: 0 4px 0 2px;
}}
button.{p}-dot, .{p}-dot {{
    min-width: 12px;
    min-height: 12px;
    padding: 0;
    margin: 0;
    border-radius: 999px;
    border: 1px solid rgba(0, 0, 0, 0.18);
    box-shadow: none;
}}
button.{p}-dot-close, .{p}-dot-close {{ background-color: #ff5f57; }}
button.{p}-dot-min,   .{p}-dot-min   {{ background-color: #febc2e; }}
button.{p}-dot-max,   .{p}-dot-max   {{ background-color: #28c840; }}
button.{p}-dot-close:hover {{ background-color: #ff736c; }}
button.{p}-dot-min:hover   {{ background-color: #ffca4d; }}
button.{p}-dot-max:hover   {{ background-color: #42db58; }}
window.clarity-inactive .{p}-lights button.{p}-dot {{ background-color: #6c7380; }}
window.clarity-inactive .{p}-lights:hover button.{p}-dot-close {{ background-color: #ff5f57; }}
window.clarity-inactive .{p}-lights:hover button.{p}-dot-min   {{ background-color: #febc2e; }}
window.clarity-inactive .{p}-lights:hover button.{p}-dot-max   {{ background-color: #28c840; }}
"#
    )
}

/// Keep the `clarity-inactive` CSS class in sync with `window.is-active()`.
pub fn attach_active_window_class(window: &gtk4::Window) {
    update_active_class(window);
    window.connect_is_active_notify(|win| {
        update_active_class(win);
    });
}

fn update_active_class(window: &gtk4::Window) {
    if window.is_active() {
        window.remove_css_class("clarity-inactive");
    } else {
        window.add_css_class("clarity-inactive");
    }
}

fn strip_deleted_suffix(path: &Path) -> PathBuf {
    const SUFFIX: &str = " (deleted)";
    let raw = path.to_string_lossy();
    if let Some(clean) = raw.strip_suffix(SUFFIX) {
        PathBuf::from(clean)
    } else {
        path.to_path_buf()
    }
}

fn fallback_exe(fallback_name: &str) -> PathBuf {
    let local = env::home_dir()
        .join(".local")
        .join("bin")
        .join(fallback_name);
    if local.is_file() {
        local
    } else {
        PathBuf::from(fallback_name)
    }
}

/// Resolve the current executable path safely for self-re-exec.
///
/// Linux appends `" (deleted)"` to `/proc/self/exe` after a binary upgrade;
/// that suffix is stripped. If the resolved path is unavailable, falls back to
/// `~/.local/bin/<fallback_name>` when it exists, otherwise the bare
/// `<fallback_name>` (resolved via `PATH`).
pub fn safe_current_exe(fallback_name: &str) -> PathBuf {
    if let Ok(exe) = std::env::current_exe() {
        let cleaned = strip_deleted_suffix(&exe);
        if cleaned.exists() {
            return cleaned;
        }
    }
    fallback_exe(fallback_name)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn traffic_light_css_contains_expected_colors_and_prefix() {
        let css = traffic_light_css("cf");
        assert!(css.contains(".cf-dot-close"));
        assert!(css.contains(".cf-dot-min"));
        assert!(css.contains(".cf-dot-max"));
        assert!(css.contains("#ff5f57"));
        assert!(css.contains("#febc2e"));
        assert!(css.contains("#28c840"));
        assert!(css.contains("window.clarity-inactive"));

        let css_default = traffic_light_css("  ");
        assert!(css_default.contains(".clarity-dot-close"));

        let css_suffix = traffic_light_css("clarity-dot");
        assert!(css_suffix.contains(".clarity-dot-close"));
        assert!(!css_suffix.contains("clarity-dot-dot"));
    }

    #[test]
    fn strip_deleted_suffix_removes_only_linux_marker() {
        assert_eq!(
            strip_deleted_suffix(Path::new("/home/u/.local/bin/clarity-term (deleted)")),
            PathBuf::from("/home/u/.local/bin/clarity-term")
        );
        assert_eq!(
            strip_deleted_suffix(Path::new("/home/u/.local/bin/clarity-term")),
            PathBuf::from("/home/u/.local/bin/clarity-term")
        );
    }

    #[test]
    fn safe_current_exe_returns_existing_path() {
        let exe = safe_current_exe("clarity-test");
        assert!(
            exe.is_absolute() || exe == PathBuf::from("clarity-test"),
            "unexpected exe path: {exe:?}"
        );
        if exe.is_absolute() {
            assert!(exe.exists(), "current exe should exist: {exe:?}");
        }
    }
}
