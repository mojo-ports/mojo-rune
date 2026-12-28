# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/image.rs (golden driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver: `Image::to_rgba` (decode, linear-premultiplied mip 0, straight readback) per fixture.

Rust side: a scratch bin that calls `ImageCache::load(bytes)`, `wait()`, then `to_rgba()`; compare
the `img <name> <w>x<h> <fnv1a>` lines. Run from the repo root:
  pixi run mojo run --Werror --fp-mode contract=off -I crates -I port crates/rune_image/golden/golden_image_step71.mojo <manifest> <fixtures_dir>
"""

from std.sys import argv
from std.pathlib import Path
from rune_image.limits import limits_new
from rune_image.image import image_from_bytes
from rune_image.golden.golden_step71 import fnv1a, hex16


def main() raises:
    var args = argv()
    var manifest = String(args[1])
    var dir = String(args[2])
    var names = Path(manifest).read_text().split("\n")
    for nm in names:
        var name = String(nm)
        if name.strip().byte_length() == 0:
            continue
        var raw = Path(dir + "/" + name).read_bytes()
        var bytes = List[UInt8]()
        for b in raw:
            bytes.append(b)
        try:
            var img = image_from_bytes(bytes, limits_new())
            var r = img.to_rgba()
            var v = r.value().copy()
            print("img", name, String(v[0]) + "x" + String(v[1]), hex16(fnv1a(v[2])))
        except e:
            print("img", name, "ERR", String(e))
