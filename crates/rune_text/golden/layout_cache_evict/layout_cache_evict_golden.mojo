# Ported from Rune's layout/cache_evict.rs.
from std.collections import List, Optional

from rune_text.layout.cache.mod import Cache, Entry
from rune_text.layout.cache.fast import ShapeIndex
from rune_text.layout.cache_evict import SlruScratch, compute_cutoff, evict_shared_slru


def main() raises:
    var items = List[Tuple[UInt32, UInt]]()
    items.append((UInt32(1), UInt(20)))
    items.append((UInt32(2), UInt(30)))
    items.append((UInt32(3), UInt(40)))
    var result = compute_cutoff(items, UInt(60))
    var all_fit = result[2].value() if result[2] else UInt.max
    print(
        String(
            "cutoff|",
            result[0].age,
            "|",
            result[0].room,
            "|",
            result[1],
            "|",
            all_fit,
        )
    )

    var layouts = Cache[Int]()
    var paragraphs = Cache[Int]()
    var shapes = ShapeIndex()
    layouts.insert(UInt64(1), Entry[Int](1, UInt32(10), UInt32(30), UInt64(101)))
    layouts.insert(
        UInt64(2),
        Entry[Int](2, UInt32(8), UInt32(150), UInt64(102)).with_promoted(True),
    )
    layouts.insert(UInt64(3), Entry[Int](3, UInt32(9), UInt32(20), UInt64(103)))
    layouts.insert(UInt64(4), Entry[Int](4, UInt32(9), UInt32(20), UInt64(104)))
    paragraphs.insert(UInt64(5), Entry[Int](5, UInt32(9), UInt32(20), UInt64(105)))
    paragraphs.insert(
        UInt64(6),
        Entry[Int](6, UInt32(8), UInt32(20), UInt64(106)).with_pinned(True),
    )
    for key in range(101, 105):
        _ = shapes.insert(UInt64(key), UInt64(key - 100))
    var scratch = SlruScratch()
    evict_shared_slru(
        layouts,
        paragraphs,
        shapes,
        UInt32(10),
        UInt(200),
        None,
        False,
        scratch,
    )
    var stale = layouts.total_bytes() + paragraphs.total_bytes() - UInt64(50)
    var probationary_kept = Int(layouts.contains_key(UInt64(3)))
    probationary_kept += Int(layouts.contains_key(UInt64(4)))
    probationary_kept += Int(paragraphs.contains_key(UInt64(5)))
    print(String("shared|", stale, "|", probationary_kept, "|", Int(layouts.contains_key(UInt64(2)))))
