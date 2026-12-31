// Blit mask golden (step 69.11): Rust printer for blit/mask.rs and blit/layer.rs. main.mojo prints
// the same text; run.sh diffs them. The upstream files are included by path because the blit
// module is private in the crate. blit/pixmap.rs, aaa/mod.rs (with the raster and scan modules),
// geom.rs, path_stroke, and limits.rs are included whole. The compile and xml modules reach into
// large upstream trees, so the items mask.rs and layer.rs use from them are copied here verbatim
// (compile/shapes.rs helpers, compile/defs.rs Units, MaskType and bbox_to_user_tf, compile/mod.rs
// ClipPlan and ClipShape, xml/mod.rs ViewBox, PreserveAspectRatio and view_box_transform).
#![allow(dead_code, unused_imports)]

extern crate alloc;

#[path = "../../../../../upstream/src/crates/rune-alloc/src/sort.rs"]
mod alloc_sort;
extern crate self as rune_core;
pub mod sort {
    pub use crate::alloc_sort::*;
}

/// Copied from rune-motion/src/value.rs (rune_core::color re-exports these), so pixmap.rs compiles.
pub mod color {
    #[inline]
    pub fn srgb_decode(c: f32) -> f32 {
        if c <= 0.040_45 { c / 12.92 } else { ((c + 0.055) / 1.055).powf(2.4) }
    }

    #[inline]
    pub fn srgb_encode(c: f32) -> f32 {
        if c <= 0.003_130_8 { c * 12.92 } else { 1.055 * c.powf(1.0 / 2.4) - 0.055 }
    }
}

#[path = "../../../../../upstream/src/crates/rune-svg/src/geom.rs"]
pub(crate) mod geom;
#[path = "../../../../../upstream/src/crates/rune-svg/src/path_stroke/mod.rs"]
pub(crate) mod path_stroke;
#[path = "../../../../../upstream/src/crates/rune-svg/src/aaa/mod.rs"]
pub(crate) mod aaa;
#[path = "../../../../../upstream/src/crates/rune-svg/src/blit/pixmap.rs"]
mod blit_pixmap;
#[path = "../../../../../upstream/src/crates/rune-svg/src/blit/mask.rs"]
mod blit_mask;
#[path = "../../../../../upstream/src/crates/rune-svg/src/blit/layer.rs"]
mod blit_layer;

pub(crate) mod blit {
    pub(crate) use crate::blit_layer as layer;
    pub(crate) use crate::blit_mask as mask;
    pub(crate) use crate::blit_pixmap as pixmap;
}

/// Stand-in for crate::limits. limits.rs needs rune_deflate under the svg feature, so the
/// SvgError type and the byte-budget accounting are copied from it, with the fields these files use.
pub(crate) mod limits {
    use std::fmt;

    /// SVG compile or render error (limits.rs SvgError).
    #[derive(Debug, Clone, PartialEq, Eq)]
    pub struct SvgError(pub Box<str>);

    impl SvgError {
        #[cold]
        #[inline(never)]
        pub fn new(msg: impl Into<Box<str>>) -> Self {
            Self(msg.into())
        }

        pub fn as_str(&self) -> &str {
            &self.0
        }
    }

