//! Clarity Shell three-theme palette, live `settings.json` theme reading,
//! Adwaita color-scheme application, CSS helpers and file watching.

use std::path::Path;
use std::str::FromStr;

use gtk4::gdk;
use gtk4::gio;
use gtk4::gio::prelude::*;
use gtk4::glib;

use crate::env;

/// The three Clarity Shell theme variants.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum ThemeVariant {
    Dark,
    Light,
    Warm,
}

impl Default for ThemeVariant {
    fn default() -> Self {
        Self::Dark
    }
}

impl ThemeVariant {
    pub const ALL: [ThemeVariant; 3] = [ThemeVariant::Dark, ThemeVariant::Light, ThemeVariant::Warm];

    /// Lowercase theme name used in `settings.json` and CSS.
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Dark => "dark",
            Self::Light => "light",
            Self::Warm => "warm",
        }
    }

    /// Parse a theme name case-insensitively. Returns `None` for unknown names.
    pub fn from_name(name: &str) -> Option<Self> {
        match name.trim().to_ascii_lowercase().as_str() {
            "dark" => Some(Self::Dark),
            "light" => Some(Self::Light),
            "warm" => Some(Self::Warm),
            _ => None,
        }
    }

    /// Parse a theme name tolerantly, defaulting to Dark.
    pub fn parse_or_dark(name: &str) -> Self {
        Self::from_name(name).unwrap_or(Self::Dark)
    }

    pub fn is_dark(self) -> bool {
        matches!(self, Self::Dark)
    }

    pub fn is_light(self) -> bool {
        matches!(self, Self::Light)
    }

    pub fn is_warm(self) -> bool {
        matches!(self, Self::Warm)
    }

    /// Shared base palette tokens for this variant.
    pub fn palette(self) -> &'static ThemePalette {
        match self {
            Self::Dark => &DARK_PALETTE,
            Self::Light => &LIGHT_PALETTE,
            Self::Warm => &WARM_PALETTE,
        }
    }
}

impl std::fmt::Display for ThemeVariant {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(self.as_str())
    }
}

impl FromStr for ThemeVariant {
    type Err = ();

    fn from_str(s: &str) -> Result<Self, Self::Err> {
        Self::from_name(s).ok_or(())
    }
}

/// Shared base theme tokens matching `quickshell/Theme.qml` and the Python
/// applications' palettes. App-specific palettes extend these tokens.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ThemePalette {
    pub name: &'static str,
    pub dark_scheme: bool,
    pub bg: &'static str,
    pub sidebar: &'static str,
    pub surface: &'static str,
    pub surface_alt: &'static str,
    pub bar_bg: &'static str,
    pub bar_bg_inactive: &'static str,
    pub bar_border: &'static str,
    pub card_bg: &'static str,
    pub card_border: &'static str,
    pub hover: &'static str,
    pub btn_hover: &'static str,
    pub sel: &'static str,
    pub sel_border: &'static str,
    pub text: &'static str,
    pub text_sec: &'static str,
    pub text_muted: &'static str,
    pub accent: &'static str,
    pub accent_soft: &'static str,
    pub danger: &'static str,
    pub danger_soft: &'static str,
    pub success: &'static str,
    pub success_soft: &'static str,
    pub warn: &'static str,
    pub purple: &'static str,
    pub cyan: &'static str,
    pub dot_inactive: &'static str,
    pub tab_bg: &'static str,
    pub tab_active_bg: &'static str,
    pub term_bg: &'static str,
    pub term_fg: &'static str,
    pub term_cursor: &'static str,
    pub term_sel_bg: &'static str,
    pub term_sel_fg: &'static str,
}

