# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/keys_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_true, assert_equal, TestSuite
from rune_core.keys import *
from rune_core.zeroize import Zeroize, Zeroizing, zeroize_bytes, zeroize_range, zeroize_scalar_int, zeroize_scalar_u8, zeroize_scalar_bool


def platforms() -> List[KeyPlatform]:
    return [KeyPlatform.Mac, KeyPlatform.Windows, KeyPlatform.Linux]


def expected_other() -> List[List[Bool]]:
    return [
        [True, True, True],
        [True, True, True],
        [False, True, True],
        [False, True, True],
        [True, False, False],
        [False, False, False],
        [False, False, False],
        [False, False, False],
        [False, False, False],
        [False, False, False],
        [False, False, False],
        [False, False, False],
        [False, False, False],
        [False, False, False],
        [False, False, False],
        [False, False, False],
        [True, True, True],
        [True, True, True],
        [False, True, True],
        [False, True, True],
        [True, False, False],
        [False, False, False],
        [False, False, False],
        [False, False, False],
        [False, False, False],
        [False, False, False],
        [False, False, False],
        [False, False, False],
        [False, False, False],
        [False, False, False],
        [False, False, False],
        [False, False, False],
    ]


def expected_macos() -> List[List[Bool]]:
    return [
        [True, True, True],
        [True, True, True],
        [False, True, True],
        [False, False, False],
        [True, False, False],
        [True, False, False],
        [False, False, False],
        [False, False, False],
        [False, False, False],
        [False, False, False],
        [False, False, False],
        [False, False, False],
        [False, False, False],
        [False, False, False],
        [False, False, False],
        [False, False, False],
        [True, True, True],
        [True, True, True],
        [False, True, True],
        [False, False, False],
        [True, False, False],
        [True, False, False],
        [False, False, False],
        [False, False, False],
        [False, False, False],
        [False, False, False],
        [False, False, False],
        [False, False, False],
        [False, False, False],
        [False, False, False],
        [False, False, False],
        [False, False, False],
    ]


def test_primary_alone_truth_table() raises:
    var table = expected_macos() if host_is_apple() else expected_other()
    var ps = platforms()
    for bits in range(32):
        var mods = Mods(
            (bits & 16) != 0,  # shift
            (bits & 1) != 0,  # cmd
            (bits & 8) != 0,  # alt
            (bits & 2) != 0,  # ctrl
            (bits & 4) != 0,  # logo
        )
        for idx in range(3):
            assert_equal(primary_alone_on(mods, ps[idx]), table[bits][idx])
        assert_equal(primary_alone(mods), primary_alone_on(mods, KeyPlatform.current()))


def test_fold_merges_primary_alias_per_platform() raises:
    for b in range(64):
        var bits = UInt8(b)
        var want_mac = ((bits & ~SUPER) | PRIMARY) if (bits & SUPER) != 0 else bits
        var want_other = ((bits & ~CTRL) | PRIMARY) if (bits & CTRL) != 0 else bits
        assert_equal(fold(bits, KeyPlatform.Mac), want_mac)
        assert_equal(fold(bits, KeyPlatform.Windows), want_other)
        assert_equal(fold(bits, KeyPlatform.Linux), want_other)


def text(s: String, mods: Mods) -> KeyEvent:
    return KeyEvent(Key.Text(s), mods)


def m(shift: Bool = False, cmd: Bool = False, alt: Bool = False, ctrl: Bool = False, logo: Bool = False) -> Mods:
    return Mods(shift, cmd, alt, ctrl, logo)