    impl fmt::Display for SvgError {
        fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
            f.write_str(&self.0)
        }
    }

    /// Byte budget fields of limits.rs CompileBudget that mask.rs and layer.rs use.
    #[derive(Clone, Debug)]
    pub struct CompileBudget {
        pub max_alloc_bytes: u64,
        pub max_xml_depth: usize,
        pub max_side: u32,
        pub live_alloc_bytes: u64,
        pub peak_alloc_bytes: u64,
        pub alloc_bytes_used: u64,
    }

    impl CompileBudget {
        /// Default root SVG budget (values are the limits.rs defaults used by these files).
        pub fn root() -> Self {
            Self {
                max_alloc_bytes: 512 * 1024 * 1024,
                max_xml_depth: 64,
                max_side: 16384,
                live_alloc_bytes: 0,
                peak_alloc_bytes: 0,
                alloc_bytes_used: 0,
            }
        }

        /// Charges `bytes` of live working buffer memory (limits.rs charge_bytes).
        pub fn charge_bytes(&mut self, bytes: u64) -> Result<(), SvgError> {
            let next_live = self
                .live_alloc_bytes
                .checked_add(bytes)
                .filter(|&tot| tot <= self.max_alloc_bytes)
                .ok_or_else(|| SvgError::new("SVG exceeds decoded pixel budget"))?;
            let churn_cap = self.max_alloc_bytes.saturating_mul(4);
            let next_cum = self
                .alloc_bytes_used
                .checked_add(bytes)
                .filter(|&tot| tot <= churn_cap)
                .ok_or_else(|| SvgError::new("SVG exceeds decoded pixel budget"))?;
            self.live_alloc_bytes = next_live;
            if next_live > self.peak_alloc_bytes {
                self.peak_alloc_bytes = next_live;
            }
            self.alloc_bytes_used = next_cum;
            Ok(())
        }

        /// Releases `bytes` previously charged (limits.rs release_bytes).
        pub fn release_bytes(&mut self, bytes: u64) {
            self.live_alloc_bytes = self.live_alloc_bytes.saturating_sub(bytes);
        }
    }
}

/// Stand-in for crate::compile (the parts blit/mask.rs and blit/layer.rs use).
pub(crate) mod compile {
    use crate::aaa::Rule;
    use crate::geom::Transform;
    use crate::path_stroke::PathBuf;

    pub(crate) mod shapes {
        use crate::geom::Transform;

        /// Composes `parent` after `child` (`p -> child(p) -> parent(child(p))`), matching SVG matrix order `parent * child`.
        #[inline]
        pub(crate) fn concat_tf(parent: Transform, child: Transform) -> Transform {
            Transform::new(
                child.xx * parent.xx + child.xy * parent.yx,
                child.xx * parent.xy + child.xy * parent.yy,
                child.yx * parent.xx + child.yy * parent.yx,
                child.yx * parent.xy + child.yy * parent.yy,
                child.x * parent.xx + child.y * parent.yx + parent.x,
                child.x * parent.xy + child.y * parent.yy + parent.y,
            )
        }

        /// Applies `t` to a point `(x, y)` matching `Transform` layout (`x' = x*xx + y*yx + t.x`).
        #[inline]
        pub(crate) fn map_pt(t: Transform, x: f32, y: f32) -> (f32, f32) {
            (x * t.xx + y * t.yx + t.x, x * t.xy + y * t.yy + t.y)
        }

        /// Inverts an affine `Transform`, returning `None` if singular or non-finite.
        pub(crate) fn invert_tf(t: Transform) -> Option<Transform> {
            let det = f64::from(t.xx) * f64::from(t.yy) - f64::from(t.xy) * f64::from(t.yx);
            if !det.is_finite() || det.abs() < 1e-12 {
                return None;
            }
            let inv_det = 1.0 / det;
            let xx = (f64::from(t.yy) * inv_det) as f32;
            let xy = (-f64::from(t.xy) * inv_det) as f32;
            let yx = (-f64::from(t.yx) * inv_det) as f32;
            let yy = (f64::from(t.xx) * inv_det) as f32;
            let x = ((f64::from(t.yx) * f64::from(t.y) - f64::from(t.yy) * f64::from(t.x)) * inv_det) as f32;
            let y = ((f64::from(t.xy) * f64::from(t.x) - f64::from(t.xx) * f64::from(t.y)) * inv_det) as f32;
            if !(xx.is_finite() && xy.is_finite() && yx.is_finite() && yy.is_finite() && x.is_finite() && y.is_finite()) {
                return None;
            }
            Some(Transform::new(xx, xy, yx, yy, x, y))
        }

        /// Transforms an axis-aligned rectangle `[min_x, min_y, max_x, max_y]` by `t`, returning its AABB.
        pub(crate) fn transform_rect_aabb(t: Transform, r: [f32; 4]) -> [f32; 4] {
            let corners = [
                map_pt(t, r[0], r[1]),
                map_pt(t, r[2], r[1]),
                map_pt(t, r[0], r[3]),
                map_pt(t, r[2], r[3]),
            ];
            let mut min_x = f32::INFINITY;
            let mut min_y = f32::INFINITY;
            let mut max_x = f32::NEG_INFINITY;
            let mut max_y = f32::NEG_INFINITY;
            for (x, y) in corners {
                min_x = min_x.min(x);
                min_y = min_y.min(y);
                max_x = max_x.max(x);
                max_y = max_y.max(y);
            }
            [min_x, min_y, max_x, max_y]
        }
    }