pub static DARK_PALETTE: ThemePalette = ThemePalette {
    name: "dark",
    dark_scheme: true,
    bg: "#11151e",
    sidebar: "#151a25",
    surface: "#181d28",
    surface_alt: "#1f2634",
    bar_bg: "#181d28",
    bar_bg_inactive: "#141822",
    bar_border: "rgba(255, 255, 255, 0.08)",
    card_bg: "rgba(255, 255, 255, 0.045)",
    card_border: "rgba(255, 255, 255, 0.09)",
    hover: "rgba(255, 255, 255, 0.07)",
    btn_hover: "rgba(255, 255, 255, 0.14)",
    sel: "rgba(91, 155, 248, 0.24)",
    sel_border: "rgba(91, 155, 248, 0.55)",
    text: "#f1f5f9",
    text_sec: "#cbd5e1",
    text_muted: "#94a3b8",
    accent: "#5b9bf8",
    accent_soft: "rgba(91, 155, 248, 0.22)",
    danger: "#f87171",
    danger_soft: "rgba(248, 113, 113, 0.18)",
    success: "#34d399",
    success_soft: "rgba(52, 211, 153, 0.16)",
    warn: "#fbbf24",
    purple: "#a78bfa",
    cyan: "#22d3ee",
    dot_inactive: "#6c7380",
    tab_bg: "rgba(255, 255, 255, 0.06)",
    tab_active_bg: "rgba(255, 255, 255, 0.14)",
    term_bg: "#11151e",
    term_fg: "#e8eef7",
    term_cursor: "#5b9bf8",
    term_sel_bg: "#2b426b",
    term_sel_fg: "#ffffff",
};

pub static LIGHT_PALETTE: ThemePalette = ThemePalette {
    name: "light",
    dark_scheme: false,
    bg: "#f7f9fc",
    sidebar: "#eef2f7",
    surface: "#ffffff",
    surface_alt: "#f1f5f9",
    bar_bg: "#f4f6fa",
    bar_bg_inactive: "#ebeef4",
    bar_border: "rgba(16, 24, 40, 0.10)",
    card_bg: "rgba(16, 24, 40, 0.03)",
    card_border: "rgba(16, 24, 40, 0.09)",
    hover: "rgba(16, 24, 40, 0.055)",
    btn_hover: "rgba(16, 24, 40, 0.10)",
    sel: "rgba(47, 111, 235, 0.14)",
    sel_border: "rgba(47, 111, 235, 0.45)",
    text: "#101828",
    text_sec: "#344054",
    text_muted: "#667085",
    accent: "#2f6feb",
    accent_soft: "rgba(47, 111, 235, 0.16)",
    danger: "#dc2626",
    danger_soft: "rgba(220, 38, 38, 0.12)",
    success: "#0e9f6e",
    success_soft: "rgba(14, 159, 110, 0.14)",
    warn: "#b45309",
    purple: "#7c3aed",
    cyan: "#0891b2",
    dot_inactive: "#b8c0cc",
    tab_bg: "rgba(16, 24, 40, 0.05)",
    tab_active_bg: "rgba(16, 24, 40, 0.11)",
    term_bg: "#fafcff",
    term_fg: "#101828",
    term_cursor: "#2f6feb",
    term_sel_bg: "#c7ddff",
    term_sel_fg: "#101828",
};

pub static WARM_PALETTE: ThemePalette = ThemePalette {
    name: "warm",
    dark_scheme: false,
    bg: "#f7f0e4",
    sidebar: "#f1e7d6",
    surface: "#fbf5ea",
    surface_alt: "#efe4d2",
    bar_bg: "#faf3e6",
    bar_bg_inactive: "#f2e8d8",
    bar_border: "rgba(42, 26, 8, 0.12)",
    card_bg: "rgba(42, 26, 8, 0.035)",
    card_border: "rgba(42, 26, 8, 0.10)",
    hover: "rgba(42, 26, 8, 0.06)",
    btn_hover: "rgba(42, 26, 8, 0.10)",
    sel: "rgba(192, 86, 33, 0.16)",
    sel_border: "rgba(192, 86, 33, 0.45)",
    text: "#2a2118",
    text_sec: "#514236",
    text_muted: "#7e6c59",
    accent: "#c05621",
    accent_soft: "rgba(192, 86, 33, 0.16)",
    danger: "#b91c1c",
    danger_soft: "rgba(185, 28, 28, 0.13)",
    success: "#4a7c36",
    success_soft: "rgba(74, 124, 54, 0.15)",
    warn: "#a16207",
    purple: "#7c3aed",
    cyan: "#0f766e",
    dot_inactive: "#c4b49e",
    tab_bg: "rgba(42, 26, 8, 0.05)",
    tab_active_bg: "rgba(42, 26, 8, 0.12)",
    term_bg: "#f7f0e4",
    term_fg: "#1c1b1f",
    term_cursor: "#e8953a",
    term_sel_bg: "#ffd6a8",
    term_sel_fg: "#1c1b1f",
};