def test_is_command_chord_matches_platform_conventions() raises:
    var evs = List[KeyEvent]()
    var wants = List[List[Bool]]()
    evs.append(text("d", m())); wants.append([False, False, False])
    evs.append(text("D", m(shift=True))); wants.append([False, False, False])
    evs.append(text("d", m(alt=True))); wants.append([False, True, True])
    evs.append(text("D", m(alt=True, shift=True))); wants.append([False, True, True])
    evs.append(text("d", m(alt=True, logo=True))); wants.append([True, True, True])
    evs.append(text("K", m(logo=True, shift=True))); wants.append([True, False, False])
    evs.append(text(" ", m(logo=True))); wants.append([True, False, False])
    evs.append(text("€", m(ctrl=True, cmd=True, alt=True))); wants.append([True, False, False])
    evs.append(text("€", m(ctrl=True, alt=True))); wants.append([True, False, False])
    evs.append(text(" ", m(cmd=True))); wants.append([True, True, True])
    evs.append(text("a", m(ctrl=True))); wants.append([True, True, True])
    evs.append(KeyEvent(Key.Left(), m(alt=True))); wants.append([False, False, False])
    var ps = platforms()
    for i in range(len(evs)):
        for idx in range(3):
            assert_equal(evs[i].is_command_chord_on(ps[idx]), wants[i][idx])
        assert_equal(evs[i].is_command_chord(), evs[i].is_command_chord_on(KeyPlatform.current()))


def opt_eq(a: Optional[Int], b: Int) -> Bool:
    return Bool(a) and a.value() == b


def test_edit_command_recognizes_insert_off_macos_only() raises:
    var ps = platforms()
    var NONE = -1  # sentinel: expect None
    var v = 118
    var c = 99
    var evs = List[KeyEvent]()
    var wants = List[List[Int]]()
    evs.append(KeyEvent(Key.Insert(), m(shift=True))); wants.append([NONE, v, v])
    evs.append(KeyEvent(Key.Insert(), m(ctrl=True))); wants.append([NONE, c, c])
    if host_is_apple():
        evs.append(KeyEvent(Key.Insert(), m(ctrl=True, cmd=True))); wants.append([NONE, NONE, NONE])
    else:
        evs.append(KeyEvent(Key.Insert(), m(ctrl=True, cmd=True))); wants.append([NONE, c, c])
    evs.append(KeyEvent(Key.Insert(), m())); wants.append([NONE, NONE, NONE])
    evs.append(KeyEvent(Key.Insert(), m(shift=True, ctrl=True, cmd=True))); wants.append([NONE, NONE, NONE])
    evs.append(KeyEvent(Key.Insert(), m(shift=True, ctrl=True))); wants.append([NONE, NONE, NONE])
    evs.append(KeyEvent(Key.Insert(), m(shift=True, cmd=True))); wants.append([NONE, NONE, NONE])
    evs.append(KeyEvent(Key.Insert(), m(shift=True, alt=True))); wants.append([NONE, NONE, NONE])
    evs.append(KeyEvent(Key.Insert(), m(shift=True, logo=True))); wants.append([NONE, NONE, NONE])
    evs.append(KeyEvent(Key.Insert(), m(ctrl=True, alt=True))); wants.append([NONE, NONE, NONE])
    evs.append(KeyEvent(Key.Insert(), m(ctrl=True, logo=True))); wants.append([NONE, NONE, NONE])
    evs.append(KeyEvent(Key.Insert(), m(alt=True))); wants.append([NONE, NONE, NONE])
    evs.append(KeyEvent(Key.Insert(), m(logo=True))); wants.append([NONE, NONE, NONE])
    evs.append(KeyEvent(Key.Command(118), m())); wants.append([v, v, v])
    evs.append(KeyEvent(Key.Command(118), m(shift=True))); wants.append([NONE, NONE, NONE])
    evs.append(KeyEvent(Key.Command(122), m(shift=True))); wants.append([122, 122, 122])
    evs.append(KeyEvent(Key.Command(118), m(alt=True))); wants.append([NONE, NONE, NONE])
    for i in range(len(evs)):
        for idx in range(3):
            var got = evs[i].edit_command_on(ps[idx])
            if wants[i][idx] == NONE:
                assert_true(not got)
            else:
                assert_true(opt_eq(got, wants[i][idx]))
        var a = evs[i].edit_command()
        var b = evs[i].edit_command_on(KeyPlatform.current())
        assert_equal(Bool(a), Bool(b))


