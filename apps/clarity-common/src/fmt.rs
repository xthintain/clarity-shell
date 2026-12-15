//! Human-readable formatters shared across the Clarity applications.

/// Numeric values accepted by the formatters.
pub trait IntoF64 {
    fn into_f64(self) -> f64;
}

macro_rules! impl_into_f64 {
    ($($ty:ty),* $(,)?) => {
        $(
            impl IntoF64 for $ty {
                fn into_f64(self) -> f64 {
                    self as f64
                }
            }
        )*
    };
}

impl_into_f64!(u8, u16, u32, u64, usize, i8, i16, i32, i64, isize, f32, f64);

impl<T: IntoF64 + Copy> IntoF64 for &T {
    fn into_f64(self) -> f64 {
        (*self).into_f64()
    }
}

const IEC_UNITS: [&str; 5] = ["B", "KiB", "MiB", "GiB", "TiB"];

fn clean_non_negative<N: IntoF64>(n: N) -> f64 {
    let value = n.into_f64();
    if value.is_finite() && value > 0.0 {
        value
    } else {
        0.0
    }
}

/// File size formatter matching `clarity-files`:
/// `B` with no decimals and `KiB`/`MiB`/`GiB`/`TiB` with one decimal.
pub fn fmt_size<N: IntoF64>(n: N) -> String {
    let mut value = clean_non_negative(n);
    for (idx, unit) in IEC_UNITS.iter().enumerate() {
        if value < 1024.0 || idx == IEC_UNITS.len() - 1 {
            return if *unit == "B" {
                format!("{value:.0} {unit}")
            } else {
                format!("{value:.1} {unit}")
            };
        }
        value /= 1024.0;
    }
    format!("{value:.1} TiB")
}

/// Byte counter formatter matching `clarity-monitor`:
/// `B` and `KiB` without decimals, `MiB` and above with one decimal.
pub fn fmt_bytes_iec<N: IntoF64>(n: N) -> String {
    let mut value = clean_non_negative(n);
    for (idx, unit) in IEC_UNITS.iter().enumerate() {
        if value < 1024.0 || idx == IEC_UNITS.len() - 1 {
            return if *unit == "B" || *unit == "KiB" {
                format!("{value:.0} {unit}")
            } else {
                format!("{value:.1} {unit}")
            };
        }
        value /= 1024.0;
    }
    format!("{value:.1} TiB")
}

/// Network rate formatter matching `clarity-monitor`.
pub fn fmt_rate<N: IntoF64>(bps: N) -> String {
    let value = clean_non_negative(bps);
    if value < 1024.0 {
        format!("{value:.0} B/s")
    } else if value < 1024.0 * 1024.0 {
        format!("{:.1} KB/s", value / 1024.0)
    } else {
        format!("{:.2} MB/s", value / (1024.0 * 1024.0))
    }
}

/// Uptime formatter matching `clarity-monitor` (`Xd Yh Zm`, `Yh Zm`, `Zm`).
pub fn fmt_uptime<N: IntoF64>(sec: N) -> String {
    let total = clean_non_negative(sec).trunc() as u64;
    let days = total / 86_400;
    let hours = (total % 86_400) / 3_600;
    let minutes = (total % 3_600) / 60;
    if days > 0 {
        format!("{days}d {hours}h {minutes}m")
    } else if hours > 0 {
        format!("{hours}h {minutes}m")
    } else {
        format!("{minutes}m")
    }
}

