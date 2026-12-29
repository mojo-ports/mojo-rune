// Golden printer for the zoom/pan geometry port (step 133.31). Includes the upstream geometry.rs
// unchanged and prints every public operation over generated inputs. Floats are printed as their
// f32 bit pattern (NaN as `nan`), so the output can be compared byte for byte with golden.mojo.
// Built and run by run.sh in this directory.

#[path = "../../../../upstream/src/crates/rune-headless/src/zoom_pan/geometry.rs"]
#[allow(dead_code)]
mod geometry;

use geometry::{clamp_axis, CanvasBounds, QuarterTurn, ZoomFitMode, ZoomPanGeom, ZoomPanView};

struct G(u64);

impl G {
    fn n(&mut self) -> u64 {
        self.0 = (self.0 * 1103515245 + 12345) % 2147483648;
        self.0
    }

    fn v(&mut self) -> f32 {
        match self.n() % 24 {
            0 => 0.0,
            1 => -0.0,
            2 => f32::NAN,
            3 => f32::INFINITY,
            4 => f32::NEG_INFINITY,
            _ => ((self.n() % 4001) as f32 - 2000.0) / 16.0,
        }
    }
}

fn b(x: f32) -> String {
    if x.is_nan() { "nan".to_string() } else { x.to_bits().to_string() }
}

fn xy(p: [f32; 2]) -> String {
    format!("{} {}", b(p[0]), b(p[1]))
}

fn xywh(r: [f32; 4]) -> String {
    format!("{} {} {} {}", b(r[0]), b(r[1]), b(r[2]), b(r[3]))
}

fn pl(r: (f32, [f32; 2])) -> String {
    format!("{} {}", b(r.0), xy(r.1))
}

fn opt(r: Option<(f32, [f32; 2])>) -> String {
    match r {
        Some(x) => format!("S {}", pl(x)),
        None => "none".to_string(),
    }
}

fn bo(x: bool) -> String {
    if x { "1".to_string() } else { "0".to_string() }
}

fn main() {
    let mut g = G(20260102);
    for _ in 0..1500 {
        let content = [g.v(), g.v()];
        let viewport = [g.v(), g.v()];
        let padding = g.v();
        let min_scale = g.v();
        let max_scale = g.v();
        let grows = g.n() % 2 == 0;
        let bounds = match g.n() % 3 {
            0 => CanvasBounds::Bounded,
            1 => CanvasBounds::BoundedToViewport,
            _ => CanvasBounds::Unbounded,
        };
        let geom = ZoomPanGeom { content, viewport, padding, min_scale, max_scale, grows, bounds };
        let scale = g.v();
        let pan = [g.v(), g.v()];
        let at = [g.v(), g.v()];
        let target = g.v();
        let anchor = [g.v(), g.v()];
        let from_pan = [g.v(), g.v()];
        let from_scale = g.v();
        let world = [g.v(), g.v(), g.v(), g.v()];
        let tk = (g.n() % 6) as i32 - 2;
        let turn = QuarterTurn::from_turns(tk);
        let mode = if g.n() % 2 == 0 { ZoomFitMode::Fit } else { ZoomFitMode::Fill };
        let view = if g.n() % 2 == 0 {
            ZoomPanView::Fit
        } else {
            ZoomPanView::Held { scale, pan }
        };
        let turn2 = QuarterTurn::from_turns((g.n() % 7) as i32 - 3);
        let sz = [g.v(), g.v()];
        let off = g.v();
        let size = g.v();
        let vp = g.v();

        let ub = ZoomPanGeom::unbounded(viewport);
        println!("unbounded {} {}", xy(ub.room()), b(ub.fit_scale()));
        println!("room {}", xy(geom.room()));
        println!("rotated {}", xy(geom.rotated_content(turn)));
        println!("clamp_scale {}", b(geom.clamp_scale(scale)));
        println!("fit_scale {}", b(geom.fit_scale()));
        println!("fit_scale_with {}", b(geom.fit_scale_with(mode, turn)));
        println!("fit_rect {}", pl(geom.fit_rect(world)));
        println!("fit_rect_rotated {}", pl(geom.fit_rect_rotated(world, turn)));
        println!("clamp_pan {}", xy(geom.clamp_pan(scale, pan)));
        println!("clamp_pan_rotated {}", xy(geom.clamp_pan_rotated(scale, pan, turn)));
        println!("resolve {}", pl(geom.resolve(view)));
        println!("resolve_with {}", pl(geom.resolve_with(view, mode, turn)));
        println!("content_origin {}", xy(geom.content_origin(scale)));
        println!("content_origin_rotated {}", xy(geom.content_origin_rotated(scale, turn)));
        println!("content_rect {}", xywh(geom.content_rect(scale, pan)));
        println!("content_rect_rotated {}", xywh(geom.content_rect_rotated(scale, pan, turn)));
        println!("screen_to_world {}", xy(geom.screen_to_world(scale, pan, at)));
        println!("screen_to_world_rotated {}", xy(geom.screen_to_world_rotated(scale, pan, at, turn)));
        println!("world_to_screen {}", xy(geom.world_to_screen(scale, pan, at)));
        println!("world_to_screen_rotated {}", xy(geom.world_to_screen_rotated(scale, pan, at, turn)));
        println!("zoom_about {}", opt(geom.zoom_about(from_scale, from_pan, target, anchor)));
        println!(
            "zoom_about_rotated {}",
            opt(geom.zoom_about_rotated(from_scale, from_pan, target, anchor, turn))
        );
        println!("overflows {}", bo(geom.overflows(scale)));
        println!("overflows_rotated {}", bo(geom.overflows_rotated(scale, turn)));
        println!("clamp_axis {}", b(clamp_axis(off, size, vp)));
        println!(
            "turn {} {} {} {} {}",
            turn.turns(),
            turn.cw().turns(),
            turn.ccw().turns(),
            turn.inverse().turns(),
            turn.delta_to(turn2).turns()
        );
        println!(
            "turn_deg {} {} {}",
            b(turn.degrees()),
            b(turn.radians()),
            bo(turn.swaps_axes())
        );
        println!("turn_rotated_size {}", xy(turn.rotated_size(sz)));
        println!("turn_rotate_vec {}", xy(turn.rotate_vec(at)));
        println!("turn2_rotate_vec {}", xy(turn2.rotate_vec(pan)));
    }
}
