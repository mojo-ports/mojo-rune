#[derive(Clone, Copy, PartialEq)]
struct SvgLimits {
    max_svg_bytes: usize,
    max_output_bytes: usize,
    max_depth: usize,
    max_elements: usize,
    max_shapes: usize,
    max_layers: usize,
    max_animations: usize,
    max_attrs_per_tag: usize,
    max_path_bytes: usize,
    max_path_commands: usize,
    max_points_numbers: usize,
    max_keyframes: usize,
    max_dash_entries: usize,
    min_dash_sum: f32,
    max_transform_ops: usize,
    min_view_dim: f32,
    max_view_dim: f32,
    min_dur_secs: f32,
    max_clock_secs: f32,
    max_repeat_count: f32,
    max_coord: f32,
    max_stroke_width: f32,
    max_scale: f32,
    max_skew_deg: f32,
    min_spline_y: f32,
    max_spline_y: f32,
}

impl SvgLimits {
    const DEFAULT_ICON: Self = Self {
        max_svg_bytes: 32 * 1024,
        max_output_bytes: 64 * 1024,
        max_depth: 16,
        max_elements: 128,
        max_shapes: 64,
        max_layers: 8,
        max_animations: 16,
        max_attrs_per_tag: 32,
        max_path_bytes: 16 * 1024,
        max_path_commands: 1024,
        max_points_numbers: 1024,
        max_keyframes: 64,
        max_dash_entries: 32,
        min_dash_sum: 0.5,
        max_transform_ops: 8,
        min_view_dim: 1.0,
        max_view_dim: 4096.0,
        min_dur_secs: 0.016,
        max_clock_secs: 3600.0,
        max_repeat_count: 10_000.0,
        max_coord: 4096.0,
        max_stroke_width: 256.0,
        max_scale: 64.0,
        max_skew_deg: 85.0,
        min_spline_y: -4.0,
        max_spline_y: 5.0,
    };
}

fn main() {
    let limits = SvgLimits::DEFAULT_ICON;
    println!(
        "{} {} {} {} {} {} {} {} {} {} {} {} {} {}",
        limits.max_svg_bytes, limits.max_output_bytes, limits.max_depth,
        limits.max_elements, limits.max_shapes, limits.max_layers,
        limits.max_animations, limits.max_attrs_per_tag, limits.max_path_bytes,
        limits.max_path_commands, limits.max_points_numbers, limits.max_keyframes,
        limits.max_dash_entries, limits.max_transform_ops,
    );
    assert_eq!(limits.min_dash_sum, 0.5);
    assert_eq!(limits.min_view_dim, 1.0);
    assert_eq!(limits.max_view_dim, 4096.0);
    assert_eq!(limits.min_dur_secs, 0.016);
    assert_eq!(limits.max_clock_secs, 3600.0);
    assert_eq!(limits.max_repeat_count, 10_000.0);
    assert_eq!(limits.max_coord, 4096.0);
    assert_eq!(limits.max_stroke_width, 256.0);
    assert_eq!(limits.max_scale, 64.0);
    assert_eq!(limits.max_skew_deg, 85.0);
    assert_eq!(limits.min_spline_y, -4.0);
    assert_eq!(limits.max_spline_y, 5.0);
}
