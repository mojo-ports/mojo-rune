#![allow(dead_code, unused_imports)]
// Golden driver for step 73.7: compiles upstream heif/stub.rs and icc/math.rs unmodified and
// prints the same text as golden_heif_stub.mojo. Floats are printed as raw bit patterns.

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ColorGamut {
    Srgb,
}

#[derive(Debug)]
pub struct ImageError(pub String);

#[derive(Clone, Copy, Debug)]
pub struct ImageLimits;

#[path = "../../../../../../upstream/src/crates/rune-image/src/heif/stub.rs"]
mod heif_stub;
#[path = "../../../../../../upstream/src/crates/rune-image/src/icc/math.rs"]
mod icc_math;

use heif_stub::HeifError;
use icc_math::{Mat3, Mat3f};

fn b64(x: f64) -> String {
    format!("{:016x}", x.to_bits())
}

fn b32(x: f32) -> String {
    format!("{:08x}", x.to_bits())
}

fn m3(m: &Mat3) -> String {
    m.iter().flatten().map(|v| b64(*v)).collect::<Vec<_>>().join(" ")
}

fn m3f(m: &Mat3f) -> String {
    m.iter().flatten().map(|v| b32(*v)).collect::<Vec<_>>().join(" ")
}

fn v3(v: [f64; 3]) -> String {
    v.iter().map(|x| b64(*x)).collect::<Vec<_>>().join(" ")
}

fn v3f(v: [f32; 3]) -> String {
    v.iter().map(|x| b32(*x)).collect::<Vec<_>>().join(" ")
}

fn om(o: Option<Mat3>) -> String {
    match o {
        None => "none".to_string(),
        Some(m) => m3(&m),
    }
}

fn ov(o: Option<[f64; 3]>) -> String {
    match o {
        None => "none".to_string(),
        Some(v) => v3(v),
    }
}

