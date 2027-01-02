# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/html_image_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Part 46.11 test file. Rust callbacks are replaced by the mapping tables of the Mojo API
# (HtmlImageImport for import, PillImage for export), so tests that record callback arguments
# or depend on a callback-built HtmlPill are ported only for their output assertions.
# Ported: round_trip (import/export/default APIs), export_filters_unsafe_and_empty_image_sources,
# missing/empty alt and fallback label (output side), quote-aware scan and attribute escaping,
# block/br/pre/link interactions, selected_html_with_images partial pill and secure parts of
# callbacks_skipped_..., hostile unclosed quotes (no timing bound), rawtext_tags_..., pill id and
# href escaping, self_closing_and_void_html_tags, void_tag_unquoted_attrs (output side).
# Not ported: the seen-list (callback argument) assertions, HtmlPill::new with an empty label,
# HtmlOptions (allow_color + import_images combined, keep_pills, Debug), paste_html_with_images
# (no such Mojo API: only paste_html_with_pills), and the import-callback-skipped paste cases.
from std.testing import TestSuite, assert_equal, assert_true

from rune_edit.html_export import Block, BlockKind
from rune_edit.html_parse import HtmlImageImport, from_html, from_html_with_images
from rune_edit.html_serialize import PillImage, selected_html_with_images, to_html, to_html_with_images
from rune_edit.marks import MARK_BOLD, MARK_LINK, MARK_PILL, Mark, MarkRange
from rune_edit.rich_document import RichEdit


def _imp(src: String, id: String) -> List[HtmlImageImport]:
    var l = List[HtmlImageImport]()
    l.append(HtmlImageImport(src, id))
    return l^


def _img(id: String, src: String, mode: Int = 1, alt: String = "") -> List[PillImage]:
    var l = List[PillImage]()
    l.append(PillImage(id, src, mode, alt))
    return l^


def _rich() -> RichEdit:
    var e = RichEdit("")
    e.rich = True
    return e^


def _pill_rows(e: RichEdit) -> String:
    var s = String("")
    for p in e.pills():
        s += String(p[0]) + ".." + String(p[1]) + "=" + p[2] + ";"
    return s^


def test_round_trip_images_and_default_apis_unchanged() raises:
    var html = '<p>Look <img src="https://cdn.example/a.png" alt="chart"> and <span data-pill="user:1">@ada</span>!</p>'
    var plain = from_html(html)
    assert_equal(plain.text, "Look and @ada!")
    assert_equal(_pill_rows(plain), "9..13=user:1;")
    assert_equal(to_html(plain), '<p>Look and <span data-pill="user:1">@ada</span>!</p>')

    var edit = from_html_with_images(html, _imp("https://cdn.example/a.png", "img:1"))
    assert_equal(edit.text, "Look chart and @ada!")
    assert_equal(_pill_rows(edit), "5..10=img:1;15..19=user:1;")
    assert_equal(
        to_html(edit),
        '<p>Look <span data-pill="img:1">chart</span> and <span data-pill="user:1">@ada</span>!</p>',
    )
    var exported = to_html_with_images(edit, _img("img:1", "https://cdn.example/a.png"))
    assert_equal(exported, html)
    edit.set_selection(0, edit.text.byte_length())
    assert_equal(selected_html_with_images(edit, _img("img:1", "https://cdn.example/a.png")), html)


def test_export_filters_unsafe_and_empty_image_sources() raises:
    var e = _rich()
    e.insert_pill("img:1", "pic")
    var bad: List[String] = [
        "",
        "   \t\n ",
        "\x00\x01",
        "javascript:alert(1)",
        "JaVaScRiPt:alert(1)",
        "  java\tscript:alert(1)",
        "java\nscript:alert(1)",
        "\x01java\rscript:alert(1)",
        "vbscript:msgbox(1)",
        "VB\tScript:x",
    ]
    for i in range(len(bad)):
        assert_equal(to_html_with_images(e, _img("img:1", bad[i])), '<p><span data-pill="img:1">pic</span></p>')
    var good: List[String] = [
        "https://example.com/a.png",
        "http://example.com/a.png",
        "data:image/png;base64,AAAA",
        "blob:https://example.com/123",
        "cid:part-1",
        "/assets/logo.svg",
        "images/cat.webp",
        "javascriptx:custom-scheme",
    ]
    for i in range(len(good)):
        assert_equal(to_html_with_images(e, _img("img:1", good[i])), '<p><img src="' + good[i] + '" alt="pic"></p>')


