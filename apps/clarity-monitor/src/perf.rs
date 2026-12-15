//! Lazily constructed Performance tab (5 Cairo charts + per-core bars).

use clarity_common::fmt::{fmt_bytes_iec, fmt_rate};
use clarity_common::gtk4;
use clarity_common::pango;
use gtk4::prelude::*;

use crate::collector::{cpu_count, Snapshot};
use crate::spark::SparkChart;
use crate::theme::{palette_for, MonitorPalette};
use crate::window::{set_lbl_text, WindowState};

pub struct PerfWidgets {
    pub chart_cpu: SparkChart,
    pub chart_mem: SparkChart,
    pub chart_gpu: SparkChart,
    pub chart_net: SparkChart,
    pub chart_disk: SparkChart,
    pub perf_cpu_val: gtk4::Label,
    pub perf_cpu_sub: gtk4::Label,
    pub core_bars: Vec<(gtk4::ProgressBar, gtk4::Label)>,
    pub perf_mem_val: gtk4::Label,
    pub perf_mem_sub: gtk4::Label,
    pub perf_mem_detail: gtk4::Label,
    pub perf_gpu_val: gtk4::Label,
    pub perf_gpu_sub: gtk4::Label,
    pub perf_gpu_detail: gtk4::Label,
    pub perf_net_val: gtk4::Label,
    pub perf_net_sub: gtk4::Label,
    pub perf_disk_val: gtk4::Label,
    pub perf_disk_sub: gtk4::Label,
}

impl PerfWidgets {
    pub fn set_theme(&self, palette: MonitorPalette) {
        for chart in [
            &self.chart_cpu,
            &self.chart_mem,
            &self.chart_gpu,
            &self.chart_net,
            &self.chart_disk,
        ] {
            chart.set_theme(palette);
        }
    }
}

fn make_chart_card(title: &str, subtitle: &str) -> (gtk4::Box, gtk4::Label, gtk4::Label) {
    let card = gtk4::Box::new(gtk4::Orientation::Vertical, 8);
    card.add_css_class("cm-card");
    let top = gtk4::Box::new(gtk4::Orientation::Horizontal, 8);
    let left = gtk4::Box::new(gtk4::Orientation::Vertical, 2);
    left.set_hexpand(true);
    let tl = gtk4::Label::new(Some(title));
    tl.set_xalign(0.0);
    tl.add_css_class("cm-card-title");
    let sl = gtk4::Label::new(Some(subtitle));
    sl.set_xalign(0.0);
    sl.add_css_class("cm-muted");
    sl.set_ellipsize(pango::EllipsizeMode::End);
    left.append(&tl);
    left.append(&sl);
    let val = gtk4::Label::new(Some("--"));
    val.set_xalign(1.0);
    val.add_css_class("cm-kpi-val");
    top.append(&left);
    top.append(&val);
    card.append(&top);
    (card, val, sl)
}

