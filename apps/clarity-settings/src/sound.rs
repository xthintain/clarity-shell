//! Audio device model, `pactl`/`wpctl` helpers, WAV test-tone synthesis and
//! live sound-page runtime state.

use std::io::{BufRead, BufReader, Read, Write};
use std::path::PathBuf;
use std::process::{Command, Stdio};
use std::rc::Rc;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use clarity_common::glib;
use clarity_common::proc_util::{run_cmd_env_timeout, run_cmd_timeout, which, CmdResult, ManagedChild};
use gtk4::prelude::*;
use gtk4::{self as gtk, pango};

use crate::async_util::{spawn_async, spawn_bg, MainDispatcher};
use crate::widgets::{
    add_divider, clear_box, make_card, make_row, make_row_full, make_row_w, make_section_label,
};
use crate::window::SettingsWindow;

#[derive(Clone, Debug, Default)]
pub struct AudioPort {
    pub name: String,
    pub description: String,
    pub availability: String,
}

#[derive(Clone, Debug, Default)]
pub struct AudioDevice {
    #[allow(dead_code)]
    pub index: i32,
    pub object_id: i32,
    pub name: String,
    pub description: String,
    pub state: String,
    pub mute: bool,
    pub volume_pct: i32,
    pub bus: String,
    pub device_class: String,
    pub monitor_of_sink: String,
    pub active_port: String,
    pub ports: Vec<AudioPort>,
    pub is_default: bool,
}

#[derive(Clone, Debug, Default)]
pub struct AudioState {
    pub sinks: Vec<AudioDevice>,
    pub sources: Vec<AudioDevice>,
    pub default_sink: String,
    pub default_source: String,
    pub active_sink: Option<AudioDevice>,
    pub active_source: Option<AudioDevice>,
    pub sink_vol: i32,
    pub sink_mute: bool,
    pub source_vol: i32,
    pub source_mute: bool,
}

pub fn run_cmd_c(argv: &[&str], timeout_ms: u64) -> CmdResult {
    run_cmd_env_timeout(argv, &[("LC_ALL", "C")], timeout_ms, None)
}

fn parse_property_line(item: &str) -> Option<(&str, String)> {
    let (key, val) = item.split_once('=')?;
    let key = key.trim();
    let val = val.trim();
    if key.is_empty()
        || !key
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '_' | '.' | '-'))
    {
        return None;
    }
    if val.len() >= 2 && val.starts_with('"') && val.ends_with('"') {
        Some((key, val[1..val.len() - 1].to_string()))
    } else {
        None
    }
}

fn parse_port_line(item: &str) -> Option<AudioPort> {
    let (name, rest) = item.split_once(':')?;
    let name = name.trim();
    if name.is_empty() || name.chars().any(char::is_whitespace) {
        return None;
    }
    let rest = rest.trim();
    let open = rest.rfind('(')?;
    if !rest.ends_with(')') {
        return None;
    }
    let desc = rest[..open].trim();
    let meta = &rest[open + 1..rest.len() - 1];
    if desc.is_empty() {
        return None;
    }
    let meta_low = meta.to_lowercase();
    let availability = if meta_low.contains("not available") {
        "unavailable"
    } else if meta_low.contains("available") && !meta_low.contains("availability unknown") {
        "available"
    } else {
        "unknown"
    };
    Some(AudioPort {
        name: name.to_string(),
        description: desc.to_string(),
        availability: availability.to_string(),
    })
}

fn parse_percent_values(text: &str) -> Vec<i32> {
    let bytes = text.as_bytes();
    let mut out = Vec::new();
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i].is_ascii_digit() {
            let start = i;
            while i < bytes.len() && bytes[i].is_ascii_digit() {
                i += 1;
            }
            if i < bytes.len() && bytes[i] == b'%' {
                if let Ok(value) = text[start..i].parse::<i32>() {
                    out.push(value);
                }
                i += 1;
            }
        } else {
            i += 1;
        }
    }
    out
}

/// Parse `LC_ALL=C pactl list sinks|sources` into structured device dicts.
pub fn parse_pactl_devices(text: &str, kind: &str) -> Vec<AudioDevice> {
    let header = if kind == "sink" { "Sink #" } else { "Source #" };
    let mut blocks: Vec<Vec<&str>> = Vec::new();
    let mut cur: Vec<&str> = Vec::new();
    for line in text.lines() {
        if line.starts_with(header) {
            if !cur.is_empty() {
                blocks.push(std::mem::take(&mut cur));
            }
            cur.push(line);
        } else if !cur.is_empty() {
            cur.push(line);
        }
    }
    if !cur.is_empty() {
        blocks.push(cur);
    }

    let mut devices = Vec::new();
    for lines in blocks {
        let first = lines[0].trim();
        let idx = first
            .strip_prefix(header)
            .and_then(|rest| {
                let digits: String = rest.chars().take_while(|c| c.is_ascii_digit()).collect();
                digits.parse::<i32>().ok()
            })
            .unwrap_or(-1);

        let mut dev = AudioDevice {
            index: idx,
            object_id: idx,
            ..Default::default()
        };
        let mut section = String::new();

        for raw in &lines[1..] {
            if raw.trim().is_empty() {
                continue;
            }
            if raw.starts_with("\t\t") {
                let item = raw.trim();
                if section == "properties" {
                    if let Some((pk, pv)) = parse_property_line(item) {
                        match pk {
                            "device.bus" => dev.bus = pv,
                            "device.class" => dev.device_class = pv,
                            "object.id" => {
                                if let Ok(parsed) = pv.parse::<i32>() {
                                    dev.object_id = parsed;
                                }
                            }
                            _ => {}
                        }
                    }
                } else if section == "ports" {
                    if let Some(port) = parse_port_line(item) {
                        dev.ports.push(port);
                    }
                }
                continue;
            }

            if raw.starts_with('\t') {
                let stripped = raw.trim();
                if stripped == "Properties:" {
                    section = "properties".to_string();
                } else if stripped == "Ports:" {
                    section = "ports".to_string();
                } else if stripped == "Formats:" {
                    section = "formats".to_string();
                } else if let Some((k, v)) = stripped.split_once(':') {
                    section.clear();
                    let k = k.trim();
                    let v = v.trim();
                    match k {
                        "Name" => dev.name = v.to_string(),
                        "Description" => dev.description = v.to_string(),
                        "State" => dev.state = v.to_string(),
                        "Mute" => dev.mute = v.eq_ignore_ascii_case("yes"),
                        "Volume" => {
                            let pcts = parse_percent_values(v);
                            if !pcts.is_empty() {
                                let avg = pcts.iter().sum::<i32>() as f64 / pcts.len() as f64;
                                dev.volume_pct = avg.round().clamp(0.0, 150.0) as i32;
                            }
                        }
                        "Monitor of Sink" => dev.monitor_of_sink = v.to_string(),
                        "Active Port" => dev.active_port = v.to_string(),
                        _ => {}
                    }
                }
            }
        }

        if dev.name.is_empty() {
            continue;
        }
        if kind == "source" {
            let mon = dev.monitor_of_sink.trim().to_lowercase();
            if (!mon.is_empty() && !matches!(mon.as_str(), "n/a" | "none" | "(null)"))
                || dev.name.ends_with(".monitor")
                || dev.device_class == "monitor"
            {
                continue;
            }
        }
        if dev.description.is_empty() {
            dev.description = dev.name.clone();
        }
        devices.push(dev);
    }
    devices
}

