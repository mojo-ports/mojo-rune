// Rust side of the macOS UTI and drag-value golden. UTI helpers are private in rune-transfer,
// so include their upstream files and call them from their parent modules.
#![allow(dead_code)]

mod clipboard;
#[path = "../../../../../../upstream/src/crates/rune-transfer/src/drag_out/macos/uti.rs"]
mod drag_uti;

use rune_core::{Color, Mods};
use rune_transfer::drag_out::{
    DragImage, DragItem, DragOperation, DragOperations, DragOutStart, DragOutcome,
    picture, supported, supported_overlay, supported_overlay_backing, DRAG_THRESHOLD,
    MAX_CUSTOM_DATA_BYTES, MAX_CUSTOM_DATA_ENTRIES, past_threshold,
};

fn hex(bytes: &[u8]) -> String {
    const DIGITS: &[u8; 16] = b"0123456789abcdef";
    let mut out = String::with_capacity(bytes.len() * 2);
    for &b in bytes {
        out.push(DIGITS[(b >> 4) as usize] as char);
        out.push(DIGITS[(b & 0x0f) as usize] as char);
    }
    out
}

fn line(label: &str, bytes: &[u8]) {
    println!("{label}={}", hex(bytes));
}

fn text(label: &str, value: &str) {
    line(label, value.as_bytes());
}

fn optional_text(label: &str, value: Option<String>) {
    match value {
        Some(value) => text(label, &value),
        None => println!("{label}=NONE"),
    }
}

fn bits(label: &str, value: f32) {
    println!("{label}={:08x}", value.to_bits());
}

fn op_name(op: DragOperation) -> &'static str {
    match op {
        DragOperation::Copy => "copy",
        DragOperation::Move => "move",
        DragOperation::Link => "link",
        DragOperation::Ask => "ask",
        _ => "unknown",
    }
}

