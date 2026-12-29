# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/html/parse/fast_tests.rs
# (parse_nested_docs_word_and_browser_pastes, parse_mismatched_stray_closing_tags_known_and_custom,
# parse_max_depth_boundary, parse_pre_newlines_interblock_ws_nbsp_and_deferred_br) and
# crates/rune-edit/src/html/parse/paste_fast_tests.rs (none directly; its literal inputs are reused
# where they test the public from_html output).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Part 46.6 test file. Not ported, with reasons:
# - swar_non_print, swar_eq, swar_pre_bulk_and_rawtext_100kb_match_ref: SWAR word helpers are a Rust
#   performance detail with no Mojo counterpart; the byte behaviour is covered by the golden (1000 cases).
# - known_tag_classifies_all_variants_and_rejects_near_misses is ported against _known_tag, _is_void,
#   _is_block_child and _rawtext_end. find_tag_end_matches_reference... is ported
#   (test_find_tag_end_matches_reference_across_quotes_and_unclosed_values) against the private
#   `_find_tag_end`. flow_text_matches_reference... is ported
#   (test_flow_text_matches_reference_across_alignments_whitespace_and_controls) against the
#   `_HtmlParser.append_flow_text` method; the SWAR-only checks in it are not ported.
# - *_match_ref / assert_parity tests (pre_5000..., inline_marks_eight_slots...): compare against a
#   test-only Rust reference parser (ref_parse_html, about 200 lines) that is not ported. The golden
#   (rich_html_parse_golden, 1000 cases) is the Mojo parity check.
# - from_html_with_color and from_html_with_images are covered with direct public-API tests below.
#   Image callbacks are represented by exact source-to-id mapping entries because Mojo does not
#   support Rust's `FnMut(&str, Option<&str>) -> Option<HtmlPill>` callback shape.
# - The random Rust reference parser and private-helper tests compare implementation details rather
#   than public behavior; deterministic goldens and direct edge tests cover the ported results.
# - tls_* and tls_is_isolated_across_threads, tls_unwind_*: the port has no thread-local scratch,
#   threads or unwinding; the scratch arenas are plain Lists owned by the parser.
from std.testing import TestSuite, assert_equal, assert_true
from rune_edit.html_export import Block, BlockKind
from rune_edit.html_parse import (
    HtmlImageImport,
    K_NONE,
    KNOWN_TAG_COUNT,
    MAX_DEPTH,
    _HtmlParser,
    _bytes,
    _control,
    _find_tag_end,
    _flow_ws,
    _is_block_child,
    _is_void,
    _known_tag,
    _rawtext_end,
    _space,
    from_html,
    from_html_with_color,
    from_html_with_images,
    parse_html_fragment,
)
from rune_edit.marks import MARK_BOLD, MARK_CODE, MARK_COLOR, MARK_ITALIC, MARK_LINK, MARK_PILL, MARK_STRIKE, MARK_UNDERLINE
from rune_edit.rich_document import RichEdit
from rune_unicode.utf8 import cp_at, cp_len, push_cp


def repeat_str(s: String, n: Int) -> String:
    var out = String("")
    for _ in range(n):
        out += s
    return out


def marked(edit: RichEdit, kind: Int) -> String:
    """Texts under each mark of `kind`, in order, joined with '|'."""
    var out = String("")
    var first = True
    for i in range(len(edit.marks)):
        if edit.marks[i].mark.kind == kind:
            if not first:
                out += "|"
            first = False
            out += String(edit.text[byte = edit.marks[i].start : edit.marks[i].end])
    return out


def expect_blocks(edit: RichEdit, want: List[Block]) raises:
    var got = edit.blocks_dense()
    assert_equal(len(got), len(want))
    for i in range(len(want)):
        assert_true(got[i] == want[i])


def expect_soft(edit: RichEdit, want: List[Int]) raises:
    assert_equal(len(edit.soft_breaks), len(want))
    for i in range(len(want)):
        assert_equal(edit.soft_breaks[i], want[i])