pub fn audio_bus_label(dev: &AudioDevice) -> String {
    let bus = dev.bus.to_lowercase();
    let name = dev.name.to_lowercase();
    if bus == "usb" || name.contains(".usb-") {
        return "USB 外设".to_string();
    }
    if bus == "bluetooth" || name.starts_with("bluez_") {
        return "蓝牙音频".to_string();
    }
    if name.contains("hdmi") || dev.active_port.to_lowercase().contains("hdmi") {
        return "HDMI / DP".to_string();
    }
    if bus == "pci" || name.contains(".pci-") {
        return "内置音频".to_string();
    }
    "音频设备".to_string()
}

pub fn audio_active_port_desc(dev: &AudioDevice) -> String {
    if dev.active_port.is_empty() {
        return String::new();
    }
    for port in &dev.ports {
        if port.name == dev.active_port {
            if port.description.is_empty() {
                return dev.active_port.clone();
            }
            return port.description.clone();
        }
    }
    dev.active_port.clone()
}

pub fn audio_device_icon(dev: &AudioDevice, kind: &str) -> &'static str {
    if kind == "source" {
        return "audio-input-microphone-symbolic";
    }
    let bus = dev.bus.to_lowercase();
    let name = dev.name.to_lowercase();
    let active_port = dev.active_port.to_lowercase();
    if matches!(bus.as_str(), "usb" | "bluetooth")
        || name.contains(".usb-")
        || name.starts_with("bluez_")
        || active_port.contains("headphone")
        || active_port.contains("headset")
    {
        return "audio-headphones-symbolic";
    }
    if name.contains("hdmi") || active_port.contains("hdmi") {
        return "video-display-symbolic";
    }
    "audio-speakers-symbolic"
}

fn parse_volume_output(out: &str) -> i32 {
    let Some(pos) = out.find("Volume:") else {
        return 0;
    };
    let rest = out[pos + "Volume:".len()..].trim_start();
    let mut token = String::new();
    for ch in rest.chars() {
        if ch.is_ascii_digit() || ch == '.' {
            token.push(ch);
        } else {
            break;
        }
    }
    match token.parse::<f64>() {
        Ok(v) => (v * 100.0).round() as i32,
        Err(_) => 0,
    }
}

fn wp_vol(target: &str, fallback: Option<&AudioDevice>) -> (i32, bool) {
    let result = run_cmd_timeout(&["wpctl", "get-volume", target], 3000, None);
    if result.success() {
        let pct = parse_volume_output(&result.stdout).min(100);
        let muted = result.stdout.contains("[MUTED]");
        return (pct, muted);
    }
    if let Some(dev) = fallback {
        return (dev.volume_pct.min(100), dev.mute);
    }
    (0, false)
}

pub fn query_audio_state() -> AudioState {
    let ds = run_cmd_c(&["pactl", "get-default-sink"], 3000);
    let dm = run_cmd_c(&["pactl", "get-default-source"], 3000);
    let def_sink = if ds.success() {
        ds.stdout.trim().to_string()
    } else {
        String::new()
    };
    let def_src = if dm.success() {
        dm.stdout.trim().to_string()
    } else {
        String::new()
    };

    let s_out = run_cmd_c(&["pactl", "list", "sinks"], 4000);
    let m_out = run_cmd_c(&["pactl", "list", "sources"], 4000);
    let mut sinks = if s_out.success() {
        parse_pactl_devices(&s_out.stdout, "sink")
    } else {
        Vec::new()
    };
    let mut sources = if m_out.success() {
        parse_pactl_devices(&m_out.stdout, "source")
    } else {
        Vec::new()
    };

    let mut active_sink: Option<AudioDevice> = None;
    for dev in &mut sinks {
        if dev.name == def_sink {
            dev.is_default = true;
            active_sink = Some(dev.clone());
        }
    }
    let mut active_src: Option<AudioDevice> = None;
    for dev in &mut sources {
        if dev.name == def_src {
            dev.is_default = true;
            active_src = Some(dev.clone());
        }
    }

    let (sv, sm) = wp_vol("@DEFAULT_AUDIO_SINK@", active_sink.as_ref());
    let (mv, mm) = wp_vol("@DEFAULT_AUDIO_SOURCE@", active_src.as_ref());

    AudioState {
        sinks,
        sources,
        default_sink: def_sink,
        default_source: def_src,
        active_sink,
        active_source: active_src,
        sink_vol: sv,
        sink_mute: sm,
        source_vol: mv,
        source_mute: mm,
    }
}

/// Switch default sink or source and migrate active streams immediately.
pub fn set_default_audio_device(kind: &str, dev_name: &str, obj_id: i32) {
    if kind == "sink" {
        let rc = run_cmd_c(&["pactl", "set-default-sink", dev_name], 3000);
        if !rc.success() && obj_id > 0 {
            let _ = run_cmd_timeout(&["wpctl", "set-default", &obj_id.to_string()], 3000, None);
        }
        let list = run_cmd_c(&["pactl", "list", "short", "sink-inputs"], 3000);
        if list.success() {
            for line in list.stdout.lines() {
                if let Some(first) = line.split_whitespace().next() {
                    if !first.is_empty() && first.chars().all(|c| c.is_ascii_digit()) {
                        let _ = run_cmd_c(&["pactl", "move-sink-input", first, dev_name], 2000);
                    }
                }
            }
        }
    } else {
        let rc = run_cmd_c(&["pactl", "set-default-source", dev_name], 3000);
        if !rc.success() && obj_id > 0 {
            let _ = run_cmd_timeout(&["wpctl", "set-default", &obj_id.to_string()], 3000, None);
        }
        let list = run_cmd_c(&["pactl", "list", "short", "source-outputs"], 3000);
        if list.success() {
            for line in list.stdout.lines() {
                if let Some(first) = line.split_whitespace().next() {
                    if !first.is_empty() && first.chars().all(|c| c.is_ascii_digit()) {
                        let _ = run_cmd_c(&["pactl", "move-source-output", first, dev_name], 2000);
                    }
                }
            }
        }
    }
}

