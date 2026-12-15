//! Zero-RSS DRM sysfs + lazy NVML C API (loads NVML only on the Performance tab).
//!
//! Every `GpuMonitor` method must be called from the dedicated gatherer thread;
//! `close()` calls `nvmlShutdown()` on that same thread before the join.

use std::ffi::{c_char, c_int, c_uint, c_ulonglong, c_void, CString, OsStr};
use std::fs;
use std::os::unix::ffi::OsStrExt;
use std::path::{Path, PathBuf};

use libloading::Library;

#[repr(C)]
struct NvmlUtilization {
    gpu: c_uint,
    memory: c_uint,
}

#[repr(C)]
struct NvmlMemory {
    total: c_ulonglong,
    free: c_ulonglong,
    used: c_ulonglong,
}

type NvmlInitV2 = unsafe extern "C" fn() -> c_int;
type NvmlShutdown = unsafe extern "C" fn() -> c_int;
type NvmlDeviceGetCountV2 = unsafe extern "C" fn(*mut c_uint) -> c_int;
type NvmlDeviceGetHandleByIndexV2 = unsafe extern "C" fn(c_uint, *mut *mut c_void) -> c_int;
type NvmlDeviceGetName = unsafe extern "C" fn(*mut c_void, *mut c_char, c_uint) -> c_int;
type NvmlDeviceGetUtilizationRates =
    unsafe extern "C" fn(*mut c_void, *mut NvmlUtilization) -> c_int;
type NvmlDeviceGetMemoryInfo = unsafe extern "C" fn(*mut c_void, *mut NvmlMemory) -> c_int;
type NvmlDeviceGetTemperature = unsafe extern "C" fn(*mut c_void, c_uint, *mut c_uint) -> c_int;
type NvmlDeviceGetPowerUsage = unsafe extern "C" fn(*mut c_void, *mut c_uint) -> c_int;

struct NvmlState {
    _lib: Library,
    shutdown: NvmlShutdown,
    handle: usize,
    get_util: Option<NvmlDeviceGetUtilizationRates>,
    get_mem: Option<NvmlDeviceGetMemoryInfo>,
    get_temp: Option<NvmlDeviceGetTemperature>,
    get_power: Option<NvmlDeviceGetPowerUsage>,
}

#[derive(Debug, Clone, Default)]
pub struct GpuSample {
    pub available: bool,
    pub lazy_nvml: bool,
    pub suspended: bool,
    pub name: String,
    pub util: f64,
    pub vram_used: u64,
    pub vram_total: u64,
    pub temp_c: f64,
    pub power_w: f64,
}

pub struct GpuMonitor {
    nvml: Option<NvmlState>,
    nvml_tried: bool,
    pub name: String,
    pub available: bool,
    pub has_nvml_candidate: bool,
    drm_busy_path: Option<PathBuf>,
    nvidia_rt_path: Option<PathBuf>,
}

impl GpuMonitor {
    pub fn new() -> Self {
        let mut gpu = Self {
            nvml: None,
            nvml_tried: false,
            name: String::new(),
            available: false,
            has_nvml_candidate: false,
            drm_busy_path: None,
            nvidia_rt_path: None,
        };
        gpu.init_drm();
        if !gpu.available {
            gpu.detect_nvidia_pci();
        }
        gpu
    }

    fn readable(path: &Path) -> bool {
        match CString::new(OsStr::as_bytes(path.as_os_str())) {
            Ok(cpath) => unsafe { libc::access(cpath.as_ptr(), libc::R_OK) == 0 },
            Err(_) => false,
        }
    }

    fn sorted_card_device_dirs() -> Vec<PathBuf> {
        let mut dirs: Vec<PathBuf> = Vec::new();
        let Ok(entries) = fs::read_dir("/sys/class/drm") else {
            return dirs;
        };
        for entry in entries.flatten() {
            let file_name = entry.file_name();
            if !file_name.to_string_lossy().starts_with("card") {
                continue;
            }
            let path = entry.path();
            let device = path.join("device");
            if device.exists() {
                dirs.push(device);
            }
        }
        dirs.sort();
        dirs
    }