def test_missing_empty_alt_and_fallback_label_export() raises:
    var imports = List[HtmlImageImport]()
    imports.append(HtmlImageImport("no-alt.png", "img:no-alt.png"))
    imports.append(HtmlImageImport("empty-alt.png", "img:empty-alt.png"))
    imports.append(HtmlImageImport("multi.png", "img:multi.png"))
    var html = (
        '<p><img src="  no-alt.png  ">'
        + '<img src="empty-alt.png" alt="">'
        + '<img src="multi.png" alt="a&#10;b&#13;c&#9;d\u2028e\u2029f">'
        + '<img alt="no-src">'
        + '<img src="   &#9;  " alt="blank-src"></p>'
    )
    var edit = from_html_with_images(html, imports)
    assert_true("\n" not in edit.text)
    assert_equal(edit.text, "\uFFFC\uFFFCa b c d e f")
    var table = List[PillImage]()
    table.append(PillImage("img:no-alt.png", "no-alt.png", 1, ""))
    table.append(PillImage("img:empty-alt.png", "empty-alt.png", 2, ""))
    table.append(PillImage("img:multi.png", "multi.png", 1, ""))
    assert_equal(
        to_html_with_images(edit, table),
        '<p><img src="no-alt.png"><img src="empty-alt.png" alt=""><img src="multi.png" alt="a b c d e f"></p>',
    )


def test_attribute_escaping_round_trip() raises:
    var html = (
        '<p><img src="a.png" alt="x > y &amp; &quot;z&quot;">'
        + " <img src = 'b.png' alt = '1 > 0' />"
        + ' <img style="color:#d93025" src="c.png" alt="c">plain</p>'
    )
    var imports = List[HtmlImageImport]()
    imports.append(HtmlImageImport("a.png", "img:a"))
    imports.append(HtmlImageImport("b.png", "img:b"))
    imports.append(HtmlImageImport("c.png", "img:c"))
    var edit = from_html_with_images(html, imports)
    assert_equal(edit.text, 'x > y & "z" 1 > 0 cplain')
    for i in range(len(edit.marks)):
        assert_true(edit.marks[i].mark.kind == MARK_PILL)

    var esc = _rich()
    esc.insert_pill("img:x", "label")
    var raw_src = String("https://ex.test/p?a=1&b='2'\"<3>\x00\t\r\n")
    var raw_alt = String("A & <B> > \"C\" 'D'\x00\t\r\n")
    var exported = to_html_with_images(esc, _img("img:x", raw_src, 2, raw_alt))
    assert_equal(
        exported,
        '<p><img src="https://ex.test/p?a=1&amp;b=&#39;2&#39;&quot;&lt;3&gt;&#9;&#13;&#10;"'
        + ' alt="A &amp; &lt;B&gt; &gt; &quot;C&quot; &#39;D&#39;&#9;&#13;&#10;"></p>',
    )
    assert_true("\n" not in exported)

    var back = from_html_with_images(exported, _imp("https://ex.test/p?a=1&b='2'\"<3>", "img:x"))
    assert_equal(back.text, "A & <B> > \"C\" 'D'   ")
    var unq = from_html_with_images(
        "<p><img src=images/photo.png alt=photo> <img src=https://example.com/a.png/>"
        + " <img src=https://example.com/a.png /> <img src=images/photo.png/ alt=dir></p>",
        _imp("images/photo.png", "img:u"),
    )
    assert_equal(len(unq.pills()), 1)
    var unq2 = from_html_with_images(
        "<img src=https://example.com/a.png/>", _imp("https://example.com/a.png/", "img:u")
    )
    assert_equal(len(unq2.pills()), 1)
    var unq3 = from_html_with_images("<img src=https://example.com/a.png />", _imp("https://example.com/a.png", "img:u"))
    assert_equal(len(unq3.pills()), 1)


