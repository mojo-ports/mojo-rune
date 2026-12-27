# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/html/serialize_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal
from rune_edit.html_export import Block, BlockKind, escape_html, escape_html_attr, selected_html_range, to_html
from rune_text_types.tt_direction import Flow


def test_escaping() raises:
    var text = "&<>\"'\x00\t\r\n\x01\x1f\x7fé中😀"
    var output = "prefix:"
    escape_html(text, output)
    assert_equal(output, "prefix:&amp;&lt;&gt;&quot;'\x00\t\r\n\x01\x1f\x7fé中😀")
    output = "prefix:"
    escape_html_attr(text, output)
    assert_equal(output, "prefix:&amp;&lt;&gt;&quot;&#39;&#9;&#13;&#10;\x01\x1f\x7fé中😀")


def test_blocks() raises:
    var blocks: List[Block] = [
        Block(BlockKind.Heading, 9),
        Block(BlockKind.Code),
        Block(BlockKind.Code),
        Block(BlockKind.Rule),
        Block(BlockKind.Quote),
        Block(BlockKind.Quote),
    ]
    var soft: List[Int] = [5, 4, 3, 0, 5, 9]
    assert_equal(
        to_html("title\n<&\n>\n\nquote\nline", blocks, soft),
        "<h6>title</h6><pre><code>&lt;&amp;\n&gt;</code></pre><hr><blockquote>quote<br>line</blockquote>",
    )
    assert_equal(to_html("content\n", [Block(BlockKind.Rule)]), "<p>content</p><p></p>")
    assert_equal(to_html("", [Block(BlockKind.Quote)]), "<blockquote></blockquote>")
    assert_equal(to_html(""), "")


def test_list_depth_kind_and_soft_breaks() raises:
    var blocks: List[Block] = [
        Block(BlockKind.Bullet, 0),
        Block(BlockKind.Bullet, 0),
        Block(BlockKind.Bullet, 2),
        Block(BlockKind.Numbered, 2),
        Block(BlockKind.Numbered, 0),
    ]
    var soft: List[Int] = [1, 2]
    assert_equal(
        to_html("a\nb\nc\nd\ne", blocks, soft),
        "<ul><li>a<br>b</li><ul><ul><li>c</li></ul><ol><li>d</li></ol></ul></ul><ol><li>e</li></ol>",
    )


def test_selection_and_direction() raises:
    assert_equal(selected_html_range("éabc", 1, 4), "<p>éab</p>")
    assert_equal(selected_html_range("a\nb", 1, 2), "")
    assert_equal(selected_html_range("a\n\nb\n", 1, 5), "<p></p><p>b</p><p></p>")
    assert_equal(selected_html_range("word", 3, 1), "")
    assert_equal(selected_html_range("word", 0, 4, secure=True), "")
    assert_equal(selected_html_range("שלום hello", 9, 99), '<p dir="rtl">hello</p>')
    assert_equal(to_html("123\nabc\nשלום\n789"), '<p>123</p><p dir="ltr">abc</p><p dir="rtl">שלום</p><p dir="rtl">789</p>')
    assert_equal(to_html("123\nabc", forced_dir=Flow.Rtl), '<p dir="rtl">123</p><p dir="rtl">abc</p>')
    assert_equal(to_html("שלום", forced_dir=Flow.Ltr), "<p>שלום</p>")
    assert_equal(to_html("a\rb\u2029c\nd"), "<p>a\rb\u2029c</p><p>d</p>")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
