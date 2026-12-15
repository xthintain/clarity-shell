//! Monitor-specific three-theme palette and CSS generation.
//!
//! The token values mirror `CLARITY_THEMES` from the legacy Python implementation
//! so every visual detail (hover/selection tints included) stays pixel-identical.

use clarity_common::theme::ThemeVariant;

#[derive(Debug, Clone, Copy)]
pub struct MonitorPalette {
    pub dark_scheme: bool,
    pub bg: &'static str,
    pub surface: &'static str,
    pub surface_alt: &'static str,
    pub bar_bg: &'static str,
    pub bar_border: &'static str,
    pub card_bg: &'static str,
    pub card_border: &'static str,
    pub row_hover: &'static str,
    pub row_sel: &'static str,
    pub text: &'static str,
    pub text_sec: &'static str,
    pub text_muted: &'static str,
    pub accent: &'static str,
    pub accent_soft: &'static str,
    pub success: &'static str,
    pub warn: &'static str,
    pub danger: &'static str,
    pub danger_soft: &'static str,
    pub purple: &'static str,
    pub cyan: &'static str,
}

impl MonitorPalette {
    pub fn color(&self, key: &str) -> Option<&'static str> {
        match key {
            "accent" => Some(self.accent),
            "purple" => Some(self.purple),
            "success" => Some(self.success),
            "cyan" => Some(self.cyan),
            "warn" => Some(self.warn),
            "danger" => Some(self.danger),
            "text" => Some(self.text),
            "text_sec" => Some(self.text_sec),
            "text_muted" => Some(self.text_muted),
            _ => None,
        }
    }
}

pub const DARK: MonitorPalette = MonitorPalette {
    dark_scheme: true,
    bg: "#11151e",
    surface: "#181d28",
    surface_alt: "#1f2634",
    bar_bg: "#181d28",
    bar_border: "rgba(255, 255, 255, 0.08)",
    card_bg: "rgba(255, 255, 255, 0.045)",
    card_border: "rgba(255, 255, 255, 0.09)",
    row_hover: "rgba(255, 255, 255, 0.06)",
    row_sel: "rgba(91, 155, 248, 0.22)",
    text: "#f1f5f9",
    text_sec: "#cbd5e1",
    text_muted: "#94a3b8",
    accent: "#5b9bf8",
    accent_soft: "rgba(91, 155, 248, 0.20)",
    success: "#34d399",
    warn: "#fbbf24",
    danger: "#f87171",
    danger_soft: "rgba(248, 113, 113, 0.18)",
    purple: "#a78bfa",
    cyan: "#22d3ee",
};

pub const LIGHT: MonitorPalette = MonitorPalette {
    dark_scheme: false,
    bg: "#f7f9fc",
    surface: "#ffffff",
    surface_alt: "#eef2f7",
    bar_bg: "#f4f6fa",
    bar_border: "rgba(16, 24, 40, 0.10)",
    card_bg: "rgba(16, 24, 40, 0.03)",
    card_border: "rgba(16, 24, 40, 0.09)",
    row_hover: "rgba(16, 24, 40, 0.045)",
    row_sel: "rgba(47, 111, 235, 0.14)",
    text: "#101828",
    text_sec: "#344054",
    text_muted: "#667085",
    accent: "#2f6feb",
    accent_soft: "rgba(47, 111, 235, 0.14)",
    success: "#0e9f6e",
    warn: "#b45309",
    danger: "#dc2626",
    danger_soft: "rgba(220, 38, 38, 0.12)",
    purple: "#7c3aed",
    cyan: "#0891b2",
};

pub const WARM: MonitorPalette = MonitorPalette {
    dark_scheme: false,
    bg: "#f7f0e4",
    surface: "#fbf5ea",
    surface_alt: "#efe4d2",
    bar_bg: "#faf3e6",
    bar_border: "rgba(42, 26, 8, 0.12)",
    card_bg: "rgba(42, 26, 8, 0.035)",
    card_border: "rgba(42, 26, 8, 0.10)",
    row_hover: "rgba(42, 26, 8, 0.05)",
    row_sel: "rgba(192, 86, 33, 0.16)",
    text: "#2a2118",
    text_sec: "#514236",
    text_muted: "#7e6c59",
    accent: "#c05621",
    accent_soft: "rgba(192, 86, 33, 0.16)",
    success: "#4a7c36",
    warn: "#a16207",
    danger: "#b91c1c",
    danger_soft: "rgba(185, 28, 28, 0.13)",
    purple: "#7c3aed",
    cyan: "#0f766e",
};

pub fn palette_for(variant: ThemeVariant) -> &'static MonitorPalette {
    match variant {
        ThemeVariant::Dark => &DARK,
        ThemeVariant::Light => &LIGHT,
        ThemeVariant::Warm => &WARM,
    }
}

