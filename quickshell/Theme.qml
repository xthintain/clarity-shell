// Theme.qml — Clarity Shell design tokens (singleton).
// Three palettes share one token vocabulary:
//   dark  — Liquid Obsidian (original)
//   light — cool neutral daylight glass
//   warm  — parchment / sepia glass with a burnt-orange accent
// `Theme.variant` is writable and persisted by shell.qml; every colour token
// below is a binding on the active palette, so switching re-tints the running
// shell without a reload.
pragma Singleton
import QtQuick
import Quickshell

QtObject {
    id: theme

    // ---- Active palette -----------------------------------------------------
    property string variant: "dark"

    readonly property var palettes: ({
        dark: {
            glass:             "#D8141822",
            glassTop:          "#E21B2130",
            glassBottom:       "#D211151E",
            glassRaised:       "#EE181D29",
            glassRaisedTop:    "#F4202738",
            glassRaisedBottom: "#EA141822",
            glassHover:        "#26FFFFFF",
            glassIdle:         "#12FFFFFF",
            glassFaint:        "#0CFFFFFF",
            squircle:          "#16FFFFFF",
            squircleHi:        "#2EFFFFFF",

            overlay24:    "#24FFFFFF",
            overlay1E:    "#1EFFFFFF",
            overlay18:    "#18FFFFFF",
            overlay16:    "#16FFFFFF",
            overlay14:    "#14FFFFFF",
            overlay12:    "#12FFFFFF",
            overlay10:    "#10FFFFFF",
            overlay0A:    "#0AFFFFFF",
            dangerToast:  "#66F87171",
            highlight26:  "#30FFFFFF",
            specularMid:  "#38FFFFFF",
            specularEdge: "#00FFFFFF",
            innerRim:     "#12FFFFFF",
            track22:      "#1EFFFFFF",
            press33:      "#33FFFFFF",
            white:        "#FFFFFF",
            dotIdle:      "#99FFFFFF",
            dotDim:       "#4DFFFFFF",

            glassDeeper:  "#E8121620",
            titleStrip:   "#D4121620",
            fieldDark:    "#CC11151D",
            scrim:        "#66000000",
            slotBg:       "#22293A",
            cardSurface:  "#12FFFFFF",
            cardHover:    "#1DFFFFFF",

            accentBorder:     "#6B5B9BF8",
            accentBorderSoft: "#225B9BF8",
            accentTile:       "#265B9BF8",
            accentGlow:       "#1E5B9BF8",
            accentSoft33:     "#365B9BF8",
            success:          "#34D399",
            successSoft:      "#2634D399",
            successBorder:    "#5534D399",
            warnBorder:       "#4CFBBF24",
            warnSoft:         "#33FBBF24",
            dangerSoft:       "#44F87171",
            dangerBorder:     "#38F87171",
            dangerTint:       "#1EF87171",

            lockTop:      "#101724",
            lockMid:      "#0B0F18",
            lockBottom:   "#05070B",
            lockSurface:  "#0A0D13",

            // hyprbars (kitty title bar) colours, pushed via hyprctl keyword.
            barColor: "rgba(141822d9)",
            barText:  "rgba(e8eef7ff)",

            border:        "#1BFFFFFF",
            borderStrong:  "#28FFFFFF",
            borderHover:   "#60FFFFFF",
            borderInner:   "#2CFFFFFF",
            separator:     "#18FFFFFF",
            separatorSoft: "#1EFFFFFF",

            textPrimary:   "#F8FAFC",
            textSecondary: "#CBD5E1",
            textMuted:     "#94A3B8",
            textOnAccent:  "#FFFFFF",

            accent:     "#5B9BF8",
            accentHi:   "#7EB3FA",
            accentSoft: "#385B9BF8",
            warn:       "#FBBF24",
            danger:     "#F87171"
        },

        light: {
            // Milky daylight glass: ~90% white so the dark wallpaper behind
            // the blur cannot muddy text contrast.
            glass:             "#E6F4F7FB",
            glassTop:          "#F2FBFCFE",
            glassBottom:       "#E6EDF2F8",
            glassRaised:       "#F2FDFEFF",
            glassRaisedTop:    "#FAFFFFFF",
            glassRaisedBottom: "#EFF3F7FB",
            glassHover:        "#0F000000",
            glassIdle:         "#08000000",
            glassFaint:        "#05000000",
            squircle:          "#10000000",
            squircleHi:        "#22000000",

            overlay24:    "#24000000",
            overlay1E:    "#1E000000",
            overlay18:    "#18000000",
            overlay16:    "#16000000",
            overlay14:    "#14000000",
            overlay12:    "#12000000",
            overlay10:    "#10000000",
            overlay0A:    "#0A000000",
            dangerToast:  "#66DC2626",
            highlight26:  "#22000000",
            specularMid:  "#70FFFFFF",
            specularEdge: "#00FFFFFF",
            innerRim:     "#14000000",
            track22:      "#1E000000",
            press33:      "#24000000",
            white:        "#FFFFFF",
            dotIdle:      "#99000000",
            dotDim:       "#4D000000",

            glassDeeper:  "#F2FDFEFF",
            titleStrip:   "#E8F1F5FA",
            fieldDark:    "#F7FFFFFF",
            scrim:        "#66000000",
            slotBg:       "#E9EEF4",
            cardSurface:  "#0D000000",
            cardHover:    "#17000000",

            accentBorder:     "#6B2F6FEB",
            accentBorderSoft: "#222F6FEB",
            accentTile:       "#262F6FEB",
            accentGlow:       "#1E2F6FEB",
            accentSoft33:     "#362F6FEB",
            success:          "#0E9F6E",
            successSoft:      "#260E9F6E",
            successBorder:    "#550E9F6E",
            warnBorder:       "#4CB45309",
            warnSoft:         "#33B45309",
            dangerSoft:       "#44DC2626",
            dangerBorder:     "#38DC2626",
            dangerTint:       "#1EDC2626",

            lockTop:      "#E9F0F7",
            lockMid:      "#DCE5EF",
            lockBottom:   "#CDD8E4",
            lockSurface:  "#F5F8FB",

            barColor: "rgba(f7f9fcf2)",
            barText:  "rgba(101828ff)",

            border:        "#1A000000",
            borderStrong:  "#26000000",
            borderHover:   "#66000000",
            borderInner:   "#1F000000",
            separator:     "#14000000",
            separatorSoft: "#1A000000",

            textPrimary:   "#101828",
            textSecondary: "#414D5C",
            textMuted:     "#6B7785",
            textOnAccent:  "#FFFFFF",

            accent:     "#2F6FEB",
            accentHi:   "#5C8DF2",
            accentSoft: "#382F6FEB",
            warn:       "#B45309",
            danger:     "#DC2626"
        },

        warm: {
            // Parchment glass with sepia ink; overlays and borders are tinted
            // brown-black so the surface never turns grey.
            glass:             "#E8FAF3E6",
            glassTop:          "#F4FFFCF4",
            glassBottom:       "#E8F3E8D6",
            glassRaised:       "#F4FFFDF7",
            glassRaisedTop:    "#FAFFFEF9",
            glassRaisedBottom: "#F0F7EDDF",
            glassHover:        "#0F2A1A08",
            glassIdle:         "#082A1A08",
            glassFaint:        "#052A1A08",
            squircle:          "#102A1A08",
            squircleHi:        "#222A1A08",

            overlay24:    "#242A1A08",
            overlay1E:    "#1E2A1A08",
            overlay18:    "#182A1A08",
            overlay16:    "#162A1A08",
            overlay14:    "#142A1A08",
            overlay12:    "#122A1A08",
            overlay10:    "#102A1A08",
            overlay0A:    "#0A2A1A08",
            dangerToast:  "#66DC2626",
            highlight26:  "#222A1A08",
            specularMid:  "#70FFFFFF",
            specularEdge: "#00FFFFFF",
            innerRim:     "#142A1A08",
            track22:      "#1E2A1A08",
            press33:      "#242A1A08",
            white:        "#FFFFFF",
            dotIdle:      "#993A2E22",
            dotDim:       "#4D3A2E22",

            glassDeeper:  "#F4FFFDF7",
            titleStrip:   "#EAF7EDE0",
            fieldDark:    "#F7FFFDF8",
            scrim:        "#66000000",
            slotBg:       "#EFE3D0",
            cardSurface:  "#0D2A1A08",
            cardHover:    "#172A1A08",

            accentBorder:     "#6BC05621",
            accentBorderSoft: "#22C05621",
            accentTile:       "#26C05621",
            accentGlow:       "#1EC05621",
            accentSoft33:     "#36C05621",
            success:          "#4A7C36",
            successSoft:      "#264A7C36",
            successBorder:    "#554A7C36",
            warnBorder:       "#4CA16207",
            warnSoft:         "#33A16207",
            dangerSoft:       "#44B91C1C",
            dangerBorder:     "#38B91C1C",
            dangerTint:       "#1EB91C1C",

            lockTop:      "#F3E7D4",
            lockMid:      "#E9DAC3",
            lockBottom:   "#DCC9AD",
            lockSurface:  "#FBF4E9",

            barColor: "rgba(fbf5eaf2)",
            barText:  "rgba(2a2118ff)",

            border:        "#1A2A1A08",
            borderStrong:  "#262A1A08",
            borderHover:   "#662A1A08",
            borderInner:   "#1F2A1A08",
            separator:     "#142A1A08",
            separatorSoft: "#1A2A1A08",

            textPrimary:   "#2A2118",
            textSecondary: "#514236",
            textMuted:     "#7E6C59",
            textOnAccent:  "#FFF8EF",

            accent:     "#C05621",
            accentHi:   "#DB7A3A",
            accentSoft: "#38C05621",
            warn:       "#A16207",
            danger:     "#B91C1C"
        }
    })

    readonly property var p: palettes[variant] !== undefined ? palettes[variant] : palettes.dark

    // ---- Surfaces -----------------------------------------------------------
    readonly property color glass:             p.glass
    readonly property color glassTop:          p.glassTop
    readonly property color glassBottom:       p.glassBottom
    readonly property color glassRaised:       p.glassRaised
    readonly property color glassRaisedTop:    p.glassRaisedTop
    readonly property color glassRaisedBottom: p.glassRaisedBottom
    readonly property color glassHover:        p.glassHover
    readonly property color glassIdle:         p.glassIdle
    readonly property color glassFaint:        p.glassFaint
    readonly property color squircle:          p.squircle
    readonly property color squircleHi:        p.squircleHi

    // ---- Overlays / translucent fills --------------------------------------
    readonly property color overlay24:    p.overlay24
    readonly property color overlay1E:    p.overlay1E
    readonly property color overlay18:    p.overlay18
    readonly property color overlay16:    p.overlay16
    readonly property color overlay14:    p.overlay14
    readonly property color overlay12:    p.overlay12
    readonly property color overlay10:    p.overlay10
    readonly property color overlay0A:    p.overlay0A
    readonly property color dangerToast:  p.dangerToast
    readonly property color highlight26:  p.highlight26
    readonly property color specularMid:  p.specularMid
    readonly property color specularEdge: p.specularEdge
    readonly property color innerRim:     p.innerRim
    readonly property color track22:      p.track22
    readonly property color press33:      p.press33
    readonly property color white:        p.white
    readonly property color dotIdle:      p.dotIdle
    readonly property color dotDim:       p.dotDim

    // ---- Panel-specific surfaces -------------------------------------------
    readonly property color glassDeeper:  p.glassDeeper
    readonly property color titleStrip:   p.titleStrip
    readonly property color fieldDark:    p.fieldDark
    readonly property color scrim:        p.scrim
    readonly property color slotBg:       p.slotBg
    readonly property color cardSurface:  p.cardSurface
    readonly property color cardHover:    p.cardHover

    // ---- Accent / semantic borders -----------------------------------------
    readonly property color accentBorder:      p.accentBorder
    readonly property color accentBorderSoft:  p.accentBorderSoft
    readonly property color accentTile:        p.accentTile
    readonly property color accentGlow:        p.accentGlow
    readonly property color accentSoft33:      p.accentSoft33
    readonly property color success:           p.success
    readonly property color successSoft:       p.successSoft
    readonly property color successBorder:     p.successBorder
    readonly property color warnBorder:        p.warnBorder
    readonly property color warnSoft:          p.warnSoft
    readonly property color dangerSoft:        p.dangerSoft
    readonly property color dangerBorder:      p.dangerBorder
    readonly property color dangerTint:        p.dangerTint

    // ---- Lock screen gradient ----------------------------------------------
    readonly property color lockTop:      p.lockTop
    readonly property color lockMid:      p.lockMid
    readonly property color lockBottom:   p.lockBottom
    readonly property color lockSurface:  p.lockSurface

    // ---- Borders / separators ----------------------------------------------
    readonly property color border:        p.border
    readonly property color borderStrong:  p.borderStrong
    readonly property color borderHover:   p.borderHover
    readonly property color borderInner:   p.borderInner
    readonly property color separator:     p.separator
    readonly property color separatorSoft: p.separatorSoft

    // ---- Text ---------------------------------------------------------------
    readonly property color textPrimary:   p.textPrimary
    readonly property color textSecondary: p.textSecondary
    readonly property color textMuted:     p.textMuted
    readonly property color textOnAccent:  p.textOnAccent

    // ---- Accents ------------------------------------------------------------
    readonly property color accent:     p.accent
    readonly property color accentHi:   p.accentHi
    readonly property color accentSoft: p.accentSoft
    readonly property color warn:       p.warn
    readonly property color danger:     p.danger

    // ---- Radii (concentric macOS geometry) ---------------------------------
    readonly property int radiusPanel:    14
    readonly property int radiusPopover:  18
    readonly property int radiusCard:     12
    readonly property int radiusButton:   9
    readonly property int radiusPill:     8
    readonly property int radiusChip:     7
    readonly property int radiusSmall:    6
    readonly property int radiusDot:      3

    // ---- Spacing ------------------------------------------------------------
    readonly property int spaceXs:        4
    readonly property int spaceSm:        8
    readonly property int spaceMd:        12
    readonly property int spaceLg:        16
    readonly property int spaceXl:        24

    // ---- Type scale ---------------------------------------------------------
    // Families are writable: shell.qml binds them to ShellState (Settings >
    // Fonts). Sizes stay fixed so the layout does not reflow.
    property string fontFamily:  "Inter"
    property string monoFamily:  "JetBrains Mono"
    readonly property int fontXs:         10
    readonly property int fontSm:         11
    readonly property int fontMd:         12
    readonly property int fontLg:         13
    readonly property int fontXl:         15

    // ---- Dock geometry ------------------------------------------------------
    readonly property int dockHeight:     Math.max(48, dockIconSize + 16)
    // Gap between the dock and the screen bottom. Every consumer that needs
    // the dock's exclusive zone (dockHeight + dockMargin) must use this token.
    readonly property int dockMargin:     4
    // Writable: the Settings panel drives it through ShellState.dockIconSize.
    property int dockIconSize:            32
    readonly property int dockIcon:       dockIconSize
    readonly property int dockIconImage:  Math.round(dockIconSize * 0.69)

    function themedIcon(name, fallbackPath) {
        var p = IconFallback.resolve(name);
        if (p !== "")
            return p;
        // If `fallbackPath` is a conventional /usr/share/icons/... path, resolve
        // its icon stem via XDG_DATA_DIRS first so NixOS / older Adwaita /
        // non-Adwaita icon themes still find a valid icon without hardcoding /usr.
        if (fallbackPath) {
            var fb = String(fallbackPath);
            var slash = fb.lastIndexOf("/");
            var base = slash >= 0 ? fb.slice(slash + 1) : fb;
            var stem = base.replace(/\.(svgz|svg|png|webp|xpm|ico)$/i, "");
            if (stem !== "" && stem !== name) {
                var p2 = IconFallback.resolve(stem);
                if (p2 !== "")
                    return p2;
            }
            return fb;
        }
        return "";
    }
}
