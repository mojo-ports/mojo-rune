# Not ported: enter_main / enter_if_not_yet / fd-pipe tests (handoff_tests.rs child-process modules,
# 2 tests) need process globals, libc pipe handling, child runs and environment scrubbing.
# Not ported: tests/handoff_scrub.rs's 8 custom-harness subprocess tests need startup-time env
# mutation, child exec, descriptor inheritance, and platform-specific pipe/exit behavior.
# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/handoff_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.ffi import external_call
from std.os import getenv
from std.testing import assert_true, assert_equal, assert_false, TestSuite
from rune_core.handoff import *


def strs(items: List[String]) -> String:
    var s = String("[")
    for i in range(len(items)):
        if i > 0:
            s += "|"
        s += items[i]
    return s + "]"


def opt_str(v: Optional[String]) -> String:
    if v:
        return "Some(" + v.value() + ")"
    return "None"


def test_parse_handoff_fd_and_env_key_handle_edge_cases() raises:
    assert_false(Bool(parse_handoff_fd(None)))
    for bad in ["", "-1", "0", "1", "2", "abc", "3x"]:
        assert_false(Bool(parse_handoff_fd(Optional[String](String(bad)))))
    assert_equal(parse_handoff_fd(Optional[String](String("3"))).value(), 3)
    assert_equal(parse_handoff_fd(Optional[String](String("42"))).value(), 42)
    assert_equal(env_key("RUNE_UPDATE", "READY_FD"), "RUNE_UPDATE_READY_FD")
    assert_equal(env_key("OPENCODE_UPDATE", "WAIT_FD"), "OPENCODE_UPDATE_WAIT_FD")
    assert_equal(env_key("OPENCODE_UPDATE_", "WARMED"), "OPENCODE_UPDATE_WARMED")
    assert_equal(env_key("OPÉNCODE_UPDATE___", "WARMED"), "OPÉNCODE_UPDATE_WARMED")


def test_strip_pca_compat_layers_only_drops_assistant_shims() raises:
    var cases = [
        ("", ""),
        ("WIN8RTM", ""),
        ("WIN8RTM RunAsInvoker", ""),
        ("CustomInstaller MyDetectorsAppHealth", ""),
        ("DetectorsAppHealth", "Some()"),
        ("Installer", "Some()"),
        ("DetectorsAppHealth Installer", "Some()"),
        ("  DetectorsAppHealth   WIN8RTM   Installer  RunAsInvoker ", "Some(WIN8RTM RunAsInvoker)"),
    ]
    for c in cases:
        var input = String(c[0])
        var got = opt_str(strip_pca_compat_layers(input))
        var want = String(c[1])
        if want == "":
            want = "None"
        assert_equal(got, want)
    var unicode_parts = split_whitespace(String("  café　雪   "))
    assert_equal(len(unicode_parts), 2)
    assert_equal(unicode_parts[0], "café")
    assert_equal(unicode_parts[1], "雪")


def test_is_inside_install_dir_is_component_wise() raises:
    # POSIX cases only; the Windows-prefix cases of the Rust original are not ported.
    assert_true(is_inside_install_dir("/opt/App", "/opt/App"))
    assert_true(is_inside_install_dir("/opt/App/", "/opt/App"))
    assert_true(is_inside_install_dir("/opt/app/bin/tool", "/opt/App"))
    assert_true(is_inside_install_dir("/opt/App/./sub", "/opt/App"))
    assert_false(is_inside_install_dir("/opt/AppData", "/opt/App"))
    assert_false(is_inside_install_dir("/opt/AppData/sub", "/opt/App"))
    assert_false(is_inside_install_dir("/opt/App/../AppData", "/opt/App"))
    assert_false(is_inside_install_dir("/opt", "/opt/App"))
    assert_false(is_inside_install_dir("/opt/App", ""))
    assert_false(is_inside_install_dir("/opt/App", "."))


