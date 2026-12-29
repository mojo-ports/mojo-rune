// Golden Rust printer for rune_motion 58.3 N3 (intern tables).
//
// The real upstream file `scene/intern.rs` is mounted unchanged. The Scene-side types it refers to
// (Scene, Node, RestingNode, Presence, PresenceSlot, the phase and storage helpers, and the
// Transition / Effect / value / spring types) are minimal stubs with the same field shapes, because
// the rest of the crate is not needed to test the tables.
// Output: one line per operation; the Mojo driver prints the same lines.
#![allow(dead_code, unused, private_interfaces)]

mod props {
    #[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
    pub struct NodeId(pub u64);
}

mod spring {
    #[derive(Clone, Copy, Debug, PartialEq)]
    pub struct Spring {
        pub duration: f32,
        pub bounce: f32,
    }
    #[derive(Clone, Copy, Debug, PartialEq)]
    pub struct SpringPair {
        pub enter: Spring,
        pub exit: Spring,
    }
}

mod tokens {
    pub mod pair {
        use crate::spring::{Spring, SpringPair};
        pub const SETTLE: SpringPair = SpringPair {
            enter: Spring { duration: 0.3, bounce: 0.0 },
            exit: Spring { duration: 0.24, bounce: 0.0 },
        };
    }
}

mod store {
    pub type FxMap<K, V> =
        std::collections::HashMap<K, V, std::hash::BuildHasherDefault<std::collections::hash_map::DefaultHasher>>;
}

mod value {
    #[derive(Clone, Copy, Debug, PartialEq)]
    pub struct Vec2 {
        pub x: f32,
        pub y: f32,
    }
    #[derive(Clone, Copy, Debug, PartialEq)]
    pub struct Corners(pub [f32; 4]);
    impl Corners {
        pub const ZERO: Corners = Corners([0.0; 4]);
    }
    #[derive(Clone, Copy, Debug, PartialEq)]
    pub struct Color {
        pub r: f32,
        pub g: f32,
        pub b: f32,
        pub a: f32,
    }
    impl Color {
        pub const TRANSPARENT: Color = Color { r: 0.0, g: 0.0, b: 0.0, a: 0.0 };
    }
}

mod transition {
    use crate::spring::SpringPair;
    use crate::value::Vec2;

    #[derive(Clone, Copy, Debug, PartialEq, Eq)]
    pub enum Edge {
        Leading,
        Trailing,
        Top,
        Bottom,
    }

    #[derive(Clone, Copy, Debug, PartialEq)]
    pub struct Reveal {
        pub edge: Edge,
        pub feather: f32,
    }

    #[derive(Clone, Copy, Debug, PartialEq)]
    pub struct Effect {
        pub opacity: f32,
        pub scale: f32,
        pub anchor: Vec2,
        pub offset: Vec2,
        pub offset_fraction: Vec2,
        pub blur: f32,
        pub reveal: Option<Reveal>,
        pub small_scale: bool,
        pub draw: f32,
        pub opacity_window: (f32, f32),
    }

    impl Default for Effect {
        fn default() -> Self {
            Effect::IDENTITY
        }
    }

    impl Effect {
        pub const IDENTITY: Effect = Effect {
            opacity: 1.0,
            scale: 1.0,
            anchor: Vec2 { x: 0.5, y: 0.5 },
            offset: Vec2 { x: 0.0, y: 0.0 },
            offset_fraction: Vec2 { x: 0.0, y: 0.0 },
            blur: 0.0,
            reveal: None,
            small_scale: false,
            draw: 1.0,
            opacity_window: (0.0, 1.0),
        };

        pub fn kit_rules(self, _removal: bool) -> Effect {
            self
        }
    }

    #[derive(Clone, Copy, Debug, PartialEq)]
    pub struct Transition {
        pub insertion: Effect,
        pub removal: Effect,
        pub pop_layout: bool,
        pub springs: SpringPair,
    }

    impl Default for Transition {
        fn default() -> Self {
            Transition::opacity()
        }
    }

    impl Transition {
        pub fn opacity() -> Transition {
            let e = Effect { opacity: 0.0, ..Effect::IDENTITY };
            Transition { insertion: e, removal: e, pop_layout: true, springs: crate::tokens::pair::SETTLE }
        }
    }
}

// Mounted unchanged from upstream. Its `super::` paths resolve to the crate root below.
#[path = "../../../../upstream/src/crates/rune-motion/src/scene/intern.rs"]
mod intern;

use intern::{TransitionId, TransitionTable, VisualId, VisualTable};
use props::NodeId;
use transition::{Effect, Transition};
use value::{Color, Corners};

mod phase {
    use crate::transition::Effect;
    pub type Fx = [f32; 11];
    pub const FX_ID: Fx = [1.0, 1.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 1.0];
    pub fn fx_of(e: &Effect) -> Fx {
        let mut f = [0.0f32; 11];
        f[0] = e.opacity;
        f[1] = e.scale;
        f
    }
}