pub(crate) fn build_perf_page(
    cpu_model: &str,
    gpu_name: &str,
) -> (gtk4::ScrolledWindow, PerfWidgets) {
    let scroller = gtk4::ScrolledWindow::new();
    scroller.set_vexpand(true);
    scroller.set_hexpand(true);
    scroller.set_policy(gtk4::PolicyType::Never, gtk4::PolicyType::Automatic);

    let grid = gtk4::Grid::new();
    grid.set_row_spacing(12);
    grid.set_column_spacing(12);
    grid.set_margin_start(14);
    grid.set_margin_end(14);
    grid.set_margin_bottom(14);
    grid.set_column_homogeneous(true);
    scroller.set_child(Some(&grid));

    let (cpu_card, perf_cpu_val, perf_cpu_sub) = make_chart_card("处理器 (CPU)", cpu_model);
    let chart_cpu = SparkChart::new("accent", None, Some(100.0), 112);
    cpu_card.append(chart_cpu.widget());

    let core_grid = gtk4::Grid::new();
    core_grid.set_row_spacing(4);
    core_grid.set_column_spacing(10);
    core_grid.set_column_homogeneous(true);
    let mut core_bars: Vec<(gtk4::ProgressBar, gtk4::Label)> = Vec::new();
    let count = cpu_count();
    let cols = if count >= 8 { 4 } else { 2 };
    for i in 0..count {
        let cell = gtk4::Box::new(gtk4::Orientation::Horizontal, 6);
        let clbl = gtk4::Label::new(Some(&format!("C{i:02}")));
        clbl.set_xalign(0.0);
        clbl.add_css_class("cm-muted");
        clbl.add_css_class("cm-mono");
        clbl.set_size_request(28, -1);
        let pb = gtk4::ProgressBar::new();
        pb.add_css_class("cm-core-bar");
        pb.set_hexpand(true);
        pb.set_valign(gtk4::Align::Center);
        cell.append(&clbl);
        cell.append(&pb);
        core_grid.attach(&cell, (i % cols) as i32, (i / cols) as i32, 1, 1);
        core_bars.push((pb, clbl));
    }
    cpu_card.append(&core_grid);
    grid.attach(&cpu_card, 0, 0, 2, 1);

    let (mem_card, perf_mem_val, perf_mem_sub) = make_chart_card("内存与交换分区", "");
    let chart_mem = SparkChart::new("purple", None, Some(100.0), 106);
    mem_card.append(chart_mem.widget());
    let perf_mem_detail = gtk4::Label::new(Some("--"));
    perf_mem_detail.set_xalign(0.0);
    perf_mem_detail.add_css_class("cm-muted");
    perf_mem_detail.add_css_class("cm-mono");
    mem_card.append(&perf_mem_detail);
    grid.attach(&mem_card, 0, 1, 1, 1);

    let gpu_subtitle = if gpu_name.is_empty() {
        "未检测到独立 GPU 遥测"
    } else {
        gpu_name
    };
    let (gpu_card, perf_gpu_val, perf_gpu_sub) =
        make_chart_card("图形处理器 (GPU)", gpu_subtitle);
    let chart_gpu = SparkChart::new("success", None, Some(100.0), 106);
    gpu_card.append(chart_gpu.widget());
    let perf_gpu_detail = gtk4::Label::new(Some("--"));
    perf_gpu_detail.set_xalign(0.0);
    perf_gpu_detail.add_css_class("cm-muted");
    perf_gpu_detail.add_css_class("cm-mono");
    gpu_card.append(&perf_gpu_detail);
    grid.attach(&gpu_card, 1, 1, 1, 1);

    let (net_card, perf_net_val, perf_net_sub) =
        make_chart_card("网络吞吐", "下载 (青) / 上传 (橙)");
    let chart_net = SparkChart::new("cyan", Some("warn"), None, 96);
    net_card.append(chart_net.widget());
    grid.attach(&net_card, 0, 2, 1, 1);

    let (disk_card, perf_disk_val, perf_disk_sub) =
        make_chart_card("磁盘 I/O", "读取 (蓝) / 写入 (绿)");
    let chart_disk = SparkChart::new("accent", Some("success"), None, 96);
    disk_card.append(chart_disk.widget());
    grid.attach(&disk_card, 1, 2, 1, 1);

    (
        scroller,
        PerfWidgets {
            chart_cpu,
            chart_mem,
            chart_gpu,
            chart_net,
            chart_disk,
            perf_cpu_val,
            perf_cpu_sub,
            core_bars,
            perf_mem_val,
            perf_mem_sub,
            perf_mem_detail,
            perf_gpu_val,
            perf_gpu_sub,
            perf_gpu_detail,
            perf_net_val,
            perf_net_sub,
            perf_disk_val,
            perf_disk_sub,
        },
    )
}

impl WindowState {
    pub(crate) fn ensure_perf_built(&self) {
        let cpu_model = self.cpu_model.borrow().clone();
        let gpu_name = self.gpu_name.borrow().clone();
        let (page, widgets) = build_perf_page(&cpu_model, &gpu_name);
        widgets.set_theme(*palette_for(self.theme_name.get()));
        self.stack.add_named(&page, Some("perf"));
        *self.perf.borrow_mut() = Some(widgets);
    }

    pub(crate) fn redraw_perf_charts(&self) {
        let perf_b = self.perf.borrow();
        let Some(perf) = perf_b.as_ref() else {
            return;
        };
        let cpu = self.hist_cpu.borrow();
        perf.chart_cpu.set_series(&cpu, None, true);
        drop(cpu);
        let mem = self.hist_mem.borrow();
        perf.chart_mem.set_series(&mem, None, true);
        drop(mem);
        let gpu = self.hist_gpu.borrow();
        perf.chart_gpu.set_series(&gpu, None, true);
        drop(gpu);
        let rx = self.hist_rx.borrow();
        let tx = self.hist_tx.borrow();
        perf.chart_net.set_series(&rx, Some(&tx), true);
        drop(rx);
        drop(tx);
        let rd = self.hist_rd.borrow();
        let wr = self.hist_wr.borrow();
        perf.chart_disk.set_series(&rd, Some(&wr), true);
    }