def test_without_relaunch_drops_strips_input_drivers_and_preserves_order() raises:
    var drops = relaunch_drops()
    assert_equal(len(drops), 2)
    assert_equal(drops[0], "--window-script")
    assert_equal(drops[1], "--inspect-socket")
    var args = List[String]()
    for a in [
        "--dirs-root", "/tmp/isolated", "--window-script", "drive.txt",
        "--inspect-socket=/tmp/sock", "--inspect-background", "--trace", "out.json",
        "--window-script=inline.txt", "--inspect-socket", "other.sock", "--", "file.rs",
    ]:
        args.append(String(a))
    var kept = without_relaunch_drops(args)
    assert_equal(
        strs(kept),
        "[--dirs-root|/tmp/isolated|--trace|out.json|--|file.rs]",
    )


def test_ready_receipt_formats_and_sanitizes_names() raises:
    var receipt = ReadyReceipt(42, String("com.example/app\\main"), 123, String("0.1.0"))
    assert_equal(receipt.file_name(), "com.example_app_main.42")
    assert_equal(
        receipt.to_json(None),
        '{"pid":42,"bundle_id":"com.example/app\\\\main","ready_ms":123,"rune":"0.1.0"}',
    )
    assert_equal(
        receipt.to_json(Optional[String](String("presented"))),
        '{"pid":42,"bundle_id":"com.example/app\\\\main","ready_ms":123,"rune":"0.1.0","source":"presented"}',
    )

    var unicode_receipt = ReadyReceipt(43, String("café/雪\\台"), 124, String("0.1.0"))
    assert_equal(unicode_receipt.file_name(), "café_雪_台.43")
    assert_equal(
        unicode_receipt.to_json(None),
        '{"pid":43,"bundle_id":"café/雪\\\\台","ready_ms":124,"rune":"0.1.0"}',
    )


def _unlink(path: String) -> Int32:
    var c_path = path + String("\0")
    var result = external_call["unlink", Int32, Int](Int(c_path.unsafe_ptr()))
    _ = c_path.byte_length()
    return result


def _rmdir(path: String) -> Int32:
    var c_path = path + String("\0")
    var result = external_call["rmdir", Int32, Int](Int(c_path.unsafe_ptr()))
    _ = c_path.byte_length()
    return result


def _exists(path: String) -> Bool:
    var c_path = path + String("\0")
    var result = external_call["access", Int32, Int, Int32](Int(c_path.unsafe_ptr()), Int32(0))
    _ = c_path.byte_length()
    return result == 0


def _read_file(path: String) raises -> String:
    var c_path = path + String("\0")
    var fd = external_call["open", Int32, Int, Int32, Int32, num_fixed_args=2](
        Int(c_path.unsafe_ptr()), Int32(0), Int32(0)
    )
    _ = c_path.byte_length()
    if fd < 0:
        raise Error("open for read failed")
    var bytes = List[UInt8](length=1024, fill=UInt8(0))
    var n = external_call["pread", Int, Int32, Int, Int, Int](fd, Int(bytes.unsafe_ptr()), 1024, 0)
    _ = external_call["close", Int32, Int32](fd)
    if n < 0:
        raise Error("read failed")
    return String(unsafe_from_utf8=bytes[:n])


def test_ready_receipt_writes_an_atomic_utf8_file() raises:
    var receipt = ReadyReceipt(44, String("café/雪"), 125, String("0.1.0"))
    assert_false(receipt.write_in(None))
    assert_false(receipt.write_in(Optional[String](String(""))))

    var root = getenv("TMPDIR", "/tmp") + "/rune_handoff_receipt_" + String(Int(external_call["getpid", Int32]()))
    var path = receipt.write_in(Optional[String](root)).value()
    assert_equal(path, root + "/café_雪.44")
    assert_true(_exists(path))
    assert_equal(
        _read_file(path),
        '{"pid":44,"bundle_id":"café/雪","ready_ms":125,"rune":"0.1.0"}\n',
    )
    _ = _unlink(path)
    _ = _rmdir(root)


def test_json_str_escapes_controls() raises:
    assert_equal(write_json_str(String("a\"b\n\u0001")), '"a\\"b\\n\\u0001"')
    assert_equal(write_json_str(String("café 雪")), '"café 雪"')


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