/// Parse a Clarity theme variant from JSON text (`themeVariant` field).
pub fn parse_theme_json(json: &str) -> ThemeVariant {
    let Ok(value) = serde_json::from_str::<serde_json::Value>(json) else {
        return ThemeVariant::Dark;
    };
    let Some(name) = value.get("themeVariant").and_then(|v| v.as_str()) else {
        return ThemeVariant::Dark;
    };
    ThemeVariant::parse_or_dark(name)
}

/// Read the Clarity theme variant from a specific `settings.json` path.
pub fn read_clarity_theme_from(path: impl AsRef<Path>) -> ThemeVariant {
    match std::fs::read_to_string(path) {
        Ok(text) => parse_theme_json(&text),
        Err(_) => ThemeVariant::Dark,
    }
}

/// Read the active Clarity theme variant from
/// `$XDG_CONFIG_HOME/clarity-shell/settings.json`, defaulting to Dark.
pub fn read_clarity_theme() -> ThemeVariant {
    read_clarity_theme_from(env::settings_file())
}

/// Apply the matching Libadwaita color scheme to the default `StyleManager`.
pub fn apply_adw_color_scheme(variant: ThemeVariant) {
    let manager = libadwaita::StyleManager::default();
    manager.set_color_scheme(if variant.is_dark() {
        libadwaita::ColorScheme::ForceDark
    } else {
        libadwaita::ColorScheme::ForceLight
    });
}

/// Parse a CSS color into a `gdk::RGBA`, falling back to `fallback` and
/// finally opaque black if both strings are invalid.
pub fn parse_rgba(spec: &str, fallback: &str) -> gdk::RGBA {
    if let Ok(color) = gdk::RGBA::parse(spec) {
        return color;
    }
    gdk::RGBA::parse(fallback).unwrap_or_else(|_| gdk::RGBA::new(0.0, 0.0, 0.0, 1.0))
}

/// Install a CSS provider on the default display with application priority.
pub fn apply_app_css(provider: &gtk4::CssProvider) {
    if let Some(display) = gdk::Display::default() {
        apply_app_css_for_display(&display, provider);
    }
}

/// Install a CSS provider on an explicit display with application priority.
#[allow(deprecated)]
pub fn apply_app_css_for_display(display: &gdk::Display, provider: &gtk4::CssProvider) {
    gtk4::style_context_add_provider_for_display(
        display,
        provider,
        gtk4::STYLE_PROVIDER_PRIORITY_APPLICATION,
    );
}

/// Returns true for the file monitor events the Clarity apps treat as
/// "content changed" triggers.
pub fn is_relevant_monitor_event(event: gio::FileMonitorEvent) -> bool {
    matches!(
        event,
        gio::FileMonitorEvent::Changed
            | gio::FileMonitorEvent::ChangesDoneHint
            | gio::FileMonitorEvent::Created
            | gio::FileMonitorEvent::MovedIn
    )
}

/// RAII wrapper around a single `gio::FileMonitor`.
///
/// The monitor is cancelled on drop. Create with [`DirWatch::file`] (mirrors
/// Python `Gio.File.monitor_file`) or [`DirWatch::directory`] (mirrors
/// `monitor_directory`).
pub struct DirWatch {
    monitor: Option<gio::FileMonitor>,
}

impl DirWatch {
    fn create(path: impl AsRef<Path>, directory: bool) -> Self {
        let file = gio::File::for_path(path.as_ref());
        let result = if directory {
            file.monitor_directory(gio::FileMonitorFlags::NONE, None::<&gio::Cancellable>)
        } else {
            file.monitor_file(gio::FileMonitorFlags::NONE, None::<&gio::Cancellable>)
        };
        Self {
            monitor: result.ok(),
        }
    }

