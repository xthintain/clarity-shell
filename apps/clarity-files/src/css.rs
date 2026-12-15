//! Clarity Files theme palette and exact stylesheet.

use clarity_common::theme::ThemeVariant;

pub struct FilesTheme {
    pub bg: &'static str,
    pub sidebar: &'static str,
    pub surface: &'static str,
    pub surface_alt: &'static str,
    pub bar_bg: &'static str,
    pub bar_border: &'static str,
    pub card_bg: &'static str,
    pub card_border: &'static str,
    pub hover: &'static str,
    pub sel: &'static str,
    pub sel_border: &'static str,
    pub text: &'static str,
    pub text_sec: &'static str,
    pub text_muted: &'static str,
    pub accent: &'static str,
    pub accent_soft: &'static str,
    pub danger: &'static str,
    pub danger_soft: &'static str,
}

static DARK: FilesTheme = FilesTheme {
    bg: "#11151e",
    sidebar: "#151a25",
    surface: "#181d28",
    surface_alt: "#1f2634",
    bar_bg: "#181d28",
    bar_border: "rgba(255,255,255,0.08)",
    card_bg: "rgba(255,255,255,0.045)",
    card_border: "rgba(255,255,255,0.09)",
    hover: "rgba(255,255,255,0.07)",
    sel: "rgba(91,155,248,0.24)",
    sel_border: "rgba(91,155,248,0.55)",
    text: "#f1f5f9",
    text_sec: "#cbd5e1",
    text_muted: "#94a3b8",
    accent: "#5b9bf8",
    accent_soft: "rgba(91,155,248,0.20)",
    danger: "#f87171",
    danger_soft: "rgba(248,113,113,0.18)",
};

static LIGHT: FilesTheme = FilesTheme {
    bg: "#f7f9fc",
    sidebar: "#eef2f7",
    surface: "#ffffff",
    surface_alt: "#f1f5f9",
    bar_bg: "#f4f6fa",
    bar_border: "rgba(16,24,40,0.10)",
    card_bg: "rgba(16,24,40,0.03)",
    card_border: "rgba(16,24,40,0.09)",
    hover: "rgba(16,24,40,0.055)",
    sel: "rgba(47,111,235,0.14)",
    sel_border: "rgba(47,111,235,0.45)",
    text: "#101828",
    text_sec: "#344054",
    text_muted: "#667085",
    accent: "#2f6feb",
    accent_soft: "rgba(47,111,235,0.14)",
    danger: "#dc2626",
    danger_soft: "rgba(220,38,38,0.12)",
};

static WARM: FilesTheme = FilesTheme {
    bg: "#f7f0e4",
    sidebar: "#f1e7d6",
    surface: "#fbf5ea",
    surface_alt: "#efe4d2",
    bar_bg: "#faf3e6",
    bar_border: "rgba(42,26,8,0.12)",
    card_bg: "rgba(42,26,8,0.035)",
    card_border: "rgba(42,26,8,0.10)",
    hover: "rgba(42,26,8,0.06)",
    sel: "rgba(192,86,33,0.16)",
    sel_border: "rgba(192,86,33,0.45)",
    text: "#2a2118",
    text_sec: "#514236",
    text_muted: "#7e6c59",
    accent: "#c05621",
    accent_soft: "rgba(192,86,33,0.16)",
    danger: "#b91c1c",
    danger_soft: "rgba(185,28,28,0.13)",
};

pub fn files_theme(variant: ThemeVariant) -> &'static FilesTheme {
    match variant {
        ThemeVariant::Dark => &DARK,
        ThemeVariant::Light => &LIGHT,
        ThemeVariant::Warm => &WARM,
    }
}