const CSS_TEMPLATE: &str = r#"
        window.clarity-monitor {
            background-color: __BG__;
            color: __TEXT__;
        }
        .cm-header {
            background-color: __BAR_BG__;
            border-bottom: 1px solid __BAR_BORDER__;
            padding: 6px 12px;
        }
        .cm-title {
            font-weight: 600;
            font-size: 13px;
            color: __TEXT__;
        }
        .cm-dot {
            min-width: 12px; min-height: 12px;
            padding: 0; margin: 0;
            border-radius: 999px;
            border: 1px solid rgba(0,0,0,0.18);
        }
        .cm-dot-close { background-color: #ff5f57; }
        .cm-dot-min   { background-color: #febc2e; }
        .cm-dot-max   { background-color: #28c840; }
        .cm-seg-box {
            background-color: __CARD_BG__;
            border: 1px solid __CARD_BORDER__;
            border-radius: 9px;
            padding: 2px;
        }
        .cm-seg-btn {
            background: transparent;
            border: none;
            border-radius: 7px;
            padding: 4px 12px;
            font-size: 12px;
            font-weight: 500;
            color: __TEXT_MUTED__;
            min-height: 24px;
        }
        .cm-seg-btn:hover {
            background-color: __ROW_HOVER__;
            color: __TEXT__;
        }
        .cm-seg-btn.active {
            background-color: __ACCENT_SOFT__;
            color: __ACCENT__;
            font-weight: 600;
        }
        .cm-rate-btn {
            background-color: __CARD_BG__;
            border: 1px solid __CARD_BORDER__;
            border-radius: 7px;
            padding: 2px 8px;
            font-family: "JetBrains Mono", monospace;
            font-size: 11px;
            color: __TEXT_SEC__;
            min-height: 24px;
        }
        .cm-rate-btn:hover {
            background-color: __ROW_HOVER__;
        }
        .cm-kpi {
            background-color: __CARD_BG__;
            border: 1px solid __CARD_BORDER__;
            border-radius: 10px;
            padding: 8px 12px;
        }
        .cm-kpi-label {
            font-size: 10px;
            font-weight: 600;
            color: __TEXT_MUTED__;
        }
        .cm-kpi-val {
            font-family: "JetBrains Mono", monospace;
            font-size: 15px;
            font-weight: 700;
            color: __TEXT__;
        }
        .cm-kpi-sub {
            font-family: "JetBrains Mono", monospace;
            font-size: 10px;
            color: __TEXT_MUTED__;
        }
        .cm-card {
            background-color: __SURFACE__;
            border: 1px solid __CARD_BORDER__;
            border-radius: 12px;
            padding: 12px 14px;
        }
        .cm-card-title {
            font-size: 13px;
            font-weight: 600;
            color: __TEXT__;
        }
        .cm-muted {
            color: __TEXT_MUTED__;
            font-size: 11px;
        }
        .cm-mono {
            font-family: "JetBrains Mono", monospace;
            font-size: 12px;
        }
        .cm-search {
            background-color: __SURFACE__;
            border: 1px solid __CARD_BORDER__;
            border-radius: 8px;
            padding: 4px 10px;
            color: __TEXT__;
            min-height: 30px;
        }
        .cm-search:focus-within {
            border-color: __ACCENT__;
        }
        .cm-pill {
            background-color: __CARD_BG__;
            border: 1px solid __CARD_BORDER__;
            border-radius: 7px;
            padding: 4px 10px;
            font-size: 11px;
            color: __TEXT_SEC__;
            min-height: 28px;
        }
        .cm-pill:hover {
            background-color: __ROW_HOVER__;
        }
        .cm-pill.active {
            background-color: __ACCENT_SOFT__;
            border-color: __ACCENT__;
            color: __ACCENT__;
            font-weight: 600;
        }
        .cm-btn-danger {
            background-color: __DANGER_SOFT__;
            border: 1px solid __DANGER__;
            border-radius: 8px;
            padding: 4px 12px;
            font-size: 12px;
            font-weight: 600;
            color: __DANGER__;
            min-height: 30px;
        }
        .cm-btn-danger:disabled {
            opacity: 0.4;
        }
        .cm-btn-sec {
            background-color: __CARD_BG__;
            border: 1px solid __CARD_BORDER__;
            border-radius: 8px;
            padding: 4px 12px;
            font-size: 12px;
            color: __TEXT_SEC__;
            min-height: 30px;
        }
        .cm-btn-sec:hover {
            background-color: __ROW_HOVER__;
        }
        .cm-btn-sec:disabled {
            opacity: 0.4;
        }
        .cm-table-header {
            background-color: __SURFACE_ALT__;
            border-bottom: 1px solid __CARD_BORDER__;
            padding: 4px 10px;
        }
        .cm-col-btn {
            background: transparent;
            border: none;
            padding: 2px 4px;
            font-size: 11px;
            font-weight: 600;
            color: __TEXT_MUTED__;
            min-height: 22px;
        }
        .cm-col-btn:hover {
            color: __TEXT__;
        }
        .cm-col-btn.sorted {
            color: __ACCENT__;
        }
        listview.cm-list {
            background-color: __SURFACE__;
        }
        listview.cm-list > row {
            padding: 4px 10px;
            border-bottom: 1px solid __CARD_BORDER__;
        }
        listview.cm-list > row:hover {
            background-color: __ROW_HOVER__;
        }
        listview.cm-list > row:selected {
            background-color: __ROW_SEL__;
        }
        .cm-footer {
            background-color: __BAR_BG__;
            border-top: 1px solid __BAR_BORDER__;
            padding: 8px 14px;
        }
        .cm-core-bar trough {
            min-height: 6px;
            border-radius: 3px;
            background-color: __CARD_BORDER__;
        }
        .cm-core-bar progress {
            min-height: 6px;
            border-radius: 3px;
            background-color: __ACCENT__;
        }
        .cm-badge-ok {
            color: __SUCCESS__;
            font-weight: 600;
            font-size: 11px;
        }
        .cm-badge-fail {
            color: __DANGER__;
            font-weight: 600;
            font-size: 11px;
        }
        .cm-badge-warn {
            color: __WARN__;
            font-weight: 600;
            font-size: 11px;
        }
        .cm-tree-exp {
            background: transparent;
            border: none;
            border-radius: 5px;
            padding: 0;
            margin: 0;
            min-width: 22px;
            min-height: 22px;
            font-size: 13px;
            color: __TEXT_SEC__;
        }
        .cm-tree-exp:hover {
            background-color: __ACCENT_SOFT__;
            color: __ACCENT__;
        }
        .cm-tree-exp.leaf {
            opacity: 0.28;
        }
        .cm-tree-exp.leaf:hover {
            background: transparent;
            color: __TEXT_MUTED__;
        }
        .cm-parent-name {
            font-weight: 600;
            color: __TEXT__;
        }
        .cm-parent-metric {
            font-weight: 600;
        }
        .cm-child-name {
            color: __TEXT_SEC__;
        }
        .cm-count-badge {
            background-color: __ACCENT_SOFT__;
            color: __ACCENT__;
            border-radius: 999px;
            padding: 1px 6px;
            font-family: "JetBrains Mono", monospace;
            font-size: 10px;
            font-weight: 700;
        }
        .cm-role-tag {
            background-color: __CARD_BG__;
            border: 1px solid __CARD_BORDER__;
            color: __TEXT_MUTED__;
            border-radius: 5px;
            padding: 0px 5px;
            font-size: 10px;
        }
"#;

pub fn build_css(variant: ThemeVariant) -> String {
    let p = palette_for(variant);
    CSS_TEMPLATE
        .replace("__BG__", p.bg)
        .replace("__SURFACE_ALT__", p.surface_alt)
        .replace("__SURFACE__", p.surface)
        .replace("__BAR_BG__", p.bar_bg)
        .replace("__BAR_BORDER__", p.bar_border)
        .replace("__CARD_BG__", p.card_bg)
        .replace("__CARD_BORDER__", p.card_border)
        .replace("__ROW_HOVER__", p.row_hover)
        .replace("__ROW_SEL__", p.row_sel)
        .replace("__TEXT_SEC__", p.text_sec)
        .replace("__TEXT_MUTED__", p.text_muted)
        .replace("__TEXT__", p.text)
        .replace("__ACCENT_SOFT__", p.accent_soft)
        .replace("__ACCENT__", p.accent)
        .replace("__SUCCESS__", p.success)
        .replace("__WARN__", p.warn)
        .replace("__DANGER_SOFT__", p.danger_soft)
        .replace("__DANGER__", p.danger)
        .replace("__PURPLE__", p.purple)
        .replace("__CYAN__", p.cyan)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn css_has_all_tokens_substituted_and_exact_palette_values() {
        for variant in ThemeVariant::ALL {
            let css = build_css(variant);
            assert!(!css.contains("__"), "unsubstituted token in {variant}");
            assert!(css.contains("window.clarity-monitor"));
            assert!(css.contains(".cm-dot-close { background-color: #ff5f57; }"));
            assert!(css.contains("listview.cm-list > row:selected"));
        }
        let dark = build_css(ThemeVariant::Dark);
        assert!(dark.contains("background-color: #11151e;"));
        assert!(dark.contains("rgba(255, 255, 255, 0.06)"));
        let light = build_css(ThemeVariant::Light);
        assert!(light.contains("background-color: #f7f9fc;"));
        assert!(light.contains("rgba(16, 24, 40, 0.045)"));
        let warm = build_css(ThemeVariant::Warm);
        assert!(warm.contains("background-color: #f7f0e4;"));
        assert!(warm.contains("rgba(42, 26, 8, 0.05)"));
    }
}