def para() -> Block:
    return Block(BlockKind.Paragraph)


def code() -> Block:
    return Block(BlockKind.Code)


def test_nested_docs_and_word_style_paste() raises:
    var docs = String(
        '<META charset="utf-8"><B style="font-weight:normal" id="docs-internal-guid-x">'
        + '<P><SPAN style="font-weight:700">Bold</SPAN><SPAN style="font-style:italic"> it</SPAN></P>'
        + "<OL><LI><P>one</P></LI><LI><UL><LI><P>sub</P></LI></UL></LI></OL></B>"
    )
    var e = from_html(docs)
    assert_equal(e.text, "Bold it\none\nsub")
    var want_blocks: List[Block] = [para(), Block(BlockKind.Numbered, 0), Block(BlockKind.Bullet, 1)]
    expect_blocks(e, want_blocks)
    assert_equal(marked(e, MARK_BOLD), "Bold")
    assert_equal(marked(e, MARK_ITALIC), " it")

    # Word paste: the colour segment needs from_html_with_color.
    var word = String(
        "<HEAD><TITLE>ignored</TITLE><STYLE>p{color:red}</STYLE></HEAD>"
        + '<SCRIPT>const s = "</scripture>";</SCRIPT>'
        + "<SCRIPT/><STYLE/><HEAD/>"
        + "<P><o:p><STRONG>B</STRONG> <EM>I</EM> <U>U</U> <INS>N</INS> "
        + "<S>S</S> <DEL>D</DEL> <STRIKE>K</STRIKE> <CODE>C</CODE> "
        + '<FONT COLOR="#ff0000">R</FONT> '
        + '<A HREF="https://example.com/a>b">go</A> '
        + '<SPAN DATA-PILL="u:1">@me</SPAN></o:p></P>'
        + "<AREA><BASE><COL><EMBED><INPUT><LINK><META><SOURCE><TRACK><WBR>"
        + "<H1>1</H1><H2>2</H2><H3>3</H3><H4>4</H4><H5>5</H5><H6>6</H6><HR><BLOCKQUOTE>q</BLOCKQUOTE>"
    )
    var w = from_html_with_color(word)
    assert_equal(w.text, "B I U N S D K C R go @me\n1\n2\n3\n4\n5\n6\n\nq")
    var want_w: List[Block] = [
        para(),
        Block(BlockKind.Heading, 1),
        Block(BlockKind.Heading, 2),
        Block(BlockKind.Heading, 3),
        Block(BlockKind.Heading, 4),
        Block(BlockKind.Heading, 5),
        Block(BlockKind.Heading, 6),
        Block(BlockKind.Rule),
        Block(BlockKind.Quote),
    ]
    expect_blocks(w, want_w)
    assert_equal(marked(w, MARK_BOLD), "B")
    assert_equal(marked(w, MARK_ITALIC), "I")
    assert_equal(marked(w, MARK_UNDERLINE), "U|N")
    assert_equal(marked(w, MARK_STRIKE), "S|D|K")
    assert_equal(marked(w, MARK_CODE), "C")
    assert_equal(marked(w, MARK_COLOR), "R")
    assert_equal(marked(w, MARK_LINK), "go")
    assert_equal(marked(w, MARK_PILL), "@me")

    var no_pills = parse_html_fragment('<SPAN DATA-PILL="u:1">@me</SPAN>', False)
    assert_equal(len(no_pills.marks), 0)


def test_style_and_font_colour_need_from_html_with_color() raises:
    # Rust doc example on TextEdit::from_html_with_color.
    var kept = from_html_with_color('<p><span style="color:#d93025">red</span></p>')
    assert_equal(kept.text, "red")
    assert_equal(marked(kept, MARK_COLOR), "red")
    assert_equal(kept.marks[0].mark.value, "#d93025")
    var dropped = from_html('<p><span style="color:#d93025">red</span></p>')
    assert_equal(dropped.text, "red")
    assert_equal(len(dropped.marks), 0)