const CSS_TEMPLATE: &str = r#"
        window.clarity-files {
            background-color: __BG__;
            color: __TEXT__;
        }
        .cf-header {
            background-color: __BAR_BG__;
            border-bottom: 1px solid __BAR_BORDER__;
            padding: 6px 12px;
        }
        .cf-dot {
            min-width: 12px; min-height: 12px;
            padding: 0; margin: 0;
            border-radius: 999px;
            border: 1px solid rgba(0,0,0,0.18);
        }
        .cf-dot-close { background-color: #ff5f57; }
        .cf-dot-min   { background-color: #febc2e; }
        .cf-dot-max   { background-color: #28c840; }
        .cf-nav-btn {
            background-color: __CARD_BG__;
            border: 1px solid __CARD_BORDER__;
            border-radius: 7px;
            min-width: 28px; min-height: 28px;
            padding: 0 6px;
            color: __TEXT_SEC__;
        }
        .cf-nav-btn:hover {
            background-color: __HOVER__;
            color: __TEXT__;
        }
        .cf-nav-btn:disabled {
            opacity: 0.35;
        }
        .cf-nav-btn.active {
            background-color: __ACCENT_SOFT__;
            border-color: __SEL_BORDER__;
            color: __ACCENT__;
        }
        .cf-crumb-bar {
            background-color: __SURFACE__;
            border: 1px solid __CARD_BORDER__;
            border-radius: 8px;
            padding: 2px 6px;
            min-height: 28px;
        }
        .cf-crumb-btn {
            background: transparent;
            border: none;
            border-radius: 6px;
            padding: 2px 6px;
            font-size: 12px;
            color: __TEXT_SEC__;
            min-height: 22px;
        }
        .cf-crumb-btn:hover {
            background-color: __HOVER__;
            color: __TEXT__;
        }
        .cf-crumb-btn.current {
            color: __TEXT__;
            font-weight: 600;
        }
        .cf-crumb-sep {
            color: __TEXT_MUTED__;
            font-size: 11px;
        }
        .cf-path-entry {
            background-color: __SURFACE__;
            border: 1px solid __ACCENT__;
            border-radius: 8px;
            padding: 2px 10px;
            font-family: "JetBrains Mono", monospace;
            font-size: 12px;
            color: __TEXT__;
            min-height: 28px;
        }
        .cf-search {
            background-color: __SURFACE__;
            border: 1px solid __CARD_BORDER__;
            border-radius: 8px;
            padding: 2px 8px;
            color: __TEXT__;
            min-height: 28px;
        }
        .cf-search:focus-within {
            border-color: __ACCENT__;
        }
        .cf-sidebar {
            background-color: __SIDEBAR__;
            padding: 10px 8px;
        }
        paned.cf-paned > separator {
            min-width: 1px;
            background-color: __BAR_BORDER__;
            transition: background-color 120ms ease;
        }
        paned.cf-paned > separator:hover {
            background-color: __ACCENT__;
        }
        .cf-side-hdr {
            font-size: 10px;
            font-weight: 700;
            color: __TEXT_MUTED__;
            padding: 6px 8px 3px 8px;
        }
        .cf-side-btn {
            background: transparent;
            border: none;
            border-radius: 8px;
            padding: 6px 8px;
            color: __TEXT_SEC__;
            font-size: 12px;
            min-height: 30px;
        }
        .cf-side-btn:hover {
            background-color: __HOVER__;
            color: __TEXT__;
        }
        .cf-side-btn.active {
            background-color: __ACCENT_SOFT__;
            color: __ACCENT__;
            font-weight: 600;
        }
        .cf-side-badge {
            font-family: "JetBrains Mono", monospace;
            font-size: 10px;
            color: __TEXT_MUTED__;
            padding: 0 2px;
        }
        .cf-side-hint {
            font-size: 11px;
            color: __TEXT_MUTED__;
            padding: 3px 10px 6px 10px;
        }
        .cf-main {
            background-color: __SURFACE__;
        }
        gridview.cf-grid {
            background-color: __SURFACE__;
            padding: 12px;
        }
        gridview.cf-grid > child {
            border-radius: 10px;
            padding: 6px 4px;
            margin: 3px;
            border: 1px solid transparent;
        }
        gridview.cf-grid > child:hover {
            background-color: __HOVER__;
        }
        gridview.cf-grid > child:selected {
            background-color: __SEL__;
            border-color: __SEL_BORDER__;
        }
        .cf-grid-name {
            font-size: 12px;
            color: __TEXT__;
        }
        .cf-list-hdr {
            background-color: __SURFACE_ALT__;
            border-bottom: 1px solid __CARD_BORDER__;
            padding: 4px 12px;
        }
        .cf-col-btn {
            background: transparent;
            border: none;
            font-size: 11px;
            font-weight: 600;
            color: __TEXT_MUTED__;
            padding: 2px 4px;
            min-height: 22px;
        }
        .cf-col-btn:hover {
            color: __TEXT__;
        }
        .cf-col-btn.sorted {
            color: __ACCENT__;
        }
        listview.cf-list {
            background-color: __SURFACE__;
        }
        listview.cf-list > row {
            padding: 5px 12px;
            border-bottom: 1px solid __CARD_BORDER__;
        }
        listview.cf-list > row:hover {
            background-color: __HOVER__;
        }
        listview.cf-list > row:selected {
            background-color: __SEL__;
        }
        .cf-mono {
            font-family: "JetBrains Mono", monospace;
            font-size: 11px;
            color: __TEXT_MUTED__;
        }
        .cf-muted {
            font-size: 11px;
            color: __TEXT_MUTED__;
        }
        .cf-footer {
            background-color: __BAR_BG__;
            border-top: 1px solid __BAR_BORDER__;
            padding: 6px 14px;
        }
        .cf-thumb-box {
            border-radius: 7px;
            background-color: __CARD_BG__;
            border: 1px solid __CARD_BORDER__;
        }
        .cf-link-badge {
            background-color: __SURFACE__;
            border: 1px solid __CARD_BORDER__;
            border-radius: 4px;
            font-size: 9px;
            font-weight: 700;
            color: __ACCENT__;
            padding: 0 3px;
        }
        .cf-perm-badge-grid {
            background-color: __SURFACE__;
            border: 1px solid __CARD_BORDER__;
            border-radius: 4px;
            font-family: "JetBrains Mono", monospace;
            font-size: 9px;
            font-weight: 700;
            padding: 0 3px;
        }
        .cf-perm-rw {
            color: __ACCENT__;
            font-weight: 600;
        }
        .cf-perm-ro {
            color: __TEXT_MUTED__;
        }
        .cf-perm-none {
            color: __DANGER__;
            font-weight: 700;
        }
        .cf-perm-toggle {
            background-color: __CARD_BG__;
            border: 1px solid __CARD_BORDER__;
            border-radius: 7px;
            padding: 0 8px;
            min-height: 28px;
            font-family: "JetBrains Mono", monospace;
            font-size: 11px;
            font-weight: 600;
            color: __TEXT_SEC__;
        }
        .cf-perm-toggle:hover {
            background-color: __HOVER__;
            color: __TEXT__;
        }
"#;

pub fn render_css(variant: ThemeVariant) -> String {
    let t = files_theme(variant);
    let mut css = CSS_TEMPLATE.to_string();
    let pairs: [(&str, &str); 18] = [
        ("__BG__", t.bg),
        ("__SIDEBAR__", t.sidebar),
        ("__SURFACE_ALT__", t.surface_alt),
        ("__SURFACE__", t.surface),
        ("__BAR_BG__", t.bar_bg),
        ("__BAR_BORDER__", t.bar_border),
        ("__CARD_BG__", t.card_bg),
        ("__CARD_BORDER__", t.card_border),
        ("__HOVER__", t.hover),
        ("__SEL_BORDER__", t.sel_border),
        ("__SEL__", t.sel),
        ("__TEXT_SEC__", t.text_sec),
        ("__TEXT_MUTED__", t.text_muted),
        ("__TEXT__", t.text),
        ("__ACCENT_SOFT__", t.accent_soft),
        ("__ACCENT__", t.accent),
        ("__DANGER_SOFT__", t.danger_soft),
        ("__DANGER__", t.danger),
    ];
    for (key, value) in pairs {
        css = css.replace(key, value);
    }
    css
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn css_has_no_unreplaced_tokens_and_key_selectors() {
        for variant in ThemeVariant::ALL {
            let css = render_css(variant);
            assert!(!css.contains("__"), "unreplaced token in {variant}");
            assert!(!css.contains("{t["), "python format leftover in {variant}");
            assert!(!css.contains("{{"), "escaped brace leftover in {variant}");
            assert!(css.contains("window.clarity-files"));
            assert!(css.contains("gridview.cf-grid > child:selected"));
            assert!(css.contains(".cf-perm-toggle:hover"));
        }
        assert!(render_css(ThemeVariant::Dark).contains("#11151e"));
        assert!(render_css(ThemeVariant::Light).contains("#f7f9fc"));
        assert!(render_css(ThemeVariant::Warm).contains("#c05621"));
    }
}
