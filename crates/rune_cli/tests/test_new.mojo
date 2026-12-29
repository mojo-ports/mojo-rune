# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/new.rs (template and validation checks)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# new.rs has no real #[test] functions: its two `#[test]` blocks sit inside the generated templates.
# These checks cover the same validation and rendering rules directly.
from std.testing import TestSuite, assert_equal, assert_true, assert_false

from rune_cli.new import (
    RuneSource,
    display_title,
    render_cargo_toml,
    render_readme,
    render_rune_toml,
    validate_package_name,
)


def _strs(a: String, b: String) -> List[String]:
    var out = List[String]()
    out.append(a)
    out.append(b)
    return out^


def test_validate_package_name_accepts_plain_names() raises:
    validate_package_name("hello-app")
    validate_package_name("_private")
    validate_package_name("app2")


def test_validate_package_name_rejects_bad_names() raises:
    var failed = 0
    try:
        validate_package_name("")
    except:
        failed += 1
    try:
        validate_package_name("2fast")
    except:
        failed += 1
    try:
        validate_package_name("has space")
    except:
        failed += 1
    try:
        validate_package_name("fn")
    except:
        failed += 1
    assert_equal(failed, 4)


def test_display_title_capitalizes_words() raises:
    assert_equal(display_title("lights-switch_demo"), "Lights Switch Demo")
    assert_equal(display_title("--a--"), "A")
    assert_equal(display_title(""), "")


def test_render_rune_toml_names_the_binary() raises:
    var text = render_rune_toml("demo")
    assert_true("bin = \"demo\"" in text)
    assert_true("patch = [\"src/view.rs\", \"src/ui/**/*.rs\"]" in text)


def test_render_cargo_toml_git_source_pins_rev_and_patches() raises:
    var src = RuneSource(True, "https://example.invalid/rune", Optional[String]("abc123"), "")
    var text = render_cargo_toml("demo", src, _strs("winit", "wgpu"))
    assert_true("[package]\nname = \"demo\"\nversion = \"0.1.0\"\nedition = \"2024\"" in text)
    assert_true("rune = { git = \"https://example.invalid/rune\", rev = \"abc123\" }" in text)
    assert_true("winit = { git = \"https://example.invalid/rune\", rev = \"abc123\" }" in text)
    assert_true("[profile.rune-hot.package.png]" in text)
    assert_false("Tip: pin" in text)


def test_render_cargo_toml_git_source_without_rev_tracks_dev() raises:
    var src = RuneSource(True, "https://example.invalid/rune", None, "")
    var text = render_cargo_toml("demo", src, List[String]())
    assert_true("rune = { git = \"https://example.invalid/rune\", branch = \"dev\" }" in text)
    assert_true("# Tip: pin a specific `dev` commit" in text)
    assert_false("[patch.crates-io]" in text)


def test_render_cargo_toml_local_source_uses_path_dependencies() raises:
    var src = RuneSource(False, "", None, "/work/rune")
    var text = render_cargo_toml("demo", src, _strs("winit", "wgpu"))
    assert_true("rune = { path = \"/work/rune/crates/rune\" }" in text)
    assert_true("winit = { path = \"/work/rune/vendor/winit\" }" in text)


def test_render_readme_pin_notes() raises:
    var pinned = render_readme("demo", RuneSource(True, "u", Optional[String]("0123456789abcdef"), ""))
    assert_true("# demo\n\nA Rune desktop application." in pinned)
    assert_true("Pinned to Rune `dev` revision `0123456789ab`." in pinned)
    var tracking = render_readme("demo", RuneSource(True, "u", None, ""))
    assert_true("Tracks Rune `dev`." in tracking)
    var local = render_readme("demo", RuneSource(False, "", None, "/work/rune"))
    assert_true("Configured against a local Rune checkout via `path` dependencies." in local)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