/// Synthesize a gentle 48kHz stereo two-tone chime WAV in memory.
pub fn generate_test_tone_wav(channel: &str) -> Vec<u8> {
    let sr = 48_000usize;
    let notes: [(f64, f64); 2] = [(523.25, 0.18), (659.25, 0.24)]; // C5 -> E5
    let mut frames: Vec<u8> = Vec::new();
    let fade_len = (sr as f64 * 0.015).max(1.0) as usize;

    for (freq, dur) in notes {
        let n_samples = (sr as f64 * dur) as usize;
        for i in 0..n_samples {
            let t = i as f64 / sr as f64;
            let env = if i < (sr as f64 * 0.015) as usize {
                (std::f64::consts::PI * (i as f64 / fade_len as f64).min(1.0)).sin()
            } else {
                1.0
            };
            let decay = (-5.5 * (i as f64 / n_samples.max(1) as f64)).exp();
            let val = 0.22
                * env
                * decay
                * (0.85 * (2.0 * std::f64::consts::PI * freq * t).sin()
                    + 0.15 * (2.0 * std::f64::consts::PI * (freq * 2.0) * t).sin());
            let sample = (val * 32767.0) as i32;
            let sample = sample.clamp(-32767, 32767) as i16;
            let left: i16 = if matches!(channel, "both" | "left") {
                sample
            } else {
                0
            };
            let right: i16 = if matches!(channel, "both" | "right") {
                sample
            } else {
                0
            };
            frames.extend_from_slice(&left.to_le_bytes());
            frames.extend_from_slice(&right.to_le_bytes());
        }
    }

    let data_len = frames.len() as u32;
    let mut wav = Vec::with_capacity(44 + frames.len());
    wav.extend_from_slice(b"RIFF");
    wav.extend_from_slice(&(36 + data_len).to_le_bytes());
    wav.extend_from_slice(b"WAVE");
    wav.extend_from_slice(b"fmt ");
    wav.extend_from_slice(&16u32.to_le_bytes());
    wav.extend_from_slice(&1u16.to_le_bytes()); // PCM
    wav.extend_from_slice(&2u16.to_le_bytes()); // stereo
    wav.extend_from_slice(&(sr as u32).to_le_bytes());
    wav.extend_from_slice(&((sr as u32) * 4).to_le_bytes());
    wav.extend_from_slice(&4u16.to_le_bytes());
    wav.extend_from_slice(&16u16.to_le_bytes());
    wav.extend_from_slice(b"data");
    wav.extend_from_slice(&data_len.to_le_bytes());
    wav.extend_from_slice(&frames);
    wav
}

static TEMP_SEQ: AtomicU64 = AtomicU64::new(0);

/// RAII temporary WAV file that is always unlinked on drop.
pub struct TempWav {
    pub path: PathBuf,
}

impl Drop for TempWav {
    fn drop(&mut self) {
        let _ = std::fs::remove_file(&self.path);
    }
}

pub fn write_temp_wav(bytes: &[u8]) -> std::io::Result<TempWav> {
    let dir = std::env::temp_dir();
    for _ in 0..128 {
        let seq = TEMP_SEQ.fetch_add(1, Ordering::Relaxed);
        let pid = unsafe { libc::getpid() };
        let name = format!("clarity-sound-test-{pid}-{seq}.wav");
        let path = dir.join(name);
        match std::fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(&path)
        {
            Ok(mut file) => {
                if let Err(err) = file.write_all(bytes) {
                    drop(file);
                    let _ = std::fs::remove_file(&path);
                    return Err(err);
                }
                return Ok(TempWav { path });
            }
            Err(err) if err.kind() == std::io::ErrorKind::AlreadyExists => continue,
            Err(err) => return Err(err),
        }
    }
    Err(std::io::Error::new(
        std::io::ErrorKind::AlreadyExists,
        "unable to create unique temp wav",
    ))
}

#[derive(Default)]
pub struct MeterShared {
    pub smooth: f32,
}

/// Mutable live state for the Sound page watchers/meter.
pub struct SoundState {
    pub sub_proc: Option<ManagedChild>,
    pub sub_stop: Option<Arc<AtomicBool>>,
    pub sub_dispatch: Option<MainDispatcher>,
    pub sub_debounce: Option<glib::SourceId>,
    pub meter_proc: Option<ManagedChild>,
    pub meter_stop: Option<Arc<AtomicBool>>,
    pub meter_timer: Option<glib::SourceId>,
    pub meter_shared: Option<Arc<Mutex<MeterShared>>>,
    pub meter_source: String,
    pub default_sink: String,
    pub default_source: String,
    pub sink_muted: bool,
    pub source_muted: bool,
    pub last_voice_ts: Option<Instant>,
    pub refresh_gen: u64,
}

impl Default for SoundState {
    fn default() -> Self {
        Self {
            sub_proc: None,
            sub_stop: None,
            sub_dispatch: None,
            sub_debounce: None,
            meter_proc: None,
            meter_stop: None,
            meter_timer: None,
            meter_shared: None,
            meter_source: String::new(),
            default_sink: String::new(),
            default_source: String::new(),
            sink_muted: false,
            source_muted: false,
            last_voice_ts: None,
            refresh_gen: 0,
        }
    }
}

