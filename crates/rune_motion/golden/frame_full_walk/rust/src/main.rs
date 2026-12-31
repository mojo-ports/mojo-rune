// Rust reference driver for the frame full-walk golden. Mirrors ../mojo.mojo step for step.
// It runs the script of upstream present_dirty_matches_full_walk on the sparse fast path (Scene::new()),
// then a seeded 1,000-step tail. Every value is printed as f32 / f64 bit patterns in decimal.
use rune_motion::{
    Color, Corners, Curve, Easing, LayoutAnim, Mount, MotionTrace, NodeId, NodeSpec, Presented,
    Rect, Scene, SharedBuffer, Spring, TraceHeader, Transition, prop,
};

const SEED: u64 = 20_261_230;
const TAIL: u64 = 1_000;

struct Lcg(u64);

impl Lcg {
    fn next(&mut self) -> u64 {
        self.0 = (self.0 * 1_103_515_245 + 12_345) % 2_147_483_648;
        self.0 / 65_536
    }
}

fn rect_s(r: Rect) -> String {
    format!("{},{},{},{}", r.x.to_bits(), r.y.to_bits(), r.w.to_bits(), r.h.to_bits())
}

fn pres_s(p: &Presented) -> String {
    format!(
        "{} {} {} {},{},{},{} {},{}",
        p.node.0,
        rect_s(p.rect),
        p.opacity.to_bits(),
        p.fill.r.to_bits(),
        p.fill.g.to_bits(),
        p.fill.b.to_bits(),
        p.fill.a.to_bits(),
        p.transform.scale.x.to_bits(),
        p.transform.rotate.to_bits(),
    )
}

fn opt_rect(r: Option<Rect>) -> String {
    match r {
        Some(r) => rect_s(r),
        None => "-".to_string(),
    }
}

fn dump_ids(scene: &Scene, label: &str) {
    for k in 1..=30u64 {
        let id = NodeId(k);
        let p = match scene.presented(id) {
            Some(p) => pres_s(&p),
            None => "-".to_string(),
        };
        println!(
            "{label} id {k} contains {} presented {} exact {} world {} rest {}",
            scene.contains(id),
            p,
            opt_rect(scene.exact_rect(id)),
            opt_rect(scene.world(id)),
            opt_rect(scene.rest(id)),
        );
    }
}

fn step(scene: &mut Scene, t: f64, label: &str, full: bool) {
    let changed: Vec<Presented> = scene.frame_at(t).changed.to_vec();
    println!("step {label} changed {}", changed.len());
    for p in &changed {
        println!("changed {}", pres_s(p));
    }
    if full {
        dump_ids(scene, label);
    }
}

fn build(s: &mut Scene) {
    s.insert(NodeId(1), NodeSpec::new(Rect::new(0.0, 0.0, 500.0, 400.0)), Mount::Initial);
    s.insert(NodeId(2), NodeSpec::new(Rect::new(520.0, 0.0, 300.0, 400.0)), Mount::Initial);
    for p in 3..=8u64 {
        let root = if p <= 6 { NodeId(1) } else { NodeId(2) };
        s.insert(
            NodeId(p),
            NodeSpec::new(Rect::new(10.0, (p - 3) as f32 * 50.0, 200.0, 40.0))
                .parent(root)
                .transition(Transition::opacity()),
            Mount::Initial,
        );
    }
    for c in 9..=20u64 {
        let p = NodeId(3 + ((c - 9) % 6));
        s.insert(
            NodeId(c),
            NodeSpec::new(Rect::new(4.0, 4.0, 80.0, 16.0))
                .parent(p)
                .fill(Color::rgba(0.2, 0.3, 0.4, 1.0))
                .radius(Corners::all(4.0)),
            Mount::Initial,
        );
    }
    for g in 21..=30u64 {
        let c = NodeId(9 + ((g - 21) % 10));
        s.insert(NodeId(g), NodeSpec::new(Rect::new(2.0, 2.0, 20.0, 10.0)).parent(c), Mount::Initial);
    }
    s.set_ride_trailing(NodeId(9), true);
    s.set_ride_vertical(NodeId(10), 1.0);
}