mod storage {
    pub fn fx_bits_eq(a: &super::phase::Fx, b: &super::phase::Fx) -> bool {
        (0..11).all(|k| a[k].to_bits() == b[k].to_bits())
    }
}

mod resting {
    use crate::intern::{TransitionId, VisualId};
    use crate::props::NodeId;
    pub struct RestingNode {
        pub id: NodeId,
        pub transition: TransitionId,
        pub visual: VisualId,
        pub alive: bool,
    }
    impl RestingNode {
        pub fn is_alive(&self) -> bool {
            self.alive
        }
    }
}

use resting::RestingNode;

#[derive(Clone, Copy, Debug)]
enum PresenceSlot {
    LandedTransition,
    LandedIdentity,
    Active(u32),
}

#[derive(Clone, Copy, Debug)]
enum Presence {
    Present { at0: phase::Fx, at1: phase::Fx },
}

struct PresenceSlab {
    items: Vec<Presence>,
}

impl PresenceSlab {
    fn alloc(&mut self, p: Presence) -> u32 {
        self.items.push(p);
        (self.items.len() - 1) as u32
    }
    fn get(&self, i: u32) -> &Presence {
        &self.items[i as usize]
    }
    fn free(&mut self, _i: u32) {}
}

struct Node {
    id: NodeId,
    transition: TransitionId,
    visual: VisualId,
    presence: PresenceSlot,
    alive: bool,
}

impl Node {
    fn is_alive(&self) -> bool {
        self.alive
    }
}

struct Scene {
    nodes: Vec<Node>,
    transitions: TransitionTable,
    visuals: VisualTable,
    presences: PresenceSlab,
}

// Deterministic generator shared with the Mojo driver (MINSTD, state fits in 31 bits).
struct Rng(u64);

impl Rng {
    fn next(&mut self) -> u64 {
        self.0 = self.0 * 48271 % 2147483647;
        self.0
    }
    fn below(&mut self, n: u64) -> u64 {
        self.next() % n
    }
}

fn transition_of(s: u64) -> Transition {
    let mut ins = Effect::IDENTITY;
    ins.opacity = s as f32 / 1024.0;
    ins.scale = 1.0 + ((s / 7) % 4) as f32 * 0.25;
    let rem = Effect { opacity: 0.0, ..Effect::IDENTITY };
    Transition { insertion: ins, removal: rem, pop_layout: s % 2 == 0, springs: tokens::pair::SETTLE }
}

fn visual_of(v: u64) -> (Corners, Color) {
    if v == 0 {
        return (Corners::ZERO, Color::TRANSPARENT);
    }
    (
        Corners([(v % 5) as f32, ((v / 5) % 3) as f32, 0.0, 2.0]),
        Color { r: (v % 2) as f32, g: 0.5, b: 0.0, a: ((v / 3) % 4) as f32 * 0.25 },
    )
}

fn visual_big(s: u64) -> (Corners, Color) {
    (Corners([s as f32, 1.0, 0.0, 0.0]), Color { r: 0.0, g: 0.0, b: 0.0, a: 1.0 })
}

fn print_t_get(tt: &TransitionTable, id: TransitionId, node: NodeId) {
    let t = tt.get(id, node);
    println!(
        "G {:?} {} {} {} {} {}",
        id,
        t.insertion.opacity.to_bits(),
        t.insertion.scale.to_bits(),
        t.removal.opacity.to_bits(),
        t.pop_layout as u8,
        t.springs.enter.duration.to_bits()
    );
}

fn print_v_get(vt: &VisualTable, id: VisualId, node: NodeId) {
    let (r, f) = vt.get(id, node);
    println!(
        "V {:?} {} {} {} {} {} {} {} {}",
        id,
        r.0[0].to_bits(),
        r.0[1].to_bits(),
        r.0[2].to_bits(),
        r.0[3].to_bits(),
        f.r.to_bits(),
        f.g.to_bits(),
        f.b.to_bits(),
        f.a.to_bits()
    );
}

fn set_t(tt: &mut TransitionTable, node: &mut Node, t: Transition) {
    let old = node.transition;
    let next = tt.intern(node.id, t);
    if next != old {
        tt.release(old, node.id);
    }
    node.transition = next;
    println!("S {} {:?}", node.id.0, next);
}

fn set_v(vt: &mut VisualTable, node: &mut Node, r: Corners, f: Color) {
    let old = node.visual;
    let next = vt.intern(node.id, r, f);
    if next != old {
        vt.release(old, node.id);
    }
    node.visual = next;
    println!("X {} {:?}", node.id.0, next);
}

fn compact_case(tt: &mut TransitionTable, vt: &mut VisualTable, nodes: &mut Vec<Node>, resting: &mut Vec<RestingNode>) {
    println!("P {} {}", tt.is_sparse() as u8, vt.is_sparse() as u8);
    tt.compact_with_resting(nodes.as_mut_slice(), resting.as_mut_slice());
    vt.compact_with_resting(nodes.as_mut_slice(), resting.as_mut_slice());
    for n in nodes.iter() {
        println!("N {} {} {:?} {:?}", n.id.0, n.alive as u8, n.transition, n.visual);
    }
    for r in resting.iter() {
        println!("R {} {} {:?} {:?}", r.id.0, r.alive as u8, r.transition, r.visual);
    }
    println!("L {} {} {} {}", tt.len(), tt.overflow_len(), vt.len(), vt.overflow_len());
}

