# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/process_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Build: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port crates/rune_core/tests/test_process.mojo
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_core.process import CREATE_NO_WINDOW, Command, command


def test_create_no_window_matches_win32_constant() raises:
    assert_true(CREATE_NO_WINDOW == UInt32(0x0800_0000))


def test_command_accepts_string_inputs_and_preserves_defaults() raises:
    var from_str = command("git")
    assert_equal(from_str.program, "git")
    assert_equal(len(from_str.args), 0)
    assert_equal(len(from_str.env_keys), 0)
    assert_false(from_str.current_dir.__bool__())

    var owned = String("rg")
    assert_equal(command(owned).program, "rg")

    var path = String("/usr/bin/env")
    assert_equal(command(path).program, "/usr/bin/env")


def test_command_supports_builder_chaining() raises:
    var cmd = command("git")
    var more: List[String] = ["status", "--porcelain"]
    cmd.args_extend(more)
    cmd.env("GIT_OPTIONAL_LOCKS", "0")
    cmd.set_current_dir(".")

    assert_equal(cmd.program, "git")
    assert_equal(len(cmd.args), 2)
    assert_equal(cmd.args[0], "status")
    assert_equal(cmd.args[1], "--porcelain")
    assert_equal(len(cmd.env_keys), 1)
    assert_equal(cmd.env_keys[0], "GIT_OPTIONAL_LOCKS")
    assert_equal(cmd.env_values[0], "0")
    assert_equal(cmd.current_dir.value(), ".")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
