// Rust reference driver for the compaction golden. Mirrors ../mojo.mojo step for step.
// Built against upstream rune-motion through a relative path.
//
// Each checkpoint (after every shrink_to_live, and every 2,500 steps) prints a header, one line per
// live node with its NodeId and presented values (f32 bit patterns, decimal), and a draw-order line.
// No box numbers or internal slot / track indices are printed. The draw order is the NodeId order
// of `FrameOutput.changed` for the frame just computed (parents before children); upstream exposes
// no public full draw-order accessor.
use rune_motion::{LayoutAnim, Mount, NodeId, NodeSpec, Rect, Scene, Spring, prop};

const STEPS: u64 = 10_000;
const SEED: u64 = 20_261_228;

struct Lcg(u64);

impl Lcg {
    fn next(&mut self) -> u64 {
        self.0 = (self.0 * 1_103_515_245 + 12_345) % 2_147_483_648;
        self.0 / 65_536
    }
}

fn dump(scene: &Scene, live: &[u64], order: &[u64], tag: &str, step: u64) {
    println!("{tag} {step} live={}", live.len());
    for id in live {
        match scene.presented(NodeId(*id)) {
            Some(p) => println!(
                "node {id} x={} y={} opacity={} scale={},{} rotation={} fill={},{},{},{}",
                p.rect.x.to_bits(),
                p.rect.y.to_bits(),
                p.opacity.to_bits(),
                p.transform.scale.x.to_bits(),
                p.transform.scale.y.to_bits(),
                p.transform.rotate.to_bits(),
                p.fill.r.to_bits(),
                p.fill.g.to_bits(),
                p.fill.b.to_bits(),
                p.fill.a.to_bits(),
            ),
            None => println!("node {id} absent"),
        }
    }
    let ids: Vec<String> = order.iter().map(|i| i.to_string()).collect();
    println!("order {}", ids.join(","));
}

fn main() {
    let mut rng = Lcg(SEED);
    let mut scene = Scene::new();
    let root = NodeId(1);
    scene.insert(root, NodeSpec::new(Rect::new(0.0, 0.0, 800.0, 600.0)), Mount::Initial);
    let spring = Spring::new(0.35, 0.0);
    let mut live: Vec<u64> = Vec::new();
    let mut next_id: u64 = 2;
    let mut t: f64 = 0.0;
    for step in 1..=STEPS {
        let r = rng.next() % 100;
        let mut shrunk = false;
        if r < 30 && live.len() < 300 {
            let id = next_id;
            next_id += 1;
            let x = (rng.next() % 700) as f32;
            let y = (rng.next() % 500) as f32;
            let w = (20 + rng.next() % 100) as f32;
            let h = (10 + rng.next() % 40) as f32;
            let mount = if rng.next() % 2 == 0 { Mount::Initial } else { Mount::Animated };
            scene.insert(NodeId(id), NodeSpec::new(Rect::new(x, y, w, h)).parent(root), mount);
            live.push(id);
        } else if r < 50 && !live.is_empty() {
            let k = (rng.next() as usize) % live.len();
            let id = live.swap_remove(k);
            scene.remove(NodeId(id));
        } else if r < 65 && !live.is_empty() {
            let k = (rng.next() as usize) % live.len();
            let x = (rng.next() % 700) as f32;
            let y = (rng.next() % 500) as f32;
            scene.set_frame(NodeId(live[k]), Rect::new(x, y, 120.0, 30.0), LayoutAnim::new(spring));
        } else if r < 75 && !live.is_empty() {
            let k = (rng.next() as usize) % live.len();
            let target = (rng.next() % 100) as f32 / 100.0;
            scene.animate(NodeId(live[k]), prop::OPACITY, target, spring);
        } else if r < 80 {
            scene.shrink_to_live();
            shrunk = true;
        }
        t += 1.0 / 60.0;
        let order: Vec<u64> = scene.frame_at(t).changed.iter().map(|p| p.node.0).collect();
        if shrunk {
            dump(&scene, &live, &order, "shrink", step);
        }
        if step % 2500 == 0 {
            dump(&scene, &live, &order, "dump", step);
        }
    }
    println!("done live={} len={}", live.len(), scene.len());
}
