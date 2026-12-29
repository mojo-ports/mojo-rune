# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/atlas/cache_gauge.rs (golden driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints `hashbrown_map_bytes` over a fixed grid for diff against the Rust driver in rust/main.rs.

Usage: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port \
    crates/rune_text_raster/golden/atlas_cache_gauge/cache_gauge_golden.mojo"""
from rune_text_raster.atlas.cache_gauge import CacheLease, hashbrown_map_bytes


def main():
    var caps: List[Int] = [0, 1, 2, 3, 7, 8, 9, 14, 15, 16, 100, 256, 2048, 32768]
    var sizes: List[Int] = [1, 8, 24, 48]
    for c in caps:
        for s in sizes:
            print(c, s, hashbrown_map_bytes(c, s))
    var lease = CacheLease()
    print("lease_default", lease.bytes())
    lease.set(4096)
    print("lease_set", lease.bytes())
