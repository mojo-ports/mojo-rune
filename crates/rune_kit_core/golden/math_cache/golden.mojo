# Golden driver for part 140.7 (math/cache). Mirrors golden_rust.rs line for line: same generator,
# same draw order, same sections, same output format. Run by run.sh in this directory.
from rune_kit_core.math.cache import (
    Lru, Finished, MathCache, CacheEntry, Rows, MAX_FINISHED, MAX_FINISHED_BYTES,
)
from rune_kit_core.math.shared_types_140_6 import (
    BorrowedMathKey, MathKey, MathSrcKey, RenderedMath,
)
from rune_image.pixels.mod import Pixels


struct G(Movable):
    var s: UInt64

    def __init__(out self, s: UInt64):
        self.s = s

    def p(mut self, k: Int) -> Int:
        self.s = (self.s * 1103515245 + 12345) % 2147483648
        return Int(self.s % UInt64(k))


def _b(x: Bool) -> String:
    if x:
        return "1"
    return "0"


def _join(parts: List[String], sep: String) -> String:
    var out = String("")
    for i in range(len(parts)):
        if i > 0:
            out += sep
        out += parts[i]
    return out^


def _x(n: Int) -> String:
    var s = String("")
    for _ in range(n):
        s += "x"
    return s^


def srcs() -> List[String]:
    var v = List[String]()
    for i in range(40):
        v.append("s" + String(i) + _x(i % 7))
    return v^


def _rr(byte_len: Int) -> RenderedMath:
    return RenderedMath(UInt64(0), Pixels(), Float32(0.0), Float32(0.0), Float32(0.0), Float32(0.0), byte_len)


def rkey(mut g: G, srcs: List[String]) -> MathKey:
    var src = srcs[g.p(40)].copy()
    var display = g.p(2) == 1
    var em_pick = g.p(2)
    var em = UInt32(0x41480000)
    if em_pick == 1:
        em = UInt32(0x40000000)
    var ink0 = UInt8(g.p(2))
    var scale_pick = g.p(2)
    var scale = UInt32(0x3F800000)
    if scale_pick == 1:
        scale = UInt32(0x3F000000)
    return MathKey(src^, display, em, ink0, UInt8(2), UInt8(3), UInt8(4), scale)


def sorted_dedup(var w: List[Tuple[MathSrcKey, UInt64]]) -> List[Tuple[MathSrcKey, UInt64]]:
    # Stable insertion sort by key (Rust sort_by), then keep the first of each run (dedup_by).
    for i in range(1, len(w)):
        var x = w[i]
        var j = i
        while j > 0 and x[0].lt(w[j - 1][0]):
            w[j] = w[j - 1]
            j -= 1
        w[j] = x
    var out = List[Tuple[MathSrcKey, UInt64]]()
    for i in range(len(w)):
        if len(out) == 0 or not (out[len(out) - 1][0] == w[i][0]):
            out.append(w[i])
    return out^