fn main() {
    optional_text("uti_custom_mime_normalized", clipboard::custom_format_to_uti(" Application/X-Rune; charset=UTF-8 "));
    optional_text("uti_custom_reverse_dns_trimmed", clipboard::custom_format_to_uti(" com.example.rune "));
    optional_text("uti_custom_invalid", clipboard::custom_format_to_uti("bad type/x"));
    optional_text("uti_custom_png", clipboard::custom_format_to_uti("image/png"));
    optional_text("uti_custom_unknown", clipboard::custom_format_to_uti("application/x-rune"));
    text("uti_reverse_png", &clipboard::uti_to_mime("public.png"));
    optional_text("drag_mime_png", drag_uti::mime_to_uti("image/png").map(|v| v.to_string()));
    optional_text("drag_ext_png", drag_uti::ext_to_uti("png").map(|v| v.to_string()));
    optional_text("drag_mime_unknown", drag_uti::mime_to_uti("application/x-rune").map(|v| v.to_string()));

    println!("constants={:08x},{},{}", DRAG_THRESHOLD.to_bits(), MAX_CUSTOM_DATA_BYTES, MAX_CUSTOM_DATA_ENTRIES);
    println!("support={},{},{}", supported(false), supported_overlay(), supported_overlay_backing(false, false, false));
    println!("support_reject={},{}", supported_overlay_backing(false, true, false), supported_overlay_backing(false, false, true));
    println!("threshold={}", past_threshold((0.0, 0.0), (3.0, 3.0), DRAG_THRESHOLD));

    let set = DragOperations::COPY.union(DragOperations::MOVE).with(DragOperation::Link);
    for (name, mods) in [
        ("none", Mods::default()),
        ("shift", Mods { shift: true, ..Mods::default() }),
        ("ctrl", Mods { ctrl: true, ..Mods::default() }),
        ("alt", Mods { alt: true, ..Mods::default() }),
        ("ctrl_shift", Mods { ctrl: true, shift: true, ..Mods::default() }),
    ] {
        let choice = set.resolve(mods).map(op_name).unwrap_or("none");
        text(&format!("resolve_{name}"), choice);
    }
    println!("ops_bits={}", set.union(DragOperations::ASK).intersection(DragOperations::ALL).contains(DragOperation::Link));

    let rgba = [255, 0, 0, 255, 0, 0, 0, 0, 255, 255, 255, 128];
    let encoded = rune_transfer::drag_out::encode_png(3, 1, &rgba).unwrap();
    line("png_codec", &encoded);
    let stored = rune_transfer::drag_out::encode_png_stored(1, 1, &[1, 2, 3, 4]).unwrap();
    line("png_stored", &stored);
    let image = DragImage::rgba(3, 1, &rgba).unwrap().size(3.0, 1.0).over_element();
    let frame = image.frame([0.0, 0.0, 20.0, 10.0], (4.0, 7.0), (3.0, 1.0));
    for (i, v) in frame.into_iter().enumerate() { bits(&format!("frame_element_{i}"), v); }
    let hot = DragImage::rgba(3, 1, &rgba).unwrap().hotspot(1.0, 0.5);
    let frame = hot.frame([0.0, 0.0, 20.0, 10.0], (4.0, 7.0), (3.0, 1.0));
    for (i, v) in frame.into_iter().enumerate() { bits(&format!("frame_hotspot_{i}"), v); }
    let mut at = DragImage::rgba(1, 1, &[0, 0, 0, 0]).unwrap().at_origin(8.0, 9.0);
    at.align_snapshot_to_bounds([0.0; 4], [1.0, 2.0, 4.0, 5.0], (20.0, 20.0));
    let frame = at.frame([0.0; 4], (20.0, 20.0), (1.0, 1.0));
    for (i, v) in frame.into_iter().enumerate() { bits(&format!("frame_aligned_{i}"), v); }

    // Generated geometry cases cover all placement modes, both size paths, and snapshot
    // alignment. Inputs are integer-derived so both languages receive identical f32 values.
    for i in 0u32..1024 {
        let x = ((i * 37 % 401) as i32 - 200) as f32 / 4.0;
        let y = ((i * 61 % 503) as i32 - 251) as f32 / 4.0;
        let w = ((i * 53 % 301) as i32 - 150) as f32 / 4.0;
        let h = ((i * 79 % 281) as i32 - 140) as f32 / 4.0;
        let press = (
            ((i * 43 % 271) as i32 - 135) as f32 / 4.0,
            ((i * 31 % 241) as i32 - 120) as f32 / 4.0,
        );
        let natural = ((i * 17 % 47 + 1) as f32 / 4.0, (i * 29 % 43 + 1) as f32 / 4.0);
        let explicit = ((i * 23 % 71) as f32 / 4.0, (i * 41 % 67) as f32 / 4.0);
        let bounds = [x, y, w, h];
        let mode = i % 6;
        let mut generated = DragImage::png(Vec::new());
        match mode {
            0 => {}
            1 => generated = generated.size(explicit.0, explicit.1),
            2 => generated = generated.over_element(),
            3 => generated = generated.size(explicit.0, explicit.1).over_element(),
            4 => generated = generated.hotspot(explicit.0, explicit.1),
            _ => {
                let align_rect = [0.0, 0.0, 10.0, 10.0];
                let align_bounds = if i % 2 == 0 { [1.0, 0.0, 10.0, 10.0] } else { align_rect };
                let align_press = if i % 3 == 0 { (20.0, 20.0) } else { (5.0, 5.0) };
                generated = generated.at_origin(explicit.0, explicit.1);
                generated.align_snapshot_to_bounds(align_rect, align_bounds, align_press);
            }
        }
        let frame = generated.frame(bounds, press, natural);
        println!(
            "frame_gen_{i}={:08x},{:08x},{:08x},{:08x}",
            frame[0].to_bits(), frame[1].to_bits(), frame[2].to_bits(), frame[3].to_bits()
        );
    }

    let flat = image.over(Color { r: 0.0, g: 0.0, b: 1.0, a: 1.0 }).unwrap();
    line("image_over", flat.png_data());

    let item = DragItem::new()
        .file("/tmp/example.txt")
        .text("hello")
        .url_with_title("https://example.com/a", "Example")
        .data("application/x-rune", vec![1, 2, 3])
        .data("application/x-rune", vec![4, 5])
        .allow(DragOperation::Move)
        .within_app();
    println!("item_empty={}", item.is_empty());
    text("item_path", &item.paths()[0].to_string_lossy());
    text("item_text", item.plain_text().unwrap());
    text("item_url", item.url_str().unwrap());
    text("item_title", item.url_title().unwrap());
    line("item_custom", item.data_for("application/x-rune").unwrap());
    println!("item_ops={},{}", item.offers(DragOperation::Copy), item.offers(DragOperation::Move));
    println!("item_within={}", item.drops_within_app());
    let start = DragOutStart { path: "row".into(), item, rect: [1.0, 2.0, 3.0, 4.0], bounds: [0.0, 0.0, 5.0, 6.0], press: (2.0, 3.0) };
    text("start_path", &start.path);
    println!("outcome_cancelled={}", DragOutcome::Cancelled == DragOutcome::Cancelled);

    let fallback_image = DragImage::png(vec![1, 2, 3]);
    let fallback = picture(&DragItem::new().opaque(Color::WHITE), Some(fallback_image.clone())).unwrap();
    line("picture_decode_fallback", fallback.png_data());
}