def test_html_links_reject_unsafe_schemes_and_keep_supported_urls() raises:
    var bad = List[String]()
    bad.append("javascript:alert(1)")
    bad.append("JaVaScRiPt:alert(1)")
    bad.append(" javascript:x")
    bad.append("java\tscript:x")
    bad.append("java\nscript:x")
    bad.append("java&#x09;script:x")
    bad.append("&#106;avascript:x")
    bad.append("javascript&#58;x")
    bad.append("javascript&colon;x")
    bad.append("java&Tab;script:x")
    bad.append("jav&#x0A;ascript:x")
    bad.append(String(chr(1)) + String("javascript:x"))
    bad.append("vbscript:x")
    bad.append("data:text/html,x")
    bad.append("file:///etc/passwd")
    bad.append("blob:https://a.b/x")
    bad.append("x-app-scheme:do")
    for href in bad:
        var edit = from_html(String("<a href=\"") + href + String("\">x</a><a href='") + href + String("'>y</a>"))
        assert_equal(edit.text, "xy")
        for i in range(len(edit.marks)):
            assert_true(edit.marks[i].mark.kind != MARK_LINK)

    var safe = List[String]()
    safe.append("https://a.b/c?d=1&amp;e=2")
    safe.append("HTTP://A.B")
    safe.append("mailto:a@b.c")
    safe.append("tel:+1555")
    safe.append("/relative/path")
    safe.append("#frag")
    var expected = List[String]()
    expected.append("https://a.b/c?d=1&e=2")
    expected.append("HTTP://A.B")
    expected.append("mailto:a@b.c")
    expected.append("tel:+1555")
    expected.append("/relative/path")
    expected.append("#frag")
    for i in range(len(safe)):
        var edit = from_html(String("<a href=\"") + safe[i] + String("\">x</a>"))
        assert_equal(len(edit.marks), 1)
        assert_true(edit.marks[0].mark.kind == MARK_LINK)
        assert_equal(edit.marks[0].mark.value, expected[i])


def test_img_import_mapping_alt_normalization_and_context_rules() raises:
    var imports = List[HtmlImageImport]()
    imports.append(HtmlImageImport("https://a.test/a&b.png", "img:1"))
    imports.append(HtmlImageImport("https://a.test/empty.png", "img:2"))
    imports.append(HtmlImageImport("https://a.test/no-alt.png", "img:3"))
    imports.append(HtmlImageImport("https://a.test/clean.png", "img:4"))

    var e = from_html_with_images(
        '<p>before <img src=" https://a.test/a&amp;b.png " alt="chart"> after</p>', imports
    )
    assert_equal(e.text, "before chart after")
    assert_equal(marked(e, MARK_PILL), "chart")
    var pill_count = 0
    for i in range(len(e.marks)):
        if e.marks[i].mark.kind == MARK_PILL:
            assert_equal(e.marks[i].mark.value, "img:1")
            pill_count += 1
    assert_equal(pill_count, 1)

    var labels = from_html_with_images(
        '<img src="https://a.test/empty.png" alt="">'
        + '<img src="https://a.test/no-alt.png">'
        + '<img src="https://a.test/clean.png" alt="a\nb\u2028c\u2029d">'
        + '<img src="https://unmapped.test/x.png" alt="skip">'
        + '<img src="   " alt="skip">',
        imports,
    )
    assert_equal(labels.text, "\uFFFC\uFFFCa b c d")
    assert_equal(marked(labels, MARK_PILL), "\uFFFC|\uFFFC|a b c d")
    assert_equal(len(labels.marks), 3)

    var nested = from_html_with_images(
        '<span data-pill="outer"><img src="https://a.test/a&amp;b.png" alt="hidden">ok</span>'
        + '<pre><img src="https://a.test/a&amp;b.png" alt="hidden"></pre>',
        imports,
    )
    assert_equal(nested.text, "ok")
    assert_equal(marked(nested, MARK_PILL), "ok")
    assert_equal(nested.marks[0].mark.value, "outer")

    var br = from_html_with_images(
        '<p><br><img src="https://a.test/a&amp;b.png" alt="chart"></p>', imports
    )
    assert_equal(br.text, "\nchart")
    var want_soft: List[Int] = [1]
    expect_soft(br, want_soft)
    assert_equal(marked(br, MARK_PILL), "chart")


