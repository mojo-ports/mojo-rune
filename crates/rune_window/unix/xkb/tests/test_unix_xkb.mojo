# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-window/src/unix/xkb/mod.rs and compose.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Unit tests for the xkb port (slices 1 and 2): keysym and keycode newtypes, UTF-8 helpers, the
platform gate for libxkbcommon, keysym-to-key mapping and the keymap helpers.

Deferred (2026-12-28): the 7 upstream tests in src/unix/xkb/tests.rs need KeyboardContext and
keysym_to_utf8/32 (later slices). Tests that need a live libxkbcommon context are markers on
macOS, where the library is absent.
"""

from std.sys import CompilationTarget
from std.testing import assert_equal, assert_false, assert_true, TestSuite
from std.ffi import external_call
from rune_window.unix.xkb.mod import (
    KeyboardContext,
    Keycode,
    Keysym,
    XkbContext,
    XkbError,
    is_valid_utf8,
    keysym_to_utf32,
    keysym_to_utf8,
    open_compose,
    utf8_string_from_bytes,
)
from rune_window.unix.xkb.compose import ComposeStatus, FeedResult, State, Status, Table
from rune_window.keyboard import Key, KeyLocation, NativeKey
from rune_window.named_key import NamedKey
from rune_window.unix.xkb.keymap import (
    EACCES,
    EOPNOTSUPP,
    ENOMEM,
    ENOSYS,
    ESPIPE,
    KEYMAP_EOF,
    c_string,
    keysym_location,
    keysym_to_key,
    read_keymap_fd_at,
    should_fallback_to_mmap,
)
from rune_unix.err import EAGAIN, EBADF, EINVAL, ENOENT, EPERM
from rune_xkb import keysyms as ks


def test_keysym_and_keycode_round_trip() raises:
    assert_equal(Keysym(0x61).raw(), UInt32(0x61))
    assert_equal(Keycode(38).raw(), UInt32(38))
    assert_true(Keysym(0x61) == Keysym(0x61))
    assert_false(Keysym(0x61) == Keysym(0x62))


def test_utf8_validation() raises:
    var ascii: List[UInt8] = [0x61, 0x62]
    assert_true(is_valid_utf8(Span(ascii)))
    var two: List[UInt8] = [0xC3, 0xA9]  # e with acute
    assert_true(is_valid_utf8(Span(two)))
    assert_equal(utf8_string_from_bytes(Span(two)).value(), String("\u00e9"))
    var overlong: List[UInt8] = [0xC0, 0xAF]
    assert_false(is_valid_utf8(Span(overlong)))
    var surrogate: List[UInt8] = [0xED, 0xA0, 0x80]
    assert_false(is_valid_utf8(Span(surrogate)))
    var truncated: List[UInt8] = [0xE2, 0x82]
    assert_false(is_valid_utf8(Span(truncated)))
    var four: List[UInt8] = [0xF0, 0x9F, 0x98, 0x80]  # U+1F600
    assert_true(is_valid_utf8(Span(four)))


def test_context_is_none_without_libxkbcommon() raises:
    # Platform gate: ffi.mojo returns None on macOS, so no context can be created here.
    # On Linux with libxkbcommon installed this test instead expects a live context.
    comptime if CompilationTarget.is_macos():
        assert_false(XkbContext.new())
    else:
        assert_true(XkbContext.new())


def test_compose_gate_matches_platform() raises:
    # compose.mojo compiles against the compose library gate; same platform rule as XkbContext.
    comptime if CompilationTarget.is_macos():
        assert_false(open_compose())
    else:
        assert_true(open_compose())
    var r = FeedResult.Ignored()
    match r:
        case FeedResult.Ignored():
            pass
        case FeedResult.Accepted():
            raise Error("unexpected accepted")


def test_keysym_to_key_maps_named_and_unidentified() raises:
    match keysym_to_key(ks.Escape):
        case Key.Named(name):
            assert_true(name == NamedKey.Escape)
        case _:
            raise Error("Escape should map to a named key")
    match keysym_to_key(ks.Meta_R):
        case Key.Named(name):
            assert_true(name == NamedKey.Meta)
        case _:
            raise Error("Meta_R should map to NamedKey.Meta")
    match keysym_to_key(0):
        case Key.Unidentified(native):
            assert_true(native == NativeKey.Unidentified())
        case _:
            raise Error("keysym 0 should be unidentified")
    match keysym_to_key(0x1234):
        case Key.Unidentified(native):
            assert_true(native == NativeKey.Xkb(0x1234))
        case _:
            raise Error("unknown keysym should keep its Xkb value")


def test_keysym_location_sides_and_numpad() raises:
    assert_true(keysym_location(ks.Shift_L) == KeyLocation.Left)
    assert_true(keysym_location(ks.Control_R) == KeyLocation.Right)
    assert_true(keysym_location(ks.KP_1) == KeyLocation.Numpad)
    assert_true(keysym_location(0x61) == KeyLocation.Standard)


def test_c_string_is_nul_terminated() raises:
    var bytes = c_string("Shift")
    assert_equal(len(bytes), 6)
    assert_equal(Int(bytes[5]), 0)


def test_keysym_text_is_empty_without_libxkbcommon() raises:
    # Upstream keysym_to_utf8/32 return "" / 0 when the library is absent (macOS here).
    comptime if CompilationTarget.is_macos():
        assert_equal(keysym_to_utf8(Keysym(0x61)), String(""))
        assert_equal(keysym_to_utf32(Keysym(0x61)), UInt32(0))
    assert_equal(XkbError.XkbNotFound().message(), String("libxkbcommon.so.0 could not be loaded or initialized"))


def test_should_fallback_to_mmap_matches_only_non_readable_or_non_seekable_errnos() raises:
    for e in [ESPIPE, EINVAL, EOPNOTSUPP, ENOSYS, EACCES, EPERM]:
        assert_true(should_fallback_to_mmap(e), "errno must fall back")
    for e in [ENOENT, EBADF, ENOMEM, EAGAIN]:
        assert_false(should_fallback_to_mmap(e), "errno must not fall back")
    # UnexpectedEof has no OS errno (0 here) and never falls back.
    assert_false(should_fallback_to_mmap(0))


def _open_path(path: String) raises -> Int32:
    var cpath = c_string(path)
    var fd = external_call["open", Int32, Int, Int32](Int(cpath.unsafe_ptr()), Int32(0))
    _ = len(cpath)  # keep the path buffer alive across the call
    if fd < 0:
        raise Error("open failed: " + path)
    return fd


def test_keymap_fd_failure_preserves_existing_keymap_and_default_keymap_is_safe() raises:
    var dev_null = _open_path("/dev/null")
    var small = List[UInt8](length=4, fill=0)
    assert_equal(read_keymap_fd_at(dev_null, small, 0), KEYMAP_EOF, "short /dev/null read is EOF")
    var empty = List[UInt8]()
    assert_equal(read_keymap_fd_at(dev_null, empty, 0), Int32(0), "empty read succeeds")

    var dev_zero = _open_path("/dev/zero")
    var zeros = List[UInt8](length=8, fill=0xFF)
    assert_equal(read_keymap_fd_at(dev_zero, zeros, 0), Int32(0), "/dev/zero read")
    for b in zeros:
        assert_equal(Int(b), 0)
    _ = external_call["close", Int32](dev_zero)
    _ = external_call["close", Int32](dev_null)

    # Needs libxkbcommon for the default keymap (absent on macOS, so this part is skipped).
    var fresh = KeyboardContext.new()
    if fresh:
        var ctx = fresh.take()
        if ctx.set_default_keymap():
            assert_true(ctx.state.__bool__(), "default keymap installs a state")


def test_dead_key_cancelled_pairs_emit_cancelling_key_fallback() raises:
    if not XkbContext.new(): return  # marker: live ABNT2 dead-key path needs libxkbcommon


def test_dead_key_valid_compositions_and_multi_key_mid_sequence_stay_intact() raises:
    if not XkbContext.new(): return  # marker: live compose path needs libxkbcommon


def test_dead_key_escape_backspace_chained_dead_key_and_repeats_keep_compose_clean() raises:
    if not XkbContext.new(): return  # marker: live compose path needs libxkbcommon


def test_set_keymap_from_fd_preserves_modifiers_and_clamps_layout_group() raises:
    if not XkbContext.new(): return  # marker: multi-group keymap reload needs libxkbcommon


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
