#!/bin/sh
# Rust reference renders for the golden scenes (part 76.1 and later). Usage:
#   sh rust_ref.sh <outdir> <scene-name>...     (scene names without .scene, e.g. glyph_rest)
# Writes <outdir>/<name>.bgra from the real rune-cpu-boot `paint` (1 thread). The upstream/ tree is
# copied to a scratch workspace and never edited; the scratch copy gets a golden entry point
# (`golden_paint_scene`) that builds a `Scene` with an explicit `lcd` flag and glyph pages.
set -eu
dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo=$(CDPATH= cd -- "$dir/../../.." && pwd)
out=$1
shift
mkdir -p "$out"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
ws="$tmp/ws"
mkdir -p "$ws"
rsync -a --exclude target "$repo/upstream/src/" "$ws/"
crate="$ws/crates/rune-cpu-boot"
cat >> "$crate/src/lib.rs" <<'RS'
// Scratch-only golden entry point (port/raster/golden_run/rust_ref.sh).
pub fn golden_paint_scene(instances: &[Instance], pages: Vec<Vec<u8>>, size: (u32, u32), clear: [f32; 4], lcd: bool, dither: bool) -> Vec<u8> {
    let glyph_pages: SmallPages<std::borrow::Cow<'_, [u8]>, 4> = pages.into_iter().map(std::borrow::Cow::Owned).collect();
    let images: SmallPages<Image<'_>, 4> = std::iter::empty().collect();
    let scene = Scene {
        instances, glyph_pages, outlines: None, images, size, clear, lcd, srgb_blend: true, native_surfaces: false,
        compositor: false, smoothing: None, atlas_resets: 0, fade_stops: [0.0; 2], backdrop_filters: &[], backdrop_filter_offset: 0,
        effect_backdrops: &[], root_instances: instances, root_index_offset: 0, origin: [0.0; 2], in_layer: false,
        effects_unchanged: false, cpu_effects: false, degraded: false, dither, spatial_nodes: &[SpatialNode::IDENTITY],
    };
    let mut buf = vec![0u8; (size.0 as usize) * (size.1 as usize) * 4];
    paint(&scene, &mut Target::new(&mut buf, size.0, size.1), 1).expect("paint");
    buf
}
RS
mkdir -p "$crate/examples"
cat > "$crate/examples/scene_ref.rs" <<'RS'
// Renders a `.scene` file (golden_run/gen_scenes.py format) with the real rune-cpu-boot paint.
use rune_cpu_boot::golden_paint_scene;
use rune_paint::Instance;

const ATLAS_SIZE: usize = 2048;

fn hex(s: &str) -> u32 {
    u32::from_str_radix(s, 16).expect("hex word")
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let text = std::fs::read_to_string(&args[1]).expect("scene file");
    let mut lines = text.split('\n');
    let head: Vec<&str> = lines.next().expect("header").split(' ').collect();
    let w: u32 = head[0].parse().expect("w");
    let h: u32 = head[1].parse().expect("h");
    let mut clear = [0f32; 4];
    for k in 0..4 {
        clear[k] = head[2 + k].parse::<f64>().expect("clear") as f32;
    }
    let flags: u32 = if head.len() > 6 { head[6].parse().expect("flags") } else { 0 };
    let mut insts = Vec::new();
    let mut pages: Vec<Vec<u8>> = Vec::new();
    for ln in lines {
        if ln.trim().is_empty() {
            continue;
        }
        let ws: Vec<&str> = ln.split(' ').collect();
        if ws[0] == "mask" {
            let page: usize = ws[1].parse().expect("page");
            let x: usize = ws[2].parse().expect("x");
            let y: usize = ws[3].parse().expect("y");
            while pages.len() <= page {
                pages.push(vec![0u8; ATLAS_SIZE * ATLAS_SIZE]);
            }
            for k in 4..ws.len() {
                pages[page][y * ATLAS_SIZE + x + k - 4] = u8::from_str_radix(ws[k], 16).expect("mask byte");
            }
            continue;
        }
        let mut f = [0f32; 28];
        for k in 0..28 {
            f[k] = f32::from_bits(hex(ws[k]));
        }
        let mut u = [0u32; 4];
        for k in 0..4 {
            u[k] = hex(ws[28 + k]);
        }
        let v4 = |o: usize| [f[o], f[o + 1], f[o + 2], f[o + 3]];
        insts.push(Instance {
            rect: v4(0), radii: v4(4), fill: v4(8), border: v4(12), params: v4(16), uv: v4(20), clip: v4(24), fade: u,
        });
    }
    let buf = golden_paint_scene(&insts, pages, (w, h), clear, flags & 2 != 0, flags & 1 != 0);
    std::fs::write(&args[2], buf).expect("write");
}
RS
(cd "$crate" && CARGO_TARGET_DIR="$tmp/target" cargo build --offline --locked -q --example scene_ref) >/dev/null
bin="$tmp/target/debug/examples/scene_ref"
for name in "$@"; do
    "$bin" "$dir/scenes/$name.scene" "$out/$name.bgra"
done
