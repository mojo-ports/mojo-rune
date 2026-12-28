// Golden driver for step 72.7: links upstream rune-image built with `default-features = false`
// (the runtime_stub build) and prints the same text as golden_runtime_stub.mojo.
// Floats are printed as raw bit patterns (f32 8 hex digits, f64 16 hex digits).
use std::path::Path;

use rune_image::{
    AnimationControl, BlockFormat, ImageLimits, app_icon_rgba, downsample_rgba, mip_chain_bytes,
    probe_raster, probe_raster_with_format, raster_rgba_contain, raster_rgba_cover,
    scaled_dimensions, themed_icon_rgba,
};

fn opt(o: Option<usize>) -> String {
    match o {
        Some(v) => v.to_string(),
        None => "none".to_string(),
    }
}

fn main() {
    let a = AnimationControl::new();
    println!(
        "anim_default playing={} rate={:08x} looping={} time={:016x} frame={}",
        a.is_playing(),
        a.rate().to_bits(),
        a.looping(),
        a.time().to_bits(),
        a.current_frame()
    );
    let b = a.clone();
    a.pause();
    println!("anim_shared_pause b_playing={}", b.is_playing());
    b.play();
    println!("anim_play a_playing={}", a.is_playing());
    for r in [0.0f32, -1.0, f32::NAN, f32::INFINITY, 0.001, 1.5, 100.0] {
        a.set_rate(r);
        println!("anim_set_rate in={:08x} rate={:08x}", r.to_bits(), a.rate().to_bits());
    }
    a.set_looping(false);
    println!("anim_looping looping={}", b.looping());
    a.seek(2.0);
    a.seek_frame(5);
    println!("anim_seek playing={} frame={}", a.is_playing(), a.current_frame());
    a.step(3);
    println!("anim_step playing={}", b.is_playing());

    let shapes: [(u8, u8); 18] = [
        (4, 4), (5, 4), (5, 5), (6, 5), (6, 6), (8, 5), (8, 6), (8, 8), (10, 5), (10, 6),
        (10, 8), (10, 10), (12, 10), (12, 12), (3, 3), (13, 13), (0, 4), (4, 0),
    ];
    for (w, h) in shapes {
        let f = BlockFormat::Astc { w, h };
        let (dw, dh) = f.block_dimensions();
        println!(
            "astc {} {} valid={} dims={} {} astc={} bc7={} bytes={} lvl={}",
            w,
            h,
            f.is_valid(),
            dw,
            dh,
            f.is_astc(),
            f.is_bc7(),
            f.block_bytes(),
            opt(f.level_byte_len(17, 9))
        );
    }
    let c = BlockFormat::Bc7;
    let (cw, ch) = c.block_dimensions();
    println!(
        "bc7 valid={} dims={} {} astc={} bc7={} bytes={} lvl_1x1={} lvl_17x9={} lvl_0x5={}",
        c.is_valid(),
        cw,
        ch,
        c.is_astc(),
        c.is_bc7(),
        c.block_bytes(),
        opt(c.level_byte_len(1, 1)),
        opt(c.level_byte_len(17, 9)),
        opt(c.level_byte_len(0, 5))
    );
    let astc_bad = BlockFormat::Astc { w: 13, h: 13 };
    println!("astc_bad_lvl={}", opt(astc_bad.level_byte_len(17, 9)));

    for (w, h) in [(0u32, 5u32), (1, 1), (2, 2), (5, 3), (4, 4), (100000, 3), (70000, 70000)] {
        println!("mip_chain {} {} = {}", w, h, mip_chain_bytes(w, h));
    }
    for (w, h, m) in [
        (100u32, 50u32, 40u32), (50, 100, 40), (10, 10, 0), (10, 10, 20), (3, 1, 2), (1, 7, 3),
        (8192, 4096, 1024), (7, 7, 7),
    ] {
        let (nw, nh) = scaled_dimensions(w, h, m);
        println!("scaled {} {} {} = {} {}", w, h, m, nw, nh);
    }

    match downsample_rgba(1, 1, &[0u8; 4], 1, 1) {
        Ok(_) => println!("downsample ok"),
        Err(e) => println!("downsample err {}", e.0),
    }
    let limits = ImageLimits::new();
    match raster_rgba_contain(&[0u8; 4], 10, 10, limits) {
        Ok(_) => println!("contain ok"),
        Err(e) => println!("contain err {}", e.0),
    }
    match raster_rgba_cover(&[0u8; 4], 10, limits) {
        Ok(_) => println!("cover ok"),
        Err(e) => println!("cover err {}", e.0),
    }
    match probe_raster(&[0u8; 4], limits) {
        Ok(_) => println!("probe ok"),
        Err(e) => println!("probe err {}", e.0),
    }
    match probe_raster_with_format(&[0u8; 4], limits) {
        Ok(_) => println!("probe_fmt ok"),
        Err(e) => println!("probe_fmt err {}", e.0),
    }
    match themed_icon_rgba(&["a"], None, 16, 1) {
        Ok(_) => println!("themed ok"),
        Err(e) => println!("themed err {}", e.0),
    }
    match app_icon_rgba(Path::new("/x"), 16) {
        Ok(_) => println!("app_icon ok"),
        Err(e) => println!("app_icon err {}", e.0),
    }
}
