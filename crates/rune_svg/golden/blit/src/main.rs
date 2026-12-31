// Blit golden (step 69.12): Rust reference for blit/mod.rs and blit/paint.rs. Renders each SVG in
// CASES through the public rune-svg API at 32 px and prints the size and the straight RGBA bytes as
// hex, one line per row. main.mojo prints the same text; run.sh diffs them and the diff must be empty.
use rune_svg::{SvgOptions, render_svg_rgba};

const PX: u32 = 32;

const CASES: &[&str] = &[
    r##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><rect x="1" y="1" width="6" height="6" fill="#3366cc" fill-opacity="0.5"/></svg>"##,
    r##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><path d="M1 5 C 3 0 7 10 9 5" fill="none" stroke="red" stroke-width="1.5" stroke-dasharray="2 1"/></svg>"##,
    r##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><path d="M1 1 L9 1 L9 9" fill="none" stroke="green" stroke-width="2" stroke-dasharray="3" stroke-dashoffset="1"/></svg>"##,
    r##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><defs><linearGradient id="g" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#ff0000"/><stop offset="1" stop-color="#0000ff" stop-opacity="0.5"/></linearGradient></defs><circle cx="5" cy="5" r="4" fill="url(#g)"/></svg>"##,
    r##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><defs><radialGradient id="r"><stop offset="0" stop-color="#ffffff"/><stop offset="1" stop-color="#000000"/></radialGradient></defs><circle cx="5" cy="5" r="4" fill="none" stroke="url(#r)" stroke-width="2"/></svg>"##,
    r##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><defs><pattern id="p" width="2" height="2" patternUnits="userSpaceOnUse"><rect width="1" height="1" fill="green"/></pattern></defs><rect width="10" height="10" fill="url(#p)"/></svg>"##,
    r##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><defs><clipPath id="c"><circle cx="5" cy="5" r="3"/></clipPath></defs><rect width="10" height="10" fill="blue" clip-path="url(#c)"/></svg>"##,
    r##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><defs><mask id="m"><rect width="10" height="5" fill="white"/></mask></defs><rect width="10" height="10" fill="black" mask="url(#m)"/></svg>"##,
    r##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><g opacity="0.5"><rect width="6" height="6" fill="red"/><rect x="3" y="3" width="6" height="6" fill="blue" style="mix-blend-mode:multiply"/></g></svg>"##,
    r##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><rect x="2" y="2" width="6" height="6" fill="yellow" stroke="black" stroke-width="2" paint-order="stroke"/></svg>"##,
    r##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><polyline points="1,1 5,9 9,1" fill="none" stroke="purple" stroke-width="2" stroke-linejoin="round" stroke-linecap="round"/></svg>"##,
    r##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><rect x="2" y="2" width="5" height="5" transform="skewX(20) rotate(10)" fill="#808080" stroke="#202020" stroke-width="0.5"/></svg>"##,
    r##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><defs><pattern id="p" width="3" height="3" patternUnits="userSpaceOnUse"><circle cx="1.5" cy="1.5" r="1" fill="orange"/></pattern></defs><path d="M1 5 L9 5" fill="none" stroke="url(#p)" stroke-width="3"/></svg>"##,
];

fn main() {
    let opts = SvgOptions::default();
    for (i, case) in CASES.iter().enumerate() {
        println!("CASE {i}");
        match render_svg_rgba(case.as_bytes(), PX, &opts) {
            Ok((w, h, _intrinsic, rgba)) => {
                println!("size {w} {h}");
                let row = (w as usize) * 4;
                for y in 0..(h as usize) {
                    let mut s = String::with_capacity(row * 2);
                    for b in &rgba[y * row..(y + 1) * row] {
                        s.push_str(&format!("{:02x}", b));
                    }
                    println!("{s}");
                }
            }
            Err(e) => println!("error {e:?}"),
        }
    }
}
