# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/tests/pins_check.rs (3 tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pins check tests.

Deviations from Rust:
- `pin_file_checks_rev_mismatch_and_offline_cli_paths` is split: its pure part (render/parse round trip in place of
  the file write/read, `check_pinned_rev`, `check_pins`, the stale-pin mismatch) runs as
  `test_pin_file_checks_rev_mismatch`. Its binary part (`rune check --pins-only`, `rune pins check` through
  `CARGO_BIN_EXE_rune`) is DEFERRED: it spawns the `rune` binary, which needs run()/main (part 144.2)
  and the external dispatch (144.12).
- `TempDir` file IO is not used by the pure tests.
"""

from std.testing import TestSuite, assert_equal, assert_true, assert_false
from rune_cli.pins.mod import RunePin, check_pinned_rev, check_pins, RUNE_PIN_FILE

comptime RUNE_URL = "https://github.com/anomalyco/rune"
comptime NEW_REV = "2222222222222222222222222222222222222222"
comptime OTHER_REV = "6666666666666666666666666666666666666666"


def _repeat(c: String, n: Int) -> String:
    var out = String()
    for _ in range(n):
        out += c
    return out


def _upper_2_to_a(s: String) -> String:
    """`to_ascii_uppercase().replace('2', "A")` for the hex revs used here."""
    var out = String()
    for b in s.as_bytes():
        if b == 50:
            out += "A"
        else:
            out += String(unsafe_from_utf8=Span([b]))
    return out


def _patches() -> List[String]:
    var out = List[String]()
    out.append("naga")
    out.append("wgpu-hal")
    out.append("winit")
    return out^


def _pinned_manifest(rev: String) -> String:
    var text = String(
        '[package]\nname = "pin-app"\nversion = "0.1.0"\nedition = "2024"\n\n'
        + '[dependencies]\nrune = { git = "'
        + RUNE_URL
        + '", rev = "'
        + rev
        + '" }\n\n[patch.crates-io]\n'
    )
    for patch in _patches():
        text += patch + ' = { git = "' + RUNE_URL + '", rev = "' + rev + '" }\n'
    return text


def _lock_with(extra: String) -> String:
    return (
        'version = 4\n\n[[package]]\nname = "rune"\nversion = "0.0.1"\n'
        + 'source = "git+'
        + RUNE_URL
        + "?rev="
        + NEW_REV
        + "#"
        + NEW_REV
        + '"\n\n[[package]]\nname = "winit"\nversion = "0.30.13"\nsource = "git+'
        + RUNE_URL
        + "?rev="
        + NEW_REV
        + "#"
        + NEW_REV
        + '"\n'
        + extra
    )


def _registry_package(name: String, version: String) -> String:
    return (
        '\n[[package]]\nname = "'
        + name
        + '"\nversion = "'
        + version
        + '"\nsource = "registry+https://github.com/rust-lang/crates.io-index"\n'
    )


def _contains(s: String, sub: String) -> Bool:
    return s.find(sub).__bool__()


def _leak_problems(text: String, lock: String) raises -> List[String]:
    """The problems of `check_pins` that mention a crates.io resolution."""
    var all = check_pins(text, _patches(), Optional[String](lock), None)
    var out = List[String]()
    for p in all:
        if _contains(p, "resolves from crates.io"):
            out.append(p)
    return out^


def test_pin_file_checks_rev_mismatch() raises:
    var text = _pinned_manifest(NEW_REV)
    var pin = RunePin.new(NEW_REV, _patches())
    # The file round trip of the Rust test: render, then parse back.
    var loaded = RunePin.parse(pin.render())
    assert_equal(loaded.rev, pin.rev)
    assert_equal(len(loaded.required_patches), len(pin.required_patches))
    assert_equal(len(check_pinned_rev(text, pin.rev)), 0)
    assert_equal(len(check_pins(text, pin.required_patches, None, None)), 0)

    var mismatched = String(text.replace(NEW_REV, OTHER_REV))
    var problems = check_pinned_rev(mismatched, pin.rev)
    var found = False
    for p in problems:
        if _contains(p, "does not match .rune-pin.json"):
            found = True
    assert_true(found)


def test_pinned_rev_comparison_ignores_hex_case_and_accepts_abbreviations() raises:
    var upper = _pinned_manifest(_upper_2_to_a(NEW_REV))
    var pin = _repeat("a", 40)
    assert_equal(len(check_pinned_rev(upper, pin)), 0)
    assert_equal(len(check_pinned_rev(_pinned_manifest("AAAAAAA"), pin)), 0)
    assert_equal(len(check_pinned_rev(_pinned_manifest("bbbbbbb"), pin)), 1)


def test_registry_leak_check_allows_other_majors_but_flags_compatible_or_unpatched_copies() raises:
    var text = _pinned_manifest(NEW_REV)

    # The patch applied: winit 0.30 comes from git, and nothing else of a patched name is locked.
    assert_equal(len(_leak_problems(text, _lock_with(""))), 0)

    # Another crate pulls an older, incompatible winit from crates.io: patches don't cover it.
    assert_equal(len(_leak_problems(text, _lock_with(_registry_package("winit", "0.29.15")))), 0)

    # A compatible crates.io winit beside the patched one means the patch missed it.
    var problems = _leak_problems(text, _lock_with(_registry_package("winit", "0.30.5")))
    assert_equal(len(problems), 1)
    assert_true(_contains(problems[0], "winit 0.30.5 resolves from crates.io"))

    # A patched name that resolved only from crates.io means the patch never applied.
    problems = _leak_problems(text, _lock_with(_registry_package("naga", "27.0.3")))
    assert_equal(len(problems), 1)
    assert_true(_contains(problems[0], "naga 27.0.3 resolves from crates.io"))

    # Sparse crates.io index leaks are flagged the same way.
    var sparse_naga = '\n[[package]]\nname = "naga"\nversion = "27.0.3"\nsource = "sparse+https://index.crates.io/"\n'
    problems = _leak_problems(text, _lock_with(sparse_naga))
    assert_equal(len(problems), 1)
    assert_true(_contains(problems[0], "naga 27.0.3 resolves from crates.io"))

    # An unused patch with a newer compatible crates.io package suggests `--precise <patched>`.
    var unused_naga = (
        _registry_package("naga", "27.0.2")
        + "\n[[patch.unused]]\nname = \"naga\"\nversion = \"27.0.1\"\nsource = \"git+"
        + RUNE_URL
        + "?rev="
        + NEW_REV
        + "#"
        + NEW_REV
        + '"\n'
    )
    problems = _leak_problems(text, _lock_with(unused_naga))
    assert_equal(len(problems), 1)
    assert_true(_contains(problems[0], "naga 27.0.2 resolves from crates.io"))
    assert_true(_contains(problems[0], "cargo update -p naga@27.0.2 --precise 27.0.1"))

    # Inline `[patch]\nunused = [{ ... }]` syntax is handled identically.
    var inline_unused = (
        _registry_package("naga", "27.0.2")
        + '\n[patch]\nunused = [{ name = "naga", version = "27.0.1", source = "git+'
        + RUNE_URL
        + "?rev="
        + NEW_REV
        + "#"
        + NEW_REV
        + '" }]\n'
    )
    problems = _leak_problems(text, _lock_with(inline_unused))
    assert_equal(len(problems), 1)
    assert_true(_contains(problems[0], "cargo update -p naga@27.0.2 --precise 27.0.1"))

    # An unused patch for another major version does not flag an incompatible crates.io copy.
    var other_major_unused = (
        _registry_package("naga", "26.0.0")
        + "\n[[patch.unused]]\nname = \"naga\"\nversion = \"27.0.1\"\nsource = \"git+"
        + RUNE_URL
        + "?rev="
        + NEW_REV
        + "#"
        + NEW_REV
        + '"\n'
    )
    assert_equal(len(_leak_problems(text, _lock_with(other_major_unused))), 0)

    # An unused patch with no matching crates.io package in the graph is allowed.
    var unused_only = (
        "\n[[patch.unused]]\nname = \"naga\"\nversion = \"27.0.1\"\nsource = \"git+"
        + RUNE_URL
        + "?rev="
        + NEW_REV
        + "#"
        + NEW_REV
        + '"\n'
    )
    assert_equal(len(_leak_problems(text, _lock_with(unused_only))), 0)

    # Malformed semver strings fail closed and are flagged beside a patched copy.
    var malformed = List[String]()
    malformed.append("1.bad.0")
    malformed.append("1.2.3.4")
    malformed.append("1.2")
    malformed.append("01.2.3")
    malformed.append("18446744073709551616.0.0")
    for version in malformed:
        problems = _leak_problems(text, _lock_with(_registry_package("winit", version)))
        assert_equal(len(problems), 1)
        assert_true(_contains(problems[0], "winit " + version + " resolves from crates.io"))

    # Lookalike crates.io URLs are neither classified as crates.io nor trusted as Rune patches.
    var lookalike_naga = '\n[[package]]\nname = "naga"\nversion = "27.0.1"\nsource = "sparse+https://index.crates.io.example.org/"\n'
    assert_equal(len(_leak_problems(text, _lock_with(lookalike_naga))), 0)
    var lookalike_plus = _registry_package("naga", "26.0.0") + lookalike_naga
    problems = _leak_problems(text, _lock_with(lookalike_plus))
    assert_equal(len(problems), 1)
    assert_true(_contains(problems[0], "naga 26.0.0 resolves from crates.io"))

    # Unrelated third-party git repos or private registries do not mask leaks or emit `--precise`.
    var foreign_sources = List[String]()
    foreign_sources.append(
        "git+https://github.com/example/other-naga?rev=" + OTHER_REV + "#" + OTHER_REV
    )
    foreign_sources.append("registry+https://registry.example.org/index")
    for foreign in foreign_sources:
        var foreign_active = (
            _registry_package("naga", "26.0.0")
            + '\n[[package]]\nname = "naga"\nversion = "27.0.1"\nsource = "'
            + foreign
            + '"\n'
        )
        problems = _leak_problems(text, _lock_with(foreign_active))
        assert_equal(len(problems), 1)
        assert_true(_contains(problems[0], "naga 26.0.0 resolves from crates.io"))

        var foreign_unused = (
            _registry_package("naga", "27.0.2")
            + '\n[[patch.unused]]\nname = "naga"\nversion = "27.0.1"\nsource = "'
            + foreign
            + '"\n'
        )
        problems = _leak_problems(text, _lock_with(foreign_unused))
        assert_equal(len(problems), 1)
        assert_true(_contains(problems[0], "naga 27.0.2 resolves from crates.io"))
        assert_false(_contains(problems[0], "--precise"))

    # Local path patches (absent `source`) still count as valid Rune patches.
    var path_unused = (
        _registry_package("naga", "27.0.2")
        + '\n[[patch.unused]]\nname = "naga"\nversion = "27.0.1"\n'
    )
    problems = _leak_problems(text, _lock_with(path_unused))
    assert_equal(len(problems), 1)
    assert_true(_contains(problems[0], "cargo update -p naga@27.0.2 --precise 27.0.1"))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
