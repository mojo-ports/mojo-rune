#![allow(dead_code)]

#[path = "../../../upstream/src/crates/rune-window/src/dpi.rs"]
mod dpi;

#[cfg(test)]
#[path = "../../../upstream/src/crates/rune-window/src/dpi_tests.rs"]
mod dpi_tests;

use dpi::{LogicalPosition, LogicalSize, PhysicalPosition, Pixel, Size, validate_scale_factor};

fn emit(value: f64, scale: f64) {
    let valid = validate_scale_factor(scale);
    println!(
        "{} {} {} {} {} {} {} {} {} {}",
        u8::from(valid),
        u8::from_f64(value),
        u16::from_f64(value),
        u32::from_f64(value),
        usize::from_f64(value),
        i8::from_f64(value),
        i16::from_f64(value),
        i32::from_f64(value),
        isize::from_f64(value),
        if value.is_nan() {
            0
        } else {
            f32::from_f64(value).to_bits()
        },
    );
    if !valid {
        return;
    }
    let logical = LogicalPosition::new(value, -value);
    let physical: PhysicalPosition<i32> = logical.to_physical(scale);
    let back: LogicalPosition<f32> = physical.to_logical(scale);
    let clamped = Size::clamp(
        LogicalSize::new(value, -value),
        LogicalSize::new(0.4, 1.6),
        LogicalSize::new(1e20, 2.4),
        scale,
    );
    let clamped = clamped.to_physical::<u32>(0.0);
    println!(
        "{} {} {} {} {} {}",
        physical.x,
        physical.y,
        back.x.to_bits(),
        back.y.to_bits(),
        clamped.width,
        clamped.height,
    );
}

fn main() {
    let edges: [u64; 23] = [
        0,
        1,
        0x000f_ffff_ffff_ffff,
        0x0010_0000_0000_0000,
        0x3fdf_ffff_ffff_ffff,
        0x3fe0_0000_0000_0000,
        0x3fe0_0000_0000_0001,
        0x3ff0_0000_0000_0000,
        0x3ff8_0000_0000_0000,
        0x4000_0000_0000_0000,
        0x405f_e000_0000_0000,
        0x406f_f000_0000_0000,
        0x40df_ffe0_0000_0000,
        0x40ef_fff0_0000_0000,
        0x41df_ffff_ffe0_0000,
        0x41ef_ffff_fff0_0000,
        0x43df_ffff_ffff_ffff,
        0x43e0_0000_0000_0000,
        0x43ef_ffff_ffff_ffff,
        0x43f0_0000_0000_0000,
        0x7fef_ffff_ffff_ffff,
        0x7ff0_0000_0000_0000,
        0x7ff8_0000_0000_0000,
    ];
    for bits in edges {
        for scale in edges {
            emit(f64::from_bits(bits), f64::from_bits(scale));
            emit(-f64::from_bits(bits), -f64::from_bits(scale));
            emit(-f64::from_bits(bits), f64::from_bits(scale));
        }
    }

    let mut state = 0x3456_abcd_9087_1234u64;
    for i in 0..100_000 {
        state = state.wrapping_mul(6364136223846793005).wrapping_add(1);
        if i % 2 == 0 {
            emit(
                f64::from_bits(state),
                f64::from_bits(state.rotate_left(13) & 0x7fff_ffff_ffff_ffff),
            );
        } else {
            emit(
                (state as i32 as f64) / 128.0,
                ((state >> 32) % 512 + 1) as f64 / 128.0,
            );
        }
    }
}
