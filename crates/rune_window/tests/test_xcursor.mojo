from std.collections import Optional
from std.memory import ArcPointer
from std.testing import assert_equal, assert_false, assert_true, TestSuite
from rune_window.cursor import CursorIcon
from rune_window.unix.xcursor import (
    BoundedXCursorCache,
    XCursorImage,
    is_valid_theme_name,
    parse_index_theme_inherits,
    parse_ini_theme,
    parse_xcursor,
    search_roots,
    unquote_ini_value,
    xcursor_names,
)


def _s(text: String) -> Optional[String]:
    return Optional[String](text)


def _assert_paths(actual: List[String], expected: List[String]) raises:
    assert_equal(len(actual), len(expected))
    for i in range(len(expected)):
        assert_equal(actual[i], expected[i])


def _image(nbytes: Int, fill: UInt8) -> ArcPointer[XCursorImage]:
    var argb = List[UInt8](length=nbytes, fill=fill)
    return ArcPointer(XCursorImage(1, 1, 0, 0, argb^))


def test_is_valid_theme_name_rejects_traversal() raises:
    assert_true(is_valid_theme_name("Breeze_Amber"))
    assert_true(is_valid_theme_name("a.b"))
    assert_false(is_valid_theme_name(""))
    assert_false(is_valid_theme_name("."))
    assert_false(is_valid_theme_name(".."))
    assert_false(is_valid_theme_name("../evil"))
    assert_false(is_valid_theme_name("a/b"))
    assert_false(is_valid_theme_name("a\\b"))


def test_search_roots_xdg_defaults_and_dedup() raises:
    var roots = search_roots(Optional[String](), _s("/home/u"), Optional[String](), Optional[String]())
    _assert_paths(
        roots,
        [
            "/home/u/.icons",
            "/home/u/.local/share/icons",
            "/home/u/.local/share/pixmaps",
            "/usr/local/share/icons",
            "/usr/local/share/pixmaps",
            "/usr/share/icons",
            "/usr/share/pixmaps",
        ],
    )

    var custom = search_roots(
        _s(""),
        _s("/home/u"),
        _s("/xdg/data"),
        _s("/opt/share:relative/dir::/usr/share:/opt/share/"),
    )
    _assert_paths(
        custom,
        [
            "/home/u/.icons",
            "/xdg/data/icons",
            "/xdg/data/pixmaps",
            "/opt/share/icons",
            "/opt/share/pixmaps",
            "/usr/share/icons",
            "/usr/share/pixmaps",
        ],
    )

    # Relative XDG_DATA_HOME falls back to $HOME/.local/share; empty HOME is skipped.
    var rel_home = search_roots(Optional[String](), _s("/home/u"), _s("rel/data"), _s(""))
    assert_equal(rel_home[1], "/home/u/.local/share/icons")
    assert_equal(rel_home[3], "/usr/local/share/icons")

    var no_home = search_roots(Optional[String](), _s(""), _s("/srv/data"), _s("/usr/share"))
    _assert_paths(
        no_home,
        ["/srv/data/icons", "/srv/data/pixmaps", "/usr/share/icons", "/usr/share/pixmaps"],
    )


def test_search_roots_xcursor_path_override() raises:
    var roots = search_roots(
        _s("/custom/a::./rel:~/icons:/custom/a"),
        _s("/home/u"),
        _s("/xdg/data"),
        _s("/usr/share"),
    )
    _assert_paths(roots, ["/custom/a", "./rel", "~/icons"])

    var empty = search_roots(_s("::"), Optional[String](), _s("/xdg/data"), _s("/usr/share"))
    _assert_paths(
        empty,
        ["/xdg/data/icons", "/xdg/data/pixmaps", "/usr/share/icons", "/usr/share/pixmaps"],
    )


def test_unquote_ini_value_quotes_and_comments() raises:
    assert_equal(unquote_ini_value("\"Breeze_Amber\"").value(), "Breeze_Amber")
    assert_equal(unquote_ini_value("'Bibata-2.0' ; note").value(), "Bibata-2.0")
    assert_equal(unquote_ini_value("Breeze # note").value(), "Breeze")
    assert_equal(unquote_ini_value("Breeze;note").value(), "Breeze")
    assert_equal(unquote_ini_value("\"Breeze#1\" # note").value(), "Breeze#1")
    assert_equal(unquote_ini_value("'Breeze;1' # note").value(), "Breeze;1")
    assert_false(Bool(unquote_ini_value("\"Breeze")))
    assert_false(Bool(unquote_ini_value("Breeze'")))
    assert_false(Bool(unquote_ini_value("\"Breeze\" junk")))
    assert_false(Bool(unquote_ini_value("Breeze\" # note")))