    fn init_drm(&mut self) {
        let mut paths: Vec<PathBuf> = Vec::new();
        for dev_dir in Self::sorted_card_device_dirs() {
            let busy = dev_dir.join("gpu_busy_percent");
            if busy.is_file() {
                paths.push(busy);
            }
        }
        paths.sort();
        for p in paths {
            if Self::readable(&p) {
                let card_name = p
                    .parent()
                    .and_then(|device| device.parent())
                    .and_then(|card| card.file_name())
                    .map(|n| n.to_string_lossy().into_owned())
                    .unwrap_or_else(|| "card0".to_string());
                self.drm_busy_path = Some(p);
                self.name = format!("GPU ({card_name})");
                self.available = true;
                return;
            }
        }
    }

    fn detect_nvidia_pci(&mut self) {
        for dev_dir in Self::sorted_card_device_dirs() {
            let vpath = dev_dir.join("vendor");
            let Ok(raw) = fs::read_to_string(&vpath) else {
                continue;
            };
            if raw.trim().to_lowercase() == "0x10de" {
                self.has_nvml_candidate = true;
                let rt = dev_dir.join("power").join("runtime_status");
                if Self::readable(&rt) {
                    self.nvidia_rt_path = Some(rt);
                }
                self.name = "NVIDIA GPU".to_string();
                return;
            }
        }
    }

    fn nvidia_is_suspended(&self) -> bool {
        let Some(path) = &self.nvidia_rt_path else {
            return false;
        };
        match fs::read_to_string(path) {
            Ok(text) => text.trim() == "suspended",
            Err(_) => false,
        }
    }

    fn init_nvml(&mut self) {
        if self.nvml_tried {
            return;
        }
        self.nvml_tried = true;
        for libname in ["libnvidia-ml.so.1", "libnvidia-ml.so"] {
            // SAFETY: loading the NVML shared library is the documented entry
            // point; symbols are resolved below and the library is kept alive
            // inside NvmlState for the lifetime of the function pointers.
            let loaded: Result<NvmlState, ()> = (|| {
                unsafe {
                    let lib = Library::new(libname).map_err(|_| ())?;
                    let init: NvmlInitV2 =
                        *lib.get::<NvmlInitV2>(b"nvmlInit_v2\0").map_err(|_| ())?;
                    let shutdown: NvmlShutdown = *lib
                        .get::<NvmlShutdown>(b"nvmlShutdown\0")
                        .map_err(|_| ())?;
                    let get_count: NvmlDeviceGetCountV2 = *lib
                        .get::<NvmlDeviceGetCountV2>(b"nvmlDeviceGetCount_v2\0")
                        .map_err(|_| ())?;
                    let get_handle: NvmlDeviceGetHandleByIndexV2 = *lib
                        .get::<NvmlDeviceGetHandleByIndexV2>(b"nvmlDeviceGetHandleByIndex_v2\0")
                        .map_err(|_| ())?;
                    let get_name: NvmlDeviceGetName = *lib
                        .get::<NvmlDeviceGetName>(b"nvmlDeviceGetName\0")
                        .map_err(|_| ())?;

                    if init() != 0 {
                        return Err(());
                    }
                    let mut cnt: c_uint = 0;
                    if get_count(&mut cnt) != 0 || cnt == 0 {
                        let _ = shutdown();
                        return Err(());
                    }
                    let mut handle_ptr: *mut c_void = std::ptr::null_mut();
                    if get_handle(0, &mut handle_ptr) != 0 {
                        let _ = shutdown();
                        return Err(());
                    }
                    let mut buf = [0 as c_char; 128];
                    if get_name(handle_ptr, buf.as_mut_ptr(), 128) == 0 {
                        let bytes: Vec<u8> =
                            buf.iter().take_while(|c| **c != 0).map(|c| *c as u8).collect();
                        let name = String::from_utf8_lossy(&bytes).trim().to_string();
                        self.name = name;
                    }
                    let get_util = lib
                        .get::<NvmlDeviceGetUtilizationRates>(b"nvmlDeviceGetUtilizationRates\0")
                        .ok()
                        .map(|s| *s);
                    let get_mem = lib
                        .get::<NvmlDeviceGetMemoryInfo>(b"nvmlDeviceGetMemoryInfo\0")
                        .ok()
                        .map(|s| *s);
                    let get_temp = lib
                        .get::<NvmlDeviceGetTemperature>(b"nvmlDeviceGetTemperature\0")
                        .ok()
                        .map(|s| *s);
                    let get_power = lib
                        .get::<NvmlDeviceGetPowerUsage>(b"nvmlDeviceGetPowerUsage\0")
                        .ok()
                        .map(|s| *s);
                    Ok(NvmlState {
                        _lib: lib,
                        shutdown,
                        handle: handle_ptr as usize,
                        get_util,
                        get_mem,
                        get_temp,
                        get_power,
                    })
                }
            })();
            if let Ok(state) = loaded {
                self.nvml = Some(state);
                self.available = true;
                return;
            }
        }
    }