    pub(crate) fn update_perf_ui(&self, snap: &Snapshot, temp_part: &str) {
        let perf_b = self.perf.borrow();
        let Some(perf) = perf_b.as_ref() else {
            return;
        };
        set_lbl_text(&perf.perf_cpu_val, &format!("{:.1}%", snap.cpu_pct));
        set_lbl_text(
            &perf.perf_cpu_sub,
            &format!("{} · {} · Load {}", snap.cpu_model, temp_part, snap.load),
        );
        for (i, (pb, _lbl)) in perf.core_bars.iter().enumerate() {
            let v = snap.core_pcts.get(i).copied().unwrap_or(0.0);
            pb.set_fraction((v / 100.0).clamp(0.0, 1.0));
        }

        set_lbl_text(&perf.perf_mem_val, &format!("{:.1}%", snap.mem.pct));
        set_lbl_text(
            &perf.perf_mem_sub,
            &format!(
                "已用 {} / 总计 {}",
                fmt_bytes_iec(snap.mem.used),
                fmt_bytes_iec(snap.mem.total)
            ),
        );
        let shmem_part = if snap.mem.shmem >= 64.0 * 1024.0 * 1024.0 {
            format!(" · 共享/tmpfs {}", fmt_bytes_iec(snap.mem.shmem))
        } else {
            String::new()
        };
        set_lbl_text(
            &perf.perf_mem_detail,
            &format!(
                "可用 {} · 缓存 {}{} · Swap {}/{}",
                fmt_bytes_iec(snap.mem.avail),
                fmt_bytes_iec(snap.mem.cached),
                shmem_part,
                fmt_bytes_iec(snap.mem.swap_used),
                fmt_bytes_iec(snap.mem.swap_total)
            ),
        );

        if snap.gpu.available {
            let gpu_name = if snap.gpu.name.is_empty() {
                "GPU"
            } else {
                snap.gpu.name.as_str()
            };
            if snap.gpu.suspended {
                set_lbl_text(&perf.perf_gpu_val, "休眠");
                set_lbl_text(&perf.perf_gpu_sub, gpu_name);
                set_lbl_text(&perf.perf_gpu_detail, "独立 GPU 处于 D3cold 省电休眠状态");
            } else {
                let g_util = snap.gpu.util;
                let v_used = snap.gpu.vram_used;
                let v_tot = snap.gpu.vram_total;
                let g_temp = snap.gpu.temp_c;
                let g_pwr = snap.gpu.power_w;
                set_lbl_text(&perf.perf_gpu_val, &format!("{g_util:.0}%"));
                set_lbl_text(&perf.perf_gpu_sub, gpu_name);
                if v_tot > 0 {
                    set_lbl_text(
                        &perf.perf_gpu_detail,
                        &format!(
                            "显存 {}/{} MiB · 温度 {:.0}°C · 功耗 {:.1} W",
                            v_used / 1048576,
                            v_tot / 1048576,
                            g_temp,
                            g_pwr
                        ),
                    );
                } else {
                    set_lbl_text(&perf.perf_gpu_detail, &format!("利用率 {g_util:.0}%"));
                }
            }
        }

        set_lbl_text(&perf.perf_net_val, &format!("↓ {}", fmt_rate(snap.net_rx)));
        set_lbl_text(
            &perf.perf_net_sub,
            &format!(
                "下载 {} · 上传 {}",
                fmt_rate(snap.net_rx),
                fmt_rate(snap.net_tx)
            ),
        );
        set_lbl_text(&perf.perf_disk_val, &format!("R {}", fmt_rate(snap.disk_rd)));
        set_lbl_text(
            &perf.perf_disk_sub,
            &format!(
                "读取 {} · 写入 {}",
                fmt_rate(snap.disk_rd),
                fmt_rate(snap.disk_wr)
            ),
        );
        drop(perf_b);
        self.redraw_perf_charts();
    }
}
