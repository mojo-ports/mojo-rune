# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/atlas/sparse.rs (golden driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints one line per generated case for `shared/sparse.mojo`. `rust/main.rs` prints the same lines
from the upstream sparse.rs, and `run.sh` diffs the two.

Each case mixes pushes, in-place bordered updates, drains (partial and full), probes, blits, a merge
into a flat CPU buffer, and a CPU-slot migration. Inputs come from a xorshift64 generator seeded with
case index + 1, so both drivers see the same numbers. Every byte buffer is folded into a hash
(rotl 5, xor), so the line is short and the diff still covers all the bytes."""

from std.bit import rotate_bits_left
from rune_text_raster.shared.sparse import (
    SparsePage,
    RowBand,
    DrainResult,
)

comptime CASES = 1200
comptime BLIT_ROWS = 64
comptime MIGRATE_ROWS = 16


struct Rng(Movable):
    var s: UInt64

    def __init__(out self, seed: UInt64):
        self.s = seed
        for _ in range(16):
            _ = self.next()

    def next(mut self) -> UInt64:
        var x = self.s
        x ^= x << 13
        x ^= x >> 7
        x ^= x << 17
        self.s = x
        return x

    def below(mut self, n: Int) -> Int:
        return Int(self.next() % UInt64(n))


def fold(h: UInt64, v: UInt64) -> UInt64:
    return rotate_bits_left[5](h) ^ v


def hash_bytes(seed: UInt64, data: List[UInt8]) -> UInt64:
    var h = seed
    for b in data:
        h = fold(h, UInt64(b))
    return h


def drain_hash(res: DrainResult) -> UInt64:
    var h: UInt64 = 0
    for k in range(len(res.batches)):
        h = fold(h, UInt64(res.batches[k].x))
        h = fold(h, UInt64(res.batches[k].y))
        h = fold(h, UInt64(res.batches[k].w))
        h = fold(h, UInt64(res.batches[k].h))
        h = hash_bytes(h, res.batches[k].bytes)
    return h


def push_random(
    mut rng: Rng,
    mut page: SparsePage,
    mut seen: List[Int],
    mut bx: List[Int],
    mut by: List[Int],
    mut bs: List[Int],
) -> Bool:
    var x = 1 + rng.below(40)
    var y = 1 + rng.below(40)
    var bordered = rng.below(3) == 0
    var w = 1 + rng.below(6)
    var h = w if bordered else 1 + rng.below(6)
    var src = List[UInt8]()
    for _ in range(w * h):
        src.append(UInt8(rng.below(256)))
    var ix = x + 1 if bordered else x
    var iy = y + 1 if bordered else y
    var k = ix | (iy << 16)
    if k in seen:
        return False
    seen.append(k)
    page.push(x, y, w, h, bordered, src)
    if bordered:
        bx.append(x)
        by.append(y)
        bs.append(w)
    return True


def run_case(i: Int) raises:
    var rng = Rng(UInt64(i + 1))
    var page = SparsePage()
    var seen = List[Int]()
    var bx = List[Int]()
    var by = List[Int]()
    var bs = List[Int]()

    var n = 1 + rng.below(10)
    var pushes = 0
    for _ in range(n):
        if push_random(rng, page, seen, bx, by, bs):
            pushes += 1

    var nupd = 0
    if len(bx) > 0:
        nupd = rng.below(3)
    for _ in range(nupd):
        var j = rng.below(len(bx))
        var cov = List[UInt8]()
        for _ in range(bs[j] * bs[j]):
            cov.append(UInt8(rng.below(256)))
        page.update_bordered(bx[j], by[j], bs[j], cov)

    var d1 = page.drain_uploads(False)
    var h1 = drain_hash(d1)

    var force = rng.below(2) == 0
    var extra = rng.below(4)
    var pushed2 = 0
    for _ in range(extra):
        if push_random(rng, page, seen, bx, by, bs):
            pushed2 += 1
    var d2 = page.drain_uploads(force)
    var h2 = drain_hash(d2)
    var tail = rng.below(3)
    for _ in range(tail):
        _ = push_random(rng, page, seen, bx, by, bs)

    var pb = 0
    for _ in range(6):
        var x = 0
        var y = 0
        if len(seen) > 0:
            var key = seen[rng.below(len(seen))]
            x = key & 0xFFFF
            y = key >> 16
        if rng.below(2) == 0 and x > 0 and y > 0:
            x -= 1
            y -= 1
        var allow = rng.below(2) == 0
        pb = pb * 2 + (1 if page.contains_mask(x, y, allow) else 0)

    var fh: UInt64 = 0
    for _ in range(4):
        var x = 0
        var y = 0
        if len(seen) > 0:
            var key = seen[rng.below(len(seen))]
            x = key & 0xFFFF
            y = key >> 16
        var w = 1 + rng.below(6)
        var h = w
        var found = page.find_mask(x, y, w, h)
        if found:
            fh = hash_bytes(fold(fh, 1), found.value())
        else:
            fh = fold(fh, 0)

    var blit = List[UInt8](length=2048 * BLIT_ROWS, fill=0)
    page.blit_into(blit)
    var bh = hash_bytes(0, blit)

    var has_skip = rng.below(2) == 0
    var sa = rng.below(60)
    var sb = rng.below(60)
    var data = List[UInt8]()
    var pend = page.merge_into_cpu_data(data, RowBand(has_skip, sa, sb))
    var mh = hash_bytes(0, data)
    var has_after = page.has_masks()

    var page2 = SparsePage()
    var nslots = rng.below(6)
    var sx = List[Int]()
    var sy = List[Int]()
    for _ in range(nslots):
        var x = rng.below(50)
        var y = rng.below(50)
        var w = rng.below(8)
        var h = rng.below(8)
        var b = rng.below(2) == 0
        page2.record_cpu_slot(x, y, w, h, b)
        sx.append(x)
        sy.append(y)
    var cpu = List[UInt8](length=2048 * MIGRATE_ROWS, fill=0)
    for c in range(len(cpu)):
        cpu[c] = UInt8(rng.below(256))
    var cprobe = 0
    for _ in range(4):
        var x = 0
        var y = 0
        if len(sx) > 0:
            var j = rng.below(len(sx))
            x = sx[j]
            y = sy[j]
        if rng.below(2) == 0 and x > 0 and y > 0:
            x -= 1
            y -= 1
        var allow = rng.below(2) == 0
        cprobe = cprobe * 2 + (1 if page2.contains_cpu_slot(x, y, allow, MIGRATE_ROWS) else 0)
    page2.migrate_from_cpu(cpu)
    var bl2 = List[UInt8](length=2048 * MIGRATE_ROWS, fill=0)
    page2.blit_into(bl2)

    var vals = List[UInt64]()
    vals.append(UInt64(i))
    vals.append(UInt64(pushes))
    vals.append(UInt64(nupd))
    vals.append(UInt64(Int(d1.did_full)))
    vals.append(UInt64(Int(d1.non_append)))
    vals.append(UInt64(len(d1.batches)))
    vals.append(h1)
    vals.append(UInt64(Int(force)))
    vals.append(UInt64(pushed2))
    vals.append(UInt64(Int(d2.did_full)))
    vals.append(UInt64(Int(d2.non_append)))
    vals.append(UInt64(len(d2.batches)))
    vals.append(h2)
    vals.append(UInt64(pb))
    vals.append(fh)
    vals.append(bh)
    vals.append(UInt64(Int(pend.present)))
    vals.append(UInt64(pend.y0))
    vals.append(UInt64(pend.y1))
    vals.append(UInt64(len(data)))
    vals.append(mh)
    vals.append(UInt64(Int(has_after)))
    vals.append(UInt64(Int(page2.has_masks())))
    vals.append(hash_bytes(0, bl2))
    vals.append(UInt64(cprobe))
    var line = String()
    for k in range(len(vals)):
        if k > 0:
            line += " "
        line += String(vals[k])
    print(line)


def main() raises:
    for i in range(CASES):
        run_case(i)