    pub(crate) mod defs {
        use super::shapes::concat_tf;
        use crate::geom::Transform;

        #[derive(Clone, Copy, Debug, PartialEq, Eq)]
        pub(crate) enum Units {
            ObjectBoundingBox,
            UserSpaceOnUse,
        }

        /// `<mask>` type (`luminance` default vs `alpha`).
        #[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
        pub(crate) enum MaskType {
            #[default]
            Luminance,
            Alpha,
        }

        /// Resolves `objectBoundingBox` -> user-space matrix for `bbox = [x0, y0, x1, y1]`.
        pub(crate) fn bbox_to_user_tf(bbox: [f32; 4], extra: Transform) -> Transform {
            let bw = bbox[2] - bbox[0];
            let bh = bbox[3] - bbox[1];
            let map = Transform::new(bw, 0.0, 0.0, bh, bbox[0], bbox[1]);
            concat_tf(map, extra)
        }
    }

    /// Compiled `<clipPath>` shape (compile/mod.rs), without the recursive Drop impl.
    #[derive(Clone, Debug)]
    pub(crate) struct ClipShape {
        pub(crate) path: PathBuf,
        pub(crate) ctm: Transform,
        pub(crate) rule: Rule,
        pub(crate) child_clip: Option<Box<ClipPlan>>,
    }

    /// Compiled `<clipPath>` (compile/mod.rs), without the recursive Drop impl.
    #[derive(Clone, Debug)]
    pub(crate) struct ClipPlan {
        pub(crate) shapes: Vec<ClipShape>,
        pub(crate) units: defs::Units,
        pub(crate) clip_tf: Transform,
        pub(crate) owner_ctm: Transform,
        pub(crate) owner_bbox: Option<[f32; 4]>,
        pub(crate) parent_clip: Option<Box<ClipPlan>>,
    }

    /// The fields of filter/plan.rs FilterPlan that layer.rs reads.
    #[derive(Clone, Debug)]
    pub(crate) struct FilterPlan {
        pub(crate) region_user: Option<[f32; 4]>,
        pub(crate) owner_ctm: Transform,
    }
}

/// Stand-in for crate::xml (the parts blit/layer.rs uses), copied from xml/mod.rs.
pub(crate) mod xml {
    use crate::geom::Transform;

    /// SVG `viewBox` rectangle `[x, y, width, height]` with positive finite `width` and `height`.
    #[derive(Clone, Copy, Debug, PartialEq)]
    pub struct ViewBox {
        pub x: f32,
        pub y: f32,
        pub w: f32,
        pub h: f32,
    }

    /// SVG `preserveAspectRatio` alignment.
    #[derive(Clone, Copy, Debug, PartialEq, Eq)]
    pub enum AspectAlign {
        None,
        XMinYMin,
        XMidYMin,
        XMaxYMin,
        XMinYMid,
        XMidYMid,
        XMaxYMid,
        XMinYMax,
        XMidYMax,
        XMaxYMax,
    }

    /// SVG `preserveAspectRatio` setting.
    #[derive(Clone, Copy, Debug, PartialEq, Eq)]
    pub struct PreserveAspectRatio {
        pub align: AspectAlign,
        pub slice: bool,
    }