def test_parse_index_theme_inherits_scopes_section_and_rejects_traversal() raises:
    var content = (
        "\ufeff# comment\n[Other]\nInherits=Wrong\n[Icon Theme]\nName=Example\n; comment\n"
        + 'Inherits = "ParentA, , ParentB , ../evil, ./dot, a/b, a\\b, ., .., ParentC"\n'
        + "[Tail]\nInherits=AlsoWrong\n"
    )
    _assert_paths(parse_index_theme_inherits(content), ["ParentA", "ParentB", "ParentC"])
    assert_equal(len(parse_index_theme_inherits("[Icon Theme]\nName=NoParent\n")), 0)
    _assert_paths(parse_index_theme_inherits("[Icon Theme]\nInherits=A, B # note\n"), ["A", "B"])
    assert_equal(len(parse_index_theme_inherits("[Icon Theme]\nInherits=\"Unclosed, B\n")), 0)
    assert_false(Bool(parse_ini_theme("[Settings]\ngtk-cursor-theme-name=a\x00b\n", "Settings", "gtk-cursor-theme-name")))


def test_parse_ini_theme_gtk_and_kde_forms() raises:
    var kde = parse_ini_theme(
        "[Other]\ncursorTheme=Wrong\n[Mouse]\ncursorTheme=Breeze_Dark # kde\n", "Mouse", "cursorTheme"
    )
    assert_equal(kde.value(), "Breeze_Dark")
    var gtk = parse_ini_theme(
        "\ufeff[Other]\ngtk-cursor-theme-name=Nope\n[Settings]\n# comment\n"
        + 'gtk-cursor-theme-name = "Breeze_Amber"\n',
        "Settings",
        "gtk-cursor-theme-name",
    )
    assert_equal(gtk.value(), "Breeze_Amber")
    for bad in ["\"Breeze", "Breeze'", "../evil", "# only"]:
        var line = "[Settings]\ngtk-cursor-theme-name=" + bad + "\n"
        assert_false(Bool(parse_ini_theme(line, "Settings", "gtk-cursor-theme-name")))


def test_xcursor_names_cover_css_and_aliases() raises:
    var names = xcursor_names(CursorIcon.Pointer)
    assert_equal(names[0], "pointer")
    assert_equal(names[1], "hand2")
    var resize = xcursor_names(CursorIcon.NwResize)
    assert_equal(resize[0], "nwse-resize")
    var fallback = xcursor_names(CursorIcon.ContextMenu)
    assert_equal(fallback[0], "context-menu")
    assert_equal(fallback[1], "default")


def _xcursor_bytes(w: UInt32, h: UInt32, xhot: UInt32, yhot: UInt32, subtype: UInt32) -> List[UInt8]:
    """Header (16 bytes) plus one TOC entry (12 bytes) plus a 36-byte image chunk header and pixels."""
    var out = List[UInt8]()

    def put32(mut out: List[UInt8], v: UInt32):
        out.append(UInt8(v & 0xFF))
        out.append(UInt8((v >> 8) & 0xFF))
        out.append(UInt8((v >> 16) & 0xFF))
        out.append(UInt8((v >> 24) & 0xFF))

    out.append(88)
    out.append(99)
    out.append(117)
    out.append(114)
    put32(out, 16)  # header length
    put32(out, 0x0001_0000)  # version
    put32(out, 1)  # ntoc
    put32(out, 0xFFFD_0002)  # image type
    put32(out, subtype)
    put32(out, 28)  # position of the image chunk (16-byte header + one 12-byte TOC entry)
    # image chunk: header_len, type, subtype, version, width, height, xhot, yhot, delay
    put32(out, 36)
    put32(out, 0xFFFD_0002)
    put32(out, subtype)
    put32(out, 1)
    put32(out, w)
    put32(out, h)
    put32(out, xhot)
    put32(out, yhot)
    put32(out, 0)
    for i in range(Int(w) * Int(h) * 4):
        out.append(UInt8(i & 0xFF))
    return out^


def test_parse_xcursor_reads_one_image() raises:
    var bytes = _xcursor_bytes(2, 2, 1, 1, 24)
    var img = parse_xcursor(bytes, 24)
    assert_true(Bool(img))
    assert_equal(img.value().width, 2)
    assert_equal(img.value().height, 2)
    assert_equal(img.value().xhot, 1)
    assert_equal(img.value().yhot, 1)
    assert_equal(len(img.value().argb), 16)
    assert_equal(img.value().argb[5], 5)