    pub fn sample(&mut self, allow_nvml: bool) -> GpuSample {
        if let Some(path) = &self.drm_busy_path {
            let pct = fs::read_to_string(path)
                .ok()
                .and_then(|text| text.trim().parse::<f64>().ok())
                .unwrap_or(0.0);
            return GpuSample {
                available: true,
                name: self.name.clone(),
                util: pct,
                ..GpuSample::default()
            };
        }
        if !allow_nvml {
            return GpuSample {
                available: false,
                lazy_nvml: self.has_nvml_candidate,
                ..GpuSample::default()
            };
        }
        if self.nvidia_is_suspended() {
            let name = if self.name.is_empty() {
                "NVIDIA GPU".to_string()
            } else {
                self.name.clone()
            };
            return GpuSample {
                available: true,
                suspended: true,
                name,
                ..GpuSample::default()
            };
        }
        if self.nvml.is_none() && self.has_nvml_candidate {
            self.init_nvml();
        }
        if !self.available || self.nvml.is_none() {
            return GpuSample {
                available: false,
                ..GpuSample::default()
            };
        }

        let mut gpu_pct = 0.0f64;
        let mut vram_used = 0u64;
        let mut vram_total = 0u64;
        let mut temp_c = 0.0f64;
        let mut power_w = 0.0f64;
        if let Some(state) = &self.nvml {
            let handle = state.handle as *mut c_void;
            // SAFETY: `handle` came from nvmlDeviceGetHandleByIndex_v2 on this
            // same library instance; out-pointers point to stack locals.
            unsafe {
                if let Some(get_util) = state.get_util {
                    let mut util = NvmlUtilization { gpu: 0, memory: 0 };
                    if get_util(handle, &mut util) == 0 {
                        gpu_pct = util.gpu as f64;
                    }
                }
                if let Some(get_mem) = state.get_mem {
                    let mut mem = NvmlMemory {
                        total: 0,
                        free: 0,
                        used: 0,
                    };
                    if get_mem(handle, &mut mem) == 0 {
                        vram_used = mem.used;
                        vram_total = mem.total;
                    }
                }
                if let Some(get_temp) = state.get_temp {
                    let mut temp: c_uint = 0;
                    if get_temp(handle, 0, &mut temp) == 0 {
                        temp_c = temp as f64;
                    }
                }
                if let Some(get_power) = state.get_power {
                    let mut pwr: c_uint = 0;
                    if get_power(handle, &mut pwr) == 0 {
                        power_w = pwr as f64 / 1000.0;
                    }
                }
            }
        }
        let name = if self.name.is_empty() {
            "NVIDIA GPU".to_string()
        } else {
            self.name.clone()
        };
        GpuSample {
            available: true,
            name,
            util: gpu_pct,
            vram_used,
            vram_total,
            temp_c,
            power_w,
            ..GpuSample::default()
        }
    }

    pub fn close(&mut self) {
        if let Some(state) = self.nvml.take() {
            // SAFETY: shutdown comes from the same loaded NVML library and is
            // invoked on the gatherer thread that initialised NVML.
            unsafe {
                let _ = (state.shutdown)();
            }
            drop(state._lib);
        }
    }
}

impl Default for GpuMonitor {
    fn default() -> Self {
        Self::new()
    }
}

impl Drop for GpuMonitor {
    fn drop(&mut self) {
        self.close();
    }
}
