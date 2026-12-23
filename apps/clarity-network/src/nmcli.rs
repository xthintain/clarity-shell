//! Async-friendly `nmcli` backend with generation-safe parsing helpers.
//!
//! Every `nmcli` invocation runs with `LC_ALL=C` through
//! [`clarity_common::proc_util::run_cmd_env_timeout`] (never on the GTK main
//! thread), optionally retrying with `sudo -n nmcli` when NetworkManager
//! reports an authorization error.

use std::collections::HashMap;
use std::fs;
use std::time::{SystemTime, UNIX_EPOCH};

use clarity_common::proc_util::run_cmd_env_timeout;

const DEFAULT_TIMEOUT_SECS: u64 = 12;

/// Metadata for a NetworkManager connection type.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct TypeMeta {
    pub group_key: &'static str,
    pub group_label: &'static str,
    pub icon_name: &'static str,
    pub sort_order: u32,
    pub is_virtual: bool,
}

/// Map an `nmcli` connection type to its sidebar group metadata.
pub fn type_meta(conn_type: &str) -> TypeMeta {
    match conn_type {
        "802-3-ethernet" | "ethernet" => TypeMeta {
            group_key: "ethernet",
            group_label: "以太网",
            icon_name: "network-wired-symbolic",
            sort_order: 1,
            is_virtual: false,
        },
        "802-11-wireless" | "wifi" => TypeMeta {
            group_key: "wifi",
            group_label: "Wi-Fi 无线网络",
            icon_name: "network-wireless-symbolic",
            sort_order: 2,
            is_virtual: false,
        },
        "pppoe" => TypeMeta {
            group_key: "pppoe",
            group_label: "PPPoE 宽带拨号",
            icon_name: "network-transmit-receive-symbolic",
            sort_order: 3,
            is_virtual: false,
        },
        "vpn" | "wireguard" => TypeMeta {
            group_key: "vpn",
            group_label: "VPN / 隧道",
            icon_name: "network-vpn-symbolic",
            sort_order: 4,
            is_virtual: false,
        },
        "tun" | "bridge" | "bond" | "vlan" | "veth" | "loopback" | "dummy" => TypeMeta {
            group_key: "virtual",
            group_label: "网桥 / 虚拟网络",
            icon_name: "network-workgroup-symbolic",
            sort_order: 5,
            is_virtual: true,
        },
        _ => TypeMeta {
            group_key: "other",
            group_label: "其他连接",
            icon_name: "network-wired-symbolic",
            sort_order: 6,
            is_virtual: false,
        },
    }
}

pub const IPV4_METHODS: [(&str, &str); 5] = [
    ("auto", "自动 (DHCP)"),
    ("manual", "手动 (静态 IP)"),
    ("shared", "共享给其他计算机"),
    ("link-local", "仅本地链路"),
    ("disabled", "已禁用"),
];

pub const IPV6_METHODS: [(&str, &str); 6] = [
    ("auto", "自动"),
    ("dhcp", "仅 DHCP"),
    ("manual", "手动"),
    ("link-local", "仅本地链路"),
    ("disabled", "已禁用"),
    ("ignore", "忽略"),
];

pub const METERED_MODES: [(&str, &str); 3] = [
    ("unknown", "自动检测"),
    ("yes", "按流量计费 (限制后台更新)"),
    ("no", "不计费"),
];

pub const WIFI_BANDS: [(&str, &str); 3] = [("", "自动"), ("a", "5 GHz"), ("bg", "2.4 GHz")];

/// Split a terse `nmcli -t` line on unescaped colons and unescape `\:` / `\\`.
pub fn unescape_nmcli_fields(line: &str) -> Vec<String> {
    let mut out: Vec<String> = Vec::new();
    let mut cur = String::new();
    let mut esc = false;
    for ch in line.chars() {
        if esc {
            cur.push(ch);
            esc = false;
        } else if ch == '\\' {
            esc = true;
        } else if ch == ':' {
            out.push(std::mem::take(&mut cur));
        } else {
            cur.push(ch);
        }
    }
    if esc {
        cur.push('\\');
    }
    out.push(cur);
    out
}

fn unescape_nmcli_value(raw: &str) -> String {
    let mut out = String::with_capacity(raw.len());
    let mut esc = false;
    for ch in raw.chars() {
        if esc {
            out.push(ch);
            esc = false;
        } else if ch == '\\' {
            esc = true;
        } else {
            out.push(ch);
        }
    }
    if esc {
        out.push('\\');
    }
    out
}

