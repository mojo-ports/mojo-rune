# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-render-fx/src/layers/cutout/wgsl.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver: prints the cutout WGSL string byte for byte.

Run: `pixi run mojo run --Werror --fp-mode contract=off -I crates crates/rune_render_fx/golden/layers_cutout_wgsl/cutout_wgsl_golden.mojo`
Compared against `extract_upstream.py`, which reads the same string from the upstream Rust source.
"""

from rune_render_fx.layers.cutout.wgsl import cutout_wgsl


def main():
    print(cutout_wgsl(), end="")