fn run_case(c: u64) {
    let mut rng = Rng((c * 7919 + 12345) % 2147483646 + 1);
    let k_pool = 40 + (c % 4) * 60;
    let mut tt = TransitionTable::new();
    let mut vt = VisualTable::new();
    let mut nodes: Vec<Node> = Vec::new();
    for i in 0..12u64 {
        let tid = tt.intern_default_fresh(NodeId(i));
        let vid = vt.intern_fresh(NodeId(i), Corners::ZERO, Color::TRANSPARENT);
        nodes.push(Node { id: NodeId(i), transition: tid, visual: vid, presence: PresenceSlot::LandedIdentity, alive: true });
    }
    let mut resting: Vec<RestingNode> = Vec::new();
    for i in 0..2u64 {
        let s = rng.below(k_pool);
        let t = tt.intern(NodeId(50 + i), transition_of(s));
        let (r, f) = visual_of(rng.below(40));
        let v = vt.intern(NodeId(50 + i), r, f);
        resting.push(RestingNode { id: NodeId(50 + i), transition: t, visual: v, alive: true });
    }
    for _step in 0..60 {
        let slot = rng.below(12) as usize;
        match rng.below(10) {
            0..=3 => {
                let s = rng.below(k_pool);
                set_t(&mut tt, &mut nodes[slot], transition_of(s));
            }
            4 => {
                let (r, f) = visual_of(rng.below(40));
                set_v(&mut vt, &mut nodes[slot], r, f);
            }
            5 => {
                let tid = tt.intern_default_fresh(nodes[slot].id);
                nodes[slot].transition = tid;
                println!("F {} {:?}", slot, tid);
            }
            6 => {
                let (r, f) = visual_of(rng.below(40));
                let vid = vt.intern_fresh(nodes[slot].id, r, f);
                nodes[slot].visual = vid;
                println!("W {} {:?}", slot, vid);
            }
            7 => {
                print_t_get(&tt, nodes[slot].transition, nodes[slot].id);
                print_v_get(&vt, nodes[slot].visual, nodes[slot].id);
            }
            8 => {
                let flip = rng.below(4);
                nodes[slot].alive = flip != 0;
                compact_case(&mut tt, &mut vt, &mut nodes, &mut resting);
            }
            _ => {
                let s = rng.below(k_pool * 3);
                set_t(&mut tt, &mut nodes[slot], transition_of(s));
            }
        }
    }
    compact_case(&mut tt, &mut vt, &mut nodes, &mut resting);
}

fn run_overflow() {
    let mut tt = TransitionTable::new();
    let mut ids: Vec<TransitionId> = Vec::new();
    for s in 1..=70000u64 {
        let id = tt.intern(NodeId(s), transition_of(s));
        ids.push(id);
        println!("O {} {:?}", s, id);
    }
    for s in [65534u64, 65535, 65536, 70000] {
        print_t_get(&tt, ids[(s - 1) as usize], NodeId(s));
    }
    println!("L {} {}", tt.len(), tt.overflow_len());
    for s in 65536..=70000u64 {
        tt.release(ids[(s - 1) as usize], NodeId(s));
    }
    println!("P {}", tt.is_sparse() as u8);
    let mut vt = VisualTable::new();
    let mut vids: Vec<VisualId> = Vec::new();
    for s in 1..=70000u64 {
        let (r, f) = visual_big(s);
        let id = vt.intern(NodeId(s), r, f);
        vids.push(id);
        println!("VO {} {:?}", s, id);
    }
    println!("L {} {}", vt.len(), vt.overflow_len());
    let mut nodes: Vec<Node> = Vec::new();
    for s in (1..=70000u64).step_by(97) {
        nodes.push(Node {
            id: NodeId(s),
            transition: ids[(s - 1) as usize],
            visual: vids[(s - 1) as usize],
            presence: PresenceSlot::LandedIdentity,
            alive: true,
        });
    }
    let mut resting: Vec<RestingNode> = Vec::new();
    println!("P {} {}", tt.is_sparse() as u8, vt.is_sparse() as u8);
    tt.compact_with_resting(nodes.as_mut_slice(), resting.as_mut_slice());
    vt.compact_with_resting(nodes.as_mut_slice(), resting.as_mut_slice());
    for n in nodes.iter() {
        println!("N {} {} {:?} {:?}", n.id.0, n.alive as u8, n.transition, n.visual);
    }
    println!("L {} {} {} {}", tt.len(), tt.overflow_len(), vt.len(), vt.overflow_len());
}

fn main() {
    for c in 0..1200u64 {
        println!("C {}", c);
        run_case(c);
    }
    println!("OVERFLOW");
    run_overflow();
}
