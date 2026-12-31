# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/text/mod.rs
# (generic CSS family names). Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""SVG text package: generic font-family detection, layout helpers and scratch.

Not yet ported from upstream mod.rs: `FontSet`, the strict SFNT/TTC validator, `FaceMetrics`,
and `shape_run_to_path`. They need the Mojo rune_font shaping API, which is not wired here.
"""


def is_generic_family(name: String) -> Bool:
    """True for the CSS generic family keywords (ASCII case-insensitive), including `ui-*` variants."""
    var lower = name.lower()
    return (
        lower == "serif"
        or lower == "sans-serif"
        or lower == "monospace"
        or lower == "cursive"
        or lower == "fantasy"
        or lower == "system-ui"
        or lower == "ui-sans-serif"
        or lower == "ui-serif"
        or lower == "ui-monospace"
        or lower == "ui-rounded"
    )
