# Ported from Rune's layout.rs aggregate module.
from rune_text.layout.mod import (
    Cache,
    Entry,
    L1Cache,
    ProbRing,
    ShapeIndex,
    `case`,
    layout_module_manifest,
    span_map,
)


def main() raises:
    var manifest = layout_module_manifest()
    print(String("modules|", manifest[0]))
    print(String("test_modules|", manifest[1]))

    var cache = Cache[Int]()
    cache.insert(UInt64(7), Entry[Int](7, UInt32(3), UInt32(1), UInt64(70)))
    var l1 = L1Cache()
    l1.put(UInt64(7), UInt32(3), UInt64(70))
    var ring = ProbRing()
    var ring_ok = ring.push(UInt64(7), UInt32(3))
    var shapes = ShapeIndex()
    _ = shapes.insert(UInt64(70), UInt64(7))
    var is_break = `case`.is_hard_line_break(UInt32(10))
    var has_break = `case`.contains_hard_line_break("a\nb")
    var interval_map = span_map.SpanMap[Int].empty()
    print(
        String(
            "exports|cache,fast,prob_ring,slru,case,span_map|",
            Int(cache.contains_key(UInt64(7))),
            "|",
            Int(Bool(l1.get(UInt64(7), UInt32(3)))),
            "|",
            Int(ring_ok),
            "|",
            shapes.len(),
            "|",
            Int(is_break),
            "|",
            Int(has_break),
            "|",
            Int(interval_map.is_empty()),
        )
    )