def test_block_br_pre_link_and_nested_pill_interactions() raises:
    var one = _imp("a.png", "img:1")
    var after_p = from_html_with_images('<p>A</p><img src="a.png" alt="pic">', one)
    assert_equal(after_p.text, "A\npic")
    var got = after_p.blocks_dense()
    assert_equal(len(got), 2)
    assert_true(got[0] == Block() and got[1] == Block())
    assert_equal(_pill_rows(after_p), "2..5=img:1;")

    var after_hr = from_html_with_images('<hr><img src="a.png" alt="pic">', one)
    assert_equal(after_hr.text, "\npic")
    var hb = after_hr.blocks_dense()
    assert_true(hb[0] == Block(BlockKind.Rule) and hb[1] == Block())
    assert_equal(_pill_rows(after_hr), "1..4=img:1;")

    var after_pre = from_html_with_images('<pre></pre><img src="a.png" alt="x">', one)
    assert_equal(after_pre.text, "\nx")
    var pb = after_pre.blocks_dense()
    assert_true(pb[0] == Block(BlockKind.Code) and pb[1] == Block())
    assert_equal(_pill_rows(after_pre), "1..2=img:1;")

    var with_br = from_html_with_images('<p>A<br><img src="a.png" alt="pic"></p>', one)
    assert_equal(with_br.text, "A\npic")
    assert_equal(len(with_br.soft_breaks), 1)
    assert_equal(with_br.soft_breaks[0], 1)
    assert_equal(_pill_rows(with_br), "2..5=img:1;")
    assert_equal(
        to_html_with_images(with_br, _img("img:1", "a.png")), '<p>A<br><img src="a.png" alt="pic"></p>'
    )

    var skipped = from_html_with_images('<p>A<br><img src="skip.png"></p>', one)
    assert_equal(skipped.text, "A")
    assert_equal(len(skipped.soft_breaks), 0)

    var blocked = from_html_with_images(
        '<pre><img src="a.png" alt="x">code</pre><p><span data-pill="outer">hi <img src="a.png" alt="y"></span></p>',
        one,
    )
    assert_equal(blocked.text, "code\nhi ")
    assert_equal(_pill_rows(blocked), "5..8=outer;")

    var linked = from_html_with_images(
        '<p><a href="https://example.com"><em><strong><img src="a.png" alt="logo"></strong></em></a></p>', one
    )
    assert_equal(
        to_html_with_images(linked, _img("img:1", "a.png")),
        '<p><a href="https://example.com"><strong><em><img src="a.png" alt="logo"></em></strong></a></p>',
    )


def test_selected_and_secure_exports_skip_images() raises:
    var edit = _rich()
    edit.insert("a ")
    edit.insert_pill("img:1", "picture")
    edit.insert(" b")
    var table = _img("img:1", "a.png")
    edit.set_caret(2)
    assert_equal(selected_html_with_images(edit, table), "")
    edit.anchor = 3
    edit.focus = 8
    assert_equal(selected_html_with_images(edit, table), "<p>ictur</p>")

    var secret = RichEdit("secret")
    secret.set_secure(True)
    secret.set_selection(0, 6)
    assert_equal(selected_html_with_images(secret, table), "")
    assert_equal(to_html_with_images(secret, table), "<p>secret</p>")


def test_hostile_unclosed_quotes_terminate() raises:
    var n = 300
    var cases = List[String]()
    var a = String("")
    var b = String("")
    var c = String("")
    var p = String("")
    for _ in range(n):
        a += '<img alt="'
        b += '<img alt=">'
        c += '<img alt=">" title="'
        p += "<p>x</p>"
    cases.append(a)
    cases.append(b)
    cases.append(c)
    cases.append('<img alt=">' + p)
    cases.append('<img alt=">" title="' + p)
    cases.append("<img src='a.png' alt='>" + p)
    for i in range(len(cases)):
        var e = from_html_with_images(cases[i], _imp("a.png", "img:1"))
        _ = to_html_with_images(e, _img("img:1", "a.png"))


def test_rawtext_tags_with_multibyte_utf8_and_prefix_lookalikes() raises:
    var html: List[String] = [
        "a<script>const s = 'é🚀漢';</script>b",
        "a<script>é</scripture>hidden</SCRIPT\t >b",
        "a<script>é</scripté>hidden</script>b",
        "a<script>é</script\u00a0>hidden</script>b",
        "a<style>/*é🚀*/</stylex>hidden</StYlE/>b",
        "a<head><title>café</title></header>hidden</HEAD foo>b",
        "a<script>é🚀",
        "a<script>é</script",
        "a<script>é</script   ",
        "a<script>é</scripture>still",
        "a<script/>b",
        "<script>é</script>",
    ]
    var want: List[String] = ["ab", "ab", "ab", "ab", "ab", "ab", "a", "a", "a", "a", "ab", ""]
    for i in range(len(html)):
        assert_equal(from_html(html[i]).text, want[i])


def test_pill_id_and_link_href_escape_in_html_attributes() raises:
    var raw_href = String("https://ex.test/p?a=1&b='2'\"<3>\x00\t\r\n4")
    var raw_pill = String("u:'1'\"<2>&\x00\t\r\n")
    var edit = RichEdit("go @p")
    edit.rich = True
    edit.marks.append(MarkRange(0, 2, Mark(MARK_LINK, raw_href)))
    edit.marks.append(MarkRange(3, 5, Mark(MARK_PILL, raw_pill)))
    var exported = to_html(edit)
    assert_equal(
        exported,
        '<p><a href="https://ex.test/p?a=1&amp;b=&#39;2&#39;&quot;&lt;3&gt;&#9;&#13;&#10;4">go</a> '
        + '<span data-pill="u:&#39;1&#39;&quot;&lt;2&gt;&amp;&#9;&#13;&#10;">@p</span></p>',
    )
    var round = from_html(exported)
    assert_equal(round.text, "go @p")
    assert_equal(len(round.marks), 2)
    assert_equal(round.marks[0].mark.value, "https://ex.test/p?a=1&b='2'\"<3>\t\r\n4")
    assert_equal(round.marks[1].mark.value, "u:'1'\"<2>&\t\r\n")


