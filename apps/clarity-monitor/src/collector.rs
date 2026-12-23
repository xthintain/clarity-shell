//! Linux /proc + /sys/class/hwmon + DRM/NVML collector.
//!
//! `SystemCollector` and its `GpuMonitor` are created, sampled and closed
//! exclusively on the dedicated gatherer thread.

use std::collections::{HashMap, HashSet};
use std::ffi::CStr;
use std::fs::{self, File, OpenOptions};
use std::io::Read;
use std::os::unix::fs::{MetadataExt, OpenOptionsExt};
use std::path::{Path, PathBuf};
use std::sync::OnceLock;
use std::time::Instant;

use crate::nvml::{GpuMonitor, GpuSample};

fn monotonic_base() -> &'static Instant {
    static BASE: OnceLock<Instant> = OnceLock::new();
    BASE.get_or_init(Instant::now)
}

pub fn monotonic_now() -> f64 {
    monotonic_base().elapsed().as_secs_f64()
}

pub fn cpu_count() -> usize {
    static CPU_COUNT: OnceLock<usize> = OnceLock::new();
    *CPU_COUNT.get_or_init(|| {
        let online = unsafe { libc::sysconf(libc::_SC_NPROCESSORS_ONLN) };
        if online > 0 {
            online as usize
        } else {
            std::thread::available_parallelism()
                .map(|n| n.get())
                .unwrap_or(1)
        }
    })
}

pub fn clk_tck() -> f64 {
    static CLK: OnceLock<f64> = OnceLock::new();
    *CLK.get_or_init(|| {
        let v = unsafe { libc::sysconf(libc::_SC_CLK_TCK) };
        if v > 0 { v as f64 } else { 100.0 }
    })
}

pub fn page_size() -> u64 {
    static PAGE: OnceLock<u64> = OnceLock::new();
    *PAGE.get_or_init(|| {
        let v = unsafe { libc::sysconf(libc::_SC_PAGESIZE) };
        if v > 0 { v as u64 } else { 4096 }
    })
}

pub fn my_uid() -> u32 {
    static UID: OnceLock<u32> = OnceLock::new();
    *UID.get_or_init(|| unsafe { libc::geteuid() as u32 })
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum MonitorTab {
    Procs,
    Perf,
    Services,
}

impl MonitorTab {
    pub fn as_str(self) -> &'static str {
        match self {
            MonitorTab::Procs => "procs",
            MonitorTab::Perf => "perf",
            MonitorTab::Services => "services",
        }
    }
}

#[derive(Debug, Clone, Default)]
pub struct ProcInfo {
    pub pid: i32,
    pub ppid: i32,
    pub name: String,
    pub user: String,
    pub uid: u32,
    pub state: String,
    pub cpu_pct: f64,
    pub rss_bytes: u64,
    pub shared_bytes: u64,
    pub priv_bytes: u64,
    pub threads: i64,
    pub nice: i64,
    pub cmdline: String,
    pub role: String,
    pub starttime: Vec<u8>,
}

#[derive(Debug, Clone, Default)]
pub struct MemInfo {
    pub total: f64,
    pub used: f64,
    pub avail: f64,
    pub cached: f64,
    pub shmem: f64,
    pub pct: f64,
    pub swap_total: f64,
    pub swap_used: f64,
    #[allow(dead_code)]
    pub swap_pct: f64,
}

#[derive(Debug, Clone)]
pub struct Snapshot {
    pub cpu_pct: f64,
    pub core_pcts: Vec<f64>,
    pub cpu_temp: Option<f64>,
    pub fans: Vec<i64>,
    pub load: String,
    pub uptime: f64,
    pub mem: MemInfo,
    pub gpu: GpuSample,
    pub gpu_name: String,
    pub cpu_model: String,
    pub net_rx: f64,
    pub net_tx: f64,
    pub disk_rd: f64,
    pub disk_wr: f64,
    pub procs: Option<Vec<ProcInfo>>,
    pub proc_count: usize,
    pub thread_count: i64,
}

/// Kernel threads expose an empty `/proc/<pid>/cmdline`; use the bracketed
/// `comm` form for display and caching so the first sample matches later ones.
fn effective_cmdline(comm: &str, cmd: &str) -> String {
    if cmd.is_empty() {
        format!("[{comm}]")
    } else {
        cmd.to_string()
    }
}

