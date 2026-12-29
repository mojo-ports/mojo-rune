# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-url/tests/whatwg.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""WHATWG conformance tests for setters, path segments, origins, empty paths and set_host.

Deviations (step 54): Origin::new_opaque distinctness (`f1 != f2`) is not ported: every opaque
origin is Opaque(0). The PathSegmentsMut Drop write-back is the explicit `seg.commit(url)` call.
"""
from std.testing import TestSuite, assert_equal, assert_true, assert_false

from rune_url.error import ParseError, parse_error_display
from rune_url.lib import join, parse
from rune_url.mutate import (
    path_segments_mut,
    set_fragment,
    set_host,
    set_password,
    set_path,
    set_port,
    set_query,
    set_scheme,
    set_username,
)
from rune_url.url import Url, origin_ascii, origin_is_tuple


def opt(o: Optional[String]) -> String:
    if o:
        return o.value().copy()
    return "<none>"


def pn(o: Optional[UInt16]) -> String:
    if o:
        return String(Int(o.value()))
    return "<none>"


def raised(text: String) -> String:
    return text


def set_scheme_err(mut url: Url, scheme: String) -> String:
    try:
        set_scheme(url, scheme)
        return "OK"
    except e:
        return String(e)


def set_host_err(mut url: Url, host: Optional[String]) -> String:
    try:
        set_host(url, host)
        return "OK"
    except e:
        return String(e)


def join_err(base: Url, input: String) -> String:
    try:
        _ = join(base, input)
        return "OK"
    except e:
        return String(e)


def segs_text(url: Url) -> String:
    var s = url.path_segments()
    if not s:
        return "<none>"
    var out = String()
    var items = s.value().copy()
    for i in range(len(items)):
        if i > 0:
            out += ","
        out += items[i]
    return out^


def test_setters_origins_and_traits() raises:
    var url = parse("http://example.com:443/")
    set_scheme(url, "https")
    assert_equal(url.serialization, "https://example.com/")
    assert_true(set_scheme_err(url, "custom") != "OK")
    assert_true(set_scheme_err(url, "1bad") != "OK")

    set_username(url, "al:ice")
    set_password(url, Optional[String]("s/ecret"))
    set_port(url, Optional[UInt16](UInt16(8443)))
    set_host(url, Optional[String]("API.EXAMPLE.COM"))
    assert_equal(url.serialization, "https://al%3Aice:s%2Fecret@api.example.com:8443/")

    set_port(url, Optional[UInt16](UInt16(443)))
    set_password(url, None)
    set_username(url, "")
    set_query(url, Optional[String]("a=1"))
    set_fragment(url, Optional[String]("sec 1"))
    assert_equal(url.serialization, "https://api.example.com/?a=1#sec%201")

    var seg = path_segments_mut(url)
    seg.push("v1")
    seg.push("a/b")
    seg.pop()
    seg.push(".")
    seg.push("..")
    seg.push("%2e%2e")
    seg.push("x\\y")
    seg.push("items")
    seg.commit(url)
    assert_equal(url.path(), "/v1/%252e%252e/x%5Cy/items")
    assert_equal(segs_text(url), "v1,%252e%252e,x%5Cy,items")

    var untouched = parse("foo:/")
    var none_seg = path_segments_mut(untouched)
    none_seg.commit(untouched)
    assert_equal(untouched.serialization, "foo:/")
    assert_false(untouched.cannot_be_a_base())
    var clear_seg = path_segments_mut(untouched)
    clear_seg.clear()
    clear_seg.commit(untouched)
    assert_equal(untouched.serialization, "foo:/")

    var non_special = parse("foo://host//b")
    set_host(non_special, None)
    assert_equal(non_special.serialization, "foo:/.//b")
    assert_equal(non_special.path(), "//b")

    var o1 = parse("https://example.com:443/a").origin()
    var o2 = parse("https://example.com/b").origin()
    assert_equal(origin_ascii(o1), origin_ascii(o2))
    assert_true(origin_is_tuple(o1))
    assert_equal(origin_ascii(o1), "https://example.com")
    assert_equal(origin_ascii(parse("http://[::1]:8080/").origin()), "http://[::1]:8080")
    var f1 = parse("file:///a").origin()
    assert_false(origin_is_tuple(f1))
    assert_equal(origin_ascii(f1), "null")

    var a = parse("https://a.example/")
    var b = parse("https://b.example/")
    assert_true(a.serialization < b.serialization)

    var msg = String()
    try:
        _ = parse("not a url")
    except e:
        msg = String(e)
    assert_equal(msg, "RelativeUrlWithoutBase")
    assert_equal(parse_error_display(ParseError.RelativeUrlWithoutBase), "relative URL without a base")


def test_non_special_empty_paths_and_component_setter_edge_cases() raises:
    var bare = parse("foo://bar")
    assert_equal(bare.path(), "")
    assert_false(Bool(bare.path_segments()))
    var rooted = parse("foo://bar/")
    assert_equal(rooted.path(), "/")
    assert_equal(segs_text(rooted), "")

    var bare_mut = parse("foo://bar")
    var s1 = path_segments_mut(bare_mut)
    s1.commit(bare_mut)
    assert_equal(bare_mut.serialization, "foo://bar")
    assert_false(Bool(bare_mut.path_segments()))
    var s2 = path_segments_mut(bare_mut)
    s2.clear()
    s2.commit(bare_mut)
    assert_equal(bare_mut.serialization, "foo://bar")
    var s3 = path_segments_mut(bare_mut)
    s3.push("x")
    s3.commit(bare_mut)
    assert_equal(bare_mut.serialization, "foo://bar/x")

    var with_host = parse("foo://bar/old")
    set_path(with_host, "")
    assert_equal(with_host.serialization, "foo://bar")
    assert_equal(with_host.path(), "")
    assert_false(Bool(with_host.path_segments()))
    set_path(with_host, "/")
    assert_equal(with_host.serialization, "foo://bar/")
    assert_equal(segs_text(with_host), "")

    var empty_host = parse("foo:///old")
    set_path(empty_host, "")
    assert_equal(empty_host.serialization, "foo://")
    assert_true(empty_host.has_authority())
    assert_false(empty_host.has_host())
    assert_equal(empty_host.path(), "")
    assert_false(Bool(empty_host.path_segments()))

    var no_auth = parse("foo:/old")
    set_path(no_auth, "")
    assert_equal(no_auth.serialization, "foo:/")
    assert_false(no_auth.has_authority())
    assert_false(no_auth.cannot_be_a_base())
    assert_equal(no_auth.path(), "/")
    assert_equal(segs_text(no_auth), "")

    var special = parse("http://example.com/old")
    set_path(special, "")
    assert_equal(special.serialization, "http://example.com/")

    var inputs = List[String]()
    inputs.append("http://localhost/dir/a")
    inputs.append("http://LOCALHOST/dir/a")
    inputs.append("http://localhost:80/dir/a")
    for i in range(len(inputs)):
        var local = parse(inputs[i])
        set_scheme(local, "file")
        assert_equal(local.serialization, "file:///dir/a", inputs[i])
        assert_false(Bool(local.host_value()))
        assert_true(local.has_authority())
    var local_port = parse("http://localhost:8080/dir/a")
    assert_true(set_scheme_err(local_port, "file") == "()")
    var remote = parse("http://example.com/dir/a")
    set_scheme(remote, "file")
    assert_equal(remote.serialization, "file://example.com/dir/a")

    var ctrl = parse("https://example.com/")
    set_username(ctrl, "a\tb\nc\rd")
    assert_equal(ctrl.username(), "a%09b%0Ac%0Dd")
    set_password(ctrl, Optional[String]("p\tq\nr\rs"))
    assert_equal(opt(ctrl.password()), "p%09q%0Ar%0Ds")
    var cseg = path_segments_mut(ctrl)
    cseg.push("s\t1\n2\r3")
    cseg.push(".\t")
    cseg.commit(ctrl)
    assert_equal(ctrl.path(), "/s%091%0A2%0D3/.%09")
    var tab_pw = parse("https://example.com/")
    set_password(tab_pw, Optional[String]("\t"))
    assert_equal(opt(tab_pw.password()), "%09")

    var non_special_ctrl = parse("foo://bar/")
    var nseg = path_segments_mut(non_special_ctrl)
    nseg.push("s\t1\n2\r3")
    nseg.commit(non_special_ctrl)
    assert_equal(non_special_ctrl.path(), "/s%091%0A2%0D3")


def test_set_host_strips_tab_and_newline_before_empty_guard() raises:
    var http = parse("http://example.com/p")
    assert_equal(set_host_err(http, Optional[String]("\t\n\r")), "EmptyHost")
    assert_equal(http.serialization, "http://example.com/p")
    set_host(http, Optional[String]("ex\tam\nple.org\r"))
    assert_equal(http.serialization, "http://example.org/p")

    var custom = parse("foo://bar/p")
    set_host(custom, Optional[String]("\t"))
    assert_equal(custom.serialization, "foo:///p")
    assert_true(custom.has_authority())
    assert_false(custom.has_host())
    set_host(custom, Optional[String]("new\thost\n"))
    assert_equal(custom.serialization, "foo://newhost/p")

    var raws = List[String]()
    raws.append("foo://user@bar/p")
    raws.append("foo://:secret@bar/p")
    raws.append("foo://bar:8080/p")
    for i in range(len(raws)):
        var url = parse(raws[i])
        assert_equal(set_host_err(url, Optional[String]("\t\r\n")), "EmptyHost", raws[i])
        assert_equal(url.serialization, raws[i], raws[i])

    var file = parse("file://fileserver/share/a")
    set_host(file, Optional[String]("\t\n"))
    assert_equal(file.serialization, "file:///share/a")
    assert_true(file.has_authority())
    assert_false(file.has_host())


def test_set_host_none_empty_path_sets_cannot_be_a_base() raises:
    var inputs = List[String]()
    var expected = List[String]()
    inputs.append("foo://bar")
    expected.append("foo:")
    inputs.append("foo://")
    expected.append("foo:")
    inputs.append("foo://bar?q=1")
    expected.append("foo:?q=1")
    inputs.append("foo://bar#f")
    expected.append("foo:#f")
    for i in range(len(inputs)):
        var url = parse(inputs[i])
        assert_false(url.cannot_be_a_base(), inputs[i])
        set_host(url, None)
        assert_equal(url.serialization, expected[i], inputs[i])
        assert_false(url.has_authority(), inputs[i])
        assert_false(url.has_host(), inputs[i])
        assert_true(url.cannot_be_a_base(), inputs[i])
        assert_equal(url.path(), "", inputs[i])
        assert_false(Bool(url.path_segments()), inputs[i])
        var failed = False
        try:
            _ = path_segments_mut(url)
        except:
            failed = True
        assert_true(failed, inputs[i])
        assert_equal(join_err(url, "other"), "RelativeUrlWithCannotBeABaseBase")
        assert_equal(set_host_err(url, Optional[String]("baz")), "SetHostOnCannotBeABaseUrl")

    var bare = parse("foo://bar")
    set_host(bare, None)
    assert_equal(join(bare, "#frag").serialization, "foo:#frag")

    var rooted = parse("foo://bar/")
    set_host(rooted, None)
    assert_equal(rooted.serialization, "foo:/")
    assert_false(rooted.has_authority())
    assert_false(rooted.cannot_be_a_base())
    assert_equal(join(rooted, "other").serialization, "foo:/other")
    set_host(rooted, Optional[String]("baz"))
    assert_equal(rooted.serialization, "foo://baz/")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