impl SettingsWindow {
    // =========================================================================
    // Page 10: Sound
    // =========================================================================
    pub(crate) fn build_sound_page(self: &Rc<Self>) -> gtk::Box {
        let box_ = gtk::Box::new(gtk::Orientation::Vertical, 12);

        let out_hdr = gtk::Box::new(gtk::Orientation::Horizontal, 8);
        let out_lbl = make_section_label("输出设备");
        out_lbl.set_hexpand(true);
        out_hdr.append(&out_lbl);
        let summary_lbl = gtk::Label::new(Some("正在检测音频设备…"));
        summary_lbl.add_css_class("cs-muted");
        summary_lbl.set_valign(gtk::Align::Center);
        let _ = self.snd_summary_lbl.set(summary_lbl.clone());
        out_hdr.append(&summary_lbl);
        let refresh_btn = gtk::Button::with_label("刷新设备");
        refresh_btn.add_css_class("cs-btn");
        {
            let st = self.clone();
            refresh_btn.connect_clicked(move |_| st.refresh_sound());
        }
        out_hdr.append(&refresh_btn);
        box_.append(&out_hdr);

        let sink_card = make_card();
        sink_card.append(&make_row("正在检测输出设备…", "请稍候"));
        let _ = self.snd_sink_card.set(sink_card.clone());
        box_.append(&sink_card);

        let out_ctrl_card = make_card();
        let vol_lbl = gtk::Label::new(Some("—"));
        vol_lbl.add_css_class("cs-mono");
        let _ = self.vol_lbl.set(vol_lbl.clone());
        let vol_scale = gtk::Scale::with_range(gtk::Orientation::Horizontal, 0.0, 100.0, 1.0);
        vol_scale.set_size_request(190, -1);
        vol_scale.set_draw_value(false);
        {
            let st = self.clone();
            let lbl = vol_lbl.clone();
            vol_scale.connect_value_changed(move |sc| {
                if st.syncing_controls.get() {
                    return;
                }
                let v = sc.value().round() as i64;
                lbl.set_text(&format!("{v}%"));
                let val = format!("{v}%");
                spawn_bg(move || {
                    let _ = run_cmd_timeout(
                        &["wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", &val],
                        8000,
                        None,
                    );
                });
            });
        }
        let _ = self.vol_scale.set(vol_scale.clone());
        let vol_mute_btn = gtk::Button::with_label("静音");
        vol_mute_btn.add_css_class("cs-btn");
        {
            let st = self.clone();
            vol_mute_btn.connect_clicked(move |_| {
                st.toggle_audio_mute("@DEFAULT_AUDIO_SINK@")
            });
        }
        let _ = self.vol_mute_btn.set(vol_mute_btn.clone());
        let vctrl = gtk::Box::new(gtk::Orientation::Horizontal, 8);
        vctrl.append(&vol_scale);
        vctrl.append(&vol_lbl);
        vctrl.append(&vol_mute_btn);
        let (vol_row, vol_sub) = make_row_full(
            "输出音量",
            Some("默认音频输出设备"),
            Some(vctrl.upcast_ref::<gtk::Widget>()),
            false,
        );
        if let Some(sub) = vol_sub {
            let _ = self.vol_sub_lbl.set(sub);
        }
        out_ctrl_card.append(&vol_row);
        add_divider(&out_ctrl_card);

        let test_btns = gtk::Box::new(gtk::Orientation::Horizontal, 6);
        self.snd_test_btns.borrow_mut().clear();
        for (ch_key, ch_lbl) in [
            ("left", "左声道"),
            ("right", "右声道"),
            ("both", "测试声音"),
        ] {
            let b = gtk::Button::with_label(ch_lbl);
            b.add_css_class("cs-btn");
            {
                let st = self.clone();
                let ch = ch_key.to_string();
                b.connect_clicked(move |_| st.play_output_test(&ch));
            }
            test_btns.append(&b);
            self.snd_test_btns.borrow_mut().push(b);
        }
        let (test_row, test_sub) = make_row_full(
            "输出测试",
            Some("播放提示音以验证当前耳机或扬声器"),
            Some(test_btns.upcast_ref::<gtk::Widget>()),
            false,
        );
        if let Some(sub) = test_sub {
            let _ = self.snd_test_sub_lbl.set(sub);
        }
        out_ctrl_card.append(&test_row);
        box_.append(&out_ctrl_card);

        box_.append(&make_section_label("输入设备"));
        let source_card = make_card();
        source_card.append(&make_row("正在检测输入设备…", "请稍候"));
        let _ = self.snd_source_card.set(source_card.clone());
        box_.append(&source_card);

        let in_ctrl_card = make_card();
        let mic_lbl = gtk::Label::new(Some("—"));
        mic_lbl.add_css_class("cs-mono");
        let _ = self.mic_lbl.set(mic_lbl.clone());
        let mic_scale = gtk::Scale::with_range(gtk::Orientation::Horizontal, 0.0, 100.0, 1.0);
        mic_scale.set_size_request(190, -1);
        mic_scale.set_draw_value(false);
        {
            let st = self.clone();
            let lbl = mic_lbl.clone();
            mic_scale.connect_value_changed(move |sc| {
                if st.syncing_controls.get() {
                    return;
                }
                let v = sc.value().round() as i64;
                lbl.set_text(&format!("{v}%"));
                let val = format!("{v}%");
                spawn_bg(move || {
                    let _ = run_cmd_timeout(
                        &["wpctl", "set-volume", "@DEFAULT_AUDIO_SOURCE@", &val],
                        8000,
                        None,
                    );
                });
            });
        }
        let _ = self.mic_scale.set(mic_scale.clone());
        let mic_mute_btn = gtk::Button::with_label("静音");
        mic_mute_btn.add_css_class("cs-btn");
        {
            let st = self.clone();
            mic_mute_btn.connect_clicked(move |_| {
                st.toggle_audio_mute("@DEFAULT_AUDIO_SOURCE@")
            });
        }
        let _ = self.mic_mute_btn.set(mic_mute_btn.clone());
        let mctrl = gtk::Box::new(gtk::Orientation::Horizontal, 8);
        mctrl.append(&mic_scale);
        mctrl.append(&mic_lbl);
        mctrl.append(&mic_mute_btn);
        let (mic_row, mic_sub) = make_row_full(
            "输入音量",
            Some("默认麦克风设备"),
            Some(mctrl.upcast_ref::<gtk::Widget>()),
            false,
        );
        if let Some(sub) = mic_sub {
            let _ = self.mic_sub_lbl.set(sub);
        }
        in_ctrl_card.append(&mic_row);
        add_divider(&in_ctrl_card);

        let meter_box = gtk::Box::new(gtk::Orientation::Horizontal, 10);
        meter_box.set_valign(gtk::Align::Center);
        let meter = gtk::ProgressBar::new();
        meter.add_css_class("cs-audio-meter");
        meter.set_size_request(190, -1);
        meter.set_valign(gtk::Align::Center);
        meter.set_fraction(0.0);
        let _ = self.snd_meter.set(meter.clone());
        let meter_lbl = gtk::Label::new(Some("待机"));
        meter_lbl.add_css_class("cs-muted");
        meter_lbl.set_width_chars(9);
        meter_lbl.set_xalign(1.0);
        let _ = self.snd_meter_lbl.set(meter_lbl.clone());
        meter_box.append(&meter);
        meter_box.append(&meter_lbl);
        in_ctrl_card.append(&make_row_w(
            "输入电平",
            "对着麦克风说话以检查拾音是否正常",
            &meter_box,
        ));
        box_.append(&in_ctrl_card);
        box_
    }