/// Derive a concise human-readable role tag for multi-process children.
pub fn infer_proc_role(comm: &str, cmdline: &str) -> String {
    if cmdline.is_empty() {
        return String::new();
    }
    let low = cmdline.to_lowercase();
    if low.contains("--type=gpu-process") {
        return "GPU".to_string();
    }
    if low.contains("--type=renderer") {
        if low.contains("--extension-process") {
            return "扩展".to_string();
        }
        return "渲染器".to_string();
    }
    if low.contains("--type=utility") {
        if low.contains("network.mojom.networkservice") {
            return "网络服务".to_string();
        }
        if low.contains("audio.mojom.audioservice") {
            return "音频服务".to_string();
        }
        if low.contains("storage.mojom.storageservice") {
            return "存储服务".to_string();
        }
        return "工具服务".to_string();
    }
    if low.contains("--type=zygote") {
        return "Zygote".to_string();
    }
    if low.contains("--type=broker") {
        return "Broker".to_string();
    }
    if low.contains("--type=crashpad-handler") || low.contains("chrome_crashpad") {
        return "崩溃报告".to_string();
    }
    if low.contains("--type=ppapi") {
        return "插件".to_string();
    }
    if comm == "WebKitWebProces" || low.contains("webkitwebprocess") {
        return "WebKit 渲染".to_string();
    }
    if comm == "WebKitNetworkPr" || low.contains("webkitnetworkprocess") {
        return "WebKit 网络".to_string();
    }
    if comm == "java" {
        if low.contains("org.jetbrains.kotlin") {
            return "Kotlin 编译器".to_string();
        }
        if low.contains("org.gradle.launcher.daemon") {
            return "Gradle 守护".to_string();
        }
        if low.contains("gradleworker") {
            return "Gradle Worker".to_string();
        }
    }
    if comm == "MainThread" && low.contains("node") {
        if low.contains("mcp") {
            return "Node MCP".to_string();
        }
        return "Node".to_string();
    }
    if low.contains("clarity-monitor") {
        return "任务管理器".to_string();
    }
    if low.contains("clarity-files") {
        return "文件管理器".to_string();
    }
    if low.contains("clarity-network") {
        return "网络管理".to_string();
    }
    if low.contains("clarity-term") {
        return "终端".to_string();
    }
    String::new()
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ParsedProcStat {
    pub comm: String,
    pub state: String,
    pub ppid: i32,
    pub ticks: i64,
    pub nice: i64,
    pub threads: i64,
    pub starttime: Vec<u8>,
    pub rss_pages: i64,
}

fn field_int(field: &[u8]) -> Option<i64> {
    std::str::from_utf8(field).ok()?.parse::<i64>().ok()
}

/// Parse the first 512 bytes of `/proc/<pid>/stat`.
pub fn parse_proc_stat(raw: &[u8]) -> Option<ParsedProcStat> {
    let rparen = raw.iter().rposition(|b| *b == b')')?;
    let lparen = raw.iter().position(|b| *b == b'(')?;
    if lparen >= rparen {
        return None;
    }
    let comm = String::from_utf8_lossy(&raw[lparen + 1..rparen]).into_owned();
    let tail_start = rparen + 2;
    let tail: &[u8] = if tail_start <= raw.len() {
        &raw[tail_start..]
    } else {
        &[]
    };
    let fields: Vec<&[u8]> = tail
        .split(|b| b.is_ascii_whitespace())
        .filter(|s| !s.is_empty())
        .collect();
    if fields.len() < 22 {
        return None;
    }
    let state = String::from_utf8_lossy(fields[0]).into_owned();
    let ppid = field_int(fields[1])? as i32;
    let ticks = field_int(fields[11])?.checked_add(field_int(fields[12])?)?;
    let nice = field_int(fields[16])?;
    let threads = field_int(fields[17])?;
    let starttime = fields[19].to_vec();
    let rss_pages = field_int(fields[21])?;
    Some(ParsedProcStat {
        comm,
        state,
        ppid,
        ticks,
        nice,
        threads,
        starttime,
        rss_pages,
    })
}

fn open_and_read(path: &Path, bufsize: usize) -> std::io::Result<Vec<u8>> {
    let mut file = File::open(path)?;
    let mut buf = vec![0u8; bufsize];
    let n = file.read(&mut buf)?;
    buf.truncate(n);
    Ok(buf)
}

/// Read the live `starttime` field from `/proc/<pid>/stat`.
pub fn read_proc_starttime(pid: i32) -> Option<Vec<u8>> {
    let raw = open_and_read(Path::new(&format!("/proc/{pid}/stat")), 512).ok()?;
    parse_proc_stat(&raw).map(|p| p.starttime)
}

/// Return `true` iff `expected` is non-empty and matches the live `starttime`
/// of `pid` in `/proc/<pid>/stat`.
pub fn proc_starttime_matches(pid: i32, expected: &[u8]) -> bool {
    if expected.is_empty() {
        return false;
    }
    read_proc_starttime(pid).as_deref() == Some(expected)
}

fn read_cmdline_raw(path: &Path, bufsize: usize) -> std::io::Result<Vec<u8>> {
    let mut file = OpenOptions::new()
        .read(true)
        .custom_flags(libc::O_NONBLOCK)
        .open(path)?;
    let mut buf = vec![0u8; bufsize];
    let n = file.read(&mut buf)?;
    buf.truncate(n);
    Ok(buf)
}

pub fn parse_meminfo(text: &str) -> MemInfo {
    let mut info: HashMap<String, u64> = HashMap::new();
    for line in text.lines() {
        let parts: Vec<&str> = line.split_whitespace().collect();
        if parts.len() >= 2 {
            let raw = parts[0];
            let k = raw.strip_suffix(':').unwrap_or(raw);
            if matches!(
                k,
                "MemTotal"
                    | "MemFree"
                    | "MemAvailable"
                    | "Buffers"
                    | "Cached"
                    | "Shmem"
                    | "SReclaimable"
                    | "SwapTotal"
                    | "SwapFree"
            ) {
                if let Ok(v) = parts[1].parse::<u64>() {
                    info.insert(k.to_string(), v.saturating_mul(1024));
                } else {
                    break;
                }
            }
        }
    }
    let total = *info.get("MemTotal").unwrap_or(&1);
    let avail = *info
        .get("MemAvailable")
        .or_else(|| info.get("MemFree"))
        .unwrap_or(&0);
    let used = total.saturating_sub(avail);
    let cached = info.get("Cached").copied().unwrap_or(0)
        + info.get("Buffers").copied().unwrap_or(0)
        + info.get("SReclaimable").copied().unwrap_or(0);
    let shmem = info.get("Shmem").copied().unwrap_or(0);
    let swap_total = info.get("SwapTotal").copied().unwrap_or(0);
    let swap_free = info.get("SwapFree").copied().unwrap_or(0);
    let swap_used = swap_total.saturating_sub(swap_free);
    MemInfo {
        total: total as f64,
        used: used as f64,
        avail: avail as f64,
        cached: cached as f64,
        shmem: shmem as f64,
        pct: 100.0 * used as f64 / total.max(1) as f64,
        swap_total: swap_total as f64,
        swap_used: swap_used as f64,
        swap_pct: if swap_total > 0 {
            100.0 * swap_used as f64 / swap_total as f64
        } else {
            0.0
        },
    }
}

pub fn parse_net_dev(text: &str) -> (u64, u64) {
    let mut rx = 0u64;
    let mut tx = 0u64;
    for line in text.lines().skip(2) {
        let Some((iface_raw, rest)) = line.split_once(':') else {
            continue;
        };
        let iface = iface_raw.trim();
        if iface == "lo"
            || iface.starts_with("docker")
            || iface.starts_with("br-")
            || iface.starts_with("veth")
            || iface.starts_with("virbr")
        {
            continue;
        }
        let cols: Vec<&str> = rest.split_whitespace().collect();
        if cols.len() >= 9 {
            let Ok(r) = cols[0].parse::<u64>() else {
                break;
            };
            let Ok(t) = cols[8].parse::<u64>() else {
                break;
            };
            rx += r;
            tx += t;
        }
    }
    (rx, tx)
}

pub fn parse_diskstats(text: &str) -> (u64, u64) {
    let mut rd_sec = 0u64;
    let mut wr_sec = 0u64;
    for line in text.lines() {
        let cols: Vec<&str> = line.split_whitespace().collect();
        if cols.len() < 14 {
            continue;
        }
        let dev = cols[2];
        if dev.starts_with("loop")
            || dev.starts_with("ram")
            || dev.starts_with("zram")
            || dev.starts_with("dm-")
        {
            continue;
        }
        if dev.starts_with("nvme") && dev.contains('p') {
            continue;
        }
        if (dev.starts_with("sd") || dev.starts_with("hd") || dev.starts_with("vd"))
            && dev
                .as_bytes()
                .last()
                .map(|b| b.is_ascii_digit())
                .unwrap_or(false)
        {
            continue;
        }
        let Ok(rd) = cols[5].parse::<u64>() else {
            break;
        };
        let Ok(wr) = cols[9].parse::<u64>() else {
            break;
        };
        rd_sec += rd;
        wr_sec += wr;
    }
    (rd_sec, wr_sec)
}

#[derive(Debug, Clone)]
struct ProcMeta {
    uid: u32,
    user: String,
    cmdline: String,
    role: String,
}

pub struct SystemCollector {
    pub cpu_model: String,
    pub gpu: GpuMonitor,
    uid_cache: HashMap<u32, String>,
    proc_meta_cache: HashMap<(i32, Vec<u8>), ProcMeta>,
    prev_cpu_total: Option<(i64, i64)>,
    prev_cores: HashMap<usize, (i64, i64)>,
    prev_proc_ticks: HashMap<(i32, Vec<u8>), i64>,
    prev_sys_time: f64,
    prev_proc_time: f64,
    prev_net: Option<(u64, u64)>,
    prev_disk: Option<(u64, u64)>,
    last_proc_count: usize,
    last_thread_count: i64,
    cpu_temp_path: Option<PathBuf>,
    fan_paths: Vec<PathBuf>,
}

impl SystemCollector {
    pub fn new() -> Self {
        let mut collector = Self {
            cpu_model: String::new(),
            gpu: GpuMonitor::new(),
            uid_cache: HashMap::new(),
            proc_meta_cache: HashMap::new(),
            prev_cpu_total: None,
            prev_cores: HashMap::new(),
            prev_proc_ticks: HashMap::new(),
            prev_sys_time: 0.0,
            prev_proc_time: 0.0,
            prev_net: None,
            prev_disk: None,
            last_proc_count: 0,
            last_thread_count: 0,
            cpu_temp_path: None,
            fan_paths: Vec::new(),
        };
        collector.cpu_model = collector.read_cpu_model();
        collector.discover_hwmon();
        collector
    }

    fn read_cpu_model(&self) -> String {
        if let Ok(text) = fs::read_to_string("/proc/cpuinfo") {
            for line in text.lines() {
                if line.starts_with("model name") {
                    let value = line.split_once(':').map(|x| x.1).unwrap_or("").trim();
                    return value.to_string();
                }
            }
        }
        format!("CPU ({} threads)", cpu_count())
    }

    fn sorted_hwmon_dirs() -> Vec<PathBuf> {
        let mut dirs = Vec::new();
        let Ok(entries) = fs::read_dir("/sys/class/hwmon") else {
            return dirs;
        };
        for entry in entries.flatten() {
            let name = entry.file_name();
            if name.to_string_lossy().starts_with("hwmon") {
                dirs.push(entry.path());
            }
        }
        dirs.sort();
        dirs
    }

    fn sorted_matching_files(dir: &Path, prefix: &str, suffix: &str) -> Vec<PathBuf> {
        let mut files = Vec::new();
        let Ok(entries) = fs::read_dir(dir) else {
            return files;
        };
        for entry in entries.flatten() {
            let name = entry.file_name();
            let name = name.to_string_lossy();
            if name.starts_with(prefix) && name.ends_with(suffix) {
                files.push(entry.path());
            }
        }
        files.sort();
        files
    }

    fn discover_hwmon(&mut self) {
        let preferred_cpu = ["k10temp", "coretemp", "zenpower", "cpu_thermal", "acpitz"];
        let mut cpu_candidates: Vec<(usize, PathBuf)> = Vec::new();
        for hdir in Self::sorted_hwmon_dirs() {
            let name = match fs::read_to_string(hdir.join("name")) {
                Ok(text) => text.trim().to_lowercase(),
                Err(_) => continue,
            };
            if let Some(idx) = preferred_cpu.iter().position(|n| *n == name) {
                let mut temps = Self::sorted_matching_files(&hdir, "temp", "_input");
                temps.sort();
                if let Some(first) = temps.into_iter().next() {
                    cpu_candidates.push((idx, first));
                }
            }
            let fans = Self::sorted_matching_files(&hdir, "fan", "_input");
            self.fan_paths.extend(fans);
        }
        if !cpu_candidates.is_empty() {
            cpu_candidates.sort_by_key(|x| x.0);
            self.cpu_temp_path = Some(cpu_candidates[0].1.clone());
        }
    }

    fn uid_name(&mut self, uid: u32) -> String {
        if let Some(name) = self.uid_cache.get(&uid) {
            return name.clone();
        }
        let mut pwd: libc::passwd = unsafe { std::mem::zeroed() };
        let mut buf = vec![0 as std::ffi::c_char; 1024];
        let mut result: *mut libc::passwd = std::ptr::null_mut();
        let rc = unsafe {
            libc::getpwuid_r(
                uid as libc::uid_t,
                &mut pwd,
                buf.as_mut_ptr(),
                buf.len(),
                &mut result,
            )
        };
        let name = if rc == 0 && !result.is_null() && !pwd.pw_name.is_null() {
            unsafe { CStr::from_ptr(pwd.pw_name) }
                .to_string_lossy()
                .into_owned()
        } else {
            uid.to_string()
        };
        self.uid_cache.insert(uid, name.clone());
        name
    }

    fn read_cpu(&mut self, include_cores: bool) -> (f64, Vec<f64>) {
        let mut total_pct = 0.0f64;
        let mut cores: Vec<f64> = Vec::new();
        let text = match fs::read_to_string("/proc/stat") {
            Ok(t) => t,
            Err(_) => return (0.0, vec![0.0; cpu_count()]),
        };
        for line in text.lines() {
            if !line.starts_with("cpu") {
                break;
            }
            let parts: Vec<&str> = line.split_whitespace().collect();
            if parts.is_empty() {
                break;
            }
            let tag = parts[0];
            let mut nums: [i64; 8] = [0; 8];
            let mut parse_failed = false;
            for (i, token) in parts.iter().skip(1).take(8).enumerate() {
                match token.parse::<i64>() {
                    Ok(v) => nums[i] = v,
                    Err(_) => {
                        parse_failed = true;
                        break;
                    }
                }
            }
            if parse_failed {
                return (0.0, vec![0.0; cpu_count()]);
            }
            let idle = nums[3] + nums[4];
            let total: i64 = nums.iter().sum();
            if tag == "cpu" {
                if let Some(prev) = self.prev_cpu_total {
                    let dt = total - prev.0;
                    let di = idle - prev.1;
                    if dt > 0 {
                        total_pct = (100.0 * (dt - di) as f64 / dt as f64).clamp(0.0, 100.0);
                    }
                }
                self.prev_cpu_total = Some((total, idle));
                if !include_cores {
                    break;
                }
            } else if tag.len() > 3 && tag.as_bytes()[3..].iter().all(|b| b.is_ascii_digit()) {
                let Ok(cid) = tag[3..].parse::<usize>() else {
                    continue;
                };
                let mut pct = 0.0f64;
                if let Some(prev) = self.prev_cores.get(&cid).copied() {
                    let dt = total - prev.0;
                    let di = idle - prev.1;
                    if dt > 0 {
                        pct = (100.0 * (dt - di) as f64 / dt as f64).clamp(0.0, 100.0);
                    }
                }
                self.prev_cores.insert(cid, (total, idle));
                cores.push(pct);
            }
        }
        (total_pct, cores)
    }

    fn read_mem(&self) -> MemInfo {
        match fs::read_to_string("/proc/meminfo") {
            Ok(text) => parse_meminfo(&text),
            Err(_) => parse_meminfo(""),
        }
    }

    fn read_net(&mut self, dt: f64) -> (f64, f64) {
        let (rx, tx) = match fs::read_to_string("/proc/net/dev") {
            Ok(text) => parse_net_dev(&text),
            Err(_) => (0, 0),
        };
        let mut rx_rate = 0.0f64;
        let mut tx_rate = 0.0f64;
        if let Some(prev) = self.prev_net {
            if dt > 0.05 {
                rx_rate = ((rx as f64 - prev.0 as f64) / dt).max(0.0);
                tx_rate = ((tx as f64 - prev.1 as f64) / dt).max(0.0);
            }
        }
        self.prev_net = Some((rx, tx));
        (rx_rate, tx_rate)
    }

    fn read_disk(&mut self, dt: f64) -> (f64, f64) {
        let (rd_sec, wr_sec) = match fs::read_to_string("/proc/diskstats") {
            Ok(text) => parse_diskstats(&text),
            Err(_) => (0, 0),
        };
        let mut rd_rate = 0.0f64;
        let mut wr_rate = 0.0f64;
        if let Some(prev) = self.prev_disk {
            if dt > 0.05 {
                rd_rate = ((rd_sec as f64 - prev.0 as f64) * 512.0 / dt).max(0.0);
                wr_rate = ((wr_sec as f64 - prev.1 as f64) * 512.0 / dt).max(0.0);
            }
        }
        self.prev_disk = Some((rd_sec, wr_sec));
        (rd_rate, wr_rate)
    }

    fn read_sensors(&self) -> (Option<f64>, Vec<i64>) {
        let mut cpu_temp = None;
        if let Some(path) = &self.cpu_temp_path {
            if let Ok(text) = fs::read_to_string(path) {
                if let Ok(v) = text.trim().parse::<f64>() {
                    cpu_temp = Some(v / 1000.0);
                }
            }
        }
        let mut fans = Vec::new();
        for path in &self.fan_paths {
            if let Ok(text) = fs::read_to_string(path) {
                if let Ok(rpm) = text.trim().parse::<i64>() {
                    if rpm >= 0 {
                        fans.push(rpm);
                    }
                }
            }
        }
        (cpu_temp, fans)
    }

    fn read_load_uptime(&self) -> (String, f64) {
        let mut load_str = "0.00 0.00 0.00".to_string();
        let mut uptime = 0.0f64;
        if let Ok(text) = fs::read_to_string("/proc/loadavg") {
            let parts: Vec<&str> = text.split_whitespace().take(3).collect();
            load_str = parts.join(" ");
        }
        if let Ok(text) = fs::read_to_string("/proc/uptime") {
            if let Some(first) = text.split_whitespace().next() {
                if let Ok(v) = first.parse::<f64>() {
                    uptime = v;
                }
            }
        }
        (load_str, uptime)
    }

    fn read_processes(&mut self, need_shared: bool) -> (Vec<ProcInfo>, i64) {
        let now = monotonic_now();
        let dt = if self.prev_proc_time > 0.0 {
            now - self.prev_proc_time
        } else {
            0.0
        };
        self.prev_proc_time = now;

        let mut procs: Vec<ProcInfo> = Vec::new();
        let mut new_ticks: HashMap<(i32, Vec<u8>), i64> = HashMap::new();
        let mut seen_keys: HashSet<(i32, Vec<u8>)> = HashSet::new();
        let mut total_threads: i64 = 0;
        let page_sz = page_size();
        let clk = clk_tck();
        let max_cpu = 100.0 * cpu_count() as f64;

        let entries = match fs::read_dir("/proc") {
            Ok(e) => e,
            Err(_) => return (Vec::new(), 0),
        };
        for entry in entries.flatten() {
            let name_os = entry.file_name();
            let name_str = name_os.to_string_lossy();
            if name_str.is_empty() || !name_str.bytes().all(|b| b.is_ascii_digit()) {
                continue;
            }
            let Ok(pid) = name_str.parse::<i32>() else {
                continue;
            };
            let base = format!("/proc/{pid}");
            let raw = match open_and_read(Path::new(&format!("{base}/stat")), 512) {
                Ok(r) => r,
                Err(_) => continue,
            };
            let Some(parsed) = parse_proc_stat(&raw) else {
                continue;
            };
            let starttime = parsed.starttime;
            let key = (pid, starttime.clone());
            seen_keys.insert(key.clone());
            let state = parsed.state;
            let ppid = parsed.ppid;
            let ticks = parsed.ticks;
            let nice = parsed.nice;
            let threads = parsed.threads;
            let rss_bytes = (parsed.rss_pages.max(0) as u64).saturating_mul(page_sz);
            new_ticks.insert(key.clone(), ticks);
            total_threads += if threads > 0 { threads } else { 1 };

            let mut cpu_pct = 0.0f64;
            if dt > 0.05 {
                if let Some(old_t) = self.prev_proc_ticks.get(&key).copied() {
                    if ticks > old_t {
                        cpu_pct =
                            (((ticks - old_t) as f64 / clk) / dt * 100.0).min(max_cpu);
                    }
                }
            }

            let comm = parsed.comm;
            let cached = self.proc_meta_cache.get(&key).cloned();
            let (uid, user, cmdline, role);
            if let Some(meta) = cached {
                uid = meta.uid;
                user = meta.user;
                cmdline = meta.cmdline;
                role = meta.role;
            } else {
                let md = match fs::metadata(&base) {
                    Ok(m) => m,
                    Err(_) => continue,
                };
                uid = md.uid();
                user = self.uid_name(uid);
                if state == "D" {
                    cmdline = format!("[{comm}]");
                    role = String::new();
                } else {
                    let raw_cmd = match read_cmdline_raw(Path::new(&format!("{base}/cmdline")), 2048)
                    {
                        Ok(v) => v,
                        Err(_) => Vec::new(),
                    };
                    let spaced: Vec<u8> = raw_cmd
                        .iter()
                        .map(|b| if *b == 0 { b' ' } else { *b })
                        .collect();
                    let cmd = String::from_utf8_lossy(&spaced).trim().to_string();
                    let inferred = infer_proc_role(&comm, &cmd);
                    let cached_cmd = effective_cmdline(&comm, &cmd);
                    self.proc_meta_cache.insert(
                        key.clone(),
                        ProcMeta {
                            uid,
                            user: user.clone(),
                            cmdline: cached_cmd.clone(),
                            role: inferred.clone(),
                        },
                    );
                    cmdline = cached_cmd;
                    role = inferred;
                }
            }

            procs.push(ProcInfo {
                pid,
                ppid,
                name: comm,
                user,
                uid,
                state,
                cpu_pct,
                rss_bytes,
                shared_bytes: 0,
                priv_bytes: rss_bytes,
                threads,
                nice,
                cmdline,
                role,
                starttime,
            });
        }

        // In tree mode read /proc/<pid>/statm only for processes belonging to
        // a multi-process subtree; standalone processes keep priv == rss.
        if need_shared && !procs.is_empty() {
            let mut by_idx: HashMap<i32, usize> = HashMap::with_capacity(procs.len());
            for (idx, p) in procs.iter().enumerate() {
                by_idx.insert(p.pid, idx);
            }
            let mut transparent: HashSet<i32> = HashSet::new();
            transparent.insert(0);
            transparent.insert(1);
            for p in &procs {
                if p.name == "systemd" && (p.pid == 1 || p.cmdline.contains("--user")) {
                    transparent.insert(p.pid);
                } else if matches!(
                    p.name.as_str(),
                    "login"
                        | "start-hyprland"
                        | "gdm-wayland-ses"
                        | "sddm-helper"
                        | "sshd-session"
                ) {
                    transparent.insert(p.pid);
                }
            }
            let mut grouped: HashSet<i32> = HashSet::new();
            for p in &procs {
                let par = p.ppid;
                if by_idx.contains_key(&par)
                    && par != p.pid
                    && !transparent.contains(&par)
                    && !transparent.contains(&p.pid)
                {
                    grouped.insert(p.pid);
                    grouped.insert(par);
                }
            }
            for pid in grouped {
                let Some(&idx) = by_idx.get(&pid) else {
                    continue;
                };
                let p = &mut procs[idx];
                if p.rss_bytes == 0 {
                    continue;
                }
                if let Ok(raw) = open_and_read(Path::new(&format!("/proc/{pid}/statm")), 128) {
                    let mparts: Vec<&[u8]> = raw
                        .split(|b| b.is_ascii_whitespace())
                        .filter(|s| !s.is_empty())
                        .collect();
                    if mparts.len() >= 3 {
                        if let Some(sh_pages) = field_int(mparts[2]) {
                            let sh = p
                                .rss_bytes
                                .min((sh_pages.max(0) as u64).saturating_mul(page_sz));
                            p.shared_bytes = sh;
                            p.priv_bytes = p.rss_bytes.saturating_sub(sh);
                        }
                    }
                }
            }
        }

        if self.proc_meta_cache.len() > seen_keys.len() {
            let seen = &seen_keys;
            self.proc_meta_cache.retain(|k, _| seen.contains(k));
        }

        self.prev_proc_ticks = new_ticks;
        self.last_proc_count = procs.len();
        self.last_thread_count = total_threads;
        (procs, total_threads)
    }

    pub fn sample(
        &mut self,
        include_procs: bool,
        include_perf: bool,
        need_shared: bool,
    ) -> Snapshot {
        let now = monotonic_now();
        let dt = if self.prev_sys_time > 0.0 {
            now - self.prev_sys_time
        } else {
            0.0
        };
        self.prev_sys_time = now;

        let (cpu_pct, core_pcts) = self.read_cpu(include_perf);
        let mem = self.read_mem();
        let (net_rx, net_tx) = self.read_net(dt);
        let (disk_rd, disk_wr) = if include_perf {
            self.read_disk(dt)
        } else {
            (0.0, 0.0)
        };
        let (cpu_temp, fans) = self.read_sensors();
        let (load, uptime) = self.read_load_uptime();
        let gpu = self.gpu.sample(include_perf);
        let gpu_name = self.gpu.name.clone();

        let (procs, proc_count, thread_count) = if include_procs {
            let (ps, total_threads) = self.read_processes(need_shared);
            let count = ps.len();
            (Some(ps), count, total_threads)
        } else {
            (None, self.last_proc_count, self.last_thread_count)
        };

        Snapshot {
            cpu_pct,
            core_pcts,
            cpu_temp,
            fans,
            load,
            uptime,
            mem,
            gpu,
            gpu_name,
            cpu_model: self.cpu_model.clone(),
            net_rx,
            net_tx,
            disk_rd,
            disk_wr,
            procs,
            proc_count,
            thread_count,
        }
    }

    pub fn close(&mut self) {
        self.gpu.close();
    }
}

impl Default for SystemCollector {
    fn default() -> Self {
        Self::new()
    }
}

impl Drop for SystemCollector {
    fn drop(&mut self) {
        self.gpu.close();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn infer_proc_role_matches_legacy_branches() {
        assert_eq!(infer_proc_role("chrome", ""), "");
        assert_eq!(
            infer_proc_role("chrome", "/usr/bin/chrome --type=gpu-process"),
            "GPU"
        );
        assert_eq!(
            infer_proc_role("chrome", "chrome --type=renderer --extension-process"),
            "扩展"
        );
        assert_eq!(
            infer_proc_role("chrome", "chrome --type=renderer"),
            "渲染器"
        );
        assert_eq!(
            infer_proc_role(
                "chrome",
                "chrome --type=utility --utility-sub-type=network.mojom.NetworkService"
            ),
            "网络服务"
        );
        assert_eq!(
            infer_proc_role(
                "chrome",
                "chrome --type=utility --utility-sub-type=audio.mojom.AudioService"
            ),
            "音频服务"
        );
        assert_eq!(
            infer_proc_role(
                "chrome",
                "chrome --type=utility --utility-sub-type=storage.mojom.StorageService"
            ),
            "存储服务"
        );
        assert_eq!(
            infer_proc_role("chrome", "chrome --type=utility"),
            "工具服务"
        );
        assert_eq!(infer_proc_role("chrome", "x --type=zygote"), "Zygote");
        assert_eq!(infer_proc_role("chrome", "x --type=broker"), "Broker");
        assert_eq!(
            infer_proc_role("chrome", "x --type=crashpad-handler"),
            "崩溃报告"
        );
        assert_eq!(
            infer_proc_role("chrome", "x chrome_crashpad_handler"),
            "崩溃报告"
        );
        assert_eq!(infer_proc_role("chrome", "x --type=ppapi"), "插件");
        assert_eq!(
            infer_proc_role("WebKitWebProces", "/usr/lib/webkit"),
            "WebKit 渲染"
        );
        assert_eq!(
            infer_proc_role("other", "/usr/lib/WebKitWebProcess"),
            "WebKit 渲染"
        );
        assert_eq!(
            infer_proc_role("WebKitNetworkPr", "/usr/lib/webkit"),
            "WebKit 网络"
        );
        assert_eq!(
            infer_proc_role("other", "foo webkitnetworkprocess bar"),
            "WebKit 网络"
        );
        assert_eq!(
            infer_proc_role("java", "java -cp x org.jetbrains.kotlin.cli.Main"),
            "Kotlin 编译器"
        );
        assert_eq!(
            infer_proc_role("java", "java org.gradle.launcher.daemon.bootstrap"),
            "Gradle 守护"
        );
        assert_eq!(
            infer_proc_role("java", "java org.gradle.gradleworker.Main"),
            "Gradle Worker"
        );
        assert_eq!(
            infer_proc_role("MainThread", "node /usr/bin/foo --mcp"),
            "Node MCP"
        );
        assert_eq!(infer_proc_role("MainThread", "node server.js"), "Node");
        assert_eq!(
            infer_proc_role("MainThread", "python server.py"),
            ""
        );
        assert_eq!(
            infer_proc_role("x", "/usr/bin/clarity-monitor"),
            "任务管理器"
        );
        assert_eq!(infer_proc_role("x", "/usr/bin/clarity-files"), "文件管理器");
        assert_eq!(
            infer_proc_role("x", "/usr/bin/clarity-network"),
            "网络管理"
        );
        assert_eq!(infer_proc_role("x", "/usr/bin/clarity-term"), "终端");
        assert_eq!(
            infer_proc_role("x", "/usr/bin/chrome --type=renderer --type=zygote"),
            "渲染器"
        );
    }

    #[test]
    fn read_proc_starttime_matches_self_and_rejects_mismatch() {
        let pid = std::process::id() as i32;
        let self_stat = open_and_read(Path::new("/proc/self/stat"), 512)
            .expect("read /proc/self/stat");
        let parsed = parse_proc_stat(&self_stat).expect("parse /proc/self/stat");
        let live = read_proc_starttime(pid).expect("read_proc_starttime(self)");
        assert!(!live.is_empty());
        assert_eq!(live, parsed.starttime);
        assert!(proc_starttime_matches(pid, &live));
        assert!(!proc_starttime_matches(pid, b"0"));
        assert!(!proc_starttime_matches(pid, b""));
        assert_eq!(read_proc_starttime(-1), None);
    }

    #[test]
    fn parse_proc_stat_handles_comm_spaces_and_parens() {
        // fields after ") ": state ppid ... utime(11) stime(12) ... nice(16)
        // threads(17) ... starttime(19) ... rss(21)
        let raw = b"4242 (my (weird) proc) S 100 100 100 0 -1 4194304 10 0 0 0 12 8 0 0 20 0 5 0 987654 12345 678";

        // Build a canonical stat line with exactly 22+ fields for clarity.
        let canonical = b"4242 (chrome) S 1 4242 4242 0 -1 4194304 100 0 0 0 12 8 0 0 20 0 5 0 987654 123456 300 0 0";
        let p = parse_proc_stat(canonical).expect("canonical stat should parse");
        assert_eq!(p.comm, "chrome");
        assert_eq!(p.state, "S");
        assert_eq!(p.ppid, 1);
        assert_eq!(p.ticks, 20);
        assert_eq!(p.nice, 0);
        // priority is the field immediately before nice

        assert_eq!(p.threads, 5);
        assert_eq!(p.starttime, b"987654".to_vec());
        assert_eq!(p.rss_pages, 300);

        let spaced = b"7 (a ) b) R 2 7 7 0 -1 0 0 0 0 0 1 0 0 0 0 0 3 0 55 100 9 -1";
        let ps = parse_proc_stat(spaced).expect("comm with parens should parse");
        assert_eq!(ps.comm, "a ) b");
        assert_eq!(ps.state, "R");
        assert_eq!(ps.ppid, 2);
        assert_eq!(ps.ticks, 1);
        assert_eq!(ps.nice, 0);
        assert_eq!(ps.threads, 3);
        assert_eq!(ps.starttime, b"55".to_vec());
        assert_eq!(ps.rss_pages, 9);

        assert!(parse_proc_stat(b"garbage").is_none());
        assert!(parse_proc_stat(b"1 (x) S 1").is_none());
        assert!(parse_proc_stat(b"1 )x( S").is_none());
        // Malformed field after the 22-field gate.
        assert!(parse_proc_stat(b"1 (x) S bad 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0").is_none());
        let _ = raw;
    }

    #[test]
    fn parse_meminfo_computes_derived_values() {
        let text = "\
MemTotal:        8000000 kB
MemFree:         1000000 kB
MemAvailable:    3000000 kB
Buffers:          200000 kB
Cached:          1500000 kB
SwapCached:       999999 kB
Shmem:            100000 kB
SReclaimable:     300000 kB
SwapTotal:       2000000 kB
SwapFree:        1500000 kB
";
        let m = parse_meminfo(text);
        assert_eq!(m.total, 8_000_000.0 * 1024.0);
        assert_eq!(m.avail, 3_000_000.0 * 1024.0);
        assert_eq!(m.used, 5_000_000.0 * 1024.0);
        assert_eq!(m.cached, (1_500_000 + 200_000 + 300_000) as f64 * 1024.0);
        assert_eq!(m.shmem, 100_000.0 * 1024.0);
        assert!((m.pct - 62.5).abs() < 1e-6);
        assert_eq!(m.swap_total, 2_000_000.0 * 1024.0);
        assert_eq!(m.swap_used, 500_000.0 * 1024.0);
        assert!((m.swap_pct - 25.0).abs() < 1e-6);

        // MemAvailable missing falls back to MemFree.
        let fallback = parse_meminfo("MemTotal: 100 kB\nMemFree: 40 kB\n");
        assert_eq!(fallback.avail, 40.0 * 1024.0);
        assert_eq!(fallback.used, 60.0 * 1024.0);
        assert_eq!(fallback.swap_pct, 0.0);
        // Missing total defaults to 1 and missing swap pct is 0.
        let empty = parse_meminfo("");
        assert_eq!(empty.total, 1.0);
        assert_eq!(empty.used, 1.0);
        assert_eq!(empty.swap_pct, 0.0);
    }

    #[test]
    fn parse_meminfo_handles_non_colon_and_utf8_tokens() {
        let text = "\
中文 123 kB
中 456 kB
MemTotal: 8000000 kB
MemFree: 2000000 kB
MemAvailable 3000000 kB
";
        let m = parse_meminfo(text);
        assert_eq!(m.total, 8_000_000.0 * 1024.0);
        // A non-colon known key is accepted via strip_suffix fallback.
        assert_eq!(m.avail, 3_000_000.0 * 1024.0);
        assert_eq!(m.used, 5_000_000.0 * 1024.0);
    }

    #[test]
    fn kernel_thread_first_sample_uses_bracketed_comm() {
        assert_eq!(effective_cmdline("kworker/0:0", ""), "[kworker/0:0]");
        assert_eq!(effective_cmdline("kthreadd", ""), "[kthreadd]");
        assert_eq!(
            effective_cmdline("bash", "/usr/bin/bash -l"),
            "/usr/bin/bash -l"
        );
    }

    #[test]
    fn parse_net_dev_filters_virtual_interfaces() {
        let text = "\
Inter-|   Receive                                                |  Transmit
 face |bytes    packets errs drop fifo frame compressed multicast|bytes    packets errs drop fifo colls carrier compressed
    lo: 1000 10 0 0 0 0 0 0 2000 20 0 0 0 0 0 0
  eth0: 5000 5 0 0 0 0 0 0 7000 7 0 0 0 0 0 0
docker0: 9999 1 0 0 0 0 0 0 8888 1 0 0 0 0 0 0
  br-abc: 111 1 0 0 0 0 0 0 222 1 0 0 0 0 0 0
  veth1: 333 1 0 0 0 0 0 0 444 1 0 0 0 0 0 0
 virbr0: 555 1 0 0 0 0 0 0 666 1 0 0 0 0 0 0
 wlan0: 100 1 0 0 0 0 0 0 200 1 0 0 0 0 0 0
";
        assert_eq!(parse_net_dev(text), (5100, 7200));
    }

    #[test]
    fn parse_diskstats_filters_partitions_and_virtual_devices() {
        // cols: major minor name reads merges sectors ... writes merges sectors ...
        let mk = |name: &str, rd: u64, wr: u64| {
            format!(
                "8 0 {name} 1 0 {rd} 1 1 0 {wr} 1 0 3 0 4 0 0 0 0 0 0\n"
            )
        };
        let text = format!(
            "{}{}{}{}{}{}",
            mk("loop0", 100, 100),
            mk("ram0", 100, 100),
            mk("zram0", 100, 100),
            mk("dm-0", 100, 100),
            mk("nvme0n1", 10, 20),
            mk("nvme0n1p1", 100, 100),
        ) + &mk("sda", 30, 40)
            + &mk("sda1", 100, 100)
            + &mk("vda", 5, 6)
            + &mk("vda2", 100, 100)
            + &mk("hdb", 7, 8);
        assert_eq!(parse_diskstats(&text), (10 + 30 + 5 + 7, 20 + 40 + 6 + 8));
    }
}