def main() raises:
    var srcs = srcs()

    # Section 1: the Lru arena, with random push, touch, remove and pop_lru.
    var g = G(7)
    var lru = Lru[Int]()
    var live = List[Tuple[Int, Int]]()
    var next_key = 0
    for step in range(300):
        var op = g.p(4)
        if op == 0:
            var k = next_key
            next_key += 1
            var s = lru.push(k)
            live.append((s, k))
        elif op == 1 and len(live) > 0:
            var i = g.p(len(live))
            lru.touch(live[i][0])
        elif op == 2 and len(live) > 0:
            var i = g.p(len(live))
            var s = live[i][0]
            var last = len(live) - 1
            live[i] = live[last]
            _ = live.pop()
            _ = lru.remove(s)
        elif op == 3:
            var popped = lru.pop_lru()
            if popped:
                var k = popped.value()
                var kept = List[Tuple[Int, Int]]()
                for j in range(len(live)):
                    if live[j][1] != k:
                        kept.append(live[j])
                live = kept^
        if step % 25 == 24:
            var parts = List[String]()
            for k in lru.keys():
                parts.append(String(k))
            print("lru " + String(lru.count) + " [" + _join(parts, ",") + "]")

    # Section 2: Finished, with small limits so the bounds and the floor are exercised.
    g = G(11)
    var fin = Finished(6, 200)
    for step in range(300):
        var op = g.p(10)
        if op < 7:
            var s = srcs[g.p(40)].copy()
            var d = g.p(2) == 1
            fin.record(MathSrcKey(s^, d))
        elif op < 9:
            var s = srcs[g.p(40)].copy()
            var d = g.p(2) == 1
            print("get " + s + " " + _b(d) + " " + String(fin.get(s, d)))
        elif step % 3 == 0:
            fin.bump_all()
            print("bump " + String(step))
        if step % 50 == 49:
            var w = List[Tuple[MathSrcKey, UInt64]]()
            for _ in range(6):
                var s = srcs[g.p(40)].copy()
                var d = g.p(2) == 1
                var at = UInt64(g.p(4))
                w.append((MathSrcKey(s^, d), at))
            var moved = fin.advance(w)
            var parts = List[String]()
            for i in range(len(w)):
                parts.append(w[i][0].src + "/" + _b(w[i][0].display) + "/" + String(w[i][1]))
            print("adv " + _b(moved) + " " + _join(parts, ";"))
        if step % 30 == 29:
            print(
                "fin " + String(len(fin.by_src)) + " " + String(fin.bytes) + " " + String(fin.floor) + " "
                + String(fin.count)
            )

    # Section 3: MathCache, with inserts of ready, pending and failed entries, hits, commits,
    # removals, bitmap takes and failed clears.
    g = G(13)
    var cache = MathCache()
    var ev_n = 0
    var ev_b = 0
    for step in range(400):
        var op = g.p(10)
        if op < 6:
            var k = rkey(g, srcs)
            var kind = g.p(10)
            var entry = CacheEntry(1, _rr(0))
            if kind < 6:
                var bl = 1 + g.p(100000)
                entry = CacheEntry(2, _rr(bl))
            elif kind < 8:
                entry = CacheEntry(0, _rr(0))
            var ev = cache.insert_returning_evicted(k^, entry^)
            ev_n += len(ev)
            for r in ev:
                ev_b += r.byte_len
        elif op < 8:
            var k = rkey(g, srcs)
            var c = cache.commit
            var st = cache.hit_borrowed(
                BorrowedMathKey(k.src, k.display, k.em_bits, k.ink0, k.ink1, k.ink2, k.ink3, k.scale_bits), c
            )
            var code = -1
            if st:
                code = st.value().kind
            print("hit " + String(step) + " " + String(code))
        elif op == 8:
            cache.commit += UInt64(g.p(4))
        else:
            var k = rkey(g, srcs)
            cache.remove_entry(k)
        if step % 100 == 99:
            var d = cache.take_bitmaps()
            var sum = 0
            for r in d:
                sum += r.byte_len
            print("take " + String(len(d)) + " " + String(sum))
            var cleared = cache.clear_failed()
            print("clear " + _b(cleared))
        if step % 40 == 39:
            print(
                "cache " + String(len(cache.entries)) + " " + String(cache.total_bytes) + " "
                + String(cache.order.count) + " " + String(len(cache.rendered_srcs)) + " " + String(ev_n) + " "
                + String(ev_b) + " " + _b(cache.is_rendered_styled(srcs[0], False))
            )
        if step % 80 == 79:
            var parts = List[String]()
            for k in cache.lru_keys():
                parts.append(String(k.src.byte_length()) + _b(k.display) + String(k.ink0))
            print("lru_keys " + _join(parts, ","))

    # Section 4: Rows, with set, extend (sorted, deduplicated) and version reads, while a
    # Finished moves the sources the rows wait on.
    g = G(17)
    var rows = Rows(5)
    var fin2 = Finished(MAX_FINISHED, MAX_FINISHED_BYTES)
    var cur_gen = UInt64(0)
    for step in range(300):
        var op = g.p(5)
        var rt = UInt64(1 + g.p(3))
        var key = "row" + String(g.p(8))
        var n = g.p(6)
        var w = List[Tuple[MathSrcKey, UInt64]]()
        for _ in range(n):
            var s = srcs[g.p(40)].copy()
            var d = g.p(2) == 1
            var at = UInt64(g.p(4))
            w.append((MathSrcKey(s^, d), at))
        if op < 2:
            rows.set_waiting_at(rt, key, w^, cur_gen)
        elif op < 4:
            rows.extend_waiting(rt, key, sorted_dedup(w^), cur_gen)
        else:
            var v = rows.version_with_gen(rt, key, cur_gen, fin2)
            print("ver " + String(step) + " " + String(rt) + " " + key + " " + String(v))
        if step % 3 == 0:
            var s = srcs[g.p(40)].copy()
            var d = g.p(2) == 1
            fin2.record(MathSrcKey(s^, d))
        cur_gen += 1
        if step % 30 == 29:
            print(
                "rows " + String(rows.len()) + " " + _b(rows.contains(UInt64(1), "row0")) + " "
                + String(rows.waiting_len(UInt64(1), "row0")) + " " + _b(rows.is_overflowed(UInt64(1), "row0"))
            )
