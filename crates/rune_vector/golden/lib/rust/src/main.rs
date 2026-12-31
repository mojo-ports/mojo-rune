#![allow(dead_code)]

extern crate self as rune_motion;

pub struct Vec2 {
    pub x: f32,
    pub y: f32,
}

pub struct Transform {
    pub translate: Vec2,
    pub scale: Vec2,
    pub rotate: f32,
}

#[path = "../../../../../../upstream/src/crates/rune-vector/src/transform.rs"]
mod transform;

use transform::{Affine2, Transform2D};

fn bits(x: f32) -> String {
    format!("{:08x}", x.to_bits())
}

fn dump(label: &str, a: Affine2) {
    let m = a.as_array();
    println!(
        "{} {} {} {} {} {} {} det {} stroke {} finite {} identity {} axis {}",
        label,
        bits(m[0]), bits(m[1]), bits(m[2]), bits(m[3]), bits(m[4]), bits(m[5]),
        bits(a.determinant()), bits(a.stroke_scale()), u8::from(a.is_finite()),
        u8::from(a.is_identity()), u8::from(a.is_axis_aligned_positive()),
    );
}

fn main() {
    dump("identity", Affine2::IDENTITY);
    dump("translate", Affine2::translate(12.5, -7.25));
    dump("scale", Affine2::scale(2.0, 0.5));
    dump("uniform_scale", Affine2::uniform_scale(3.0));
    dump("rotate", Affine2::rotate(0.75));
    dump("rotate_about", Affine2::rotate_about(0.75, [10.0, -4.0]));
    dump("skew", Affine2::skew(0.3, -0.2));
    dump("skew_sanitized", Affine2::skew(f32::NAN, f32::INFINITY));

    let composed = Affine2::translate(100.0, -20.0)
        .concat(Affine2::rotate(0.375))
        .concat(Affine2::scale(2.0, 0.75));
    dump("composed", composed);
    let p = composed.transform_point([3.25, -8.5]);
    println!("point {} {}", bits(p[0]), bits(p[1]));
    match composed.inverse() {
        Some(inv) => dump("inverse", inv),
        None => println!("inverse none"),
    }
    println!("singular_inverse {}", u8::from(Affine2::scale(0.0, 2.0).inverse().is_none()));

    let transform = Transform2D::IDENTITY
        .translated([12.0, -7.5])
        .scaled_xy([2.0, 0.5])
        .rotated(0.75)
        .with_pivot([10.0, 20.0]);
    dump("transform", transform.to_affine());
    let skewed = Transform2D::IDENTITY
        .translated([-3.0, 4.5])
        .scaled_xy([1.25, 0.8])
        .rotated(-0.4)
        .skewed([0.12, -0.08])
        .with_pivot([7.0, 2.0]);
    dump("transform_skew", skewed.to_affine());
    let sanitized = Transform2D {
        translate: [f32::NAN, 4.0],
        scale: [f32::INFINITY, 2.0],
        rotate: f32::NAN,
        skew: [f32::NEG_INFINITY, 0.0],
        pivot: [f32::NAN, 0.0],
    };
    dump("transform_sanitized", sanitized.to_affine());
}
