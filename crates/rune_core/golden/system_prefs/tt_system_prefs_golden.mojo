# Golden driver: prints the same lines as golden/system_prefs/main.rs (floats as bit patterns).
from std.memory import bitcast
from rune_core.color import Color
from rune_core.system_prefs import (
    SystemAccent, SystemScrollBars, ScrollBars, ShortcutsInhibitStatus,
    system_accent_new, system_accent_default, system_scroll_bars_default,
    sanitize_double_click_interval, DEFAULT_DOUBLE_CLICK_SECS, MIN_DOUBLE_CLICK_SECS,
    MAX_DOUBLE_CLICK_SECS, scroll_bars_default, shortcuts_inhibit_status_default,
)


@fieldwise_init
struct Rng(Copyable):
    var s: UInt64

    def next(mut self) -> UInt64:
        var x = self.s
        x ^= x << 13
        x ^= x >> 7
        x ^= x << 17
        self.s = x
        return x


def fl(x: UInt64) -> Float32:
    return Float32(Int(x % 2001) - 1000) / 500.0


def sec(x: UInt64) -> Float64:
    var m = x % 16
    if m == 0:
        return bitcast[DType.float64](UInt64(0x7FF8000000000000))
    if m == 1:
        return bitcast[DType.float64](UInt64(0x7FF0000000000000))
    if m == 2:
        return bitcast[DType.float64](UInt64(0xFFF0000000000000))
    if m == 3:
        return 0.0
    if m == 4:
        return -1.0
    if m == 5:
        return 0.05
    if m == 6:
        return 5.0
    if m == 7:
        return 5.0000001
    if m == 8:
        return 0.049999
    return Float64(Int((x >> 8) % 60001)) / 10000.0


def col(mut r: Rng) -> Color:
    var rr = fl(r.next())
    var gg = fl(r.next())
    var bb = fl(r.next())
    var aa = fl(r.next())
    return Color(rr, gg, bb, aa)


def bits(c: Color) -> String:
    return (
        String(c.r.to_bits()) + " " + String(c.g.to_bits()) + " " + String(c.b.to_bits()) + " "
        + String(c.a.to_bits())
    )


def sbi(s: ScrollBars) -> Int:
    if s == ScrollBars.Automatic:
        return 0
    if s == ScrollBars.WhenScrolling:
        return 1
    return 2


def b(v: Bool) -> Int:
    return 1 if v else 0


def main() raises:
    var d = system_accent_default()
    print(
        "default " + bits(d.accent(False)) + " | " + bits(d.accent(True)) + " | " + bits(d.focus(False))
        + " | " + bits(d.focus(True)) + " | " + bits(d.selection(False)) + " | " + bits(d.selection(True))
    )
    print(
        "consts " + String(DEFAULT_DOUBLE_CLICK_SECS.to_bits()) + " " + String(MIN_DOUBLE_CLICK_SECS.to_bits())
        + " " + String(MAX_DOUBLE_CLICK_SECS.to_bits())
    )
    var sd = system_scroll_bars_default()
    print(
        "sb_default " + String(sbi(sd.bars)) + " " + String(b(sd.scroller_overlay)) + " "
        + String(b(sd.jump_to_click)) + " " + String(b(sd.is_overlay()))
    )
    print("scroll_default " + String(sbi(scroll_bars_default())))
    print("ss_default " + String(shortcuts_inhibit_status_default().index()))

    var r = Rng(UInt64(0x9E3779B97F4A7C15))
    for i in range(1200):
        var light = col(r)
        var dark = col(r)
        var acc = system_accent_new(light, dark)
        print(
            "acc " + String(i) + " " + bits(acc.accent(False)) + " | " + bits(acc.accent(True)) + " | "
            + bits(acc.focus(False)) + " | " + bits(acc.focus(True)) + " | " + bits(acc.selection(False))
            + " | " + bits(acc.selection(True))
        )

        var fl2 = col(r)
        var fd2 = col(r)
        var wf = acc.with_focus(fl2, fd2)
        print(
            "wf " + String(i) + " " + bits(wf.focus(False)) + " | " + bits(wf.focus(True)) + " | "
            + bits(wf.selection(False)) + " | " + bits(wf.accent(True)) + " | " + bits(wf.selection(True))
        )
        var sl = col(r)
        var sdk = col(r)
        var ws = acc.with_selection(sl, sdk)
        print(
            "ws " + String(i) + " " + bits(ws.selection(False)) + " | " + bits(ws.selection(True)) + " | "
            + bits(ws.focus(False)) + " | " + bits(ws.accent(False)) + " | " + bits(ws.focus(True))
        )

        var raw = sec(r.next())
        print(
            "dc " + String(i) + " " + String(raw.to_bits()) + " "
            + String(sanitize_double_click_interval(raw).to_bits())
        )

        var pick = r.next() % 3
        var bars = ScrollBars.Automatic
        if pick == 1:
            bars = ScrollBars.WhenScrolling
        elif pick == 2:
            bars = ScrollBars.Always
        var ovl = r.next() % 2 == 0
        var jump = r.next() % 2 == 0
        var sbv = SystemScrollBars(bars, ovl, jump)
        var choice = r.next() % 4
        var over = Optional[ScrollBars]()
        if choice == 1:
            over = Optional[ScrollBars](ScrollBars.Automatic)
        elif choice == 2:
            over = Optional[ScrollBars](ScrollBars.WhenScrolling)
        elif choice == 3:
            over = Optional[ScrollBars](ScrollBars.Always)
        var ov = sbv.with_override(over)
        print(
            "sb " + String(i) + " " + String(sbi(bars)) + " " + String(b(ovl)) + " " + String(b(jump)) + " "
            + String(b(sbv.is_overlay())) + " " + String(choice) + " | " + String(sbi(ov.bars)) + " "
            + String(b(ov.is_overlay())) + " | " + String(b(bars.is_overlay(True))) + " "
            + String(b(bars.is_overlay(False))) + " | " + String(b(ov.jump_to_click))
        )

        var pick2 = r.next() % 4
        var st = ShortcutsInhibitStatus.Inactive
        if pick2 == 1:
            st = ShortcutsInhibitStatus.Active
        elif pick2 == 2:
            st = ShortcutsInhibitStatus.PermissionRequired
        elif pick2 == 3:
            st = ShortcutsInhibitStatus.Unsupported
        print("ss " + String(i) + " " + String(st.index()))