def test_unicode_whitespace_splits_html_tag_names() raises:
    var ws_cases: List[String] = ["\x0b", "\x0c", "\u0085", "\u00a0", "\u2003"]
    var want_para: List[Block] = [para()]
    for i in range(len(ws_cases)):
        var after_name = from_html("<div>&nbsp;<p" + ws_cases[i] + ">X</p></div>")
        assert_equal(after_name.text, "X")
        expect_blocks(after_name, want_para)
        var before_name = from_html("<div>&nbsp;<" + ws_cases[i] + "p>X</p></div>")
        assert_equal(before_name.text, "X")
        expect_blocks(before_name, want_para)


def test_large_rawtext_and_pre_span_pastes() raises:
    var chunk = String("/* </stylex> </scripture> </header> café 😀 << */ body{color:#123;}")
    var big = String("<style>")
    while big.byte_length() < 100 * 1024:
        big += chunk
    big += "</STYLE   ><p>ok</p><script>" + repeat_str(chunk, 64)
    big += "</scripture></script><b>end</b><head></headx></head/><i>tail</i>"
    var raw = from_html(big)
    assert_equal(raw.text, "ok\nendtail")
    var want_blocks: List[Block] = [para(), para()]
    expect_blocks(raw, want_blocks)
    assert_equal(marked(raw, MARK_BOLD), "end")
    assert_equal(marked(raw, MARK_ITALIC), "tail")

    var paste = String("<pre>\r\n")
    var expected = String()
    var newlines = 0
    for n in range(5000):
        if n % 17 == 0:
            paste += "<span style=\"color:#d93025\">\tlet\x00\x7f\u0085\u00a0😀</span>\r\n"
            expected += "\tlet\u00a0😀\n"
            newlines += 1
        elif n % 19 == 0:
            paste += "<span style=\"color:#0b8043\">x</span>\r"
            expected += "x\n"
            newlines += 1
        else:
            paste += "<span class=\"k\">tok</span> "
            expected += "tok "
    paste += "</pre><p>after</p>"
    expected += "\nafter"
    var pre = from_html_with_color(paste)
    assert_equal(pre.text, expected)
    var blocks = pre.blocks_dense()
    assert_equal(len(blocks), newlines + 2)
    for i in range(len(blocks) - 1):
        assert_true(blocks[i].kind == BlockKind.Code)
    assert_true(blocks[len(blocks) - 1].kind == BlockKind.Paragraph)
    assert_equal(len(pre.soft_breaks), 0)


def test_inline_mark_suppression_and_colour_order() raises:
    var all = from_html_with_color(
        '<b><i><u><s><code><a href="https://e.test">'
        + '<span data-pill="p"><span style="color:#123456">all8</span></span>'
        + "</a></code></s></u></i></b>"
    )
    for kind in range(8):
        assert_equal(marked(all, kind), "all8")

    var e = from_html_with_color(
        '<b style="font-weight:normal; color:red; color:blue">gdocs</b>'
        + '<b style="font-weight:normal; font-weight:bold">order</b>'
        + '<b style="font-weight:bold; font-weight:normal">rev</b>'
        + '<u style="text-decoration: underline none line-through">td</u>'
        + '<font color="red" style="color:#00ff00">fc</font>'
        + '<span style="color:#ff0000">a<span style="color:#0000ff">b</span>c</span>'
    )
    assert_equal(marked(e, MARK_BOLD), "")
    assert_equal(marked(e, MARK_UNDERLINE), "")
    assert_equal(marked(e, MARK_STRIKE), "")
    assert_equal(marked(e, MARK_COLOR), "gdocs|fc|a|b|c")
    var colors = List[String]()
    for i in range(len(e.marks)):
        if e.marks[i].mark.kind == MARK_COLOR:
            colors.append(e.marks[i].mark.value.copy())
    assert_equal(colors[0], "#0000ff")
    assert_equal(colors[1], "#00ff00")
    assert_equal(colors[2], "#ff0000")
    assert_equal(colors[3], "#0000ff")
    assert_equal(colors[4], "#ff0000")


