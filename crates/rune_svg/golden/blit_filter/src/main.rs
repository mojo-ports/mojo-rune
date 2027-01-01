// Blit filter golden (step 69.17): Rust reference for blit/mod.rs filter stage. Renders each SVG in
// CASES through the public rune-svg API at 32 px and prints the size and the straight RGBA bytes as
// hex, one line per row. main.mojo prints the same text; run.sh diffs them and the diff must be empty.
use rune_svg::{SvgOptions, render_svg_rgba};

const PX: u32 = 32;

const CASES: &[&str] = &[
    r##"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 10 10"><defs><filter id="f"><feGaussianBlur stdDeviation="0.5"/></filter></defs><rect x="2" y="2" width="5" height="5" fill="#3366cc" filter="url(#f)"/></svg>"##,
    r##"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 10 10"><defs><filter id="f"><feOffset dx="1.5" dy="1"/></filter></defs><rect x="2" y="2" width="5" height="5" fill="#3366cc" filter="url(#f)"/></svg>"##,
    r##"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 10 10"><defs><filter id="f"><feFlood flood-color="#ff8800" flood-opacity="0.6"/></filter></defs><rect x="2" y="2" width="5" height="5" fill="#3366cc" filter="url(#f)"/></svg>"##,
    r##"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 10 10"><defs><filter id="f"><feColorMatrix type="saturate" values="0.2"/></filter></defs><rect x="2" y="2" width="5" height="5" fill="#3366cc" filter="url(#f)"/></svg>"##,
    r##"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 10 10"><defs><filter id="f"><feFlood flood-color="red" result="a"/><feBlend in="SourceGraphic" in2="a" mode="multiply"/></filter></defs><rect x="2" y="2" width="5" height="5" fill="#3366cc" filter="url(#f)"/></svg>"##,
    r##"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 10 10"><defs><filter id="f"><feFlood flood-color="red" result="a"/><feComposite in="SourceGraphic" in2="a" operator="xor"/></filter></defs><rect x="2" y="2" width="5" height="5" fill="#3366cc" filter="url(#f)"/></svg>"##,
    r##"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 10 10"><defs><filter id="f"><feOffset dx="2" dy="2" result="o"/><feMerge><feMergeNode in="o"/><feMergeNode in="SourceGraphic"/></feMerge></filter></defs><rect x="2" y="2" width="5" height="5" fill="#3366cc" filter="url(#f)"/></svg>"##,
    r##"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 10 10"><defs><filter id="f"><feDropShadow dx="1" dy="1" stdDeviation="0.5" flood-color="black" flood-opacity="0.5"/></filter></defs><rect x="2" y="2" width="5" height="5" fill="#3366cc" filter="url(#f)"/></svg>"##,
    r##"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 10 10"><defs><filter id="f"><feImage xlink:href="#s"/></filter></defs><rect id="s" x="0" y="0" width="3" height="3" fill="lime"/><rect x="2" y="2" width="5" height="5" fill="#3366cc" filter="url(#f)"/></svg>"##,
    r##"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 10 10"><defs><filter id="f"><feImage xlink:href="data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAYAAABytg0kAAAAFElEQVR4nGP4z8Dwn4GBgYEBRAAAIQ0D/Zb0OQQAAAAASUVORK5CYII=" x="1" y="1" width="6" height="6"/></filter></defs><rect x="2" y="2" width="5" height="5" fill="#3366cc" filter="url(#f)"/></svg>"##,
    r##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><defs><filter id="f"><feGaussianBlur stdDeviation="0.4"/></filter><clipPath id="c"><circle cx="5" cy="5" r="2.5"/></clipPath></defs><rect x="1" y="1" width="8" height="8" fill="blue" filter="url(#f)" clip-path="url(#c)"/></svg>"##,
    r##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><defs><filter id="f"><feOffset dx="2" dy="0"/></filter><mask id="m"><rect width="10" height="5" fill="white"/></mask></defs><rect x="1" y="1" width="6" height="8" fill="green" filter="url(#f)" mask="url(#m)"/></svg>"##,
    r##"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 10 10"><defs><filter id="g"><feFlood flood-color="orange"/></filter><filter id="f"><feImage xlink:href="#s"/></filter></defs><g id="s" filter="url(#g)"><rect x="0" y="0" width="4" height="4" fill="red"/></g><rect x="2" y="2" width="5" height="5" fill="#3366cc" filter="url(#f)"/></svg>"##,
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
