use rune_text_raster::raster::subpixel::{
    SubpixelOrder, SubpixelState, from_dwrite_pixel_geometry, from_fontconfig_rgba,
    from_windows_smoothing, parse_rgba_name, parse_xft_rgba, parse_xsettings_rgba, swap_lcd_bgr,
};
use rune_text_raster::raster::synthetic_bold::stroke;

fn tag(order: Option<SubpixelOrder>) -> u8 {
    order.map_or(0, SubpixelOrder::to_tag)
}

fn main() {
    for value in 0..8 {
        println!("F {value} {}", tag(from_fontconfig_rgba(value)));
    }
    for value in 0..4 {
        println!("D {value} {}", from_dwrite_pixel_geometry(value).to_tag());
    }
    let enabled = [false, true, true, true, true];
    let smoothing = [2, 1, 2, 2, 2];
    let orientation = [0, 0, 0, 1, 9];
    for i in 0..enabled.len() {
        println!(
            "W {} {} {} {}",
            enabled[i] as u8,
            smoothing[i],
            orientation[i],
            from_windows_smoothing(enabled[i], smoothing[i], orientation[i]).to_tag(),
        );
    }
    for name in ["rgb", " BGR \n", "vrgb", "vbgr", "none", "bad"] {
        println!("N {name} {}", tag(parse_rgba_name(name)));
    }
    println!(
        "X {}",
        tag(parse_xft_rgba(
            "Xft.rgba: rgb\n  Xft.rgba: invalid\nXft.rgba: BGR\n"
        )),
    );
    let little = [
        0x6c, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 1, 0, 8, 0, 88, 102, 116, 47, 82, 71, 66, 65, 0, 0,
        0, 0, 3, 0, 0, 0, 98, 103, 114, 0,
    ];
    let big = [
        0x42, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 0, 0, 8, 88, 102, 116, 47, 82, 71, 66, 65, 0, 0,
        0, 0, 0, 0, 0, 3, 114, 103, 98, 0,
    ];
    println!("L {}", tag(parse_xsettings_rgba(&little)));
    println!("B {}", tag(parse_xsettings_rgba(&big)));
    let mut channels = [1, 2, 3, 4, 5];
    swap_lcd_bgr(&mut channels);
    print!("S");
    for byte in channels {
        print!(" {byte}");
    }
    println!();
    for ppem in [0.0f32, 9.0, 18.0, 36.0, 48.0] {
        println!(
            "T {} {}",
            ppem as u32,
            (stroke(ppem) * 1_000_000.0).round() as u32
        );
    }
    let mut explicit = SubpixelState::Explicit(SubpixelOrder::Bgr);
    let mut detected = SubpixelState::Detected(SubpixelOrder::Bgr);
    let mut automatic = SubpixelState::Auto;
    println!("C {}", explicit.current(false).to_tag());
    println!("C {}", detected.current(false).to_tag());
    println!("C {}", detected.resolve(true).to_tag());
    println!("C {}", automatic.resolve(true).to_tag());
}
