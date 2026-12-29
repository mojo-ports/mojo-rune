# Golden driver: prints the same lines as golden/lib/main.rs (cfg gates over 1152 cases) and the
# host platform row. Cases: all 128 combinations of 7 facts, then 1024 from the same seeded LCG.
from std.sys import CompilationTarget
from rune_wayland.lib import WAYLAND_ENABLED, desktop_unix, core_enabled, ext_enabled


def bit_str(c: List[Bool]) -> String:
    var s = String()
    for i in range(len(c)):
        s += "1" if c[i] else "0"
    return s


def main() raises:
    var host_desk = desktop_unix(
        CompilationTarget.is_macos() or CompilationTarget.is_linux(),
        CompilationTarget.is_macos(),
        # Android is not separable here (no is_android predicate in Mojo 1.3); the host is
        # macOS or Linux in this repo's checks, where it is false.
        False,
        False,
        False,
    )
    print("host_desktop", "true" if host_desk else "false")
    var cases = List[List[Bool]]()
    for m in range(128):
        var c = List[Bool]()
        for k in range(7):
            c.append(((m >> k) & 1) == 1)
        cases.append(c^)
    var state = 2024
    for _ in range(1024):
        state = (state * 1103515245 + 12345) & 0x7FFF_FFFF
        var c = List[Bool]()
        for k in range(7):
            c.append(((state >> (16 + k)) & 1) == 1)
        cases.append(c^)
    for i in range(len(cases)):
        var c = cases[i].copy()
        var desk = desktop_unix(c[0], c[1], c[2], c[3], c[4])
        var core_on = core_enabled(desk, c[6], c[5])
        var ext_on = ext_enabled(desk, c[6])
        var nostd = not core_on and not ext_on
        print(
            i, bit_str(c), 1 if core_on else 0, 1 if ext_on else 0, 1 if nostd else 0
        )
    print("host_enabled", "true" if WAYLAND_ENABLED else "false")