def test_parse_xcursor_rejects_bad_input() raises:
    var bytes = _xcursor_bytes(2, 2, 1, 1, 24)
    var bad_magic = bytes.copy()
    bad_magic[0] = 0
    assert_false(Bool(parse_xcursor(bad_magic, 24)))
    assert_false(Bool(parse_xcursor(_xcursor_bytes(2, 2, 2, 1, 24), 24)))  # xhot >= width
    assert_false(Bool(parse_xcursor(_xcursor_bytes(0, 2, 0, 0, 24), 24)))  # zero width
    var truncated = bytes.copy()
    _ = truncated.pop()
    assert_false(Bool(parse_xcursor(truncated, 24)))


def test_bounded_cache_lru_eviction_keeps_recent() raises:
    var cache = BoundedXCursorCache(3, 1024)
    var a = _image(16, 1)
    var b = _image(16, 2)
    var c = _image(16, 3)
    var d = _image(16, 4)
    assert_equal(len(cache.insert(CursorIcon.Default, 24, Optional[ArcPointer[XCursorImage]](a))), 0)
    assert_equal(len(cache.insert(CursorIcon.Pointer, 24, Optional[ArcPointer[XCursorImage]](b))), 0)
    assert_equal(len(cache.insert(CursorIcon.Text, 24, Optional[ArcPointer[XCursorImage]](c))), 0)
    assert_equal(cache.len(), 3)
    assert_equal(cache.total_bytes(), 48)

    # Refresh Default so Pointer is the least recently used.
    assert_true(cache.get(CursorIcon.Default, 24)[0])
    assert_false(cache.get(CursorIcon.Wait, 24)[0])

    var evicted = cache.insert(CursorIcon.Move, 24, Optional[ArcPointer[XCursorImage]](d))
    assert_equal(len(evicted), 1)
    assert_equal(cache.len(), 3)
    assert_equal(cache.total_bytes(), 48)
    assert_false(cache.get(CursorIcon.Pointer, 24)[0])
    assert_true(cache.get(CursorIcon.Default, 24)[0])
    assert_true(cache.get(CursorIcon.Text, 24)[0])
    assert_true(cache.get(CursorIcon.Move, 24)[0])


def test_bounded_cache_trim_clear_and_overwrite_accounting() raises:
    var cache = BoundedXCursorCache(64, 16 * 1024 * 1024)
    for i in range(24):
        _ = cache.insert(CursorIcon.Default, UInt32(i), Optional[ArcPointer[XCursorImage]](_image(32, UInt8(i))))
    assert_equal(cache.len(), 24)
    assert_equal(cache.total_bytes(), 24 * 32)

    # Promote the two oldest so they survive next to the six newest.
    _ = cache.get(CursorIcon.Default, 0)
    _ = cache.get(CursorIcon.Default, 1)
    var evicted = cache.trim_to(1024 * 1024, 8)
    assert_equal(len(evicted), 16)
    assert_equal(cache.len(), 8)
    assert_equal(cache.total_bytes(), 8 * 32)
    assert_true(cache.get(CursorIcon.Default, 0)[0])
    assert_false(cache.get(CursorIcon.Default, 2)[0])

    # Byte cap tighter than the entry cap keeps only the two most recent 32-byte entries.
    var byte_evicted = cache.trim_to(70, 64)
    assert_equal(len(byte_evicted), 6)
    assert_equal(cache.len(), 2)
    assert_equal(cache.total_bytes(), 64)

    # Zero entry cap clears even negative entries.
    _ = cache.insert(CursorIcon.Pointer, 99, Optional[ArcPointer[XCursorImage]]())
    assert_equal(len(cache.trim_to(Int.max, 0)), 2)
    assert_equal(cache.len(), 0)
    assert_equal(cache.total_bytes(), 0)

    # Overwriting an existing key updates bytes without drift.
    var first = cache.insert(CursorIcon.Default, 24, Optional[ArcPointer[XCursorImage]](_image(20, 1)))
    assert_equal(len(first), 0)
    var replaced = cache.insert(CursorIcon.Default, 24, Optional[ArcPointer[XCursorImage]](_image(10, 2)))
    assert_equal(len(replaced), 1)
    assert_equal(cache.len(), 1)
    assert_equal(cache.total_bytes(), 10)
    var negative = cache.insert(CursorIcon.Default, 24, Optional[ArcPointer[XCursorImage]]())
    assert_equal(len(negative), 1)
    assert_equal(cache.total_bytes(), 0)

    # Oversized insert leaves the cache unchanged.
    _ = cache.insert(CursorIcon.Text, 24, Optional[ArcPointer[XCursorImage]](_image(10, 3)))
    var huge = cache.insert(CursorIcon.Move, 24, Optional[ArcPointer[XCursorImage]](_image(20 * 1024 * 1024, 4)))
    assert_equal(len(huge), 0)
    assert_equal(cache.len(), 2)

    var dropped = cache.clear()
    assert_equal(len(dropped), 1)
    assert_equal(cache.len(), 0)
    assert_equal(cache.total_bytes(), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