fn main() {
    println!("heif_available {}", heif_stub::heif_available());
    println!("heif_release {}", heif_stub::heif_release());
    let errs = vec![
        HeifError::FeatureDisabled,
        HeifError::CodecUnavailable("no libheif".to_string()),
        HeifError::OverBudget { width: 0, height: 0 },
        HeifError::OverBudget { width: 3, height: 4 },
        HeifError::InvalidInput("bad box".to_string()),
        HeifError::DecodeFailed("no plugin".to_string()),
    ];
    for e in &errs {
        println!("display {}", e);
        let ie: ImageError = ImageError::from(e.clone());
        println!("image_error {}", ie.0);
    }
    match heif_stub::rgba_with_limits(&[1, 2, 3], ImageLimits) {
        Ok(_) => println!("rgba ok"),
        Err(e) => println!("rgba err {}", e),
    }

    // icc/math.rs
    let d50 = icc_math::D50_XYZ;
    println!("d50 {}", v3(d50));
    println!("xy_to_xyz_d65 {}", ov(icc_math::xy_to_xyz(0.3127, 0.3290)));
    println!("xy_to_xyz_zero_y {}", ov(icc_math::xy_to_xyz(0.5, 0.0)));
    println!("srgb_to_xyz_d50 {}", m3(&icc_math::srgb_to_xyz_d50()));
    println!("xyz_d50_to_srgb {}", m3(&icc_math::xyz_d50_to_srgb()));
    println!("display_p3_to_xyz_d50 {}", m3(&icc_math::display_p3_to_xyz_d50()));
    println!("xyz_d50_to_display_p3 {}", m3(&icc_math::xyz_d50_to_display_p3()));
    let inv_in: Mat3 = [[2.0, 1.0, 0.0], [1.0, 3.0, 1.0], [0.0, 1.0, 4.0]];
    println!("mat3_det {:016x}", icc_math::mat3_det(inv_in).to_bits());
    println!("mat3_inv {}", om(icc_math::mat3_inv(inv_in)));
    println!("mat3_inv_singular {}", om(icc_math::mat3_inv([[1.0, 2.0, 3.0], [2.0, 4.0, 6.0], [0.0, 0.0, 1.0]])));
    println!("bradford_adapt_d65_d50 {}", om(icc_math::bradford_adapt(
        icc_math::xy_to_xyz(0.3127, 0.3290).unwrap(),
        d50,
    )));
    println!("rgb_to_xyz_d50_srgb {}", om(icc_math::rgb_to_xyz_d50(
        (0.64, 0.33), (0.30, 0.60), (0.15, 0.06), (0.3127, 0.3290),
    )));
    println!("rgb_to_xyz_d50_bad {}", om(icc_math::rgb_to_xyz_d50(
        (0.64, 0.33), (0.30, 0.60), (0.15, 0.06), (0.3127, 0.0),
    )));
    // Legacy v2 colorants (unadapted, summing to wtpt D65) and compliant D50 colorants.
    let legacy_wtpt = [0.9505, 1.0, 1.0890];
    println!("colorants_legacy {}", om(icc_math::colorants_to_xyz_d50(
        [0.4124, 0.2126, 0.0193],
        [0.3576, 0.7152, 0.1192],
        [0.1805, 0.0722, 0.9505],
        Some(legacy_wtpt),
        None,
    )));
    println!("colorants_d50 {}", om(icc_math::colorants_to_xyz_d50(
        [0.4361, 0.2225, 0.0139],
        [0.3851, 0.7169, 0.0971],
        [0.1431, 0.0606, 0.7141],
        Some(d50),
        None,
    )));
    println!("colorants_chad {}", om(icc_math::colorants_to_xyz_d50(
        [0.4124, 0.2126, 0.0193],
        [0.3576, 0.7152, 0.1192],
        [0.1805, 0.0722, 0.9505],
        Some(legacy_wtpt),
        Some(icc_math::bradford_adapt(legacy_wtpt, d50).unwrap()),
    )));
    println!("colorants_none {}", om(icc_math::colorants_to_xyz_d50(
        [0.0, 0.0, 0.0], [0.0, 0.0, 0.0], [0.0, 0.0, 0.0], None, None,
    )));
    println!("lab_to_xyz_d50 {}", v3f(icc_math::lab_to_xyz_d50([50.0, 20.0, -30.0])));
    println!("xyz_d50_to_lab {}", v3f(icc_math::xyz_d50_to_lab([0.5, 0.4, 0.3])));
    println!("xyz_d50_to_lab_low {}", v3f(icc_math::xyz_d50_to_lab([0.001, 0.002, 0.003])));
    println!("mat3_to_f32 {}", m3f(&icc_math::mat3_to_f32(icc_math::srgb_to_xyz_d50())));

    // CLUTs: value(i) = i * 0.37 - 1.1 (f32).
    let clut = |n: usize| -> Vec<f32> { (0..n).map(|i| (i as f32) * 0.37 - 1.1).collect() };
    let c3 = clut(3 * 3 * 3 * 3);
    let inputs3: [[f32; 3]; 4] = [[0.0, 0.0, 0.0], [0.25, 0.6, 0.9], [1.0, 1.0, 1.0], [0.7, 0.1, 0.45]];
    for inp in inputs3.iter() {
        println!("eval_clut_3d {}", v3f(icc_math::eval_clut_3d(&c3, [3, 3, 3], *inp)));
    }
    let c4 = clut(2 * 3 * 2 * 4 * 3);
    let inputs4: [[f32; 4]; 3] = [[0.0, 0.0, 0.0, 0.0], [0.3, 0.8, 0.5, 0.2], [1.0, 0.5, 0.0, 1.0]];
    for inp in inputs4.iter() {
        println!("eval_clut_4d {}", v3f(icc_math::eval_clut_4d(&c4, [2, 3, 2, 4], *inp)));
    }
    let c1 = clut(5 * 3);
    for x in [0.0f32, 0.33, 0.5, 1.0] {
        println!("eval_clut_1d {}", v3f(icc_math::eval_clut_1d(&c1, 5, x)));
    }
}