def test_mismatched_and_stray_closing_tags() raises:
    var stray = from_html("</p></b></no-such></very-long-custom-tag-name-over-16>ok")
    assert_equal(stray.text, "ok")

    var unwind = from_html("<p><b><i>hi</b>lo</p>")
    assert_equal(unwind.text, "hilo")
    assert_equal(marked(unwind, MARK_BOLD), "hi")
    assert_equal(marked(unwind, MARK_ITALIC), "hi")

    var custom = from_html(
        "<My-Tag><b>a</MY-TAG>b"
        + '<CUSTOM-WIDGET-CONTAINER-01 style="font-weight:bold">c</custom-widget-container-01>d'
        + "<extremely-long-custom-component-wrapper-name><i>e</EXTREMELY-LONG-CUSTOM-COMPONENT-WRAPPER-NAME>f"
        + "<b><x-foo>g</x-foo></x-foo>h</b>"
    )
    assert_equal(custom.text, "abcdefgh")
    assert_equal(marked(custom, MARK_BOLD), "a|c|gh")
    assert_equal(marked(custom, MARK_ITALIC), "e")


def test_max_depth_boundary() raises:
    var at_limit = repeat_str("<span>", MAX_DEPTH) + "<b>deep</b>" + repeat_str("</span>", MAX_DEPTH)
    var e_drop = from_html(at_limit)
    assert_equal(e_drop.text, "deep")
    assert_equal(len(e_drop.marks), 0)

    var under = repeat_str("<span>", MAX_DEPTH - 1) + "<b>ok</b>" + repeat_str("</span>", MAX_DEPTH - 1)
    var e_keep = from_html(under)
    assert_equal(e_keep.text, "ok")
    assert_equal(marked(e_keep, MARK_BOLD), "ok")

    var deep_divs = repeat_str("<div>", MAX_DEPTH + 16) + "x" + repeat_str("</div>", MAX_DEPTH + 16)
    assert_equal(from_html(deep_divs).text, "x")


def test_pre_newlines_interblock_whitespace_and_deferred_br() raises:
    var pre = from_html("<PRE>\nline1\r\nline2\rline3\n</PRE>")
    assert_equal(pre.text, "line1\nline2\nline3")
    var want_code: List[Block] = [code(), code(), code()]
    expect_blocks(pre, want_code)

    var pre2 = from_html("<pre>\n\nkeep</pre>")
    assert_equal(pre2.text, "\nkeep")
    var want_code2: List[Block] = [code(), code()]
    expect_blocks(pre2, want_code2)

    assert_equal(from_html("<p>A</p>   \n\t  <p>B</p>").text, "A\nB")

    var bq = from_html("<blockquote>   <P>q</P></blockquote>")
    assert_equal(bq.text, "q")
    var want_quote: List[Block] = [Block(BlockKind.Quote)]
    expect_blocks(bq, want_quote)

    var bq2 = from_html("<div>  <BLOCKQUOTE>q</BLOCKQUOTE></div>")
    assert_equal(bq2.text, "q")
    expect_blocks(bq2, want_quote)

    var non_bq = from_html("<div>  <blockquotex>q</blockquotex></div>")
    assert_equal(non_bq.text, "q")
    var want_para: List[Block] = [para()]
    expect_blocks(non_bq, want_para)

    var ws_cases: List[String] = ["\x0b", "\x0c", "\u0085", "\u00a0", "\u2003"]
    for i in range(len(ws_cases)):
        var parsed = from_html("<div>&nbsp;<p" + ws_cases[i] + ">X</p></div>")
        assert_equal(parsed.text, "X")
        expect_blocks(parsed, want_para)

    var bq_vt = from_html("<div>&nbsp;<blockquote\x0b>X</blockquote></div>")
    assert_equal(bq_vt.text, "X")
    expect_blocks(bq_vt, want_quote)

    var non_ws = from_html("<div>&nbsp;<p\x07>X</p></div>")
    assert_equal(non_ws.text, "\u00a0X")
    expect_blocks(non_ws, want_para)

    assert_equal(from_html("<p>&nbsp;</p>").text, "\u00a0")
    assert_equal(from_html("<p>A</p>&nbsp;<p>B</p>").text, "A\nB")

    var br_ws = from_html("<p>A<br>   </p>")
    assert_equal(br_ws.text, "A")
    expect_soft(br_ws, List[Int]())
    var br_txt = from_html("<p>A<br>B</p>")
    assert_equal(br_txt.text, "A\nB")
    var want_soft_1: List[Int] = [1]
    expect_soft(br_txt, want_soft_1)
    var br_ctrl = from_html("<p>A<br>\x00</p>")
    assert_equal(br_ctrl.text, "A\n")
    expect_soft(br_ctrl, want_soft_1)
    assert_equal(from_html("<p>A</p>B").text, "A\nB")