def test_self_closing_and_void_tags_do_not_leak_state() raises:
    var html: List[String] = [
        "<pre/>plain",
        "<ul/>plain",
        "<ol/>plain",
        "<li/>plain",
        "<blockquote/>plain",
        "<h1/>plain",
        "<pre/><ul/><ol/><li/><blockquote/><h1/>plain",
    ]
    for i in range(len(html)):
        var e = from_html(html[i])
        var b = e.blocks_dense()
        assert_equal(len(b), 1)
        assert_true(b[0] == Block())
        assert_equal(len(e.marks), 0)
    var inl: List[String] = [
        "<b/>plain",
        '<a href="https://example.com"/>plain',
        '<span data-pill="x"/>plain',
        '<meta style="color:red">plain',
        '<input style="font-weight:bold"/>plain',
    ]
    for i in range(len(inl)):
        var e = from_html(inl[i])
        assert_equal(e.text, "plain")
        assert_equal(len(e.marks), 0)

    var hr = from_html('<p>a</p><hr style="font-weight:bold"><p>b</p>')
    assert_equal(len(hr.blocks_dense()), 3)
    assert_equal(len(hr.marks), 0)

    var unsplit = from_html('<b>a<b style="font-weight:normal"/>b</b>')
    assert_equal(unsplit.text, "ab")
    assert_equal(len(unsplit.marks), 1)
    assert_equal(unsplit.marks[0].start, 0)
    assert_equal(unsplit.marks[0].end, 2)
    assert_true(unsplit.marks[0].mark.kind == MARK_BOLD)

    assert_equal(from_html("<p>a<br/>b</p>").text, "a\nb")
    var pre_hr = from_html("<pre>a<hr/>b</pre>")
    assert_equal(pre_hr.text, "ab")
    assert_equal(len(pre_hr.blocks_dense()), 1)
    var img = from_html_with_images('<img src="https://example.com/a.png" alt="pic"/>', _imp("https://example.com/a.png", "img:1"))
    assert_equal(_pill_rows(img), "0..3=img:1;")

    var flood = String("")
    for _ in range(1000):
        flood += "<ul/>"
    var f = from_html(flood + "ok")
    assert_equal(f.text, "ok")
    assert_equal(len(f.blocks_dense()), 1)
    assert_equal(from_html("a<style>hidden</StYlE/>b").text, "ab")

    var link = from_html("<a href=https://example.com/>link</a>")
    assert_equal(link.text, "link")
    assert_equal(len(link.marks), 1)
    assert_equal(link.marks[0].mark.value, "https://example.com/")
    var after: List[String] = ['<a href="https://example.com/"/>after', "<a href=https://example.com/ />after"]
    for i in range(len(after)):
        var e = from_html(after[i])
        assert_equal(e.text, "after")
        assert_equal(len(e.marks), 0)


def test_void_tag_unquoted_attrs_preserve_trailing_slash() raises:
    var imports = List[HtmlImageImport]()
    imports.append(HtmlImageImport("https://example.com/photo/", "img:1"))
    imports.append(HtmlImageImport("https://example.com/a.png", "img:2"))
    imports.append(HtmlImageImport("https://example.com/a.png/", "img:3"))
    var html = (
        "<img src=https://example.com/photo/>"
        + "<img src=https://example.com/a.png alt=foo/>"
        + '<img src="https://example.com/a.png"/>'
        + '<img src="https://example.com/a.png" />'
        + "<img src=https://example.com/a.png />"
        + "<img src=https://example.com/a.png/ />"
        + '<img src="https://example.com/a.png"//>'
        + "after"
    )
    var e = from_html_with_images(html, imports)
    assert_equal(len(e.pills()), 7)
    assert_true(e.text.endswith("after"))
    var brs: List[String] = ["<br>", "<br/>", "<br />", "<br//>"]
    for i in range(len(brs)):
        assert_equal(from_html("<p>a" + brs[i] + "b</p>").text, "a\nb")
    var b = from_html("<p>a</p><hr/><p>b</p>").blocks_dense()
    assert_equal(len(b), 3)
    assert_true(b[1] == Block(BlockKind.Rule))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