    pub(crate) fn refresh_sound(self: &Rc<Self>) {
        let refresh_gen = {
            let mut s = self.sound.borrow_mut();
            s.refresh_gen = s.refresh_gen.wrapping_add(1);
            s.refresh_gen
        };
        let st = self.clone();
        spawn_async(
            query_audio_state,
            move |state| {
                if st.sound.borrow().refresh_gen != refresh_gen {
                    return;
                }
                st.apply_sound_state(&state);
            },
        );
    }

    fn build_audio_device_row(self: &Rc<Self>, dev: &AudioDevice, kind: &str) -> gtk::Box {
        let row = gtk::Box::new(gtk::Orientation::Horizontal, 12);
        row.add_css_class("cs-row");

        let icon = gtk::Image::from_icon_name(audio_device_icon(dev, kind));
        icon.set_pixel_size(18);
        icon.add_css_class("cs-dev-icon");
        icon.set_valign(gtk::Align::Center);
        row.append(&icon);

        let mid = gtk::Box::new(gtk::Orientation::Vertical, 3);
        mid.set_hexpand(true);
        mid.set_valign(gtk::Align::Center);

        let title_text = if !dev.description.is_empty() {
            dev.description.clone()
        } else if !dev.name.is_empty() {
            dev.name.clone()
        } else {
            "未知设备".to_string()
        };
        let t = gtk::Label::new(Some(&title_text));
        t.set_xalign(0.0);
        t.set_ellipsize(pango::EllipsizeMode::End);
        t.add_css_class("cs-row-title");
        mid.append(&t);

        let mut sub_parts = vec![audio_bus_label(dev)];
        let port_desc = audio_active_port_desc(dev);
        if !port_desc.is_empty() {
            sub_parts.push(port_desc);
        }
        if dev.mute {
            sub_parts.push("已静音".to_string());
        }
        let s = gtk::Label::new(Some(&sub_parts.join(" · ")));
        s.set_xalign(0.0);
        s.set_ellipsize(pango::EllipsizeMode::End);
        s.add_css_class("cs-muted");
        mid.append(&s);

        let usable_ports: Vec<&AudioPort> = dev
            .ports
            .iter()
            .filter(|p| p.availability != "unavailable")
            .collect();
        if usable_ports.len() > 1 {
            let pbox = gtk::Box::new(gtk::Orientation::Horizontal, 6);
            pbox.set_margin_top(2);
            for p in usable_ports {
                let pdesc = if p.description.is_empty() {
                    p.name.clone()
                } else {
                    p.description.clone()
                };
                let pb = gtk::Button::with_label(&pdesc);
                pb.add_css_class("cs-chip");
                if p.name == dev.active_port {
                    pb.add_css_class("active");
                }
                {
                    let st = self.clone();
                    let k = kind.to_string();
                    let dn = dev.name.clone();
                    let pn = p.name.clone();
                    pb.connect_clicked(move |_| {
                        st.on_audio_port_selected(&k, &dn, &pn)
                    });
                }
                pbox.append(&pb);
            }
            mid.append(&pbox);
        }
        row.append(&mid);

        if dev.is_default {
            let pill = gtk::Label::new(Some("当前默认"));
            pill.add_css_class("cs-pill-on");
            pill.set_valign(gtk::Align::Center);
            row.append(&pill);
        } else {
            let btn = gtk::Button::with_label("设为默认");
            btn.add_css_class("cs-btn");
            btn.set_valign(gtk::Align::Center);
            {
                let st = self.clone();
                let k = kind.to_string();
                let dn = dev.name.clone();
                let oid = dev.object_id;
                btn.connect_clicked(move |_| {
                    st.on_audio_device_selected(&k, &dn, oid)
                });
            }
            row.append(&btn);
        }
        row
    }

    fn apply_sound_state(self: &Rc<Self>, state: &AudioState) {
        {
            let mut s = self.sound.borrow_mut();
            s.default_sink = state.default_sink.clone();
            s.default_source = state.default_source.clone();
            s.sink_muted = state.sink_mute;
            s.source_muted = state.source_mute;
        }
        if let Some(lbl) = self.snd_summary_lbl.get() {
            lbl.set_text(&format!(
                "{} 个输出 · {} 个输入",
                state.sinks.len(),
                state.sources.len()
            ));
        }

        if let Some(card) = self.snd_sink_card.get() {
            clear_box(card);
            if state.sinks.is_empty() {
                card.append(&make_row(
                    "未检测到输出设备",
                    "请检查音频设备连接或 PipeWire 服务",
                ));
            } else {
                for (i, d) in state.sinks.iter().enumerate() {
                    if i > 0 {
                        add_divider(card);
                    }
                    card.append(&self.build_audio_device_row(d, "sink"));
                }
            }
        }

        if let Some(card) = self.snd_source_card.get() {
            clear_box(card);
            if state.sources.is_empty() {
                card.append(&make_row(
                    "未检测到输入设备",
                    "请检查耳麦/麦克风连接状态",
                ));
            } else {
                for (i, d) in state.sources.iter().enumerate() {
                    if i > 0 {
                        add_divider(card);
                    }
                    card.append(&self.build_audio_device_row(d, "source"));
                }
            }
        }

        self.syncing_controls.set(true);
        if let Some(sc) = self.vol_scale.get() {
            sc.set_value(state.sink_vol as f64);
        }
        if let Some(lbl) = self.vol_lbl.get() {
            lbl.set_text(&format!("{}%", state.sink_vol));
        }
        if let Some(btn) = self.vol_mute_btn.get() {
            btn.set_label(if state.sink_mute {
                "取消静音"
            } else {
                "静音"
            });
        }
        if let Some(sub) = self.vol_sub_lbl.get() {
            let txt = state
                .active_sink
                .as_ref()
                .map(|d| d.description.clone())
                .unwrap_or_else(|| "默认音频输出设备".to_string());
            sub.set_text(&txt);
        }

        if let Some(sc) = self.mic_scale.get() {
            sc.set_value(state.source_vol as f64);
        }
        if let Some(lbl) = self.mic_lbl.get() {
            lbl.set_text(&format!("{}%", state.source_vol));
        }
        if let Some(btn) = self.mic_mute_btn.get() {
            btn.set_label(if state.source_mute {
                "取消静音"
            } else {
                "静音"
            });
        }
        if let Some(sub) = self.mic_sub_lbl.get() {
            let txt = state
                .active_source
                .as_ref()
                .map(|d| d.description.clone())
                .unwrap_or_else(|| "默认麦克风设备".to_string());
            sub.set_text(&txt);
        }
        self.syncing_controls.set(false);

        if *self.current_page.borrow() == "sound" {
            if state.source_mute {
                if let Some(m) = self.snd_meter.get() {
                    m.set_fraction(0.0);
                }
                if let Some(lbl) = self.snd_meter_lbl.get() {
                    lbl.set_text("已静音");
                }
            }
            self.sound_ensure_meter(&state.default_source);
        }
    }

