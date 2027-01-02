// Golden driver for tz/mod.mojo and tz/tzif.mojo. Prints the same lines as ../driver.mojo.
// Run: cargo run --quiet > ../rust.txt. tz.rs and tz/ are symlinks to the upstream files (read only);
// `format.rs` is a stub of `TimeZone`. The zones come from the host tzdata (`/usr/share/zoneinfo`).
#![allow(dead_code)]

mod format;
mod tz;

use rune_time::CivilDateTime;
use tz::{Disambiguation, IanaTimeZone, LocalMapping, TimeZoneError};

const ZONES: &[&str] = &[
    "UTC", "Etc/UTC", "America/New_York", "America/Chicago", "America/Denver", "America/Los_Angeles",
    "America/Sao_Paulo", "America/St_Johns", "America/Santiago", "America/Caracas", "Europe/London",
    "Europe/Lisbon", "Europe/Berlin", "Europe/Moscow", "Europe/Istanbul", "Europe/Dublin", "Africa/Cairo",
    "Africa/Casablanca", "Africa/Lagos", "Asia/Tokyo", "Asia/Kolkata", "Asia/Kathmandu", "Asia/Tehran",
    "Asia/Shanghai", "Asia/Dhaka", "Asia/Gaza", "Australia/Sydney", "Australia/Lord_Howe",
    "Australia/Adelaide", "Pacific/Auckland", "Pacific/Chatham", "Pacific/Apia", "Pacific/Kiritimati",
    "Pacific/Honolulu", "Antarctica/Troll", "Etc/GMT+5", "Etc/GMT-14", "EST5EDT", "Mars/Olympus",
    "../UTC", "America//New_York", "America/New York", "Europe/Nowhere",
];

// Instants (UTC epoch seconds): far past, 1970, near DST edges, 2026, far future (POSIX footer), huge.
const INSTANTS: &[i64] = &[
    -9_000_000_000, -2_208_988_800, -1, 0, 86_400, 1_000_000_000, 1_584_000_000, 1_709_251_199,
    1_772_953_199, 1_772_953_200, 1_768_478_400, 1_784_116_800, 1_793_511_000, 1_793_514_600,
    1_793_516_400, 2_000_000_000, 2_500_000_000, 4_102_444_800, 7_000_000_000, 32_503_680_000,
    253_402_300_799,
];

// Local wall-clock times probed with every disambiguation (y, m, d, h, mi, s).
const LOCALS: &[(i32, u8, u8, u8, u8, u8)] = &[
    (2026, 3, 8, 2, 30, 0), (2026, 3, 8, 3, 0, 0), (2026, 3, 8, 1, 59, 59), (2026, 11, 1, 1, 30, 0),
    (2026, 11, 1, 1, 0, 0), (2026, 11, 1, 2, 0, 0), (2026, 4, 5, 2, 30, 0), (2026, 10, 4, 2, 30, 0),
    (2026, 1, 15, 12, 0, 0), (2026, 7, 15, 12, 0, 0), (1969, 12, 31, 23, 59, 59), (2100, 6, 1, 0, 0, 0),
    (2011, 12, 30, 12, 0, 0), (2026, 9, 27, 2, 30, 0),
];

fn err(e: TimeZoneError) -> String {
    format!("{e:?}")
}

fn civ(d: &CivilDateTime) -> String {
    format!(
        "{:04}-{:02}-{:02}T{:02}:{:02}:{:02}.{:09}{:+}",
        d.year, d.month, d.day, d.hour, d.minute, d.second, d.nanosecond, d.offset_secs
    )
}

fn main() {
    for id in ZONES {
        let tz = match IanaTimeZone::parse(id) {
            Ok(tz) => tz,
            Err(e) => {
                println!("zone {id}: parse error {}", err(e));
                continue;
            }
        };
        println!("zone {id}: ok");
        for &t in INSTANTS {
            let off = tz.offset_secs_at(t).map_err(err);
            let loc = tz.to_local(t, 123_456_789).map(|d| civ(&d)).map_err(err);
            println!("  at {t}: off={off:?} local={loc:?}");
        }
        println!("  ms: {:?} {:?}", tz.offset_secs_at_ms(-1_001).map_err(err), tz.offset_secs_at_ms(1_768_478_400_999).map_err(err));
        println!("  tz_at: {:?}", tz.to_time_zone_at(1_768_478_400_000));
        for &(y, mo, d, h, mi, s) in LOCALS {
            let local = CivilDateTime::new(y, mo, d, h, mi, s).unwrap();
            match tz.map_local(local) {
                Ok(LocalMapping::Single(dt)) => println!("  map {y}-{mo}-{d} {h}:{mi}:{s}: Single {}", civ(&dt)),
                Ok(LocalMapping::Ambiguous { earlier, later }) => println!(
                    "  map {y}-{mo}-{d} {h}:{mi}:{s}: Ambiguous {} | {}",
                    civ(&earlier),
                    civ(&later)
                ),
                Ok(LocalMapping::Gap { earlier, later, before_offset_secs, after_offset_secs }) => println!(
                    "  map {y}-{mo}-{d} {h}:{mi}:{s}: Gap {} | {} ({before_offset_secs} -> {after_offset_secs})",
                    civ(&earlier),
                    civ(&later)
                ),
                Err(e) => println!("  map {y}-{mo}-{d} {h}:{mi}:{s}: error {}", err(e)),
            }
            for dis in [Disambiguation::Compatible, Disambiguation::Earlier, Disambiguation::Later, Disambiguation::Reject] {
                let r = tz.to_utc_with(local, dis).map(|d| civ(&d)).map_err(err);
                let ms = tz.to_epoch_ms(local, dis).map_err(err);
                println!("    {dis:?}: utc={r:?} ms={ms:?}");
            }
        }
    }
    // Bad local date.
    let bad = CivilDateTime { year: 2026, month: 2, day: 30, hour: 0, minute: 0, second: 0, nanosecond: 0, offset_secs: 0 };
    println!("bad: {:?}", IanaTimeZone::UTC.map_local(bad).map(|_| ()).map_err(|e| format!("{e}")));
    let tz = IanaTimeZone::parse("Asia/Kolkata").unwrap();
    println!("display: {} {:?} eq={}", tz, tz, tz == IanaTimeZone::parse("Asia/Kolkata").unwrap());
    let lt = tz.to_local_time(1_768_478_400_000).unwrap();
    println!("local_time: {} {} {} {} {} {} {}", lt.year, lt.month, lt.day, lt.hour, lt.minute, lt.second, lt.offset);
}
