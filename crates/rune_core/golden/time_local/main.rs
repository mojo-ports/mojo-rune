#![allow(dead_code, non_camel_case_types, unused)]

mod env {
    pub fn var_os(key: &str) -> Option<std::ffi::OsString> { std::env::var_os(key) }
}

// The golden only exercises LocalTime::at_offset. These stubs satisfy the Unix-only OS timezone
// path in the included upstream file without invoking it or depending on libc crate internals.
extern crate self as libc;
pub type time_t = i64;
#[derive(Default)]
pub struct tm { pub tm_gmtoff: i64 }
pub unsafe fn localtime_r(_time: *const time_t, _out: *mut tm) -> *mut tm { std::ptr::null_mut() }

#[path = "../../../../upstream/src/crates/rune-core/src/time/local.rs"]
mod local;

fn emit(label: &str, epoch_ms: i64, offset: i32) {
    let t = local::LocalTime::at_offset(epoch_ms, offset);
    println!("{} {} {} {} {} {} {} {}", label, t.year, t.month, t.day, t.hour, t.minute, t.second, t.offset);
}

fn main() {
    emit("epoch", 0, 0);
    emit("leap_rollover", 1_709_249_445_000, 7_200);
    emit("pre_epoch", -1_000, 0);
    emit("far_negative", -62_167_219_201_000, -18_000);
    emit("far_positive", 253_402_300_799_999, 32_400);
}