    fn on_audio_device_selected(
        self: &Rc<Self>,
        kind: &str,
        dev_name: &str,
        obj_id: i32,
    ) {
        let st = self.clone();
        let k = kind.to_string();
        let dn = dev_name.to_string();
        spawn_async(
            move || set_default_audio_device(&k, &dn, obj_id),
            move |_| st.refresh_sound(),
        );
    }

    fn on_audio_port_selected(self: &Rc<Self>, kind: &str, dev_name: &str, port_name: &str) {
        let st = self.clone();
        let k = kind.to_string();
        let dn = dev_name.to_string();
        let pn = port_name.to_string();
        spawn_async(
            move || {
                let sub = if k == "sink" {
                    "set-sink-port"
                } else {
                    "set-source-port"
                };
                let _ = run_cmd_env_timeout(
                    &["pactl", sub, &dn, &pn],
                    &[("LC_ALL", "C")],
                    3000,
                    None,
                );
            },
            move |_| st.refresh_sound(),
        );
    }

    fn play_output_test(self: &Rc<Self>, channel: &str) {
        if self.sound.borrow().sink_muted {
            if let Some(sub) = self.snd_test_sub_lbl.get() {
                sub.set_text("当前输出设备已静音，请先取消静音后再测试");
            }
            return;
        }
        let ch_label = match channel {
            "left" => "左声道",
            "right" => "右声道",
            _ => "双声道",
        }
        .to_string();
        let sink = self.sound.borrow().default_sink.clone();
        if let Some(sub) = self.snd_test_sub_lbl.get() {
            sub.set_text(&format!("正在播放{ch_label}测试音…"));
        }
        let btns: Vec<gtk::Button> = self.snd_test_btns.borrow().clone();
        for b in &btns {
            b.set_sensitive(false);
        }
        let st = self.clone();
        let ch = channel.to_string();
        spawn_async(
            move || {
                let wav = generate_test_tone_wav(&ch);
                let tmp = match write_temp_wav(&wav) {
                    Ok(t) => t,
                    Err(e) => return (false, e.to_string()),
                };
                let mut argv: Vec<String> = vec!["paplay".to_string()];
                if !sink.is_empty() {
                    argv.push("--device".to_string());
                    argv.push(sink.clone());
                }
                argv.push(tmp.path.to_string_lossy().into_owned());
                let r = run_cmd_timeout(&argv, 5000, None);
                let ok = r.success();
                let err = if ok {
                    String::new()
                } else if !r.stderr.trim().is_empty() {
                    r.stderr.trim().to_string()
                } else {
                    format!("paplay 退出码 {}", r.code)
                };
                drop(tmp);
                (ok, err)
            },
            move |(ok, err_msg)| {
                let btns_now: Vec<gtk::Button> = st.snd_test_btns.borrow().clone();
                for b in &btns_now {
                    b.set_sensitive(true);
                }
                if let Some(sub) = st.snd_test_sub_lbl.get() {
                    if ok {
                        sub.set_text(&format!("{ch_label}测试音播放完成"));
                    } else {
                        sub.set_text(&format!("测试失败：{err_msg}"));
                    }
                }
            },
        );
    }

    pub(crate) fn sound_start_watcher(self: &Rc<Self>) {
        {
            let mut s = self.sound.borrow_mut();
            let alive = match s.sub_proc.as_mut() {
                Some(p) => matches!(p.try_wait(), Ok(None)),
                None => false,
            };
            if alive {
                return;
            }
        }
        if which("pactl").is_none() {
            return;
        }
        // Clean up any stale subscriber state before restarting.
        let (old_stop, old_proc, old_dispatch, old_debounce) = {
            let mut s = self.sound.borrow_mut();
            (
                s.sub_stop.take(),
                s.sub_proc.take(),
                s.sub_dispatch.take(),
                s.sub_debounce.take(),
            )
        };
        if let Some(stop) = old_stop {
            stop.store(true, Ordering::Relaxed);
        }
        if let Some(id) = old_debounce {
            id.remove();
        }
        if let Some(mut p) = old_proc {
            p.kill_and_wait();
        }
        if let Some(d) = old_dispatch {
            d.close();
        }

        let stop_ev = Arc::new(AtomicBool::new(false));
        let st_dispatch = self.clone();
        let dispatch = MainDispatcher::new(move || {
            st_dispatch.sound_schedule_refresh();
        });

        let mut cmd = Command::new("pactl");
        cmd.arg("subscribe");
        cmd.env("LC_ALL", "C");
        cmd.stdout(Stdio::piped());
        cmd.stderr(Stdio::null());
        match ManagedChild::spawn(&mut cmd) {
            Ok(mut proc) => {
                let stdout = proc.take_stdout();
                {
                    let mut s = self.sound.borrow_mut();
                    s.sub_proc = Some(proc);
                    s.sub_stop = Some(stop_ev.clone());
                    s.sub_dispatch = Some(dispatch.clone());
                }
                if let Some(stdout) = stdout {
                    let stop_thread = stop_ev.clone();
                    let dispatch_thread = dispatch.clone();
                    std::thread::spawn(move || {
                        let reader = BufReader::new(stdout);
                        for line in reader.lines() {
                            if stop_thread.load(Ordering::Relaxed) {
                                break;
                            }
                            match line {
                                Ok(line) => {
                                    let low = line.to_lowercase();
                                    if [" on sink ", " on source ", " on card ", " on server "]
                                        .iter()
                                        .any(|tok| low.contains(tok))
                                    {
                                        dispatch_thread.post();
                                    }
                                }
                                Err(_) => break,
                            }
                        }
                    });
                }
            }
            Err(_) => {
                dispatch.close();
            }
        }
    }