    /// Watch a specific file (the usual choice for `settings.json`/`kitty.conf`).
    pub fn file(path: impl AsRef<Path>) -> Self {
        Self::create(path, false)
    }

    /// Watch a directory for child changes.
    pub fn directory(path: impl AsRef<Path>) -> Self {
        Self::create(path, true)
    }

    pub fn is_active(&self) -> bool {
        self.monitor.is_some()
    }

    pub fn monitor(&self) -> Option<&gio::FileMonitor> {
        self.monitor.as_ref()
    }

    /// Invoke `callback` for every raw file monitor event.
    pub fn connect<F>(&self, callback: F) -> Option<glib::SignalHandlerId>
    where
        F: Fn(gio::FileMonitorEvent) + 'static,
    {
        let monitor = self.monitor.as_ref()?;
        Some(monitor.connect_changed(move |_mon, _file, _other, event| callback(event)))
    }

    /// Invoke `callback` with the event and changed file path (if available).
    pub fn connect_path<F>(&self, callback: F) -> Option<glib::SignalHandlerId>
    where
        F: Fn(gio::FileMonitorEvent, Option<std::path::PathBuf>) + 'static,
    {
        let monitor = self.monitor.as_ref()?;
        Some(monitor.connect_changed(move |_mon, file, _other, event| {
            callback(event, file.path());
        }))
    }

    /// Convenience helper: call `callback()` only for content-change events,
    /// ignoring transient metadata events.
    pub fn connect_relevant<F>(&self, callback: F) -> Option<glib::SignalHandlerId>
    where
        F: Fn() + 'static,
    {
        self.connect(move |event| {
            if is_relevant_monitor_event(event) {
                callback();
            }
        })
    }

    /// Cancel the underlying monitor if one was created.
    pub fn cancel(&self) {
        if let Some(monitor) = &self.monitor {
            let _ = monitor.cancel();
        }
    }
}

