//! Cairo real-time area chart widget (panic-free drawing).

use std::cell::RefCell;
use std::rc::Rc;

use clarity_common::cairo::{Context, LinearGradient};
use clarity_common::gtk4;
use gtk4::prelude::*;

use crate::theme::{DARK, MonitorPalette};

pub const HISTORY_LEN: usize = 60;

pub fn hex_to_rgb(hex_color: &str) -> (f64, f64, f64) {
    let s = hex_color.trim().trim_start_matches('#');
    if s.len() != 6 {
        return (0.4, 0.6, 0.9);
    }
    let parse = |seg: &str| u8::from_str_radix(seg, 16).ok().map(|v| v as f64 / 255.0);
    match (parse(&s[0..2]), parse(&s[2..4]), parse(&s[4..6])) {
        (Some(r), Some(g), Some(b)) => (r, g, b),
        _ => (0.4, 0.6, 0.9),
    }
}

struct SparkState {
    color_key: String,
    secondary_key: Option<String>,
    fixed_max: Option<f64>,
    palette: MonitorPalette,
    primary: Vec<f64>,
    secondary: Vec<f64>,
}

#[derive(Clone)]
pub struct SparkChart {
    area: gtk4::DrawingArea,
    state: Rc<RefCell<SparkState>>,
}

impl SparkChart {
    pub fn new(
        color_key: &str,
        secondary_key: Option<&str>,
        fixed_max: Option<f64>,
        height: i32,
    ) -> Self {
        let state = Rc::new(RefCell::new(SparkState {
            color_key: color_key.to_string(),
            secondary_key: secondary_key.map(|s| s.to_string()),
            fixed_max,
            palette: DARK,
            primary: vec![0.0; HISTORY_LEN],
            secondary: vec![0.0; HISTORY_LEN],
        }));
        let area = gtk4::DrawingArea::new();
        area.set_content_height(height);
        area.set_hexpand(true);
        let draw_state = state.clone();
        area.set_draw_func(move |_area, cr, width, height| {
            let st = draw_state.borrow();
            draw_chart(&st, cr, width, height);
        });
        Self { area, state }
    }

    pub fn widget(&self) -> &gtk4::DrawingArea {
        &self.area
    }

    pub fn set_theme(&self, palette: MonitorPalette) {
        let mut st = self.state.borrow_mut();
        st.palette = palette;
        drop(st);
        if self.area.is_mapped() {
            self.area.queue_draw();
        }
    }

    pub fn set_series(
        &self,
        primary: &[f64],
        secondary: Option<&[f64]>,
        redraw: bool,
    ) {
        {
            let mut st = self.state.borrow_mut();
            st.primary = primary.to_vec();
            if let Some(sec) = secondary {
                st.secondary = sec.to_vec();
            }
        }
        if redraw && self.area.is_mapped() {
            self.area.queue_draw();
        }
    }
}

fn draw_chart(st: &SparkState, cr: &Context, width: i32, height: i32) {
    if width <= 4 || height <= 4 {
        return;
    }
    let w = width as f64;
    let h = height as f64;

    let is_dark = st.palette.dark_scheme;
    let _ = cr.save();
    if is_dark {
        let _ = cr.set_source_rgba(1.0, 1.0, 1.0, 0.07);
    } else {
        let _ = cr.set_source_rgba(0.12, 0.10, 0.08, 0.08);
    }
    let _ = cr.set_line_width(1.0);
    for frac in [0.25f64, 0.5, 0.75] {
        let y = (h * frac).round_ties_even() + 0.5;
        cr.move_to(0.0, y);
        cr.line_to(w, y);
    }
    let _ = cr.stroke();
    let _ = cr.restore();

    let max_val = match st.fixed_max {
        Some(v) => v,
        None => {
            let peak_primary = st
                .primary
                .iter()
                .copied()
                .fold(0.0f64, |acc, v| if v > acc { v } else { acc });
            let peak_secondary = st
                .secondary
                .iter()
                .copied()
                .fold(0.0f64, |acc, v| if v > acc { v } else { acc });
            let peak = peak_primary.max(peak_secondary);
            (64.0f64 * 1024.0f64).max(peak * 1.2)
        }
    };
    let max_val = if max_val.is_finite() {
        max_val.max(1e-6)
    } else {
        1e-6
    };

    if let Some(sec_key) = &st.secondary_key {
        let rgb2 = hex_to_rgb(st.palette.color(sec_key).unwrap_or("#34d399"));
        draw_curve(cr, &st.secondary, w, h, max_val, rgb2, 0.16);
    }
    let rgb1 = hex_to_rgb(st.palette.color(&st.color_key).unwrap_or("#5b9bf8"));
    draw_curve(cr, &st.primary, w, h, max_val, rgb1, 0.28);
}

fn draw_curve(
    cr: &Context,
    data: &[f64],
    w: f64,
    h: f64,
    max_val: f64,
    rgb: (f64, f64, f64),
    fill_alpha: f64,
) {
    let n = data.len();
    if n < 2 {
        return;
    }
    let step = w / (n - 1) as f64;
    let mut pts: Vec<(f64, f64)> = Vec::with_capacity(n);
    for (i, v) in data.iter().enumerate() {
        let clamped = if *v > 0.0 { (*v).min(max_val) } else { 0.0 };
        let y = h - 3.0 - (clamped / max_val) * (h - 8.0);
        pts.push((i as f64 * step, y));
    }
    let Some(first) = pts.first().copied() else {
        return;
    };
    let Some(last) = pts.last().copied() else {
        return;
    };

    let _ = cr.save();
    cr.move_to(first.0, h);
    for (x, y) in &pts {
        cr.line_to(*x, *y);
    }
    cr.line_to(last.0, h);
    cr.close_path();
    let grad = LinearGradient::new(0.0, 0.0, 0.0, h);
    let _ = grad.add_color_stop_rgba(0.0, rgb.0, rgb.1, rgb.2, fill_alpha);
    let _ = grad.add_color_stop_rgba(1.0, rgb.0, rgb.1, rgb.2, 0.02);
    let _ = cr.set_source(&grad);
    let _ = cr.fill();
    let _ = cr.restore();

    let _ = cr.save();
    let _ = cr.set_source_rgba(rgb.0, rgb.1, rgb.2, 0.95);
    let _ = cr.set_line_width(2.0);
    cr.move_to(first.0, first.1);
    for (x, y) in pts.iter().skip(1) {
        cr.line_to(*x, *y);
    }
    let _ = cr.stroke();
    let _ = cr.restore();
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn hex_to_rgb_parses_and_fallbacks() {
        let (r, g, b) = hex_to_rgb("#5b9bf8");
        assert!((r - 0x5b as f64 / 255.0).abs() < 1e-9);
        assert!((g - 0x9b as f64 / 255.0).abs() < 1e-9);
        assert!((b - 0xf8 as f64 / 255.0).abs() < 1e-9);
        assert_eq!(hex_to_rgb("bad"), (0.4, 0.6, 0.9));
        assert_eq!(hex_to_rgb("#123456"), (0x12 as f64 / 255.0, 0x34 as f64 / 255.0, 0x56 as f64 / 255.0));
        assert_eq!(hex_to_rgb("#zzzzzz"), (0.4, 0.6, 0.9));
    }
}