    /// Computes the transform mapping `vb` into destination rectangle `(dx, dy, dw, dh)` honoring `par`.
    pub fn view_box_transform(
        vb: ViewBox,
        dx: f32,
        dy: f32,
        dw: f32,
        dh: f32,
        par: PreserveAspectRatio,
    ) -> Transform {
        if !(vb.x.is_finite() && vb.y.is_finite() && vb.w.is_finite() && vb.h.is_finite())
            || !(dx.is_finite() && dy.is_finite() && dw.is_finite() && dh.is_finite())
            || vb.w <= 0.0
            || vb.h <= 0.0
            || dw <= 0.0
            || dh <= 0.0
        {
            return Transform::IDENTITY;
        }
        let sx = dw / vb.w;
        let sy = dh / vb.h;
        if !sx.is_finite() || !sy.is_finite() {
            return Transform::IDENTITY;
        }
        if par.align == AspectAlign::None {
            let tx = dx - vb.x * sx;
            let ty = dy - vb.y * sy;
            return if tx.is_finite() && ty.is_finite() {
                Transform::new(sx, 0.0, 0.0, sy, tx, ty)
            } else {
                Transform::IDENTITY
            };
        }
        let scale = if par.slice { sx.max(sy) } else { sx.min(sy) };
        let extra_x = dw - vb.w * scale;
        let extra_y = dh - vb.h * scale;
        if !(scale.is_finite() && extra_x.is_finite() && extra_y.is_finite()) {
            return Transform::IDENTITY;
        }
        let ax = match par.align {
            AspectAlign::XMinYMin | AspectAlign::XMinYMid | AspectAlign::XMinYMax => 0.0,
            AspectAlign::XMidYMin | AspectAlign::XMidYMid | AspectAlign::XMidYMax => 0.5,
            AspectAlign::XMaxYMin | AspectAlign::XMaxYMid | AspectAlign::XMaxYMax => 1.0,
            AspectAlign::None => 0.0,
        };
        let ay = match par.align {
            AspectAlign::XMinYMin | AspectAlign::XMidYMin | AspectAlign::XMaxYMin => 0.0,
            AspectAlign::XMinYMid | AspectAlign::XMidYMid | AspectAlign::XMaxYMid => 0.5,
            AspectAlign::XMinYMax | AspectAlign::XMidYMax | AspectAlign::XMaxYMax => 1.0,
            AspectAlign::None => 0.0,
        };
        let tx = dx + extra_x * ax - vb.x * scale;
        let ty = dy + extra_y * ay - vb.y * scale;
        if tx.is_finite() && ty.is_finite() {
            Transform::new(scale, 0.0, 0.0, scale, tx, ty)
        } else {
            Transform::IDENTITY
        }
    }
}

use aaa::{Rule, Scratch};
use blit::pixmap::Pixmap;
use compile::ClipPlan;
use compile::ClipShape;
use compile::FilterPlan;
use compile::defs::{MaskType, Units};
use geom::Transform;
use limits::CompileBudget;
use path_stroke::{PathBuf, PathBuilder};
use xml::{AspectAlign, PreserveAspectRatio};

const N: usize = 900;

fn next(s: &mut u64) -> u64 {
    let mut x = *s;
    x ^= x << 13;
    x ^= x >> 7;
    x ^= x << 17;
    *s = x;
    x
}

/// Path coordinate in [-10, 30) with step 1/8.
fn cd(s: &mut u64) -> f32 {
    ((next(s) % 321) as f32 - 80.0) / 8.0
}

/// Box or offset value in [-16, 16] with step 1/4.
fn dy(s: &mut u64) -> f32 {
    ((next(s) % 129) as f32 - 64.0) / 4.0
}

fn tf_pick(s: &mut u64) -> Transform {
    match next(s) % 6 {
        0 => Transform::IDENTITY,
        1 => Transform::new(2.0, 0.0, 0.0, 2.0, 0.0, 0.0),
        2 => Transform::new(0.5, 0.0, 0.0, 0.5, 3.0, -2.0),
        3 => Transform::new(0.0, 1.0, -1.0, 0.0, 5.0, 5.0),
        4 => Transform::new(1.5, 0.0, 0.0, 0.75, 0.0, 0.0),
        _ => Transform::new(1.0, 0.0, 0.0, 1.0, -4.0, 2.5),
    }
}

fn rule_pick(s: &mut u64) -> Rule {
    match next(s) % 4 {
        0 => Rule::NonZero,
        1 => Rule::EvenOdd,
        2 => Rule::InverseNonZero,
        _ => Rule::InverseEvenOdd,
    }
}

fn pat(n: usize, seed: usize) -> Vec<u8> {
    (0..n).map(|i| ((i * 37 + seed * 11 + 5) % 256) as u8).collect()
}