/// File mtime formatter matching `clarity-files`:
/// `MM-DD HH:MM` for the current year, otherwise `YYYY-MM-DD`.
pub fn fmt_mtime<N: IntoF64>(ts: N) -> String {
    let value = ts.into_f64();
    if !value.is_finite() {
        return "--".to_string();
    }
    let secs = value.trunc();
    if secs < (i64::MIN as f64) || secs > (i64::MAX as f64) {
        return "--".to_string();
    }

    let mut tm: libc::tm = unsafe { std::mem::zeroed() };
    let timestamp = secs as libc::time_t;
    let converted = unsafe { libc::localtime_r(&timestamp, &mut tm) };
    if converted.is_null() {
        return "--".to_string();
    }

    let now_secs = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs() as libc::time_t)
        .unwrap_or(timestamp);
    let mut now_tm: libc::tm = unsafe { std::mem::zeroed() };
    let now_converted = unsafe { libc::localtime_r(&now_secs, &mut now_tm) };

    if !now_converted.is_null() && tm.tm_year == now_tm.tm_year {
        format!(
            "{:02}-{:02} {:02}:{:02}",
            tm.tm_mon + 1,
            tm.tm_mday,
            tm.tm_hour,
            tm.tm_min
        )
    } else {
        format!(
            "{:04}-{:02}-{:02}",
            tm.tm_year + 1900,
            tm.tm_mon + 1,
            tm.tm_mday
        )
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn fmt_size_matches_files_style() {
        assert_eq!(fmt_size(0), "0 B");
        assert_eq!(fmt_size(1023u64), "1023 B");
        assert_eq!(fmt_size(1024), "1.0 KiB");
        assert_eq!(fmt_size(1536), "1.5 KiB");
        assert_eq!(fmt_size(1024 * 1024), "1.0 MiB");
        assert_eq!(fmt_size(3u64 * 1024 * 1024 * 1024), "3.0 GiB");
        assert_eq!(fmt_size(-5), "0 B");
    }

    #[test]
    fn fmt_bytes_iec_matches_monitor_style() {
        assert_eq!(fmt_bytes_iec(0.0), "0 B");
        assert_eq!(fmt_bytes_iec(1023.0), "1023 B");
        assert_eq!(fmt_bytes_iec(1024.0), "1 KiB");
        assert_eq!(fmt_bytes_iec(1536.0), "2 KiB");
        assert_eq!(fmt_bytes_iec(1024.0 * 1024.0), "1.0 MiB");
        assert_eq!(fmt_bytes_iec(1.5 * 1024.0 * 1024.0), "1.5 MiB");
        assert_eq!(fmt_bytes_iec(2.5 * 1024.0 * 1024.0 * 1024.0), "2.5 GiB");
        assert_eq!(fmt_bytes_iec(-1.0), "0 B");
    }

    #[test]
    fn fmt_rate_and_uptime_match_monitor_style() {
        assert_eq!(fmt_rate(0.0), "0 B/s");
        assert_eq!(fmt_rate(512.0), "512 B/s");
        assert_eq!(fmt_rate(1023.0), "1023 B/s");
        assert_eq!(fmt_rate(1024.0), "1.0 KB/s");
        assert_eq!(fmt_rate(1536.0), "1.5 KB/s");
        assert_eq!(fmt_rate(1024.0 * 1024.0), "1.00 MB/s");
        assert_eq!(fmt_rate(2.5 * 1024.0 * 1024.0), "2.50 MB/s");

        assert_eq!(fmt_uptime(0.0), "0m");
        assert_eq!(fmt_uptime(59.9), "0m");
        assert_eq!(fmt_uptime(60.0), "1m");
        assert_eq!(fmt_uptime(3660.0), "1h 1m");
        assert_eq!(fmt_uptime(90_061.0), "1d 1h 1m");
        assert_eq!(fmt_uptime(-10.0), "0m");
    }

    #[test]
    fn fmt_mtime_formats_current_and_past_timestamps() {
        let now = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_secs() as f64;
        let current = fmt_mtime(now);
        assert_eq!(current.len(), 11, "current-year format should be MM-DD HH:MM");
        assert_eq!(current.as_bytes()[2], b'-');
        assert_eq!(current.as_bytes()[5], b' ');
        assert_eq!(current.as_bytes()[8], b':');

        let old = fmt_mtime(1_593_604_800.0); // 2020-07-01 12:00 UTC
        assert_eq!(old.len(), 10, "old-year format should be YYYY-MM-DD");
        assert_eq!(&old[..4], "2020");
        assert_eq!(old.as_bytes()[4], b'-');
        assert_eq!(old.as_bytes()[7], b'-');

        assert_eq!(fmt_mtime(f64::NAN), "--");
    }
}
