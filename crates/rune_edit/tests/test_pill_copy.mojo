# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/pill_copy_tests.rs
# The Rust closure becomes a table of (id, replacement) pairs (Some) plus a `seen` list that
# records each id the closure would have been called with; ids absent from the table are None.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true

from rune_edit.rich_document import RichEdit


def _table(*rows: Tuple[String, String]) -> List[Tuple[String, String]]:
    var out = List[Tuple[String, String]]()
    for i in range(len(rows)):
        out.append(rows[i])
    return out^


def test_selected_with_pills_replaces_wholly_selected_pills_and_falls_back_on_none() raises:
    var e = RichEdit(String("See ")).rich_on()
    e.insert_pill(String("https://example.com/1"), String("Ben in #general"))
    e.insert(String(" and "))
    e.insert_pill(String("missing:id"), String("@Fallback"))
    e.insert(String(" plus "))
    e.insert_pill(String("empty:id"), String("@Silent"))
    e.insert(String("!"))

    e.set_selection(4, 4 + String("Ben in #general").byte_length())
    var seen = List[String]()
    var single = e.selected_with_pills(
        _table((String("https://example.com/1"), String("https://example.com/1"))), seen
    )
    assert_equal(single, "https://example.com/1")

    e.set_selection(0, e.text.byte_length())
    seen = List[String]()
    var mixed = e.selected_with_pills(
        _table(
            (String("https://example.com/1"), String("https://example.com/1")),
            (String("empty:id"), String("")),
        ),
        seen,
    )
    assert_equal(len(seen), 3)
    assert_equal(seen[0], "https://example.com/1")
    assert_equal(seen[1], "missing:id")
    assert_equal(seen[2], "empty:id")
    assert_equal(mixed, "See https://example.com/1 and @Fallback plus !")
    assert_equal(e.selected_text(), "See Ben in #general and @Fallback plus @Silent!")


def test_selected_with_pills_handles_adjacent_multiline_utf8_and_rtl_pills() raises:
    var e = RichEdit(String("héllo ")).rich_on()
    e.insert_pill(String("u:1"), String("👋@مرحبا"))
    e.insert_pill(String("u:2"), String("日本語"))
    e.insert(String("\nمرحبا "))
    e.insert_pill(String("u:3"), String("שלום"))
    e.insert(String(" 🦀"))

    e.set_selection(0, e.text.byte_length())
    var seen = List[String]()
    var table = _table(
        (String("u:1"), String("<https://example.com/1>")),
        (String("u:2"), String("<https://example.com/2>")),
        (String("u:3"), String("https://rtl.example/שלום")),
    )
    var out = e.selected_with_pills(table, seen)
    assert_equal(
        out,
        "héllo <https://example.com/1><https://example.com/2>\nمرحبا https://rtl.example/שלום 🦀",
    )

    var second_line = e.text.find("\n").value() + 1
    e.set_selection(second_line, e.text.byte_length())
    var called = List[String]()
    var line2 = e.selected_with_pills(_table((String("u:3"), String("URL"))), called)
    assert_equal(len(called), 1)
    assert_equal(called[0], "u:3")
    assert_equal(line2, "مرحبا URL 🦀")


def test_selected_with_pills_skips_partial_ranges_empty_selections_and_secure_fields() raises:
    var e = RichEdit(String("a ")).rich_on()
    e.insert_pill(String("agent:x"), String("@x-agent"))
    e.insert(String(" b"))
    var table = _table((String("agent:x"), String("REPLACED")))

    e.set_caret(2)
    var seen = List[String]()
    assert_equal(e.selected_with_pills(table, seen), "")
    assert_equal(len(seen), 0)

    e.anchor = 3
    e.focus = 8
    assert_equal(e.selected_with_pills(table, seen), "x-age")
    assert_equal(len(seen), 0)

    var plain = RichEdit(String("plain text"))
    plain.set_selection(0, 5)
    assert_equal(plain.selected_with_pills(table, seen), "plain")
    assert_equal(len(seen), 0)

    var secret = RichEdit(String("hunter2"))
    secret.set_secure(True)
    secret.set_selection(0, 7)
    assert_equal(secret.selected_with_pills(table, seen), "")
    assert_equal(len(seen), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