fn fnv(bytes: &[u8]) -> u64 {
    let mut h: u64 = 0xcbf29ce484222325;
    for b in bytes {
        h ^= *b as u64;
        h = h.wrapping_mul(0x100000001b3);
    }
    h
}

fn gen_path(s: &mut u64) -> PathBuf {
    let mut b = PathBuilder::new();
    let nops = 1 + next(s) % 6;
    for _ in 0..nops {
        match next(s) % 5 {
            0 => {
                let x = cd(s);
                let y = cd(s);
                b.move_to(x, y);
            }
            1 => {
                let x = cd(s);
                let y = cd(s);
                b.line_to(x, y);
            }
            2 => {
                let x1 = cd(s);
                let y1 = cd(s);
                let x = cd(s);
                let y = cd(s);
                b.quad_to(x1, y1, x, y);
            }
            3 => {
                let x1 = cd(s);
                let y1 = cd(s);
                let x2 = cd(s);
                let y2 = cd(s);
                let x = cd(s);
                let y = cd(s);
                b.cubic_to(x1, y1, x2, y2, x, y);
            }
            _ => b.close(),
        }
    }
    b.finish().unwrap_or_default()
}

fn gen_clip(s: &mut u64, depth: u32) -> ClipPlan {
    let nshapes = 1 + next(s) % 3;
    let mut shapes = Vec::new();
    for _ in 0..nshapes {
        let path = gen_path(s);
        let ctm = tf_pick(s);
        let rule = rule_pick(s);
        let child_clip = if next(s) % 3 == 0 && depth < 2 {
            Some(Box::new(gen_clip(s, depth + 1)))
        } else {
            None
        };
        shapes.push(ClipShape {
            path,
            ctm,
            rule,
            child_clip,
        });
    }
    let units = if next(s) % 2 == 0 {
        Units::ObjectBoundingBox
    } else {
        Units::UserSpaceOnUse
    };
    let has_bbox = next(s) % 2 == 0;
    let bx0 = dy(s);
    let by0 = dy(s);
    let bw = dy(s);
    let bh = dy(s);
    let owner_bbox = if has_bbox {
        Some([bx0, by0, bx0 + bw, by0 + bh])
    } else {
        None
    };
    let clip_tf = tf_pick(s);
    let owner_ctm = tf_pick(s);
    let parent_clip = if next(s) % 3 == 0 && depth < 2 {
        Some(Box::new(gen_clip(s, depth + 1)))
    } else {
        None
    };
    ClipPlan {
        shapes,
        units,
        clip_tf,
        owner_ctm,
        owner_bbox,
        parent_clip,
    }
}

fn fmt_rect(r: Option<[u32; 4]>) -> String {
    match r {
        Some([a, b, c, d]) => format!("{},{},{},{}", a, b, c, d),
        None => "none".to_string(),
    }
}

