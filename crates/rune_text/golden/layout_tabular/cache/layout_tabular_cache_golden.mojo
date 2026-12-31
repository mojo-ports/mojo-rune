# Ported from Rune's layout/tabular.rs and layout/tabular/probe.rs.
from rune_core.tok import OpticalSize, TextStyle
from rune_text.engine.breaker.mod import BrokenParagraph
from rune_text.layout.tabular.mod import (
    DE_BRUIJN_DIGITS,
    TabularCache,
    TabularEntryState,
    TabularKey,
)
from rune_text.layout.tabular.probe import probe_header


def main() raises:
    var style = TextStyle(14.0, 400.0)
    var key = TabularKey.from_text("acct 12", style, 1.0, UInt64(5)).value()
    var same = TabularKey.from_text("acct 98", style, 1.0, UInt64(5)).value()
    var other_style = style.copy()
    other_style.optical_size = OpticalSize.Fixed(14.0)
    var different = TabularKey.from_text("acct 98", other_style, 1.0, UInt64(5)).value()
    print(
        String(
            "key|",
            key.mask,
            "|",
            key.len,
            "|",
            Int(key == same),
            "|",
            Int(not (key == different)),
            "|",
            key.family_features_hash,
        )
    )

    var no_digit = TabularKey.from_text("acct", style, 1.0, UInt64(5))
    var newline = TabularKey.from_text("a\n1", style, 1.0, UInt64(5))
    var non_ascii = TabularKey.from_text("é1", style, 1.0, UInt64(5))
    var bad_size_style = TextStyle(0.0, 400.0)
    var bad_size = TabularKey.from_text("x1", bad_size_style, 1.0, UInt64(0))
    var bad_scale = TabularKey.from_text("x1", style, 0.0, UInt64(0))
    var bad_optical_style = style.copy()
    bad_optical_style.optical_size = OpticalSize.Fixed(0.0)
    var bad_optical = TabularKey.from_text("x1", bad_optical_style, 1.0, UInt64(0))
    print(
        String(
            "invalid|",
            Int(not no_digit),
            "|",
            Int(not newline),
            "|",
            Int(not non_ascii),
            "|",
            Int(not bad_size),
            "|",
            Int(not bad_scale),
            "|",
            Int(not bad_optical),
        )
    )

    var cache = TabularCache[Int]()
    var first_key = TabularKey.from_text("x1", style, 1.0, UInt64(0)).value()
    var second_key = TabularKey.from_text("x1", style, 1.0, UInt64(1)).value()
    cache.insert(first_key, TabularEntryState[Int].Verified(9, UInt(512)))
    cache.insert(second_key, TabularEntryState[Int].Observed(UInt32(0x41A00000), "x1"))
    _ = cache.lookup(first_key)
    for i in range(2, 129):
        var next_key = TabularKey.from_text("x1", style, 1.0, UInt64(i)).value()
        cache.insert(next_key, TabularEntryState[Int].Ineligible())
    var has_first = cache.lookup(first_key)
    var has_second = cache.lookup(second_key)
    print(
        String(
            "cache|",
            cache.len(),
            "|",
            cache.payload_bytes,
            "|",
            Int(Bool(has_first)),
            "|",
            Int(Bool(has_second)),
        )
    )
    cache.mark_held(first_key, True)
    cache.trim(False)
    print(
        String(
            "trim|",
            cache.len(),
            "|",
            cache.payload_bytes,
            "|",
            Int(Bool(cache.lookup(first_key))),
        )
    )
    cache.release()
    print(String("release|", cache.len(), "|", cache.payload_bytes))
    var empty = BrokenParagraph.empty()
    print(String("probe_empty|", Int(Bool(probe_header(empty, UInt(0))))))
    print(String("debruijn|", DE_BRUIJN_DIGITS.byte_length()))