def _ref_find_tag_end(s: String) -> Int:
    """Straight reference for find_tag_end (-1 when neither a closing '>' nor a fallback exists)."""
    var bytes = _bytes(s)
    var quote = -1
    var expect_val = False
    var fallback = -1
    for idx in range(len(bytes)):
        var b = bytes[idx]
        if quote >= 0:
            if b == quote:
                quote = -1
                expect_val = False
                fallback = -1
            elif b == 62 and fallback < 0:
                fallback = idx
        elif b == 62:
            return idx
        elif b == 61:
            expect_val = True
        elif (b == 34 or b == 39) and expect_val:
            quote = b
            expect_val = False
        elif not (b == 32 or b == 9 or b == 10 or b == 12 or b == 13):
            expect_val = False
    return fallback


def test_find_tag_end_matches_reference_across_quotes_and_unclosed_values() raises:
    var fixed: List[String] = [
        String(""),
        String(">"),
        String("p>"),
        String("p"),
        String("div data\"a>b\""),
        String("a href = \"x>y\" >"),
        String("a title=\"it's>fine\">"),
        String("a title='unclosed>first>second"),
        String("a title=\"unclosed_no_gt"),
        String("a title=\"a>b>c\" id='d>e' >tail"),
        String("a title=\"a>b>c\" id='d>e>f"),
        String("a href=   'x'>y"),
    ]
    for i in range(len(fixed)):
        assert_equal(_find_tag_end(_bytes(fixed[i]), 0), _ref_find_tag_end(fixed[i]))
    for pad_len in range(25):
        var pad = repeat_str(String("x"), pad_len)
        for q in range(2):
            var quote = String("\"") if q == 0 else String("'")
            var cases: List[String] = [
                String("a k=") + quote + pad + quote + String(">"),
                String("a k=") + quote + pad + String(">mid") + quote + String(">"),
                String("a k=") + quote + pad + String(">one>two") + pad + quote + String(">"),
                String("a k=") + quote + pad + String(">one>two") + pad,
                String("a k=") + quote + pad,
            ]
            for c in range(len(cases)):
                assert_equal(_find_tag_end(_bytes(cases[c]), 0), _ref_find_tag_end(cases[c]))


def _alt_case(name: String) -> String:
    var out = String()
    var i = 0
    for b in name.as_bytes():
        var c = Int(b)
        if i % 2 == 0 and 97 <= c <= 122:
            c -= 32
        out += String(chr(c))
        i += 1
    return out^


