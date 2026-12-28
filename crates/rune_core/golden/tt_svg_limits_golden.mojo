from rune_core.svg_limits import SvgLimits


def main():
    var limits = SvgLimits.default()
    print(
        limits.max_svg_bytes, limits.max_output_bytes, limits.max_depth,
        limits.max_elements, limits.max_shapes, limits.max_layers,
        limits.max_animations, limits.max_attrs_per_tag, limits.max_path_bytes,
        limits.max_path_commands, limits.max_points_numbers, limits.max_keyframes,
        limits.max_dash_entries, limits.max_transform_ops,
    )
