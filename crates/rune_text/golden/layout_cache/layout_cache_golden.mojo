# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/layout/cache.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.memory import ArcPointer, bitcast
from std.collections import Optional

from rune_core.tok import TextStyle
from rune_text.engine.breaker.mod import BrokenParagraph
from rune_text.layout.cache.mod import CachedElision, Cache, Entry, single_line_advance
from rune_text.layout.cache.fast import L1Cache, ShapeIndex
from rune_text.shared_types_47_1 import Keep, PlainHitL0


def main() raises:
    var l1 = L1Cache()
    l1.put(UInt64(7), UInt32(3), UInt64(700))
    print(String("l1|", l1.get(UInt64(7), UInt32(3)).value()))
    print(String("l1_stale_gen|", Int(Bool(l1.get(UInt64(7), UInt32(4))))))
    l1.put(UInt64(71), UInt32(3), UInt64(7100))
    print(
        String(
            "l1_collision|",
            Int(Bool(l1.get(UInt64(7), UInt32(3)))),
            "|",
            l1.get(UInt64(71), UInt32(3)).value(),
        )
    )
    l1.invalidate_all()
    print(String("l1_epoch|", Int(Bool(l1.get(UInt64(71), UInt32(3))))))

    var shapes = ShapeIndex()
    _ = shapes.insert(UInt64(12), UInt64(120))
    shapes.mark_kept_touch_fresh(UInt32(8))
    var deferred = shapes.try_defer_kept_touch(UInt32(10), UInt32(4))
    var pending = shapes.take_pending_kept_touch().value()
    shapes.note_evicted(UInt64(12), UInt64(999))
    print(
        String(
            "shape|",
            shapes.len(),
            "|",
            shapes.evict_debt(),
            "|",
            Int(deferred),
            "|",
            pending[0],
            "|",
            pending[1],
        )
    )

    var cache = Cache[Int]()
    var first = Entry[Int](17, UInt32(1), UInt32(24), UInt64(9))
    first = first.with_single_line_adv(10.0)
    cache.insert(UInt64(100), first)
    _ = cache.get_mut_touch(UInt64(100), UInt32(2))
    cache.insert(UInt64(200), Entry[Int](23, UInt32(1), UInt32(8), UInt64(9)))
    print(
        String(
            "cache|",
            cache.len(),
            "|",
            cache.total_bytes(),
            "|",
            cache.used_gen_bytes_at(UInt32(2)),
            "|",
            cache.prob_bytes(),
            "|",
            Int(cache.has_probationary()),
        )
    )
    print(
        String(
            "fit|",
            Int(first.fits_single_line(Optional[Float32](10.0))),
            "|",
            Int(first.fits_single_line(Optional[Float32](11.0))),
            "|",
            first.shape_key(),
        )
    )
    var removed = cache.remove(UInt64(100)).value()
    print(
        String(
            "remove|",
            removed.cost,
            "|",
            cache.total_bytes(),
            "|",
            cache.prob_bytes(),
        )
    )

    var style = TextStyle(12.0, 400.0)
    var hit = PlainHitL0.from_keys(
        "abc",
        style,
        1.0,
        Optional[Float32](80.0),
        UInt64(3),
        UInt64(4),
        UInt64(5),
        UInt64(6),
    )
    print(
        String(
            "plain_hit|",
            Int(
                hit.matches(
                    "abc", style, 1.0, Optional[Float32](80.0), UInt64(3)
                )
            ),
            "|",
            Int(
                hit.matches(
                    "abcd", style, 1.0, Optional[Float32](80.0), UInt64(3)
                )
            ),
            "|",
            hit.layout_key,
        )
    )
    var empty = BrokenParagraph.empty()
    print(
        String(
            "keep|",
            Int(Keep.Cached == Keep.Cached),
            "|",
            Int(Keep.Owned == Keep.Cached),
            "|",
            bitcast[DType.uint32](single_line_advance(empty, "x", True)),
        )
    )
    var elision_owner = ArcPointer[BrokenParagraph](BrokenParagraph.empty())
    var elision = CachedElision(elision_owner, UInt(3), UInt(9))
    print(String("elision|", elision.head, "|", elision.tail))