def test_edit_command_recognizes_delete_off_macos_only() raises:
    var ps = platforms()
    var NONE = -1  # sentinel: expect None
    var x = 120
    var evs = List[KeyEvent]()
    var wants = List[List[Int]]()
    evs.append(KeyEvent(Key.Delete(), m(shift=True))); wants.append([NONE, x, x])
    evs.append(KeyEvent(Key.Delete(), m())); wants.append([NONE, NONE, NONE])
    evs.append(KeyEvent(Key.Delete(), m(shift=True, ctrl=True, cmd=True))); wants.append([NONE, NONE, NONE])
    evs.append(KeyEvent(Key.Delete(), m(shift=True, ctrl=True))); wants.append([NONE, NONE, NONE])
    evs.append(KeyEvent(Key.Delete(), m(shift=True, cmd=True))); wants.append([NONE, NONE, NONE])
    evs.append(KeyEvent(Key.Delete(), m(shift=True, alt=True))); wants.append([NONE, NONE, NONE])
    evs.append(KeyEvent(Key.Delete(), m(shift=True, logo=True))); wants.append([NONE, NONE, NONE])
    evs.append(KeyEvent(Key.Delete(), m(ctrl=True))); wants.append([NONE, NONE, NONE])
    evs.append(KeyEvent(Key.Delete(), m(alt=True))); wants.append([NONE, NONE, NONE])
    evs.append(KeyEvent(Key.Delete(), m(logo=True))); wants.append([NONE, NONE, NONE])
    for i in range(len(evs)):
        for idx in range(3):
            var got = evs[i].edit_command_on(ps[idx])
            if wants[i][idx] == NONE:
                assert_true(not got)
            else:
                assert_true(opt_eq(got, wants[i][idx]))
        var a = evs[i].edit_command()
        var b = evs[i].edit_command_on(KeyPlatform.current())
        assert_equal(Bool(a), Bool(b))


def test_browser_platform_detection() raises:
    def S(s: String) -> Optional[String]:
        return Optional[String](s)
    var N = Optional[String]()
    var W = KeyPlatform.Windows
    var M = KeyPlatform.Mac
    var L = KeyPlatform.Linux
    assert_true(KeyPlatform.from_browser_platform(S("Windows"), S("Win32")) == W)
    assert_true(KeyPlatform.from_browser_platform(S("Windows"), N) == W)
    assert_true(KeyPlatform.from_browser_platform(S("windows"), S("Linux x86_64")) == W)
    assert_true(KeyPlatform.from_browser_platform(N, S("Win32")) == W)
    assert_true(KeyPlatform.from_browser_platform(N, S("Win64")) == W)
    assert_true(KeyPlatform.from_browser_platform(N, S("WinCE")) == W)
    assert_true(KeyPlatform.from_browser_platform(S(""), S("Win32")) == W)
    assert_true(KeyPlatform.from_browser_platform(S("   "), S("Win32")) == W)
    assert_true(KeyPlatform.from_browser_platform(S("Unknown"), S("Win32")) == W)
    assert_true(KeyPlatform.from_browser_platform(S("macOS"), S("MacIntel")) == M)
    assert_true(KeyPlatform.from_browser_platform(S("iOS"), N) == M)
    assert_true(KeyPlatform.from_browser_platform(N, S("MacIntel")) == M)
    assert_true(KeyPlatform.from_browser_platform(N, S("MacPPC")) == M)
    assert_true(KeyPlatform.from_browser_platform(N, S("Mac68K")) == M)
    assert_true(KeyPlatform.from_browser_platform(N, S("iPhone")) == M)
    assert_true(KeyPlatform.from_browser_platform(N, S("iPad")) == M)
    assert_true(KeyPlatform.from_browser_platform(N, S("iPod")) == M)
    assert_true(KeyPlatform.from_browser_platform(S(""), S("MacIntel")) == M)
    assert_true(KeyPlatform.from_browser_platform(S("Unknown"), S("iPhone")) == M)
    assert_true(KeyPlatform.from_browser_platform(S("Linux"), S("Linux x86_64")) == L)
    assert_true(KeyPlatform.from_browser_platform(S("Linux"), S("Win32")) == L)
    assert_true(KeyPlatform.from_browser_platform(S("Android"), S("Linux armv8l")) == L)
    assert_true(KeyPlatform.from_browser_platform(S("Chrome OS"), S("Linux x86_64")) == L)
    assert_true(KeyPlatform.from_browser_platform(N, S("Linux x86_64")) == L)
    assert_true(KeyPlatform.from_browser_platform(N, S("FreeBSD amd64")) == L)
    assert_true(KeyPlatform.from_browser_platform(N, S("Darwin")) == L)
    assert_true(KeyPlatform.from_browser_platform(N, S("日本語")) == L)
    assert_true(KeyPlatform.from_browser_platform(N, S("")) == L)
    assert_true(KeyPlatform.from_browser_platform(N, N) == L)