def test_known_tag_classifies_all_variants_and_rejects_near_misses() raises:
    var names: List[String] = [
        "p", "div", "span", "br", "img", "hr", "ul", "ol", "li", "blockquote", "pre",
        "h1", "h2", "h3", "h4", "h5", "h6",
        "b", "strong", "i", "em", "u", "ins", "s", "del", "strike", "a", "code", "font",
        "script", "style", "head",
        "area", "base", "col", "embed", "input", "link", "meta", "source", "track", "wbr",
    ]
    assert_equal(KNOWN_TAG_COUNT, len(names))
    var seen = List[Bool]()
    for _ in range(KNOWN_TAG_COUNT):
        seen.append(False)
    var void_count = 0
    var block_child_count = 0
    var rawtext_count = 0
    for name in names:
        var lower = _known_tag(name)
        assert_true(lower != K_NONE)
        assert_equal(lower, _known_tag(name.upper()))
        assert_equal(lower, _known_tag(_alt_case(name)))
        assert_true(not seen[lower])
        seen[lower] = True
        if _is_void(lower):
            void_count += 1
        if _is_block_child(lower):
            block_child_count += 1
        if _rawtext_end(lower) != "":
            rawtext_count += 1
    for s in seen:
        assert_true(s)
    assert_equal(void_count, 12)
    assert_equal(block_child_count, 14)
    assert_equal(rawtext_count, 3)
    var bad: List[String] = [
        "", "p1", "pp", "h0", "h7", "scripture", "stylex", "header",
        "blockquote2", "section", "x-custom-element-over-16",
    ]
    for b in bad:
        assert_equal(_known_tag(b), K_NONE)


def _last_byte_is_space_or_lf(text: String) -> Bool:
    var n = text.byte_length()
    if n == 0:
        return True
    var last = Int(text.as_bytes()[n - 1])
    return last == 10 or last == 32


def _ref_append_flow_text(decoded: String, mut text: String) -> Bool:
    """Straight per-code-point reference for append_flow_text (Rust test helper)."""
    var prev_space = _last_byte_is_space_or_lf(text)
    var wrote = False
    var sb = decoded.as_bytes()
    var n = len(sb)
    var pos = 0
    while pos < n:
        var cp = cp_at(sb, pos)
        if cp == 0xA0:
            push_cp(text, cp)
            prev_space = False
            wrote = True
        elif _space(cp):
            if not prev_space:
                text += " "
                prev_space = True
                wrote = True
        elif not _control(cp):
            push_cp(text, cp)
            prev_space = False
            wrote = True
        pos += cp_len(cp)
    return wrote


def _check_flow_parity(prefix: String, decoded: String) raises:
    var sb = decoded.as_bytes()
    var ws_end = 0
    while ws_end < len(sb) and _flow_ws(Int(sb[ws_end])):
        ws_end += 1
    var fast = _HtmlParser(String(""), False, List[HtmlImageImport]())
    fast.text = String(prefix)
    var fast_wrote = fast.append_flow_text(String(decoded), ws_end)
    var slow = String(prefix)
    var slow_wrote = _ref_append_flow_text(String(decoded), slow)
    assert_true(fast_wrote == slow_wrote)
    assert_equal(fast.text, slow)


def test_flow_text_matches_reference_across_alignments_whitespace_and_controls() raises:
    var samples: List[String] = [
        String(""),
        String("   "),
        String("\t\n\x0b\x0c\r "),
        String("\x00\x07\x08\x0e\x1f\x7f"),
        String("  \x00  "),
        String("\u00a0"),
        String(" \u00a0\u00a0 "),
        String("a\u00a0\u00a0b"),
        String("a\u0085\u2003\u3000b"),
        String("a\u0080b"),
        String("a \x00 b"),
        String("  café 🦀 日本語  "),
        String("!\x7e!\x7f!"),
    ]
    var prefixes: List[String] = [
        String(""), String("x"), String("x "), String("x\n"), String("x\u00a0"),
    ]
    for p in range(len(prefixes)):
        for s in range(len(samples)):
            _check_flow_parity(prefixes[p], samples[s])
        for n in range(25):
            var run = repeat_str(String("a"), n)
            _check_flow_parity(prefixes[p], run)
            _check_flow_parity(prefixes[p], String("  ") + run + String("\t\n") + run + String(" "))
            _check_flow_parity(prefixes[p], run + String("\u00a0") + run + String("\x00é") + run)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
