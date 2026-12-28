# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-embed/src/lib.rs (public API)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Golden driver: prints the default-feature names of lib.rs, one per line, the same order as
# rust/src/main.rs. Diff: mojo run ... golden.mojo > mojo_out.txt; diff rust_out.txt mojo_out.txt
from rune_embed.lib import public_api_names


def main():
    for name in public_api_names():
        print(name)
