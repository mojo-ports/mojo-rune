// Golden driver for crates/rune_text_raster/shared/anim_parse_types.mojo.
// The types below are copied verbatim from upstream crates/rune-text-raster/src/icon/anim/parse.rs
// (lines 22-218: AttrKind, TransformKind, CalcMode, KeyVal, TrackValues, Track, PaintProps, BaseGeom,
// Op, CompiledAnim), icon/dash.rs (DashArray), icon/convex.rs (V from convex/geom.rs, El) and
// icon/anim/eval.rs (CompiledAnim::estimated_bytes). The upstream files depend on the whole raster
// crate, so Transform, Cap, Join and Fill are copied from rune-svg geom.rs, with the same layouts.
// Random inputs are exact multiples of 1/16 in [-60, 60), so the Mojo driver can compare integers.
#![allow(dead_code)]

const MAX_DASH_ARRAY: usize = 32;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Transform { pub xx: f32, pub xy: f32, pub yx: f32, pub yy: f32, pub x: f32, pub y: f32 }

#[derive(Clone, Copy, Debug, PartialEq, Eq, Default)]
pub enum Cap { #[default] Butt, Square, Round }
#[derive(Clone, Copy, Debug, PartialEq, Eq, Default)]
pub enum Join { Bevel, #[default] Miter, Round }
#[derive(Clone, Copy, Debug, PartialEq, Eq, Default)]
pub enum Fill { #[default] NonZero, EvenOdd }

#[derive(Clone, Copy, PartialEq, Debug)]
pub struct DashArray {
    pub vals: [f32; MAX_DASH_ARRAY],
    pub len: u8,
}

impl DashArray {
    pub const NONE: Self = Self { vals: [0.0; MAX_DASH_ARRAY], len: 0 };
    #[inline]
    pub fn is_none(self) -> bool { self.len == 0 }
    #[inline]
    pub fn zeros(len: u8) -> Self { Self { vals: [0.0; MAX_DASH_ARRAY], len } }
    #[inline]
    pub fn as_slice(&self) -> &[f32] { &self.vals[..self.len as usize] }
}

impl Default for DashArray {
    fn default() -> Self { Self::NONE }
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum AttrKind {
    R, Cx, Cy, Rx, Ry, X, Y, Width, Height, X1, Y1, X2, Y2, Opacity, FillOpacity, StrokeOpacity,
    StrokeWidth, StrokeDashoffset, StrokeDasharray, Transform(TransformKind),
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum TransformKind { Translate, Scale, Rotate, SkewX, SkewY }

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum CalcMode { Linear, Discrete, Spline, Paced }

#[derive(Clone, Copy, Debug)]
pub struct KeyVal {
    pub v: [f32; 3],
    pub len: u8,
}

impl KeyVal {
    pub fn scalar(x: f32) -> Self { Self { v: [x, 0.0, 0.0], len: 1 } }
}

#[derive(Clone, Debug)]
pub enum TrackValues {
    Scalar(Box<[KeyVal]>),
    Dash(Box<[DashArray]>),
}

impl TrackValues {
    pub fn len(&self) -> usize {
        match self {
            Self::Scalar(v) => v.len(),
            Self::Dash(v) => v.len(),
        }
    }
}

#[derive(Clone, Debug)]
pub struct Track {
    pub target: u16,
    pub attr: AttrKind,
    pub begin: f32,
    pub dur: Option<f32>,
    pub repeat: Option<f32>,
    pub freeze: bool,
    pub additive_sum: bool,
    pub is_set: bool,
    pub calc_mode: CalcMode,
    pub values: TrackValues,
    pub key_times: Box<[f32]>,
    pub key_splines: Box<[[f32; 4]]>,
}

#[derive(Clone, Copy, Debug)]
pub struct PaintProps {
    pub fill: Option<bool>,
    pub stroke: Option<bool>,
    pub stroke_width: Option<f32>,
    pub fill_rule: Option<Fill>,
    pub cap: Option<Cap>,
    pub join: Option<Join>,
    pub miter_limit: Option<f32>,
    pub fill_opacity: Option<f32>,
    pub stroke_opacity: Option<f32>,
    pub stroke_dasharray: Option<DashArray>,
    pub stroke_dashoffset: Option<f32>,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct V { pub x: f32, pub y: f32 }

#[derive(Clone, Copy, PartialEq)]
pub enum El {
    Move(V),
    Line(V),
    Quad(V, V),
    Cubic(V, V, V),
    Conic(V, V, f32),
    Close,
}

#[derive(Clone)]
pub enum BaseGeom {
    Circle { cx: f32, cy: f32, r: f32 },
    Ellipse { cx: f32, cy: f32, rx: f32, ry: f32 },
    Rect { x: f32, y: f32, w: f32, h: f32, rx: Option<f32>, ry: Option<f32> },
    Line { x1: f32, y1: f32, x2: f32, y2: f32 },
    Path(Box<[El]>),
}

#[derive(Clone)]
pub enum Op {
    PushGroup {
        node_id: u16,
        transform: Transform,
        opacity: f32,
        display_none: bool,
        paint: PaintProps,
        has_opacity_anim: bool,
    },
    PopGroup,
    DrawShape {
        node_id: u16,
        geom: BaseGeom,
        transform: Transform,
        opacity: f32,
        display_none: bool,
        paint: PaintProps,
        path_length: Option<f32>,
        non_scaling_stroke: bool,
    },
}

#[derive(Clone)]
pub struct CompiledAnim {
    pub view_box: [f32; 4],
    pub ops: Box<[Op]>,
    pub tracks: Box<[Track]>,
    pub node_count: u16,
    pub has_indefinite: bool,
}

impl CompiledAnim {
    pub fn estimated_bytes(&self) -> usize {
        let mut total = std::mem::size_of::<Self>()
            + self.ops.len() * std::mem::size_of::<Op>()
            + self.tracks.len() * std::mem::size_of::<Track>();
        for op in self.ops.iter() {
            if let Op::DrawShape { geom: BaseGeom::Path(els), .. } = op {
                total += els.len() * std::mem::size_of::<El>();
            }
        }
        for tr in self.tracks.iter() {
            total += match &tr.values {
                TrackValues::Scalar(v) => v.len() * std::mem::size_of::<KeyVal>(),
                TrackValues::Dash(v) => v.len() * std::mem::size_of::<DashArray>(),
            };
            total += tr.key_times.len() * std::mem::size_of::<f32>();
            total += tr.key_splines.len() * std::mem::size_of::<[f32; 4]>();
        }
        total
    }
}

struct Rng(u64);

impl Rng {
    fn next(&mut self) -> u64 {
        let mut x = self.0;
        x ^= x << 13;
        x ^= x >> 7;
        x ^= x << 17;
        self.0 = x;
        x
    }
    fn below(&mut self, n: u64) -> u64 { self.next() % n }
    fn f(&mut self) -> f32 { (self.below(2000) as f32) / 16.0 - 60.0 }
    fn opt_f(&mut self) -> Option<f32> {
        let c = self.below(2);
        if c == 1 { let v = self.f(); Some(v) } else { None }
    }
}

fn rand_v(r: &mut Rng) -> V {
    let x = r.f();
    let y = r.f();
    V { x, y }
}

fn rand_el(r: &mut Rng) -> El {
    match r.below(6) {
        0 => El::Move(rand_v(r)),
        1 => El::Line(rand_v(r)),
        2 => { let a = rand_v(r); let b = rand_v(r); El::Quad(a, b) }
        3 => { let a = rand_v(r); let b = rand_v(r); let c = rand_v(r); El::Cubic(a, b, c) }
        4 => { let a = rand_v(r); let b = rand_v(r); let w = r.f(); El::Conic(a, b, w) }
        _ => El::Close,
    }
}

fn rand_dash(r: &mut Rng) -> DashArray {
    if r.below(4) == 0 {
        return DashArray::NONE;
    }
    let len = (2 * (1 + r.below(16))) as u8;
    let mut d = DashArray::zeros(len);
    for i in 0..len as usize {
        d.vals[i] = r.f();
    }
    d
}

fn rand_transform(r: &mut Rng) -> Transform {
    let xx = r.f();
    let xy = r.f();
    let yx = r.f();
    let yy = r.f();
    let x = r.f();
    let y = r.f();
    Transform { xx, xy, yx, yy, x, y }
}

fn rand_paint(r: &mut Rng) -> PaintProps {
    let fill = if r.below(2) == 1 { Some(r.below(2) == 1) } else { None };
    let stroke = if r.below(2) == 1 { Some(r.below(2) == 1) } else { None };
    let stroke_width = r.opt_f();
    let fill_rule = if r.below(2) == 1 { Some(if r.below(2) == 1 { Fill::EvenOdd } else { Fill::NonZero }) } else { None };
    let cap = if r.below(2) == 1 { Some(match r.below(3) { 0 => Cap::Butt, 1 => Cap::Square, _ => Cap::Round }) } else { None };
    let join = if r.below(2) == 1 { Some(match r.below(3) { 0 => Join::Bevel, 1 => Join::Miter, _ => Join::Round }) } else { None };
    let miter_limit = r.opt_f();
    let fill_opacity = r.opt_f();
    let stroke_opacity = r.opt_f();
    let stroke_dasharray = if r.below(2) == 1 { Some(rand_dash(r)) } else { None };
    let stroke_dashoffset = r.opt_f();
    PaintProps {
        fill, stroke, stroke_width, fill_rule, cap, join, miter_limit, fill_opacity,
        stroke_opacity, stroke_dasharray, stroke_dashoffset,
    }
}

const ATTRS: [AttrKind; 19] = [
    AttrKind::R, AttrKind::Cx, AttrKind::Cy, AttrKind::Rx, AttrKind::Ry, AttrKind::X, AttrKind::Y,
    AttrKind::Width, AttrKind::Height, AttrKind::X1, AttrKind::Y1, AttrKind::X2, AttrKind::Y2,
    AttrKind::Opacity, AttrKind::FillOpacity, AttrKind::StrokeOpacity, AttrKind::StrokeWidth,
    AttrKind::StrokeDashoffset, AttrKind::StrokeDasharray,
];
const TKINDS: [TransformKind; 5] = [TransformKind::Translate, TransformKind::Scale, TransformKind::Rotate, TransformKind::SkewX, TransformKind::SkewY];
const CALCS: [CalcMode; 4] = [CalcMode::Linear, CalcMode::Discrete, CalcMode::Spline, CalcMode::Paced];

fn rand_track(r: &mut Rng) -> Track {
    let target = r.below(1000) as u16;
    let k = r.below(20) as usize;
    let attr = if k < 19 { ATTRS[k] } else { AttrKind::Transform(TKINDS[r.below(5) as usize]) };
    let begin = r.f();
    let dur = r.opt_f();
    let repeat = r.opt_f();
    let freeze = r.below(2) == 1;
    let additive_sum = r.below(2) == 1;
    let is_set = r.below(2) == 1;
    let calc_mode = CALCS[r.below(4) as usize];
    let values = if r.below(3) == 0 {
        let n = r.below(5) as usize;
        let mut v = Vec::new();
        for _ in 0..n {
            let len = (1 + r.below(3)) as u8;
            let a = r.f();
            let b = r.f();
            let c = r.f();
            v.push(KeyVal { v: [a, b, c], len });
        }
        TrackValues::Scalar(v.into_boxed_slice())
    } else {
        let n = r.below(4) as usize;
        let mut v = Vec::new();
        for _ in 0..n {
            v.push(rand_dash(r));
        }
        TrackValues::Dash(v.into_boxed_slice())
    };
    let nk = r.below(6) as usize;
    let mut key_times = Vec::new();
    for _ in 0..nk {
        key_times.push(r.f());
    }
    let ns = r.below(4) as usize;
    let mut key_splines = Vec::new();
    for _ in 0..ns {
        let a = r.f();
        let b = r.f();
        let c = r.f();
        let d = r.f();
        key_splines.push([a, b, c, d]);
    }
    Track {
        target, attr, begin, dur, repeat, freeze, additive_sum, is_set, calc_mode, values,
        key_times: key_times.into_boxed_slice(),
        key_splines: key_splines.into_boxed_slice(),
    }
}

fn rand_geom(r: &mut Rng) -> BaseGeom {
    match r.below(5) {
        0 => { let cx = r.f(); let cy = r.f(); let rr = r.f(); BaseGeom::Circle { cx, cy, r: rr } }
        1 => { let cx = r.f(); let cy = r.f(); let rx = r.f(); let ry = r.f(); BaseGeom::Ellipse { cx, cy, rx, ry } }
        2 => {
            let x = r.f(); let y = r.f(); let w = r.f(); let h = r.f();
            let rx = r.opt_f(); let ry = r.opt_f();
            BaseGeom::Rect { x, y, w, h, rx, ry }
        }
        3 => { let x1 = r.f(); let y1 = r.f(); let x2 = r.f(); let y2 = r.f(); BaseGeom::Line { x1, y1, x2, y2 } }
        _ => {
            let n = r.below(6) as usize;
            let mut els = Vec::new();
            for _ in 0..n {
                els.push(rand_el(r));
            }
            BaseGeom::Path(els.into_boxed_slice())
        }
    }
}

fn rand_op(r: &mut Rng) -> Op {
    match r.below(3) {
        0 => {
            let node_id = r.below(100) as u16;
            let transform = rand_transform(r);
            let opacity = r.f();
            let display_none = r.below(2) == 1;
            let paint = rand_paint(r);
            let has_opacity_anim = r.below(2) == 1;
            Op::PushGroup { node_id, transform, opacity, display_none, paint, has_opacity_anim }
        }
        1 => Op::PopGroup,
        _ => {
            let node_id = r.below(100) as u16;
            let geom = rand_geom(r);
            let transform = rand_transform(r);
            let opacity = r.f();
            let display_none = r.below(2) == 1;
            let paint = rand_paint(r);
            let path_length = r.opt_f();
            let non_scaling_stroke = r.below(2) == 1;
            Op::DrawShape { node_id, geom, transform, opacity, display_none, paint, path_length, non_scaling_stroke }
        }
    }
}

fn rand_anim(r: &mut Rng) -> CompiledAnim {
    let mut view_box = [0.0f32; 4];
    for v in view_box.iter_mut() {
        *v = r.f();
    }
    let nops = r.below(7) as usize;
    let mut ops = Vec::new();
    for _ in 0..nops {
        ops.push(rand_op(r));
    }
    let ntr = r.below(5) as usize;
    let mut tracks = Vec::new();
    for _ in 0..ntr {
        tracks.push(rand_track(r));
    }
    let node_count = r.below(200) as u16;
    let has_indefinite = r.below(2) == 1;
    CompiledAnim {
        view_box,
        ops: ops.into_boxed_slice(),
        tracks: tracks.into_boxed_slice(),
        node_count,
        has_indefinite,
    }
}

fn int_of(v: f32) -> i64 {
    ((v + 60.0) * 16.0) as i64
}

fn main() {
    println!(
        "sizes compiled_anim={} op={} track={} el={} keyval={} dash={} spline={} f32={}",
        std::mem::size_of::<CompiledAnim>(),
        std::mem::size_of::<Op>(),
        std::mem::size_of::<Track>(),
        std::mem::size_of::<El>(),
        std::mem::size_of::<KeyVal>(),
        std::mem::size_of::<DashArray>(),
        std::mem::size_of::<[f32; 4]>(),
        std::mem::size_of::<f32>(),
    );
    let mut r = Rng(88172645463325252);
    for i in 0..1200 {
        let anim = rand_anim(&mut r);
        let mut path_els = 0usize;
        for op in anim.ops.iter() {
            if let Op::DrawShape { geom: BaseGeom::Path(els), .. } = op {
                path_els += els.len();
            }
        }
        let mut vals = 0usize;
        let mut sum: i64 = 0;
        for tr in anim.tracks.iter() {
            vals += tr.values.len();
            match &tr.values {
                TrackValues::Scalar(v) => {
                    for kv in v.iter() {
                        for j in 0..kv.len as usize {
                            sum = sum.wrapping_add(int_of(kv.v[j]));
                        }
                    }
                }
                TrackValues::Dash(v) => {
                    for d in v.iter() {
                        for x in d.as_slice() {
                            sum = sum.wrapping_add(int_of(*x));
                        }
                    }
                }
            }
            for k in tr.key_times.iter() {
                sum = sum.wrapping_add(int_of(*k));
            }
            for s in tr.key_splines.iter() {
                for x in s.iter() {
                    sum = sum.wrapping_add(int_of(*x));
                }
            }
        }
        println!(
            "anim {} bytes={} ops={} tracks={} path_els={} vals={} node_count={} indef={} sum={} vb={}",
            i,
            anim.estimated_bytes(),
            anim.ops.len(),
            anim.tracks.len(),
            path_els,
            vals,
            anim.node_count,
            anim.has_indefinite as u8,
            sum,
            int_of(anim.view_box[0]) + int_of(anim.view_box[3]),
        );
    }
    let mut dr = Rng(1234567);
    for i in 0..1100 {
        let d = if i < 32 { DashArray::zeros(i as u8) } else { rand_dash(&mut dr) };
        let bits: u64 = d.as_slice().iter().fold(0u64, |a, x| a.wrapping_mul(31).wrapping_add(x.to_bits() as u64));
        println!("dash {} none={} len={} slice={} bits={}", i, d.is_none() as u8, d.len, d.as_slice().len(), bits);
    }
    println!("dash_none none={} len={}", DashArray::NONE.is_none() as u8, DashArray::NONE.len);
}
