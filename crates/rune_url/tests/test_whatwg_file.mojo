# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-url/tests/whatwg.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""File: URL normalization and Unix/Windows path conversion conformance tests.

Deviations (step 54): the Rust `#[cfg(windows)]` block is not ported (the Windows-only
from_file_path / to_file_path are not provided; explicit from_windows_file_path tests are here).
Paths are Strings, not Path/PathBuf.
"""
from std.testing import TestSuite, assert_equal, assert_true, assert_false

from rune_url.file_path import (
    from_directory_path,
    from_file_path,
    from_unix_file_path,
    from_windows_file_path,
    to_file_path,
    to_unix_file_path,
    to_windows_file_path,
)
from rune_url.lib import join, parse
from rune_url.url import Url


def opt(o: Optional[String]) -> String:
    if o:
        return o.value().copy()
    return "<none>"


def unix_to(url: Url) -> String:
    try:
        return "OK " + to_unix_file_path(url)
    except e:
        return "ERR " + String(e)


def win_to(url: Url) -> String:
    try:
        return "OK " + to_windows_file_path(url)
    except e:
        return "ERR " + String(e)


def win_to_raw(raw: String) raises -> String:
    return win_to(parse(raw))


def test_file_urls_and_paths() raises:
    assert_equal(parse("file:").serialization, "file:///")
    assert_equal(parse("file:/tmp/a").serialization, "file:///tmp/a")
    assert_equal(parse("FILE://localhost/tmp/a").serialization, "file:///tmp/a")
    assert_false(Bool(parse("file:///tmp/a").host_value()))
    assert_equal(parse("file:///C|/work/a").serialization, "file:///C:/work/a")
    assert_equal(parse("file://C:/work/a").serialization, "file:///C:/work/a")
    assert_equal(parse("file:///C:/../../work").serialization, "file:///C:/work")
    assert_equal(join(parse("file:///C:/dir/f"), "/other").serialization, "file:///C:/other")
    assert_equal(join(parse("file:///C:/dir/f"), "/D:/other").serialization, "file:///D:/other")
    assert_equal(opt(parse("file://fileserver/share/a").host_str()), "fileserver")

    var unix = from_unix_file_path("/tmp/my doc #1?2%3.txt")
    assert_equal(unix.serialization, "file:///tmp/my%20doc%20%231%3F2%253.txt")
    assert_equal(to_unix_file_path(unix), "/tmp/my doc #1?2%3.txt")
    var unix_backslash = from_unix_file_path("/tmp/a\\b")
    assert_equal(unix_backslash.serialization, "file:///tmp/a%5Cb")
    assert_equal(to_unix_file_path(unix_backslash), "/tmp/a\\b")
    assert_equal(from_unix_file_path("/").serialization, "file:///")
    var failed = False
    try:
        _ = from_unix_file_path("relative/path")
    except:
        failed = True
    assert_true(failed)
    failed = False
    try:
        _ = from_unix_file_path("/tmp/bad\x00")
    except:
        failed = True
    assert_true(failed)
    assert_true(unix_to(parse("file://other/tmp/a")).startswith("ERR"))
    assert_true(unix_to(parse("file:///tmp/%00")).startswith("ERR"))
    assert_true(unix_to(parse("file:///tmp/%ZZ")).startswith("ERR"))
    assert_true(unix_to(parse("https://example.com/a")).startswith("ERR"))
    assert_equal(unix_to(parse("file:///")), "OK /")
    assert_equal(unix_to(parse("file:///a/")), "OK /a/")
    assert_equal(unix_to(parse("file:///a//b")), "OK /a//b")
    assert_equal(unix_to(parse("file:///tmp/a%5Cb")), "OK /tmp/a\\b")
    var sandbox = List[String]()
    sandbox.append("file:///srv/sandbox/..%2F..%2Fetc%2Fpasswd")
    sandbox.append("file:///tmp/a%2fb")
    for i in range(len(sandbox)):
        assert_true(unix_to(parse(sandbox[i])).startswith("ERR"), sandbox[i])

    var win = from_windows_file_path("C:\\work\\my doc #1%2.txt")
    assert_equal(win.serialization, "file:///C:/work/my%20doc%20%231%252.txt")
    assert_equal(to_windows_file_path(win), "C:\\work\\my doc #1%2.txt")
    assert_equal(from_windows_file_path("C:\\").serialization, "file:///C:/")
    assert_equal(win_to(parse("file:///C:/")), "OK C:\\")
    assert_equal(win_to(parse("file:///C:")), "OK C:\\")
    assert_equal(win_to(parse("file:///C|/foo")), "OK C:\\foo")
    assert_equal(win_to(parse("file:///C:/foo/")), "OK C:\\foo\\")
    assert_equal(from_windows_file_path("\\\\?\\D:\\repo\\x").serialization, "file:///D:/repo/x")

    var unc = from_windows_file_path("\\\\fileserver\\share\\a b\\c.txt")
    assert_equal(unc.serialization, "file://fileserver/share/a%20b/c.txt")
    assert_equal(to_windows_file_path(unc), "\\\\fileserver\\share\\a b\\c.txt")
    assert_equal(win_to(parse("file://127.0.0.1/share/a%20b")), "OK \\\\127.0.0.1\\share\\a b")
    assert_equal(
        from_windows_file_path("\\\\?\\UNC\\fileserver\\share\\x").serialization,
        "file://fileserver/share/x",
    )
    assert_equal(
        from_windows_file_path("\\\\?\\UNC\\server\\share\\a").serialization,
        "file://server/share/a",
    )
    var bad_win = List[String]()
    bad_win.append("C:relative")
    bad_win.append("\\\\fileserver")
    bad_win.append("\\\\.\\PhysicalDrive0")
    bad_win.append("\\\\?\\\\\\fileserver\\share\\a")
    bad_win.append("\\\\?\\//fileserver/share/a")
    for i in range(len(bad_win)):
        var rejected = False
        try:
            _ = from_windows_file_path(bad_win[i])
        except:
            rejected = True
        assert_true(rejected, bad_win[i])
    assert_true(win_to(parse("file:///tmp/no-drive")).startswith("ERR"))
    var raws = List[String]()
    raws.append("file:///C:/a/b%2fc")
    raws.append("file:///C:/a/b%2Fc")
    raws.append("file:///C:/sandbox/..%5C..%5CWindows%5Cwin.ini")
    raws.append("file:///C:/a/b%5cc")
    raws.append("file:///C%3A/foo")
    raws.append("file:///C%3a/foo")
    raws.append("file:///%43:/foo")
    raws.append("file://[2001:db8::1]/share/a")
    raws.append("file://fileserver")
    raws.append("file://fileserver/")
    raws.append("file://fileserver//a")
    raws.append("file://fileserver/share%5Cevil/a")
    raws.append("file://fileserver/share%2Fevil/a")
    for i in range(len(raws)):
        assert_true(win_to_raw(raws[i]).startswith("ERR"), raws[i])

    var p = "/tmp/rune url test.txt"
    var u = from_file_path(p)
    assert_equal(to_file_path(u), p)
    assert_equal(from_directory_path("/tmp/rune-dir").serialization, "file:///tmp/rune-dir/")


def test_windows_file_path_rejects_dot_hosts_and_accepts_mixed_case_verbatim_unc() raises:
    var dot_hosts = List[String]()
    dot_hosts.append("file://./PhysicalDrive0")
    dot_hosts.append("file://../share/a")
    dot_hosts.append("file://.../share/a")
    dot_hosts.append("file://%2e/PhysicalDrive0")
    dot_hosts.append("file://%2e%2e/share/a")
    dot_hosts.append("file://localhost/share/a")
    for i in range(len(dot_hosts)):
        assert_true(win_to_raw(dot_hosts[i]).startswith("ERR"), dot_hosts[i])
    assert_equal(win_to(parse("file://localhost/C:/foo")), "OK C:\\foo")
    assert_equal(win_to(parse("file://LOCALHOST/C:/foo")), "OK C:\\foo")

    var verbatim = List[String]()
    verbatim.append("\\\\?\\Unc\\fileserver\\share\\a.txt")
    verbatim.append("\\\\?\\uNc\\fileserver\\share\\a.txt")
    verbatim.append("\\\\?\\UNC/fileserver/share/a.txt")
    verbatim.append("\\\\?\\Unc/fileserver/share/a.txt")
    for i in range(len(verbatim)):
        assert_equal(from_windows_file_path(verbatim[i]).serialization, "file://fileserver/share/a.txt", verbatim[i])

    var bad = List[String]()
    bad.append("\\\\?\\Unc")
    bad.append("\\\\?\\Unc\\")
    bad.append("\\\\?\\Unc\\localhost\\share\\a.txt")
    bad.append("\\\\?\\Unc\\.\\PhysicalDrive0")
    bad.append("\\\\?\\Unc\\..\\share\\a")
    bad.append("\\\\..\\share\\a")
    bad.append("\\\\...\\share\\a")
    bad.append("\\\\?\\\u00e9")
    for i in range(len(bad)):
        var rejected = False
        try:
            _ = from_windows_file_path(bad[i])
        except:
            rejected = True
        assert_true(rejected, bad[i])


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