    pub(crate) fn sound_schedule_refresh(self: &Rc<Self>) {
        if *self.current_page.borrow() != "sound" {
            return;
        }
        if let Some(id) = self.sound.borrow_mut().sub_debounce.take() {
            id.remove();
        }
        let st = self.clone();
        let sid = glib::timeout_add_local_once(Duration::from_millis(180), move || {
            st.sound.borrow_mut().sub_debounce = None;
            if *st.current_page.borrow() == "sound" {
                st.refresh_sound();
            }
        });
        self.sound.borrow_mut().sub_debounce = Some(sid);
    }

    fn sound_ensure_meter(self: &Rc<Self>, source_name: &str) {
        if source_name.is_empty() || which("parecord").is_none() {
            self.sound_stop_meter();
            return;
        }
        {
            let mut s = self.sound.borrow_mut();
            let alive = match s.meter_proc.as_mut() {
                Some(p) => matches!(p.try_wait(), Ok(None)),
                None => false,
            };
            if alive && s.meter_source == source_name {
                return;
            }
        }
        self.sound_stop_meter();

        let stop_ev = Arc::new(AtomicBool::new(false));
        let shared = Arc::new(Mutex::new(MeterShared { smooth: 0.0 }));

        let mut cmd = Command::new("parecord");
        cmd.args([
            "--device",
            source_name,
            "--raw",
            "--format=s16le",
            "--rate=16000",
            "--channels=1",
            "--latency-msec=45",
        ]);
        cmd.stdout(Stdio::piped());
        cmd.stderr(Stdio::null());
        let Ok(mut proc) = ManagedChild::spawn(&mut cmd) else {
            return;
        };
        let Some(mut stdout) = proc.take_stdout() else {
            return;
        };

        {
            let mut s = self.sound.borrow_mut();
            s.meter_source = source_name.to_string();
            s.meter_proc = Some(proc);
            s.meter_stop = Some(stop_ev.clone());
            s.meter_shared = Some(shared.clone());
        }

        let stop_thread = stop_ev.clone();
        let shared_thread = shared.clone();
        std::thread::spawn(move || {
            let mut buf = [0u8; 1600];
            let mut smooth = 0.0_f64;
            loop {
                if stop_thread.load(Ordering::Relaxed) {
                    break;
                }
                let mut total = 0usize;
                while total < buf.len() {
                    match stdout.read(&mut buf[total..]) {
                        Ok(0) => break,
                        Ok(n) => total += n,
                        Err(_) => break,
                    }
                }
                if total == 0 {
                    break;
                }
                let n = total / 2;
                if n == 0 {
                    continue;
                }
                let mut peak = 0i32;
                for i in 0..n {
                    let sample = i16::from_le_bytes([buf[2 * i], buf[2 * i + 1]]) as i32;
                    let a = sample.abs();
                    if a > peak {
                        peak = a;
                    }
                }
                let peak_f = peak as f64 / 32768.0;
                let level = ((peak_f.sqrt()) * 1.15).min(1.0);
                smooth = level.max(smooth * 0.65);
                if let Ok(mut sh) = shared_thread.lock() {
                    sh.smooth = smooth as f32;
                }
            }
            if let Ok(mut sh) = shared_thread.lock() {
                sh.smooth = 0.0;
            }
        });

        let st_timer = self.clone();
        let shared_timer = shared.clone();
        let stop_timer = stop_ev.clone();
        let timer_id = glib::timeout_add_local(Duration::from_millis(50), move || {
            if stop_timer.load(Ordering::Relaxed) {
                st_timer.sound.borrow_mut().meter_timer = None;
                return glib::ControlFlow::Break;
            }
            if *st_timer.current_page.borrow() != "sound" {
                st_timer.sound.borrow_mut().meter_timer = None;
                return glib::ControlFlow::Break;
            }
            st_timer.sound_update_meter_from_shared(&shared_timer);
            glib::ControlFlow::Continue
        });
        self.sound.borrow_mut().meter_timer = Some(timer_id);
    }

    fn sound_update_meter_from_shared(&self, shared: &Arc<Mutex<MeterShared>>) {
        let Some(meter) = self.snd_meter.get() else {
            return;
        };
        let Some(meter_lbl) = self.snd_meter_lbl.get() else {
            return;
        };
        if self.sound.borrow().source_muted {
            meter.set_fraction(0.0);
            meter_lbl.set_text("已静音");
            return;
        }
        let level = shared
            .lock()
            .map(|s| s.smooth as f64)
            .unwrap_or(0.0)
            .clamp(0.0, 1.0);
        meter.set_fraction(level);
        let now = Instant::now();
        if level >= 0.08 {
            self.sound.borrow_mut().last_voice_ts = Some(now);
            meter_lbl.set_text("检测到输入");
        } else {
            let last = self.sound.borrow().last_voice_ts;
            let stale = match last {
                Some(ts) => now.duration_since(ts) > Duration::from_millis(1200),
                None => true,
            };
            if stale {
                meter_lbl.set_text("待机");
            }
        }
    }

    pub(crate) fn sound_stop_meter(&self) {
        let (stop_opt, proc_opt, timer_opt) = {
            let mut s = self.sound.borrow_mut();
            (
                s.meter_stop.take(),
                s.meter_proc.take(),
                s.meter_timer.take(),
            )
        };
        if let Some(stop) = stop_opt {
            stop.store(true, Ordering::Relaxed);
        }
        if let Some(id) = timer_opt {
            id.remove();
        }
        if let Some(mut proc) = proc_opt {
            proc.kill_and_wait();
        }
        let mut s = self.sound.borrow_mut();
        s.meter_source.clear();
        s.meter_shared = None;
    }

    pub(crate) fn sound_stop_monitors(&self) {
        self.sound_stop_meter();
        let (stop_opt, debounce, proc_opt, dispatch_opt) = {
            let mut s = self.sound.borrow_mut();
            (
                s.sub_stop.take(),
                s.sub_debounce.take(),
                s.sub_proc.take(),
                s.sub_dispatch.take(),
            )
        };
        if let Some(stop) = stop_opt {
            stop.store(true, Ordering::Relaxed);
        }
        if let Some(id) = debounce {
            id.remove();
        }
        if let Some(mut proc) = proc_opt {
            proc.kill_and_wait();
        }
        if let Some(d) = dispatch_opt {
            d.close();
        }
    }