impl Drop for DirWatch {
    fn drop(&mut self) {
        self.cancel();
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;

    #[test]
    fn theme_variant_parsing_and_display() {
        assert_eq!(ThemeVariant::default(), ThemeVariant::Dark);
        assert_eq!(ThemeVariant::from_name("dark"), Some(ThemeVariant::Dark));
        assert_eq!(ThemeVariant::from_name(" LIGHT "), Some(ThemeVariant::Light));
        assert_eq!(ThemeVariant::from_name("Warm"), Some(ThemeVariant::Warm));
        assert_eq!(ThemeVariant::from_name("neon"), None);
        assert_eq!(ThemeVariant::parse_or_dark("neon"), ThemeVariant::Dark);
        assert_eq!(ThemeVariant::Dark.as_str(), "dark");
        assert_eq!(ThemeVariant::Light.to_string(), "light");
        assert_eq!(ThemeVariant::Warm.to_string(), "warm");
        assert!("light".parse::<ThemeVariant>().is_ok());
        assert!("bogus".parse::<ThemeVariant>().is_err());

        assert!(ThemeVariant::Dark.is_dark());
        assert!(!ThemeVariant::Light.is_dark());
        assert!(ThemeVariant::Light.is_light());
        assert!(ThemeVariant::Warm.is_warm());

        let serialized = serde_json::to_string(&ThemeVariant::Warm).unwrap();
        assert_eq!(serialized, "\"warm\"");
        let deserialized: ThemeVariant = serde_json::from_str("\"light\"").unwrap();
        assert_eq!(deserialized, ThemeVariant::Light);
    }

    #[test]
    fn parse_theme_json_and_file() {
        assert_eq!(
            parse_theme_json(r#"{"themeVariant":"warm"}"#),
            ThemeVariant::Warm
        );
        assert_eq!(
            parse_theme_json(r#"{"themeVariant":"Light"}"#),
            ThemeVariant::Light
        );
        assert_eq!(parse_theme_json(r#"{"themeVariant":"teal"}"#), ThemeVariant::Dark);
        assert_eq!(parse_theme_json(r#"{"other":1}"#), ThemeVariant::Dark);
        assert_eq!(parse_theme_json("not json"), ThemeVariant::Dark);

        let dir = std::env::temp_dir().join(format!(
            "clarity-common-theme-test-{}",
            std::process::id()
        ));
        let _ = fs::create_dir_all(&dir);
        let path = dir.join("settings.json");
        fs::write(&path, r#"{"themeVariant":"light","dndEnabled":true}"#).unwrap();
        assert_eq!(read_clarity_theme_from(&path), ThemeVariant::Light);
        fs::write(&path, r#"{"themeVariant":"warm"}"#).unwrap();
        assert_eq!(read_clarity_theme_from(&path), ThemeVariant::Warm);
        fs::remove_file(&path).unwrap();
        assert_eq!(read_clarity_theme_from(&path), ThemeVariant::Dark);
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn palettes_match_expected_tokens() {
        let dark = ThemeVariant::Dark.palette();
        assert!(dark.dark_scheme);
        assert_eq!(dark.name, "dark");
        assert_eq!(dark.bg, "#11151e");
        assert_eq!(dark.text, "#f1f5f9");
        assert_eq!(dark.accent, "#5b9bf8");
        assert_eq!(dark.term_bg, "#11151e");

        let light = ThemeVariant::Light.palette();
        assert!(!light.dark_scheme);
        assert_eq!(light.bg, "#f7f9fc");
        assert_eq!(light.accent, "#2f6feb");
        assert_eq!(light.sidebar, "#eef2f7");

        let warm = ThemeVariant::Warm.palette();
        assert!(!warm.dark_scheme);
        assert_eq!(warm.bg, "#f7f0e4");
        assert_eq!(warm.accent, "#c05621");
        assert_eq!(warm.term_cursor, "#e8953a");
    }

    #[test]
    fn parse_rgba_parses_hex_rgba_and_fallback() {
        let red = parse_rgba("#ff0000", "#000000");
        assert!((red.red() - 1.0).abs() < 1e-4);
        assert!((red.green()).abs() < 1e-4);
        assert!((red.blue()).abs() < 1e-4);
        assert!((red.alpha() - 1.0).abs() < 1e-4);

        let translucent = parse_rgba("rgba(0, 255, 0, 0.5)", "#000000");
        assert!((translucent.green() - 1.0).abs() < 1e-4);
        assert!((translucent.alpha() - 0.5).abs() < 1e-3);

        let fallback = parse_rgba("not-a-color", "#00ff00");
        assert!((fallback.green() - 1.0).abs() < 1e-4);

        let black = parse_rgba("nope", "also-nope");
        assert!((black.red()).abs() < 1e-4);
        assert!((black.alpha() - 1.0).abs() < 1e-4);
    }

    #[test]
    fn relevant_events_and_dirwatch_lifecycle() {
        assert!(is_relevant_monitor_event(gio::FileMonitorEvent::Changed));
        assert!(is_relevant_monitor_event(
            gio::FileMonitorEvent::ChangesDoneHint
        ));
        assert!(is_relevant_monitor_event(gio::FileMonitorEvent::Created));
        assert!(is_relevant_monitor_event(gio::FileMonitorEvent::MovedIn));
        assert!(!is_relevant_monitor_event(gio::FileMonitorEvent::Deleted));
        assert!(!is_relevant_monitor_event(
            gio::FileMonitorEvent::AttributeChanged
        ));

        let dir = std::env::temp_dir().join(format!(
            "clarity-common-dirwatch-test-{}",
            std::process::id()
        ));
        let _ = fs::create_dir_all(&dir);
        let file = dir.join("settings.json");
        fs::write(&file, "{}").unwrap();

        let watch = DirWatch::file(&file);
        assert!(watch.is_active());
        assert!(watch.monitor().is_some());
        let handler = watch.connect_relevant(|| {});
        assert!(handler.is_some());
        watch.cancel();
        drop(watch);

        let dir_watch = DirWatch::directory(&dir);
        assert!(dir_watch.is_active());
        drop(dir_watch);

        // Missing directory/file monitors may fail gracefully rather than panic.
        let missing = DirWatch::directory(dir.join("does-not-exist"));
        let _ = missing.is_active();

        let _ = fs::remove_dir_all(&dir);
    }
}