fn main() {
    let mut s: u64 = 88172645463325252;
    for i in 0..N {
        let kind = next(&mut s) % 9;
        match kind {
            0 => {
                // rasterize_path_mask_tight: out starts with residue, which may grow.
                let w = (next(&mut s) % 25) as usize;
                let h = (next(&mut s) % 25) as usize;
                let rule = rule_pick(&mut s);
                let crisp = next(&mut s) % 4 == 0;
                let path = gen_path(&mut s);
                let len = (next(&mut s) % 51) as usize;
                let mut out = pat(len, i);
                let mut scratch = Scratch::new();
                let r = blit::mask::rasterize_path_mask_tight(&path, rule, w, h, crisp, &mut scratch, &mut out);
                let r = r.map(|a| [a[0], a[1], a[2], a[3]]);
                println!("T {} {} {} {}", i, fmt_rect(r), out.len(), fnv(&out));
            }
            1 => {
                // rasterize_path_mask_bounded: out is zero in the w*h prefix, with residue after it.
                let w = (next(&mut s) % 25) as usize;
                let h = (next(&mut s) % 25) as usize;
                let rule = rule_pick(&mut s);
                let crisp = next(&mut s) % 4 == 0;
                let path = gen_path(&mut s);
                let extra = (next(&mut s) % 4) as usize;
                let mut out = vec![0u8; w * h];
                out.extend(pat(extra, i));
                let mut scratch = Scratch::new();
                let r = blit::mask::rasterize_path_mask_bounded(&path, rule, w, h, crisp, &mut scratch, &mut out);
                let r = r.map(|a| [a[0], a[1], a[2], a[3]]);
                println!("B {} {} {} {}", i, fmt_rect(r), out.len(), fnv(&out));
            }
            2 => {
                // apply_rendered_mask with a luminance or alpha mask and an optional rect.
                let w = 1 + (next(&mut s) % 16) as usize;
                let h = 1 + (next(&mut s) % 16) as usize;
                let mut layer = Pixmap::from_premul_vec(w as u32, h as u32, pat(w * h * 4, i)).unwrap();
                let mask_pm = Pixmap::from_premul_vec(w as u32, h as u32, pat(w * h * 4, i + 7)).unwrap();
                let mask_type = if next(&mut s) % 2 == 0 {
                    MaskType::Luminance
                } else {
                    MaskType::Alpha
                };
                let has_rect = next(&mut s) % 2 == 0;
                let rect = [dy(&mut s), dy(&mut s), dy(&mut s), dy(&mut s)];
                let owner_ctm = tf_pick(&mut s);
                let layer_tf = tf_pick(&mut s);
                let rect_user = if has_rect { Some(rect) } else { None };
                blit::mask::apply_rendered_mask(&mut layer, &mask_pm, mask_type, rect_user, owner_ctm, layer_tf);
                println!("M {} {}", i, fnv(layer.data()));
            }
            3 => {
                // apply_rect_clip on a fresh pixmap with an empty mask buffer.
                let w = 1 + (next(&mut s) % 20) as usize;
                let h = 1 + (next(&mut s) % 20) as usize;
                let mut pm = Pixmap::from_premul_vec(w as u32, h as u32, pat(w * h * 4, i)).unwrap();
                let x0 = dy(&mut s);
                let y0 = dy(&mut s);
                let x1 = dy(&mut s);
                let y1 = dy(&mut s);
                let tf = tf_pick(&mut s);
                let mut scratch = Scratch::new();
                let mut mask_buf: Vec<u8> = Vec::new();
                let mut builder = PathBuilder::new();
                let mut dev_path = PathBuf::new();
                blit::layer::apply_rect_clip(
                    &mut pm,
                    [x0, y0, x1, y1],
                    tf,
                    &mut scratch,
                    &mut mask_buf,
                    &mut builder,
                    &mut dev_path,
                );
                println!("R {} {} {}", i, fnv(pm.data()), mask_buf.len());
            }
            4 => {
                // compute_layer_rect with an optional bbox, filter region and max side.
                let has_root = next(&mut s) % 4 != 0;
                let root = [dy(&mut s), dy(&mut s), dy(&mut s), dy(&mut s)];
                let root_tf = tf_pick(&mut s);
                let ox = (next(&mut s) % 17) as i32 - 8;
                let oy = (next(&mut s) % 17) as i32 - 8;
                let pw = (next(&mut s) % 21) as u32;
                let ph = (next(&mut s) % 21) as u32;
                let has_filter = next(&mut s) % 2 == 0;
                let has_region = next(&mut s) % 2 == 0;
                let region = [dy(&mut s), dy(&mut s), dy(&mut s), dy(&mut s)];
                let fowner = tf_pick(&mut s);
                let max_side = 8 + (next(&mut s) % 64) as u32;
                let mut budget = CompileBudget::root();
                budget.max_side = max_side;
                let filter = if has_filter {
                    Some(FilterPlan {
                        region_user: if has_region { Some(region) } else { None },
                        owner_ctm: fowner,
                    })
                } else {
                    None
                };
                let bbox = if has_root { Some(root) } else { None };
                let res = blit::layer::compute_layer_rect(bbox, root_tf, [ox, oy], pw, ph, filter.as_ref(), &budget);
                match res {
                    Ok(None) => println!("L {} none", i),
                    Ok(Some([x, y, w, h])) => println!("L {} {},{},{},{}", i, x, y, w, h),
                    Err(e) => println!("L {} err {}", i, e.as_str()),
                }
            }
            5 => {
                // draw_image: bilinear composite of a small source into a destination.
                let dw_px = 1 + (next(&mut s) % 16) as usize;
                let dh_px = 1 + (next(&mut s) % 16) as usize;
                let sw = 1 + (next(&mut s) % 8) as usize;
                let sh = 1 + (next(&mut s) % 8) as usize;
                let mut dst = Pixmap::from_premul_vec(dw_px as u32, dh_px as u32, pat(dw_px * dh_px * 4, i)).unwrap();
                let src = Pixmap::from_premul_vec(sw as u32, sh as u32, pat(sw * sh * 4, i + 3)).unwrap();
                let rect = [dy(&mut s), dy(&mut s), dy(&mut s), dy(&mut s)];
                let dev_ctm = tf_pick(&mut s);
                let opacity = (next(&mut s) % 5) as f32 / 4.0;
                let align = match next(&mut s) % 10 {
                    0 => AspectAlign::None,
                    1 => AspectAlign::XMinYMin,
                    2 => AspectAlign::XMidYMin,
                    3 => AspectAlign::XMaxYMin,
                    4 => AspectAlign::XMinYMid,
                    5 => AspectAlign::XMidYMid,
                    6 => AspectAlign::XMaxYMid,
                    7 => AspectAlign::XMinYMax,
                    8 => AspectAlign::XMidYMax,
                    _ => AspectAlign::XMaxYMax,
                };
                let par = PreserveAspectRatio {
                    align,
                    slice: next(&mut s) % 2 == 0,
                };
                blit::layer::draw_image(&mut dst, &src, rect, dev_ctm, opacity, par);
                println!("D {} {}", i, fnv(dst.data()));
            }
            6 => {
                // clip_axis_range over small and large lengths, with f32 bounds up to 2^23 and beyond.
                let lens: [u32; 8] = [0, 1, 5, 40, 1 << 23, (1 << 23) + 1, (1 << 24) + 3, u32::MAX];
                let len = lens[(next(&mut s) % 8) as usize];
                let c0 = (next(&mut s) % 65537) as f32 * 128.0 + (next(&mut s) % 4) as f32 * 0.25;
                let c1 = c0 + (next(&mut s) % 65537) as f32 * 0.5 - 1024.0;
                let (lo, hi) = blit::mask::clip_axis_range(c0, c1, len);
                println!("A {} {} {}", i, lo, hi);
            }
            7 => {
                // apply_clip_plan over nested child clips and parent chains, with a depth limit.
                let w = 1 + (next(&mut s) % 20) as usize;
                let h = 1 + (next(&mut s) % 20) as usize;
                let mut layer = Pixmap::from_premul_vec(w as u32, h as u32, pat(w * h * 4, i)).unwrap();
                let layer_tf = tf_pick(&mut s);
                let root = gen_clip(&mut s, 0);
                let depth_limit = 1 + (next(&mut s) % 4) as usize;
                let mut budget = CompileBudget::root();
                budget.max_xml_depth = depth_limit;
                let mut scratch = Scratch::new();
                let mut dev_path = PathBuf::new();
                let mut tmp: Vec<u8> = Vec::new();
                let res = blit::mask::apply_clip_plan(
                    &mut layer,
                    &root,
                    layer_tf,
                    &mut scratch,
                    &mut dev_path,
                    &mut tmp,
                    &mut budget,
                );
                let status = match res {
                    Ok(()) => "ok".to_string(),
                    Err(e) => format!("err {}", e.as_str()),
                };
                println!(
                    "C {} {} {} {} {}",
                    i,
                    status,
                    fnv(layer.data()),
                    budget.live_alloc_bytes,
                    budget.alloc_bytes_used
                );
            }
            _ => {
                // div255 over every sum in 0..=65535, folded into one hash line.
                let mut h: u64 = 0xcbf29ce484222325;
                for sum in 0..=65535u32 {
                    h ^= blit::mask::div255_u32(sum) as u64;
                    h = h.wrapping_mul(0x100000001b3);
                }
                println!("V {} {}", i, h);
            }
        }
    }
}
