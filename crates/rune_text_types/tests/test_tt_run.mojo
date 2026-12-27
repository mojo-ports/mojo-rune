# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/spec.rs and hash.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true
from rune_core.tok import Family, TextStyle
from rune_text_types.tt_run import Run
from rune_text_types.tt_run_hash import KeyHasher, run_hash, run_key


def test_preserves_text_and_shares_its_storage() raises:
    var source = String("The same graphemes 👩‍💻 are used by several cells.")
    var run = Run.new(source.copy())
    var cloned = run.copy()
    assert_equal(String(run.as_str()), source)
    assert_equal(run.hash, cloned.hash)
    assert_equal(Int(run.as_str().as_bytes().unsafe_ptr()), Int(cloned.as_str().as_bytes().unsafe_ptr()))
    assert_equal(run.hash, run_hash(source))
    assert_equal(len(Run.new("").as_str().as_bytes()), 0)


def test_key_tracks_style_scale_and_text() raises:
    var run = Run.new("abc")
    var style = TextStyle(12.0, 400.0)
    assert_equal(run.hash, UInt64(5321473195795810233))
    assert_equal(run.key(style, 1.0), UInt64(14055985505610338300))
    assert_equal(run.key(style, 1.0), run_key(run.hash, style, 1.0))
    assert_true(run.key(style, 1.0) != run.key(style, 2.0))
    assert_true(run.key(style, 1.0) != run.key(style.with_family(Family.Named("Iosevka")), 1.0))
    assert_true(run.key(style, 1.0) != Run.new("abc\x00").key(style, 1.0))


def test_state_resume() raises:
    var key = KeyHasher()
    key.write_u64(44)
    var resumed = KeyHasher.from_state(key.finish())
    var payload = String("abc")
    key.write(payload.as_bytes())
    resumed.write(payload.as_bytes())
    assert_equal(key.finish(), resumed.finish())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
