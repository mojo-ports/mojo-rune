// Rust printer for shared/anim_eval.mojo (52.4 anim eval). Copies, line for line, the upstream
// items it checks: local_ctm_is_safe and LayerPool (eval.rs), then and union (icon.rs), and the
// NodeOverrides subset without the dash-array override. Same generator and output format as
// anim_eval_golden.mojo. Floats are printed as f32 bit patterns (NaN as `nan`).
#![allow(dead_code)]

const MAX_SCALE: f32 = 64.0;
const MAX_COORD: f32 = 4096.0;

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Transform {
    pub xx: f32,
    pub xy: f32,
    pub yx: f32,
    pub yy: f32,
    pub x: f32,
    pub y: f32,
}

impl Transform {
    pub const fn new(xx: f32, xy: f32, yx: f32, yy: f32, x: f32, y: f32) -> Self {
        Self { xx, xy, yx, yy, x, y }
    }
}

pub fn local_ctm_is_safe(m: Transform) -> bool {
    let vals = [m.xx, m.xy, m.yx, m.yy, m.x, m.y];
    vals.iter().all(|v| v.is_finite())
        && m.xx.abs().max(m.xy.abs()).max(m.yx.abs()).max(m.yy.abs()) <= MAX_SCALE
        && m.x.abs().max(m.y.abs()) <= MAX_COORD
}

pub fn then(a: Transform, b: Transform) -> Transform {
    Transform::new(
        a.xx * b.xx + a.xy * b.yx,
        a.xx * b.xy + a.xy * b.yy,
        a.yx * b.xx + a.yy * b.yx,
        a.yx * b.xy + a.yy * b.yy,
        a.x * b.xx + a.y * b.yx + b.x,
        a.x * b.xy + a.y * b.yy + b.y,
    )
}

pub fn union(acc: &mut [u8], top: &[u8], alpha: f32) {
    for (a, &b) in acc.iter_mut().zip(top) {
        let (fa, fb) = (*a as u32, (b as f32 * alpha).round() as u32);
        *a = (fa + fb - fa * fb / 255).min(255) as u8;
    }
}

#[derive(Default)]
pub struct LayerPool {
    slots: Vec<(Vec<u8>, f32)>,
    depth: usize,
}

impl LayerPool {
    pub fn reset(&mut self) {
        self.depth = 0;
    }

    pub fn depth(&self) -> usize {
        self.depth
    }

    pub fn trim(&mut self) {
        self.slots = Vec::new();
        self.depth = 0;
    }

    pub fn push(&mut self, len: usize, alpha: f32) {
        if self.depth == self.slots.len() {
            self.slots.push((vec![0u8; len], alpha));
        } else {
            let (buf, a) = &mut self.slots[self.depth];
            buf.resize(len, 0);
            buf.fill(0);
            *a = alpha;
        }
        self.depth += 1;
    }

    pub fn pop_into(&mut self, acc: &mut [u8]) {
        if self.depth == 0 {
            return;
        }
        self.depth -= 1;
        if self.depth == 0 {
            let (top, alpha) = &self.slots[0];
            union(acc, top, *alpha);
        } else {
            let (below, top_slice) = self.slots.split_at_mut(self.depth);
            let parent = &mut below[self.depth - 1].0;
            let (top, alpha) = &top_slice[0];
            union(parent, top, *alpha);
        }
    }
}

#[derive(Default)]
pub struct NodeOverrides {
    nums: [Option<(f32, bool)>; 18],
    transforms: Vec<(Transform, bool)>,
    has_any: bool,
}

impl NodeOverrides {
    fn clear(&mut self) {
        if self.has_any {
            self.nums = [None; 18];
            self.transforms.clear();
            self.has_any = false;
        }
    }

    fn apply_num(&mut self, slot: usize, val: f32, sum: bool) {
        self.has_any = true;
        self.nums[slot] = match (self.nums[slot], sum) {
            (Some((prev, prev_sum)), true) => Some((prev + val, prev_sum)),
            _ => Some((val, sum)),
        };
    }

    fn apply_transform(&mut self, tr: Transform, sum: bool) {
        self.has_any = true;
        self.transforms.push((tr, sum));
    }

    fn resolve(&self, slot: usize, base: f32) -> f32 {
        match self.nums[slot] {
            Some((v, true)) => base + v,
            Some((v, false)) => v,
            None => base,
        }
    }

    fn resolve_opt(&self, slot: usize, base: Option<f32>) -> Option<f32> {
        match self.nums[slot] {
            Some((v, true)) => Some(base.unwrap_or(0.0) + v),
            Some((v, false)) => Some(v),
            None => base,
        }
    }

