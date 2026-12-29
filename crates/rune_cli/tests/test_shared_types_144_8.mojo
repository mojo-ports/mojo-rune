# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src shared types (144.8 tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Expected values are the output of a Rust printer over the same inputs (is_valid_external_name and
# validate_unix_socket_path_input, plus BundleFormat::as_str); diff 0.
from std.testing import TestSuite, assert_equal, assert_true, assert_false
from rune_cli.shared_types_144_8 import (
    AppImageArgs,
    MsixArgs,
    BundleFormat,
    bundle_format_as_str,
    is_valid_external_name,
    validate_unix_socket_path_input,
    is_builtin_command,
    find_in_dirs,
    search_dirs_from,
    ClientVersionInfo,
    CompatDiagnostic,
    CompatSeverity,
    check_hello_compatibility,
    revs_match,
    short_rev,
    connect_unix_stream,
    unix_sockaddr,
)
from rune_cli.lib import build_rev
from rune_json.value import Value
from rune_cli.lib import CliError
from rune_cli.parsers_144_8 import parse_check, parse_view, check_lock
from rune_cli.shared_types_144_8 import send_inspect_rpc
from std.ffi import external_call


def _bytes(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def _path_error(s: String) raises -> String:
    """Error text for the raw bytes of s, or 'ok' when the path is accepted."""
    try:
        validate_unix_socket_path_input(_bytes(s))
        return "ok"
    except e:
        return String(e)


def test_app_image_and_msix_args_default_to_none() raises:
    var a = AppImageArgs()
    assert_false(Bool(a.appimagetool))
    assert_false(Bool(a.appimage_runtime_file))
    var m = MsixArgs()
    assert_false(Bool(m.appinstaller_url))


def test_client_version_info_fields() raises:
    var v = ClientVersionInfo(2, 1, "0.1.0", "abcdef0")
    assert_equal(v.protocol_version, 2)
    assert_equal(v.protocol_min_version, 1)
    assert_equal(v.rune_version, "0.1.0")
    assert_equal(v.rune_rev, "abcdef0")


def test_bundle_format_as_str_matches_rust() raises:
    assert_equal(bundle_format_as_str(BundleFormat.App), "app")
    assert_equal(bundle_format_as_str(BundleFormat.AppZip), "app-zip")
    assert_equal(bundle_format_as_str(BundleFormat.Dmg), "dmg")
    assert_equal(bundle_format_as_str(BundleFormat.WinDir), "win-dir")
    assert_equal(bundle_format_as_str(BundleFormat.WinZip), "win-zip")
    assert_equal(bundle_format_as_str(BundleFormat.WinSetup), "win-setup")
    assert_equal(bundle_format_as_str(BundleFormat.Msix), "msix")
    assert_equal(bundle_format_as_str(BundleFormat.LinuxDir), "linux-dir")
    assert_equal(bundle_format_as_str(BundleFormat.TarGz), "tar-gz")
    assert_equal(bundle_format_as_str(BundleFormat.Deb), "deb")
    assert_equal(bundle_format_as_str(BundleFormat.AppImage), "appimage")


def test_is_valid_external_name_matches_rust() raises:
    assert_false(is_valid_external_name(""))
    assert_true(is_valid_external_name("a"))
    assert_true(is_valid_external_name("A1"))
    assert_true(is_valid_external_name("1a"))
    assert_true(is_valid_external_name("a_b-c"))
    assert_false(is_valid_external_name("-a"))
    assert_false(is_valid_external_name("a b"))
    assert_false(is_valid_external_name("a.b"))
    assert_false(is_valid_external_name("é"))
    assert_false(is_valid_external_name("a/b"))
    assert_true(is_valid_external_name("Z9_-"))
    assert_false(is_valid_external_name("_a"))


def test_validate_unix_socket_path_matches_rust() raises:
    var empty_msg = "Unix inspect socket path must not be empty"
    var nul_msg = "Unix inspect socket path must not contain NUL bytes"
    var name_msg = "Unix inspect socket path must end with a socket filename"
    assert_equal(_path_error(""), empty_msg)
    assert_equal(_path_error("/tmp/"), name_msg)
    assert_equal(_path_error("/tmp/sock"), "ok")
    assert_equal(_path_error("sock"), "ok")
    assert_equal(_path_error("/tmp/."), name_msg)
    assert_equal(_path_error("/tmp/.."), name_msg)
    assert_equal(_path_error("."), name_msg)
    assert_equal(_path_error(".."), name_msg)
    assert_equal(_path_error("a/.."), name_msg)
    assert_equal(_path_error("/"), name_msg)
    assert_equal(_path_error("/tmp/.hidden"), "ok")
    var nul_first = List[UInt8]()
    nul_first.append(0)
    nul_first.append(120)
    with_raises_nul(nul_first, nul_msg)
    var nul_last = _bytes("/tmp/a")
    nul_last.append(0)
    with_raises_nul(nul_last, nul_msg)


def with_raises_nul(bytes: List[UInt8], expected: String) raises:
    try:
        validate_unix_socket_path_input(bytes)
        raise Error("expected NUL rejection")
    except e:
        assert_equal(String(e), expected)


def test_is_builtin_command_is_ascii_case_insensitive() raises:
    assert_true(is_builtin_command("new"))
    assert_true(is_builtin_command("NEW"))
    assert_true(is_builtin_command("Inspect"))
    assert_false(is_builtin_command("foo"))
    assert_false(is_builtin_command("news"))


def test_find_in_dirs_rejects_builtins_and_invalid_names() raises:
    var dirs = List[String]()
    dirs.append("/bin")
    assert_false(Bool(find_in_dirs("new", dirs)))
    assert_false(Bool(find_in_dirs("bad name", dirs)))
    assert_false(Bool(find_in_dirs("", dirs)))
    var none = List[String]()
    assert_false(Bool(find_in_dirs("zz", none)))


def test_search_dirs_from_matches_rust_oracle() raises:
    # Expected output of the rustc oracle for search_dirs_from("/a:/b::/a", "/ch", "/home/u").
    var dirs = search_dirs_from("/a:/b::/a", "/ch", "/home/u")
    assert_equal(len(dirs), 4)
    assert_equal(dirs[0], "/a")
    assert_equal(dirs[1], "/b")
    assert_equal(dirs[2], "/ch/bin")
    assert_equal(dirs[3], "/home/u/.cargo/bin")
    var unset = search_dirs_from("", "", "")
    assert_equal(len(unset), 0)


def test_parse_view_takes_positional_path() raises:
    var parsed = parse_view([String("x.runecap")])
    assert_false(parsed.is_help)
    assert_true(parsed.view.__bool__())
    assert_equal(parsed.view.value().path, "x.runecap")


def test_parse_check_accepts_empty_tail() raises:
    _ = parse_check(List[String]())


def test_check_lock_reports_missing_rune_package() raises:
    var problems = check_lock(String(""), List[String](), List[String](), List[String](), None)
    assert_equal(len(problems), 1)
    assert_true(problems[0].__contains__("no package from the Rune git URL"))


def test_send_inspect_rpc_rejects_non_loopback_tcp() raises:
    var raised = False
    try:
        _ = send_inspect_rpc(String("tcp://10.0.0.1:9000"), Value.null())
    except e:
        raised = True
        assert_equal(e.exit_code, 2)
    assert_true(raised)


# Deferred: send_inspect_rpc round trip needs a peer server (thread or child process); no threads in Mojo 1.3 tests.


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()


def _s(x: String) -> Optional[String]:
    return Optional[String](x)


def _u(x: UInt64) -> Optional[UInt64]:
    return Optional[UInt64](x)


def _hello(
    proto: Optional[String],
    ver: Optional[UInt64],
    min_v: Optional[UInt64],
    rev: Optional[String],
    pkg: Optional[String],
    methods: Optional[List[String]],
) -> Value:
    """Builds a `hello` result object; absent fields are left out, as in the Rust test payloads."""
    var keys = List[String]()
    var items = List[Value]()
    if proto:
        keys.append("protocol")
        items.append(Value.string(proto.value()))
    if ver:
        keys.append("version")
        items.append(Value.uint(ver.value()))
    if min_v:
        keys.append("minVersion")
        items.append(Value.uint(min_v.value()))
    if rev:
        keys.append("runeRev")
        items.append(Value.string(rev.value()))
    if pkg:
        keys.append("runeVersion")
        items.append(Value.string(pkg.value()))
    if methods:
        var arr = List[Value]()
        for m in methods.value():
            arr.append(Value.string(m))
        keys.append("methods")
        items.append(Value.array(arr^))
    return Value.object(keys^, items^)


def _render(d: Optional[CompatDiagnostic]) -> String:
    if not d:
        return String("NONE")
    var sev = String("Incompatible")
    if d.value().severity == CompatSeverity.Warning:
        sev = String("Warning")
    return sev + String("|") + d.value().message


def test_client_version_info_current() raises:
    var c = ClientVersionInfo.current()
    assert_equal(c.protocol_version, 2)
    assert_equal(c.protocol_min_version, 1)
    assert_equal(c.rune_version, "0.0.1")
    assert_equal(c.rune_rev, build_rev())


def test_check_hello_compatibility_matches_rust() raises:
    var c = ClientVersionInfo(2, 1, "0.0.1", "abcdef1234567")
    var full_rev = Optional[String]("abcdef1234567")
    var pkg = Optional[String]("0.0.1")
    var rune = Optional[String]("rune-inspect")
    assert_equal(_render(check_hello_compatibility(_hello(rune, _u(2), _u(1), full_rev, pkg, None), c, None)), "NONE")
    assert_equal(
        _render(check_hello_compatibility(_hello(Optional[String]("other"), None, None, None, None, None), c, None)),
        'Incompatible|unexpected inspect protocol "other" (client expects "rune-inspect")',
    )
    assert_equal(
        _render(check_hello_compatibility(_hello(rune, _u(3), _u(3), full_rev, pkg, None), c, None)),
        "Incompatible|inspect protocol mismatch: server requires v3..=v3 (rev abcdef123), but rune-cli supports v1..=v2 (rev abcdef123); reinstall rune-cli from the server's Rune pin",
    )
    assert_equal(
        _render(check_hello_compatibility(_hello(rune, _u(1), _u(1), full_rev, pkg, None), c, None)),
        "Warning|inspect protocol skew: server speaks v1 while rune-cli supports v2 (newer commands may be unavailable; server rev abcdef123, client rev abcdef123)",
    )
    var c_min2 = ClientVersionInfo(2, 2, "0.0.1", "abcdef1234567")
    assert_equal(
        _render(check_hello_compatibility(_hello(None, _u(1), None, None, None, None), c_min2, None)),
        "Incompatible|inspect protocol mismatch: server speaks v1 (rev unknown), but rune-cli requires at least v2 (rev abcdef123); update the app's Rune pin or use a matching rune-cli",
    )
    var two = List[String]()
    two.append("a")
    two.append("b")
    assert_equal(
        _render(check_hello_compatibility(_hello(rune, _u(2), _u(1), full_rev, pkg, two.copy()), c, Optional[String]("c"))),
        'Incompatible|method "c" is not supported by this server (protocol v2, server rev abcdef123, client rev abcdef123; supported: a, b)',
    )
    assert_equal(
        _render(check_hello_compatibility(_hello(rune, _u(2), _u(1), full_rev, pkg, two.copy()), c, Optional[String]("a"))),
        "NONE",
    )
    assert_equal(
        _render(check_hello_compatibility(_hello(rune, _u(2), _u(1), _s("1234567deadbeef"), pkg, None), c, None)),
        "Warning|rune inspect revision mismatch: client rev abcdef123 differs from server rev 1234567de (protocol v2 is compatible; reinstall rune-cli at 1234567de to align pins)",
    )
    assert_equal(
        _render(check_hello_compatibility(_hello(rune, _u(2), _u(1), _s(""), _s("0.0.2"), None), c, None)),
        "Warning|rune inspect version mismatch: client v0.0.1 differs from server v0.0.2 (protocol v2 is compatible)",
    )
    assert_equal(
        _render(check_hello_compatibility(_hello(rune, None, None, _s("abc1234"), None, None), c, None)),
        "Warning|rune inspect revision mismatch: client rev abcdef123 differs from server rev abc1234 (reinstall rune-cli at abc1234 to align pins)",
    )
    var no_rev = ClientVersionInfo(2, 1, "0.0.1", "")
    assert_equal(_render(check_hello_compatibility(_hello(None, None, None, _s("  "), None, None), no_rev, None)), "NONE")
    var no_ver = ClientVersionInfo(2, 1, "", "abcdef1234567")
    assert_equal(_render(check_hello_compatibility(_hello(None, None, None, None, _s("0.0.9"), None), no_ver, None)), "NONE")
    var empty = List[String]()
    assert_equal(
        _render(check_hello_compatibility(_hello(rune, _u(2), _u(1), full_rev, pkg, empty^), c, Optional[String]("zzz"))),
        "NONE",
    )
    assert_equal(
        _render(check_hello_compatibility(_hello(None, _u(2), _u(5), None, None, None), c, None)),
        "Incompatible|inspect protocol mismatch: server requires v5..=v2 (rev unknown), but rune-cli supports v1..=v2 (rev abcdef123); reinstall rune-cli from the server's Rune pin",
    )


def test_revs_match_matches_rust() raises:
    assert_true(revs_match("abcdef1", "ABCDEF1234567890abcdef1234567890abcdef12"))
    assert_false(revs_match("abcdef1", "abcdef2"))
    assert_true(revs_match("  ", "zzz"))
    assert_false(revs_match("abc", "abcdef1234"))
    assert_false(revs_match("xyzxyzx", "xyzxyzx1"))


def test_short_rev_matches_rust() raises:
    assert_equal(short_rev("  0123456789abcdef0123456789abcdef01234567  "), "012345678")
    assert_equal(short_rev("0123456789"), "0123456789")
    assert_equal(short_rev("01234567890"), "012345678")
    assert_equal(short_rev("0123456789xyz"), "0123456789xyz")


def test_connect_unix_stream_connects_to_listener() raises:
    """Listener built with the same sockaddr bytes; connect returns a live fd (direct-path case)."""
    var path = String("/tmp/rune_144_8_listen.sock")
    _ = external_call["unlink", Int32, Int](Int(String(path + String("\0")).unsafe_ptr()))
    var lfd = external_call["socket", Int32, Int32, Int32, Int32](1, 1, 0)
    assert_true(lfd >= 0)
    var addr = unix_sockaddr(path)
    assert_equal(external_call["bind", Int32, Int32, Int, Int32](lfd, Int(addr.unsafe_ptr()), Int32(len(addr))), 0)
    assert_true(len(addr) > 0)  # keep the buffer alive across the call
    assert_equal(external_call["listen", Int32, Int32, Int32](lfd, 1), 0)
    var cfd = connect_unix_stream(path)
    assert_true(cfd >= 0)
    _ = external_call["close", Int32, Int32](cfd)
    _ = external_call["close", Int32, Int32](lfd)
    _ = external_call["unlink", Int32, Int](Int(String(path + String("\0")).unsafe_ptr()))


def test_connect_unix_stream_missing_socket_raises() raises:
    var raised = False
    try:
        _ = connect_unix_stream("/tmp/rune_144_8_no_such_socket.sock")
    except:
        raised = True
    assert_true(raised)
