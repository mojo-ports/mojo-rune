fn is_zero_width_format_control(c: char) -> bool {
    matches!(c as u32, 0x00AD | 0x061C | 0x200B | 0x200E | 0x200F | 0xFEFF)
        || (0x202A..=0x202E).contains(&(c as u32))
        || (0x2060..=0x2064).contains(&(c as u32))
        || (0x2066..=0x2069).contains(&(c as u32))
}

fn is_pad(s: &str) -> bool {
    !s.is_empty() && s.chars().all(|c| c.is_whitespace() || is_zero_width_format_control(c))
}

fn quantized(ascent: f32, descent: f32, line: f32) -> (f32, f32) {
    let (a, d) = (ascent.round(), descent.round());
    let over = a + ((line - a - d) / 2.0).floor();
    (over, line - over)
}

fn fit(a: f32, d: f32, own: f32, over: f32, under: f32) -> Option<f32> {
    let strut = quantized(a, d, own);
    if strut.0 <= over && strut.1 <= under {
        return None;
    }
    let mut k = ((own - a - d) / 2.0).floor();
    for _ in 0..64 {
        let low = a + d + 2.0 * k;
        let height = own.min(under + a + k).min(low + 2.0 - 1.0 / 64.0);
        if a + k <= over && height >= low + 1.0e-3 && height > 0.0 {
            return Some(height);
        }
        k -= 1.0;
    }
    Some(0.0)
}

fn fit_for_size(size_pt: f32, style_size: f32, line: f32, strut: (f32, f32)) -> Option<f32> {
    let size_px = size_pt;
    let style_px = style_size;
    let edges = quantized(strut.0 * style_px, strut.1 * style_px, line);
    fit(
        (strut.0 * size_px).round(),
        (strut.1 * size_px).round(),
        line / style_px * size_px,
        edges.0,
        edges.1,
    )
}

fn main() {
    let cases = ["", " ", "\u{000b}", "\u{200b}", "\u{202f}", "\u{2066}", "\u{00a0}", "é", "x"];
    print!("pad");
    for s in cases {
        print!(" {}", u8::from(is_pad(s)));
    }
    println!();

    let strut = (10.0 / 14.0, 3.0 / 14.0);
    let rooms = [(0, 1, 13.5), (1, 4, 9.6)];
    let fitted: Vec<_> = rooms
        .iter()
        .filter_map(|(start, end, size)| {
            fit_for_size(*size, 14.0, 15.0, strut).map(|height| (*start, *end, height))
        })
        .collect();
    print!("fit {}", fitted.len());
    for (start, end, height) in fitted {
        print!(" {start}:{end}:{height:.1}");
    }
    println!(" 0");
    print!("rooms 0 {}", rooms.len());
    for (start, end, size) in rooms {
        print!(" {start}:{end}:{size}");
    }
    println!();
    let mut map_ranges = Vec::new();
    for i in 0..10 {
        let size = if i % 2 == 0 { 13.5 } else { 9.6 };
        map_ranges.push((i * 2, i * 2 + 1, size));
    }
    let map_fit_count = map_ranges
        .iter()
        .filter(|(_, _, size)| fit_for_size(*size, 14.0, 15.0, strut).is_some())
        .count();
    let contains_zero = map_ranges.iter().any(|(a, b, _)| *a <= 0 && 0 < *b);
    let contains_one = map_ranges.iter().any(|(a, b, _)| *a <= 1 && 1 < *b);
    let overlaps_zero = map_ranges.iter().any(|(a, b, _)| *a < 1 && 0 < *b);
    let overlaps_one = map_ranges.iter().any(|(a, b, _)| *a < 2 && 1 < *b);
    println!(
        "map 1 {} {map_fit_count} 0 {} {} {} {}",
        map_ranges.len(),
        u8::from(contains_zero),
        u8::from(contains_one),
        u8::from(overlaps_zero),
        u8::from(overlaps_one),
    );
    let post_fits: Vec<(usize, usize, f32)> = Vec::new();
    println!("post {}", post_fits.len());
}
