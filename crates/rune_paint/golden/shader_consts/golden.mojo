# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-paint/src/shader_consts_tests.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver: prints the Rust text that the WGSL parse produces for the six shaders.

Run from the project root; diff the output with upstream's checked-in file:
    pixi run mojo run --Werror --fp-mode contract=off -I crates -I port crates/rune_paint/golden/shader_consts/golden.mojo > out.rs
    diff out.rs upstream/src/crates/rune-paint/src/shader_consts.rs
"""
from rune_paint.shader_consts_check import load_shader_sources, parse_shader_consts


def main() raises:
    var src = load_shader_sources("crates/rune_paint/shaders")
    print(
        parse_shader_consts(
            "shaders",
            src[0], src[1], src[2], src[3], src[4], src[5],
        ),
        end="",
    )
