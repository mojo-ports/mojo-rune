// Rust reference driver for the layout and matched-geometry golden. Mirrors ../mojo.mojo step for step.
// Seeded op script: set_frame (instant and spring) on parents and leaves, match_geometry between two
// live nodes, and frame_at ticks. Every 100 steps it prints each live node's presented values (f32 bit
// patterns) and the draw order of the frame just computed.
use rune_motion::{LayoutAnim, Mount, NodeId, NodeSpec, Rect, Scene, Spring};

const STEPS: u64 = 3_000;
const SEED: u64 = 20_261_228;
const NODES: u64 = 40;

struct Lcg(u64);

impl Lcg {
    fn next(&mut self) -> u64 {
        self.0 = (self.0 * 1_103_515_245 + 12_345) % 2_147_483_648;
        self.0 / 65_536
    }
}

fn dump(scene: &Scene, live: &[u64], order: &[u64], step: u64) {
    println!("dump {step} live={}", live.len());
    for id in live {
        match scene.presented(NodeId(*id)) {
            Some(p) => println!(
                "node {id} x={} y={} w={} h={} opacity={} scale={},{} rotation={} fill={},{},{},{}",
                p.rect.x.to_bits(),
                p.rect.y.to_bits(),
                p.rect.w.to_bits(),
                p.rect.h.to_bits(),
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
    for id in 2..(2 + NODES) {
        let x = (rng.next() % 700) as f32;
        let y = (rng.next() % 500) as f32;
        let w = (20 + rng.next() % 100) as f32;
        let h = (10 + rng.next() % 40) as f32;
        let mount = if rng.next() % 2 == 0 { Mount::Initial } else { Mount::Animated };
        scene.insert(NodeId(id), NodeSpec::new(Rect::new(x, y, w, h)).parent(root), mount);
        live.push(id);
    }
    let mut t: f64 = 0.0;
    for step in 1..=STEPS {
        let r = rng.next() % 100;
        let k = (rng.next() as usize) % live.len();
        let id = live[k];
        if r < 20 {
            let x = (rng.next() % 700) as f32;
            let y = (rng.next() % 500) as f32;
            scene.set_frame(NodeId(id), Rect::new(x, y, 120.0, 30.0), LayoutAnim::INSTANT);
        } else if r < 45 {
            let x = (rng.next() % 700) as f32;
            let y = (rng.next() % 500) as f32;
            let w = (20 + rng.next() % 200) as f32;
            scene.set_frame(NodeId(id), Rect::new(x, y, w, 30.0), LayoutAnim::new(spring));
        } else if r < 55 {
            let j = (rng.next() as usize) % live.len();
            let to = live[j];
            if to != id {
                scene.match_geometry(NodeId(id), NodeId(to), LayoutAnim::new(spring));
            }
        } else if r < 62 {
            let w = (300 + rng.next() % 300) as f32;
            scene.set_frame(root, Rect::new(0.0, 0.0, w, 600.0), LayoutAnim::INSTANT);
        }
        t += 1.0 / 60.0;
        let order: Vec<u64> = scene.frame_at(t).changed.iter().map(|p| p.node.0).collect();
        if step % 100 == 0 {
            dump(&scene, &live, &order, step);
        }
    }
    println!("done live={} len={}", live.len(), scene.len());
}