    fn toggle_audio_mute(self: &Rc<Self>, target: &str) {
        let st = self.clone();
        let t = target.to_string();
        spawn_async(
            move || {
                let _ = run_cmd_timeout(&["wpctl", "set-mute", &t, "toggle"], 3000, None);
            },
            move |_| st.refresh_sound(),
        );
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const SINK_SAMPLE: &str = "\
Sink #0
\tState: RUNNING
\tName: alsa_output.usb-Focusrite.analog-stereo
\tDescription: Focusrite Scarlett Analog Stereo
\tMute: no
\tVolume: front-left: 32768 /  50% / -18.06 dB,   front-right: 32768 /  50% / -18.06 dB
\tMonitor of Sink: n/a
\tActive Port: analog-output-headphones
\tPorts:
\t\tanalog-output-speaker: Speakers (type: Speaker, priority: 10000, availability unknown)
\t\tanalog-output-headphones: Headphones (type: Headphones, priority: 9900, not available)
\tProperties:
\t\tdevice.bus = \"usb\"
\t\tdevice.class = \"sound\"
\t\tobject.id = \"42\"
";

    const SOURCE_SAMPLE: &str = "\
Source #3
\tState: SUSPENDED
\tName: alsa_output.usb-Focusrite.analog-stereo.monitor
\tDescription: Monitor of Focusrite Scarlett Analog Stereo
\tMonitor of Sink: alsa_output.usb-Focusrite.analog-stereo
\tProperties:
\t\tdevice.class = \"monitor\"
Source #4
\tState: RUNNING
\tName: alsa_input.usb-Focusrite.analog-stereo
\tDescription: Focusrite Scarlett Analog Stereo
\tMute: yes
\tVolume: mono: 65536 / 100% / 0 dB
\tActive Port: analog-input-mic
\tProperties:
\t\tdevice.bus = \"usb\"
\t\tdevice.class = \"sound\"
";

    #[test]
    fn parse_pactl_sinks_and_sources() {
        let sinks = parse_pactl_devices(SINK_SAMPLE, "sink");
        assert_eq!(sinks.len(), 1);
        let s = &sinks[0];
        assert_eq!(s.index, 0);
        assert_eq!(s.object_id, 42);
        assert_eq!(s.name, "alsa_output.usb-Focusrite.analog-stereo");
        assert_eq!(s.description, "Focusrite Scarlett Analog Stereo");
        assert_eq!(s.volume_pct, 50);
        assert!(!s.mute);
        assert_eq!(s.bus, "usb");
        assert_eq!(s.device_class, "sound");
        assert_eq!(s.active_port, "analog-output-headphones");
        assert_eq!(s.ports.len(), 2);
        assert_eq!(s.ports[0].name, "analog-output-speaker");
        assert_eq!(s.ports[0].availability, "unknown");
        assert_eq!(s.ports[1].availability, "unavailable");
        assert_eq!(audio_bus_label(s), "USB 外设");
        assert_eq!(audio_active_port_desc(s), "Headphones");
        assert_eq!(audio_device_icon(s, "sink"), "audio-headphones-symbolic");

        let sources = parse_pactl_devices(SOURCE_SAMPLE, "source");
        assert_eq!(sources.len(), 1, "monitor sources must be filtered out");
        let src = &sources[0];
        assert_eq!(src.index, 4);
        assert_eq!(src.volume_pct, 100);
        assert!(src.mute);
        assert_eq!(audio_device_icon(src, "source"), "audio-input-microphone-symbolic");
    }

    #[test]
    fn parse_pactl_volume_averages_and_clamps() {
        let text = "\
Sink #2
\tName: hdmi-output
\tDescription: HDMI Output
\tVolume: front-left: 65536 / 150% / 6 dB, front-right: 98304 / 200% / 9 dB
\tPorts:
";
        let devs = parse_pactl_devices(text, "sink");
        assert_eq!(devs.len(), 1);
        assert_eq!(devs[0].volume_pct, 150);
        assert_eq!(devs[0].description, "HDMI Output");
        assert_eq!(audio_bus_label(&devs[0]), "HDMI / DP");
    }

    #[test]
    fn test_tone_wav_is_valid_48khz_stereo_pcm() {
        let wav = generate_test_tone_wav("both");
        assert_eq!(&wav[0..4], b"RIFF");
        assert_eq!(&wav[8..12], b"WAVE");
        assert_eq!(&wav[12..16], b"fmt ");
        let channels = u16::from_le_bytes([wav[22], wav[23]]);
        let rate = u32::from_le_bytes([wav[24], wav[25], wav[26], wav[27]]);
        let bits = u16::from_le_bytes([wav[34], wav[35]]);
        let data_len = u32::from_le_bytes([wav[40], wav[41], wav[42], wav[43]]) as usize;
        assert_eq!(channels, 2);
        assert_eq!(rate, 48_000);
        assert_eq!(bits, 16);
        let expected_frames = (48_000.0f64 * 0.18) as usize + (48_000.0f64 * 0.24) as usize;
        assert_eq!(data_len, expected_frames * 4);
        assert_eq!(wav.len(), 44 + data_len);
        let riff_size = u32::from_le_bytes([wav[4], wav[5], wav[6], wav[7]]) as usize;
        assert_eq!(riff_size, 36 + data_len);

        let left_only = generate_test_tone_wav("left");
        let right_only = generate_test_tone_wav("right");
        assert_eq!(left_only.len(), wav.len());
        // Check a loud sample in the middle of the second note is non-zero on
        // the active channel and silent on the muted channel.
        let probe = 44 + 10_640 * 4;
        let ll = i16::from_le_bytes([left_only[probe], left_only[probe + 1]]);
        let lr = i16::from_le_bytes([left_only[probe + 2], left_only[probe + 3]]);
        let rl = i16::from_le_bytes([right_only[probe], right_only[probe + 1]]);
        let rr = i16::from_le_bytes([right_only[probe + 2], right_only[probe + 3]]);
        assert_ne!(ll, 0);
        assert_eq!(lr, 0);
        assert_eq!(rl, 0);
        assert_ne!(rr, 0);
    }

    #[test]
    fn temp_wav_is_unlinked_on_drop() {
        let tmp = write_temp_wav(b"abc").expect("temp wav");
        let path = tmp.path.clone();
        assert!(path.is_file());
        drop(tmp);
        assert!(!path.exists());
    }
}
