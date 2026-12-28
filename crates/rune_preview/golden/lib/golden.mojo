# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-preview/src/lib.rs (public API)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Golden driver: prints the public names of lib.rs, one per line, in lib.rs order.
# Diff: pixi run mojo run ... golden.mojo > mojo_out.txt; diff rust_out.txt mojo_out.txt
from rune_preview.lib import public_api_names


def main():
    for name in public_api_names():
        print(name)
