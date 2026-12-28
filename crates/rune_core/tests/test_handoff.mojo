# Not ported: enter_main / enter_if_not_yet / ready_dir / fd-pipe tests (handoff_tests.rs child-process
# modules, 2 tests) need libc pipes, fork-style child runs and env scrubbing.
# Not ported: the ready-receipt atomic file write (write_in) half of ready_receipt_formats_* needs fs.
# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/handoff_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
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


def test_json_str_escapes_controls() raises:
    assert_equal(write_json_str(String("a\"b\n\u0001")), '"a\\"b\\n\\u0001"')


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