def test_mods_constants_and_combinators() raises:
    assert_true(Mods.NONE().is_empty())
    assert_true(Mods.NONE() == Mods())
    assert_true(not Mods.ALT().is_empty())
    assert_true(Mods.CMD().primary())
    var chord = Mods.CTRL().union(Mods.SHIFT())
    assert_true(chord == (Mods.CTRL() | Mods.SHIFT()))
    assert_true(chord.ctrl and chord.shift and not chord.alt and not chord.cmd and not chord.logo)
    var acc = Mods.ALT()
    acc |= Mods.LOGO()
    assert_true(acc == Mods(False, False, True, False, True))


def test_key_modifier_state_and_misc() raises:
    var s = KeyModifierState()
    assert_true(s.is_empty())
    s = s.with_caps_lock(True).with_hyper(True)
    assert_true(s.caps_lock() and s.hyper() and not s.num_lock())
    s = s.with_caps_lock(False)
    assert_true(not s.caps_lock() and s.hyper())
    assert_true(Modifier.ShiftLeft.side().value() == KeySide.Left)
    assert_true(Modifier.MetaRight.side().value() == KeySide.Right)
    assert_true(not Modifier.Fn.side())
    assert_true(KeyEvent(Key.Command(118), Mods()).is_command(86))
    assert_true(KeyEvent(Key.Text(" "), Mods.CMD()).is_command(32))
    assert_true(not KeyEvent(Key.Text(" "), Mods()).is_command(32))
    assert_true(opt_eq(KeyEvent(Key.Command(65), Mods.CTRL()).control_binding_on(KeyPlatform.Mac), 97))


@fieldwise_init
struct ZeroSpy(Movable, Zeroize):
    var val: Int

    def zeroize(mut self):
        self.val = 0


def test_zeroize_helpers() raises:
    var buf = List[UInt8]()
    for _ in range(25):
        buf.append(0xAA)
    zeroize_range(buf, 1, 24)
    assert_equal(len(buf), 25)
    assert_equal(Int(buf[0]), 0xAA)
    assert_equal(Int(buf[1]), 0)
    assert_equal(Int(buf[23]), 0)
    assert_equal(Int(buf[24]), 0xAA)
    zeroize_bytes(buf)
    assert_equal(len(buf), 0)
    var n = 9
    zeroize_scalar_int(n)
    assert_equal(n, 0)
    var u: UInt8 = 200
    zeroize_scalar_u8(u)
    assert_equal(Int(u), 0)
    var b = True
    zeroize_scalar_bool(b)
    assert_true(not b)
    var z = Zeroizing(ZeroSpy(7))
    assert_equal(z.__repr__(), "Zeroizing { .. }")
    z.zeroize()
    assert_equal(z.inner.val, 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