/// Split a terse `nmcli -t` `KEY:VALUE` line on the first unescaped colon and
/// unescape `\:` / `\\` in both key and value.
pub fn split_nmcli_kv(line: &str) -> Option<(String, String)> {
    let mut esc = false;
    let mut split_at: Option<usize> = None;
    for (idx, ch) in line.char_indices() {
        if esc {
            esc = false;
        } else if ch == '\\' {
            esc = true;
        } else if ch == ':' {
            split_at = Some(idx);
            break;
        }
    }
    let idx = split_at?;
    let raw_key = &line[..idx];
    let raw_val = &line[idx + 1..];
    Some((unescape_nmcli_value(raw_key), unescape_nmcli_value(raw_val)))
}

/// Human relative time label matching the Python reference wording.
pub fn format_relative_time(ts: i64) -> String {
    let now = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0);
    format_relative_time_at(ts, now)
}

/// Deterministic relative time formatter (exposed for unit tests).
pub fn format_relative_time_at(ts: i64, now: i64) -> String {
    if ts <= 0 {
        return "从未".to_string();
    }
    let delta = now - ts;
    if delta < 60 {
        return "刚刚".to_string();
    }
    if delta < 3600 {
        return format!("{} 分钟前", delta / 60);
    }
    if delta < 86400 {
        return format!("{} 小时前", delta / 3600);
    }
    let days = delta / 86400;
    if days < 30 {
        return format!("{days} 天前");
    }
    if days < 365 {
        return format!("{} 个月前", days / 30);
    }
    format!("{} 年前", days / 365)
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ConnSummary {
    pub uuid: String,
    pub name: String,
    pub conn_type: String,
    pub device: String,
    pub active: bool,
    pub timestamp: i64,
}

impl ConnSummary {
    pub fn meta(&self) -> TypeMeta {
        type_meta(&self.conn_type)
    }

    pub fn is_virtual(&self) -> bool {
        if self.meta().is_virtual {
            return true;
        }
        let low = self.name.to_lowercase();
        low.starts_with("br-")
            || low.starts_with("docker")
            || low.starts_with("veth")
            || low.starts_with("virbr")
            || low.starts_with("podman")
            || low == "lo"
    }
}

/// Whether a connection passes the sidebar's virtual-interface toggle and
/// case-insensitive search filter.
pub fn connection_visible(c: &ConnSummary, show_virtual: bool, query_lower: &str) -> bool {
    if !show_virtual && c.is_virtual() {
        return false;
    }
    if !query_lower.is_empty()
        && !c.name.to_lowercase().contains(query_lower)
        && !c.device.to_lowercase().contains(query_lower)
        && !c.conn_type.to_lowercase().contains(query_lower)
    {
        return false;
    }
    true
}

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct ConnDetail {
    pub props: HashMap<String, String>,
    pub dev_info: HashMap<String, String>,
    pub link_speed: String,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DeviceSummary {
    pub name: String,
    pub dev_type: String,
    pub state: String,
}

fn sargs(items: &[&str]) -> Vec<String> {
    items.iter().map(|s| (*s).to_string()).collect()
}

/// Run `nmcli` with a string-slice argument list.
pub fn run_nmcli_str(args: &[&str], allow_sudo: bool, timeout_secs: u64) -> (i32, String, String) {
    let owned = sargs(args);
    run_nmcli(&owned, allow_sudo, timeout_secs)
}

/// Run `nmcli` with `LC_ALL=C`, returning `(code, stdout, stderr)`.
///
/// On authorization errors and `allow_sudo == true`, retry with
/// `sudo -n nmcli` exactly once.
pub fn run_nmcli(args: &[String], allow_sudo: bool, timeout_secs: u64) -> (i32, String, String) {
    let timeout_ms = timeout_secs.saturating_mul(1000);
    let mut argv: Vec<&str> = Vec::with_capacity(args.len() + 1);
    argv.push("nmcli");
    for arg in args {
        argv.push(arg.as_str());
    }
    let r = run_cmd_env_timeout(&argv, &[("LC_ALL", "C")], timeout_ms, None);

    if r.code == 127 && r.stderr.starts_with("command not found: nmcli") {
        return (
            127,
            String::new(),
            "未找到 nmcli（请确认已安装 NetworkManager）".to_string(),
        );
    }
    if r.timed_out {
        return (124, String::new(), "nmcli 执行超时".to_string());
    }
    if r.code == 0 || !allow_sudo {
        return (r.code, r.stdout, r.stderr);
    }

    let err_low = r.stderr.to_lowercase();
    let unauthorized = [
        "not authorized",
        "permission",
        "privileges",
        "insufficient",
        "access denied",
    ]
    .iter()
    .any(|needle| err_low.contains(needle));

    if unauthorized {
        let mut sudo_argv: Vec<&str> = Vec::with_capacity(args.len() + 3);
        sudo_argv.push("sudo");
        sudo_argv.push("-n");
        sudo_argv.push("nmcli");
        for arg in args {
            sudo_argv.push(arg.as_str());
        }
        let r2 = run_cmd_env_timeout(&sudo_argv, &[("LC_ALL", "C")], timeout_ms, None);
        let sudo_missing = r2.code == 127 && r2.stderr.starts_with("command not found: sudo");
        if !sudo_missing && !r2.timed_out {
            if r2.code == 0 {
                return (0, r2.stdout, r2.stderr);
            }
            let err2 = if r2.stderr.is_empty() {
                r.stderr.clone()
            } else {
                r2.stderr
            };
            return (r2.code, r2.stdout, err2);
        }
    }
    (r.code, r.stdout, r.stderr)
}

/// Fetch all connection summaries and non-loopback device summaries.
pub fn fetch_connections() -> (Vec<ConnSummary>, Vec<DeviceSummary>) {
    let mut conns: Vec<ConnSummary> = Vec::new();
    let (rc, out, _) = run_nmcli_str(
        &[
            "-t",
            "-f",
            "UUID,NAME,TYPE,DEVICE,ACTIVE,TIMESTAMP",
            "con",
            "show",
        ],
        false,
        DEFAULT_TIMEOUT_SECS,
    );
    if rc == 0 {
        for raw in out.lines() {
            if raw.trim().is_empty() {
                continue;
            }
            let cols = unescape_nmcli_fields(raw);
            if cols.len() < 6 {
                continue;
            }
            let uuid = cols[0].clone();
            let name = cols[1].clone();
            let conn_type = cols[2].clone();
            let dev = cols[3].clone();
            let active = cols[4] == "yes";
            let ts_str = &cols[5];
            let timestamp = if !ts_str.is_empty() && ts_str.chars().all(|c| c.is_ascii_digit()) {
                ts_str.parse::<i64>().unwrap_or(0)
            } else {
                0
            };
            let device = if dev.is_empty() || dev == "--" {
                String::new()
            } else {
                dev
            };
            conns.push(ConnSummary {
                uuid,
                name,
                conn_type,
                device,
                active,
                timestamp,
            });
        }
    }
    conns.sort_by(|a, b| {
        let ma = a.meta();
        let mb = b.meta();
        (
            ma.sort_order,
            if a.active { 0u8 } else { 1u8 },
            -a.timestamp,
            a.name.to_lowercase(),
        )
            .cmp(&(
                mb.sort_order,
                if b.active { 0u8 } else { 1u8 },
                -b.timestamp,
                b.name.to_lowercase(),
            ))
    });

    let mut devices: Vec<DeviceSummary> = Vec::new();
    let (rc2, out2, _) = run_nmcli_str(
        &["-t", "-f", "DEVICE,TYPE,STATE", "dev", "status"],
        false,
        DEFAULT_TIMEOUT_SECS,
    );
    if rc2 == 0 {
        for raw in out2.lines() {
            let cols = unescape_nmcli_fields(raw);
            if cols.len() >= 3 && !cols[0].is_empty() && cols[0] != "lo" {
                devices.push(DeviceSummary {
                    name: cols[0].clone(),
                    dev_type: cols[1].clone(),
                    state: cols[2].clone(),
                });
            }
        }
    }
    (conns, devices)
}

fn merge_field(map: &mut HashMap<String, String>, key: &str, value: &str, overwrite_empty: bool) {
    if overwrite_empty {
        if let Some(existing) = map.get_mut(key) {
            if !existing.is_empty() && !value.is_empty() {
                existing.push_str(", ");
                existing.push_str(value);
            } else {
                *existing = value.to_string();
            }
        } else {
            map.insert(key.to_string(), value.to_string());
        }
    } else if let Some(existing) = map.get_mut(key) {
        existing.push_str(", ");
        existing.push_str(value);
    } else {
        map.insert(key.to_string(), value.to_string());
    }
}

/// Fetch full connection properties, device runtime info and link speed.
pub fn fetch_connection_detail(uuid: &str, device: &str) -> ConnDetail {
    let mut detail = ConnDetail::default();
    let (mut rc, mut out, _) = run_nmcli_str(
        &["-t", "--show-secrets", "con", "show", "uuid", uuid],
        false,
        DEFAULT_TIMEOUT_SECS,
    );
    if rc != 0 {
        let (rc2, out2, _) = run_nmcli_str(
            &["-t", "con", "show", "uuid", uuid],
            false,
            DEFAULT_TIMEOUT_SECS,
        );
        rc = rc2;
        out = out2;
    }
    if rc == 0 {
        for raw in out.lines() {
            let Some((k, v)) = split_nmcli_kv(raw) else {
                continue;
            };
            merge_field(&mut detail.props, k.trim(), v.trim(), true);
        }
    }

    let dev = if !device.is_empty() {
        device.to_string()
    } else if let Some(v) = detail
        .props
        .get("GENERAL.DEVICES")
        .filter(|v| !v.is_empty())
    {
        v.clone()
    } else {
        detail
            .props
            .get("connection.interface-name")
            .filter(|v| !v.is_empty())
            .cloned()
            .unwrap_or_default()
    };

    if !dev.is_empty() && dev != "--" {
        let (rc2, out2, _) =
            run_nmcli_str(&["-t", "dev", "show", dev.as_str()], false, DEFAULT_TIMEOUT_SECS);
        if rc2 == 0 {
            for raw in out2.lines() {
                let Some((k, v)) = split_nmcli_kv(raw) else {
                    continue;
                };
                let k = k.trim();
                let v = v.trim();
                if !v.is_empty() && v != "--" {
                    merge_field(&mut detail.dev_info, k, v, false);
                }
            }
        }
        if let Ok(spd) = fs::read_to_string(format!("/sys/class/net/{dev}/speed")) {
            let spd = spd.trim();
            if !spd.is_empty() && spd.chars().all(|c| c.is_ascii_digit()) {
                if let Ok(val) = spd.parse::<i64>() {
                    if val > 0 {
                        detail.link_speed = if val >= 1000 && val % 1000 == 0 {
                            format!("{} Gbps", val / 1000)
                        } else {
                            format!("{val} Mbps")
                        };
                    }
                }
            }
        }
    }
    detail
}

#[cfg(test)]
mod tests {
    use super::*;

    fn summary(name: &str, conn_type: &str, device: &str) -> ConnSummary {
        ConnSummary {
            uuid: "uuid-1".to_string(),
            name: name.to_string(),
            conn_type: conn_type.to_string(),
            device: device.to_string(),
            active: false,
            timestamp: 0,
        }
    }

    #[test]
    fn unescape_splits_unescaped_colons_and_preserves_escapes() {
        assert_eq!(unescape_nmcli_fields("a:b:c"), vec!["a", "b", "c"]);
        assert_eq!(
            unescape_nmcli_fields(r"foo:bar\:baz:qux"),
            vec!["foo", "bar:baz", "qux"]
        );
        assert_eq!(unescape_nmcli_fields(r"a\\:b"), vec!["a\\", "b"]);
        assert_eq!(unescape_nmcli_fields("abc\\"), vec!["abc\\"]);
        assert_eq!(
            unescape_nmcli_fields(r"ipv6.addresses:2001\:db8\:\:1/64"),
            vec!["ipv6.addresses", "2001:db8::1/64"]
        );
        assert_eq!(unescape_nmcli_fields("::"), vec!["", "", ""]);
        assert_eq!(unescape_nmcli_fields(""), vec![""]);
        assert_eq!(
            unescape_nmcli_fields(r"连接\:名称:wifi"),
            vec!["连接:名称", "wifi"]
        );
    }

    #[test]
    fn split_nmcli_kv_unescapes_ipv6_bssid_and_secrets() {
        assert_eq!(
            split_nmcli_kv(r"IP6.ADDRESS[1]:2001\:db8\:\:1/64"),
            Some(("IP6.ADDRESS[1]".to_string(), "2001:db8::1/64".to_string()))
        );
        assert_eq!(
            split_nmcli_kv(r"GENERAL.HWADDR:AA\:BB\:CC\:DD\:EE\:FF"),
            Some((
                "GENERAL.HWADDR".to_string(),
                "AA:BB:CC:DD:EE:FF".to_string()
            ))
        );
        assert_eq!(
            split_nmcli_kv(r"802-11-wireless-security.psk:p\:ss\\word:tail"),
            Some((
                "802-11-wireless-security.psk".to_string(),
                "p:ss\\word:tail".to_string()
            ))
        );
        assert_eq!(
            split_nmcli_kv(r"802-11-wireless.ssid:Home\:Net\\5G"),
            Some(("802-11-wireless.ssid".to_string(), "Home:Net\\5G".to_string()))
        );
        assert_eq!(
            split_nmcli_kv(r"key\\:val\\"),
            Some(("key\\".to_string(), "val\\".to_string()))
        );
        assert_eq!(split_nmcli_kv(r"no_unescaped\:colon"), None);
        assert_eq!(split_nmcli_kv(""), None);
    }

    #[test]
    fn relative_time_matches_python_wording() {
        let now = 2_000_000_000i64;
        assert_eq!(format_relative_time_at(0, now), "从未");
        assert_eq!(format_relative_time_at(-5, now), "从未");
        assert_eq!(format_relative_time_at(now - 30, now), "刚刚");
        assert_eq!(format_relative_time_at(now + 1, now), "刚刚");
        assert_eq!(format_relative_time_at(now - 120, now), "2 分钟前");
        assert_eq!(format_relative_time_at(now - 7200, now), "2 小时前");
        assert_eq!(format_relative_time_at(now - 3 * 86400, now), "3 天前");
        assert_eq!(format_relative_time_at(now - 65 * 86400, now), "2 个月前");
        assert_eq!(format_relative_time_at(now - 400 * 86400, now), "1 年前");
    }

    #[test]
    fn virtual_filtering_and_search_match_reference_rules() {
        let eth = summary("Wired Office", "802-3-ethernet", "eno1");
        let docker = summary("docker0", "802-3-ethernet", "docker0");
        let br = summary("br-1234abcd", "bridge", "br-1234abcd");
        let lo = summary("lo", "loopback", "lo");
        let veth = summary("veth1a2b", "ethernet", "veth1a2b");
        let virbr = summary("virbr-ut", "802-3-ethernet", "");
        let podman = summary("podman0", "dummy", "");
        let bridge_type = summary("Custom Bridge", "bridge", "br9");
        let local_only = summary("local-wired", "802-3-ethernet", "eth1");

        assert!(!eth.is_virtual());
        assert!(docker.is_virtual());
        assert!(br.is_virtual());
        assert!(lo.is_virtual());
        assert!(veth.is_virtual());
        assert!(virbr.is_virtual());
        assert!(podman.is_virtual());
        assert!(bridge_type.is_virtual());
        assert!(!local_only.is_virtual());

        assert!(connection_visible(&eth, false, ""));
        assert!(!connection_visible(&docker, false, ""));
        assert!(!connection_visible(&br, false, ""));
        assert!(connection_visible(&docker, true, ""));

        assert!(connection_visible(&eth, false, "wired"));
        assert!(connection_visible(&eth, false, "eno1"));
        assert!(connection_visible(&eth, false, "802-3"));
        assert!(!connection_visible(&eth, false, "wifi"));
    }

    #[test]
    fn type_meta_groups_and_ordering() {
        let eth = type_meta("802-3-ethernet");
        assert_eq!(eth.group_key, "ethernet");
        assert_eq!(eth.sort_order, 1);
        assert!(!eth.is_virtual);

        assert_eq!(type_meta("wifi").group_label, "Wi-Fi 无线网络");
        assert_eq!(type_meta("pppoe").sort_order, 3);
        assert_eq!(type_meta("wireguard").group_label, "VPN / 隧道");
        assert!(type_meta("vlan").is_virtual);
        let other = type_meta("unknown-type");
        assert_eq!(other.group_key, "other");
        assert_eq!(other.group_label, "其他连接");
        assert_eq!(other.sort_order, 6);
    }
}