fn main() {
    let mut scene = Scene::new();
    build(&mut scene);

    step(&mut scene, 0.0, "initial_mount", true);
    step(&mut scene, 1.0 / 120.0, "clean_frame_1", true);
    scene.present();
    println!("clean_present changed {}", scene.changed().len());
    dump_ids(&scene, "clean_present");

    scene.set(NodeId(12), prop::FILL, Color::rgba(0.8, 0.1, 0.2, 1.0));
    scene.set(NodeId(9), prop::RADIUS, Corners::all(8.0));
    step(&mut scene, 2.0 / 120.0, "sparse_paint_only_set", true);

    scene.set(NodeId(9), prop::FILL, Color::rgba(0.1, 0.9, 0.3, 1.0));
    scene.set_frame(NodeId(3), Rect::new(24.0, 0.0, 240.0, 48.0), LayoutAnim::new(Spring::SMOOTH));
    step(&mut scene, 3.0 / 120.0, "child_paint_dirty_before_parent_dirty", true);
    step(&mut scene, 4.0 / 120.0, "cascading_spring_tick", true);

    let buf = SharedBuffer::default();
    let hdr = TraceHeader { launch: "test".into(), width: 800.0, height: 600.0, hz: 120.0, scale: 1.0 };
    scene.set_trace(Some(MotionTrace::new(buf.clone(), &hdr).unwrap()));
    step(&mut scene, 5.0 / 120.0, "trace_enabled_dirty_all", true);
    scene.land_frame(NodeId(5), Rect::new(18.0, 102.0, 200.0, 40.0));
    scene.set(NodeId(14), prop::RADIUS, Corners::all(6.0));
    scene.present();
    dump_ids(&scene, "present_after_frame");

    for k in 6..120u64 {
        step(&mut scene, k as f64 / 120.0, &format!("settling {k}"), false);
    }
    dump_ids(&scene, "settled");
    scene.remove(NodeId(8));
    for k in 0..40u64 {
        step(&mut scene, 1.1 + k as f64 / 120.0, &format!("exit {k}"), false);
    }
    scene.unmount(NodeId(7));
    scene.set_pixel_scale(2.0);
    step(&mut scene, 2.0, "unmount_pixel_scale", true);
    scene.set(NodeId(11), prop::FILL, Color::rgba(0.5, 0.5, 0.5, 1.0));
    scene.shrink_to_live();
    step(&mut scene, 2.01, "shrink_to_live", true);

    scene.animate(NodeId(11), prop::RADIUS, Corners::all(12.0), Curve::tween(0.1, Easing::EASE_OUT));
    step(&mut scene, 2.02, "timed_radius_start", true);
    step(&mut scene, 2.05, "timed_radius_mid", true);

    // Seeded tail: set, animate, set_frame, land_frame, remove, insert, pixel scale, shrink_to_live.
    let mut rng = Lcg(SEED);
    let scales = [1.0f32, 1.5, 2.0];
    let mut live: Vec<u64> = (3..=30u64).collect();
    let mut next_id: u64 = 31;
    let spring = Spring::new(0.35, 0.0);
    let mut t = 2.05f64;
    for i in 0..TAIL {
        let r = rng.next() % 100;
        let label = format!("tail {i}");
        if r < 15 && !live.is_empty() {
            let k = (rng.next() as usize) % live.len();
            let c = |v: u64| (v % 100) as f32 / 100.0;
            let fill = Color::rgba(c(rng.next()), c(rng.next()), c(rng.next()), 1.0);
            scene.set(NodeId(live[k]), prop::FILL, fill);
        } else if r < 25 && !live.is_empty() {
            let k = (rng.next() as usize) % live.len();
            let v = (rng.next() % 40) as f32;
            scene.animate(NodeId(live[k]), prop::RADIUS, Corners::all(v), Curve::tween(0.2, Easing::EASE_OUT));
        } else if r < 35 && !live.is_empty() {
            let k = (rng.next() as usize) % live.len();
            let x = (rng.next() % 700) as f32;
            let y = (rng.next() % 500) as f32;
            scene.set_frame(NodeId(live[k]), Rect::new(x, y, 120.0, 30.0), LayoutAnim::new(spring));
        } else if r < 45 && !live.is_empty() {
            let k = (rng.next() as usize) % live.len();
            let x = (rng.next() % 700) as f32;
            let y = (rng.next() % 500) as f32;
            scene.land_frame(NodeId(live[k]), Rect::new(x, y, 120.0, 30.0));
        } else if r < 50 && !live.is_empty() {
            let k = (rng.next() as usize) % live.len();
            let target = (rng.next() % 100) as f32 / 100.0;
            scene.animate(NodeId(live[k]), prop::OPACITY, target, spring);
        } else if r < 55 && live.len() > 10 {
            let k = (rng.next() as usize) % live.len();
            let id = live.swap_remove(k);
            scene.remove(NodeId(id));
        } else if r < 62 && live.len() < 60 {
            let id = next_id;
            next_id += 1;
            let x = (rng.next() % 500) as f32;
            let y = (rng.next() % 400) as f32;
            let w = (20 + rng.next() % 100) as f32;
            let h = (10 + rng.next() % 40) as f32;
            scene.insert(NodeId(id), NodeSpec::new(Rect::new(x, y, w, h)).parent(NodeId(1)), Mount::Initial);
            live.push(id);
        } else if r < 65 {
            scene.set_pixel_scale(scales[(rng.next() % 3) as usize]);
        } else if r < 70 {
            scene.shrink_to_live();
        }
        t += 1.0 / 120.0;
        let full = i % 50 == 49;
        step(&mut scene, t, &label, full);
        if i % 5 == 4 {
            scene.present();
        }
    }
    dump_ids(&scene, "tail_end");
    // Dropping the trace flushes its buffered writer; the last frames are only in the buffer until then.
    scene.set_trace(None);
    print!("{}", buf.contents());
}