    fn resolve_transform(&self, base: Transform) -> Option<Transform> {
        if self.transforms.is_empty() {
            return Some(base);
        }
        let mut cur = base;
        for &(tr, sum) in &self.transforms {
            cur = if sum { then(tr, cur) } else { tr };
            if !local_ctm_is_safe(cur) {
                return None;
            }
        }
        Some(cur)
    }
}

struct G(u64);

impl G {
    fn n(&mut self) -> u64 {
        self.0 = (self.0 * 1103515245 + 12345) % 2147483648;
        self.0
    }

    fn f(&mut self) -> f32 {
        let k = self.n() % 24;
        match k {
            0 => 0.0,
            1 => -0.0f32,
            2 => f32::NAN,
            3 => f32::INFINITY,
            4 => f32::NEG_INFINITY,
            5 => 64.0,
            6 => -64.0,
            7 => 4096.0,
            8 => -4096.0,
            9 => 64.00001,
            10 => 4096.5,
            _ => {
                let m = self.n() % 4001;
                (m as f32 - 2000.0) / 16.0
            }
        }
    }

    fn unit(&mut self) -> f32 {
        let m = self.n() % 1001;
        m as f32 / 1000.0
    }

    fn tr(&mut self) -> Transform {
        let xx = self.f();
        let xy = self.f();
        let yx = self.f();
        let yy = self.f();
        let x = self.f();
        let y = self.f();
        Transform::new(xx, xy, yx, yy, x, y)
    }
}

fn bits(x: f32) -> String {
    if x.is_nan() {
        "nan".to_string()
    } else {
        x.to_bits().to_string()
    }
}

fn opt_bits(x: Option<f32>) -> String {
    match x {
        None => "none".to_string(),
        Some(v) => bits(v),
    }
}

fn tr_bits(t: Option<Transform>) -> String {
    match t {
        None => "none".to_string(),
        Some(t) => [t.xx, t.xy, t.yx, t.yy, t.x, t.y]
            .iter()
            .map(|&v| bits(v))
            .collect::<Vec<_>>()
            .join(" "),
    }
}

fn main() {
    let mut g = G(1);

    // Part A: local_ctm_is_safe over 2000 random transforms.
    for _ in 0..2000 {
        let t = g.tr();
        println!("A {}", local_ctm_is_safe(t) as u8);
    }

    // Part B: LayerPool push, paint, pop and reset sequences, 1000 scenarios.
    for s in 0..1000 {
        let len = 1 + (g.n() % 12) as usize;
        let mut pool = LayerPool::default();
        let mut acc = vec![0u8; len];
        let ops = 1 + g.n() % 12;
        for _ in 0..ops {
            let op = g.n() % 6;
            match op {
                0 | 1 => {
                    let a = g.unit();
                    pool.push(len, a);
                }
                2 | 3 => {
                    let idx = (g.n() % len as u64) as usize;
                    let v = (g.n() % 256) as u8;
                    if pool.depth > 0 {
                        let d = pool.depth;
                        pool.slots[d - 1].0[idx] = v;
                    } else {
                        acc[idx] = v;
                    }
                }
                4 => pool.pop_into(&mut acc),
                _ => pool.reset(),
            }
            println!("P {} {} {}", s, op, pool.depth());
        }
        while pool.depth() > 0 {
            pool.pop_into(&mut acc);
        }
        let row: Vec<String> = acc.iter().map(|v| v.to_string()).collect();
        println!("B {} {} {}", s, pool.depth(), row.join(" "));
    }

    // Part C: NodeOverrides apply, clear and resolve sequences, 1000 scenarios.
    for s in 0..1000 {
        let mut ov = NodeOverrides::default();
        let ops = 1 + g.n() % 10;
        for _ in 0..ops {
            let op = g.n() % 4;
            match op {
                0 => {
                    let slot = (g.n() % 18) as usize;
                    let v = g.f();
                    let sum = g.n() % 2 == 0;
                    ov.apply_num(slot, v, sum);
                }
                1 => {
                    let t = g.tr();
                    let sum = g.n() % 2 == 0;
                    ov.apply_transform(t, sum);
                }
                2 => ov.clear(),
                _ => {}
            }
        }
        let slot = (g.n() % 18) as usize;
        let base = g.f();
        let r = ov.resolve(slot, base);
        let has_opt = g.n() % 2 == 0;
        let obase = g.f();
        let opt = if has_opt { Some(obase) } else { None };
        let ro = ov.resolve_opt(slot, opt);
        let tb = g.tr();
        let rt = ov.resolve_transform(tb);
        println!("C {} {} {} {}", s, bits(r), opt_bits(ro), tr_bits(rt));
    }
}
