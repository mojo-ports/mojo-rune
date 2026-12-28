# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-render-core/src/pipelines/vulkan_cache.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden-output driver for pipelines/vulkan_cache (mod, coordinator/handle, coordinator/state).

Usage: `pixi run mojo run --Werror --fp-mode contract=off -I crates crates/rune_render_core/golden/pipelines_vulkan_cache/golden.mojo`
Prints one `section.index.field=value` line per observed value, in the same order as the Rust driver
(golden/pipelines_vulkan_cache/golden.rs). Inputs come from the same 31-bit LCG (seed 12345), so the
two outputs compare byte for byte. Integers and strings only.
"""

from rune_render_core.pipelines.vulkan_cache.mod import (
    CacheKeyInput,
    EnvOverride,
    app_identity_from_exe_path,
    cache_file_path_in_dir,
    cache_filename,
    cache_filename_with_prefix,
    compute_cache_key,
    env_allows_cache,
    is_proprietary_nvidia,
    key_hex_prefix,
    nvidia_disk_cache_disabled,
    parse_env_override,
    resolve_linux_cache_dir,
    resolve_macos_cache_dir,
    resolve_windows_cache_dir,
    should_open_disk_cache,
    validate_cache_dir,
)
from rune_render_core.pipelines.vulkan_cache.coordinator.handle import (
    CacheHandleEffect,
    CacheHandleEvent,
    CacheHandleState,
    step_cache_handle,
)
from rune_render_core.pipelines.vulkan_cache.coordinator.state import (
    SavePhase,
    SaveState,
    SpawningWorker,
)

comptime _HEX = "0123456789abcdef"
comptime _NAME_ALPHA = "abcNVKmesa -_"
comptime _HEX_ALPHA = "0123456789abcdef"
comptime _DRV_ALPHA = "NVKmesa"
comptime _PATH_ALPHA = "abc/."
comptime _DIR_ALPHA = "/a.~ x"
comptime _APP_ALPHA = "/Apps.rune x"


def _next(mut st: Int) -> Int:
    st = (st * 1103515245 + 12345) % 2147483648
    return st


def _below(mut st: Int, n: Int) -> Int:
    return _next(st) % n


def _char(alpha: String, k: Int) -> String:
    return chr(Int(alpha.as_bytes()[k]))


def _word(mut st: Int, alpha: String, max_len: Int) -> String:
    var n = _below(st, max_len + 1)
    var s = String()
    for _ in range(n):
        var k = _below(st, len(alpha.as_bytes()))
        s += _char(alpha, k)
    return s


def _hex(bytes: List[UInt8]) -> String:
    var out = String()
    for i in range(len(bytes)):
        var v = Int(bytes[i])
        out += _char(_HEX, v >> 4)
        out += _char(_HEX, v & 15)
    return out


def _b(v: Bool) -> String:
    if v:
        return "true"
    return "false"


def _opt(v: Optional[String]) -> String:
    if v:
        return "Some:" + v.value()
    return "None"


def _opt_u64(v: Optional[UInt64]) -> String:
    if v:
        return "Some(" + String(v.value()) + ")"
    return "None"


def _env_tag(e: EnvOverride) -> String:
    if e == EnvOverride.ForceOn:
        return "ForceOn"
    if e == EnvOverride.ForceOff:
        return "ForceOff"
    return "Default"


def _key_section(mut st: Int):
    var name_alpha = _NAME_ALPHA
    for i in range(1000):
        var a = _next(st)
        var b = _below(st, 2)
        var vendor = UInt32(a * 2 + b)
        if _below(st, 3) == 0:
            vendor = UInt32(0x10DE)
        var device = UInt32(_next(st))
        var name = _word(st, name_alpha, 8)
        var driver: String
        if _below(st, 2) == 0:
            driver = _word(st, _DRV_ALPHA, 6)
        else:
            var drivers = ["NVIDIA", "mesa", "NVK", "Turnip", ""]
            driver = drivers[_below(st, 5)]
        var driver_info: String
        if _below(st, 2) == 0:
            driver_info = _word(st, _DRV_ALPHA, 6)
        else:
            var infos = ["nvk-535", "Mesa 24", "proprietary", ""]
            driver_info = infos[_below(st, 4)]
        var api_version = UInt32(_next(st))
        var driver_version = UInt32(_next(st))
        var uuid = SIMD[DType.uint8, 16](0)
        for j in range(16):
            uuid[j] = UInt8(_below(st, 256))
        var ptr_width = UInt8(4)
        if _below(st, 2) != 0:
            ptr_width = UInt8(8)
        var fp = _word(st, _HEX_ALPHA, 12)
        var app_kind = _below(st, 3)
        var app = Optional[String]()
        if app_kind != 0:
            app = Optional[String](_word(st, _PATH_ALPHA, 6))
        var input = CacheKeyInput(
            vendor, device, name, driver, driver_info, api_version, driver_version,
            uuid, ptr_width, fp, app,
        )
        var key = compute_cache_key(input)
        var p = "key." + String(i) + "."
        print(p + "hex=" + _hex(key))
        print(p + "filename=" + cache_filename(key))
        print(p + "prefix=" + key_hex_prefix(key))
        print(p + "uber_filename=" + cache_filename_with_prefix("vku-", key))
        print(p + "path=" + cache_file_path_in_dir("/cache", key))
        print(p + "nvidia=" + _b(is_proprietary_nvidia(vendor, driver, driver_info)))


def _dir_section(mut st: Int):
    for i in range(1000):
        var xdg = Optional[String]()
        if _below(st, 4) != 0:
            var abs_ = _below(st, 4) != 0
            var w = _word(st, _DIR_ALPHA, 6)
            if abs_:
                var wp = "/" + w
                w = wp^
            xdg = Optional[String](w)
        var home = Optional[String]()
        if _below(st, 4) != 0:
            var abs_ = _below(st, 4) != 0
            var w = _word(st, _DIR_ALPHA, 6)
            if abs_:
                var wp = "/" + w
                w = wp^
            home = Optional[String](w)
        var xs = String()
        if xdg:
            xs = xdg.value()
        var p = "dir." + String(i) + "."
        print(p + "linux=" + _opt(resolve_linux_cache_dir(xdg, home)))
        print(p + "macos=" + _opt(resolve_macos_cache_dir(home)))
        print(p + "valid=" + _opt(validate_cache_dir(xs)))
    var nul = "/a" + chr(0) + "b"
    print("dir.nul=" + _opt(validate_cache_dir(nul)))
    print("dir.trailing=" + _opt(resolve_linux_cache_dir(Optional[String]("/x/"), Optional[String]("/"))))
    print("dir.macos_root=" + _opt(resolve_macos_cache_dir(Optional[String]("/"))))
    print("dir.windows=" + _opt(resolve_windows_cache_dir(Optional[String]("/w/x"))))


def _env_section(mut st: Int):
    var env_vals = ["1", "TRUE", " on ", "yes", "0", "False", "off", "NO", "maybe", "", "  ON\t", "2", "y"]
    var nv_vals = ["0", "false", " FALSE ", "1", "", "00", "no"]
    for i in range(1000):
        var ev = Optional[String]()
        if _below(st, 5) != 0:
            ev = Optional[String](env_vals[_below(st, len(env_vals))])
        var p = "env." + String(i) + "."
        print(p + "parse=" + _env_tag(parse_env_override(ev)))
        print(p + "allows=" + _b(env_allows_cache(ev)))
        var nv = Optional[String]()
        if _below(st, 4) != 0:
            nv = Optional[String](nv_vals[_below(st, len(nv_vals))])
        print(p + "nvidia_disabled=" + _b(nvidia_disk_cache_disabled(nv)))


def _open_section(mut st: Int):
    var vendors = [UInt32(0x10DE), UInt32(0x8086), UInt32(0x1002)]
    var drivers = ["NVIDIA", "nvk", "mesa", "Turnip"]
    for i in range(1000):
        var e = EnvOverride.Default
        var k = _below(st, 3)
        if k == 1:
            e = EnvOverride.ForceOn
        elif k == 2:
            e = EnvOverride.ForceOff
        var api = _below(st, 2) == 0
        var linux = _below(st, 2) == 0
        var v = vendors[_below(st, 3)]
        var d = drivers[_below(st, 4)]
        var di = String("proprietary")
        if _below(st, 3) == 0:
            di = "Mesa"
        var nv = Optional[String]()
        if _below(st, 3) == 0:
            nv = Optional[String]("0")
        elif _below(st, 2) != 0:
            nv = Optional[String]("1")
        print("open." + String(i) + "=" + _b(should_open_disk_cache(e, api, linux, v, d, di, nv)))


def _app_section(mut st: Int):
    for i in range(500):
        var p = _word(st, _APP_ALPHA, 14)
        print("app." + String(i) + "=" + _opt(app_identity_from_exe_path(p)))


def _state_str(state: CacheHandleState[Int]) -> String:
    match state:
        case CacheHandleState[Int].Open(v):
            return "Open(" + String(v) + ")"
        case CacheHandleState[Int].Released():
            return "Released"


def _eff_str(eff: CacheHandleEffect[Int]) -> String:
    match eff:
        case CacheHandleEffect[Int].Use(h, d):
            var disc = String("None")
            if d:
                disc = "Some(" + String(d.value()) + ")"
            return "Use(" + String(h) + "," + disc + ")"
        case CacheHandleEffect[Int].Reopen():
            return "Reopen"
        case CacheHandleEffect[Int].RetryReopen(d):
            return "RetryReopen(" + String(d) + ")"
        case CacheHandleEffect[Int].DropOutsideLock(h):
            return "Drop(" + String(h) + ")"
        case CacheHandleEffect[Int].DeferReleaseUntilSaved():
            return "Defer"
        case CacheHandleEffect[Int].Noop():
            return "Noop"


def _handle_section(mut st: Int):
    for seq in range(300):
        var state = CacheHandleState[Int].Released()
        if _below(st, 2) == 0:
            state = CacheHandleState[Int].Open(_below(st, 1000))
        print("h." + String(seq) + ".init=" + _state_str(state))
        for step in range(6):
            var kind = _below(st, 4)
            var ev = CacheHandleEvent[Int].SaveDrained()
            if kind == 0:
                ev = CacheHandleEvent[Int].Acquire()
            elif kind == 1:
                var h = _below(st, 1000)
                var stale = _below(st, 3) == 0
                ev = CacheHandleEvent[Int].InstallReopened(h, stale)
            elif kind == 2:
                ev = CacheHandleEvent[Int].Release(_below(st, 2) == 0)
            var eff = step_cache_handle(state, ev^)
            print("h." + String(seq) + "." + String(step) + "=" + _eff_str(eff) + " state=" + _state_str(state))


def _save_section(mut st: Int):
    for i in range(300):
        var phase_kind = _below(st, 4)
        var rel = Optional[UInt64]()
        if _below(st, 2) == 0:
            rel = Optional[UInt64](UInt64(_below(st, 100)))
        var phase: SavePhase
        var ph: String
        if phase_kind == 0:
            phase = SavePhase.Idle(Optional[UInt64]())
            ph = "Idle(worker=false)"
        elif phase_kind == 1:
            var k = _below(st, 3)
            var w = SpawningWorker.Running
            if k == 1:
                w = SpawningWorker.FinishedOk
            elif k == 2:
                w = SpawningWorker.AbortedOrFailed
            phase = SavePhase.Spawning(rel, w)
            ph = "Spawning(" + _opt_u64(rel) + "," + _spawn_tag(w) + ")"
        elif phase_kind == 2:
            phase = SavePhase.Running(Optional[UInt64](), rel)
            ph = "Running(worker=false," + _opt_u64(rel) + ")"
        else:
            var sp = _below(st, 2) == 0
            phase = SavePhase.Shutdown(sp, Optional[UInt64]())
            ph = "Shutdown(" + _b(sp) + ",worker=false)"
        var last_hash = Optional[List[UInt8]]()
        if _below(st, 2) != 0:
            var h = List[UInt8]()
            for _ in range(32):
                h.append(UInt8(_below(st, 256)))
            last_hash = Optional[List[UInt8]](h^)
        var dirty = UInt64(_below(st, 1000))
        var flushed = UInt64(_below(st, 1000))
        var activity = UInt64(_below(st, 1000))
        var reopen = UInt64(_below(st, 1000))
        var borrows = _below(st, 5)
        var pinned = _below(st, 2) == 0
        var lh = String("None")
        if last_hash:
            lh = _hex(last_hash.value())
        var s = SaveState(dirty, flushed, activity, reopen, borrows, pinned, last_hash^, phase^)
        print(
            "save." + String(i) + "=" + ph + " dirty=" + String(s.dirty_gen)
            + " flushed=" + String(s.flushed_gen) + " activity=" + String(s.activity_gen)
            + " reopen=" + String(s.reopen_gen) + " borrows=" + String(s.active_borrows)
            + " pinned=" + _b(s.pinned_external) + " hash=" + lh
        )


def _spawn_tag(w: SpawningWorker) -> String:
    if w == SpawningWorker.FinishedOk:
        return "FinishedOk"
    if w == SpawningWorker.AbortedOrFailed:
        return "AbortedOrFailed"
    return "Running"


def main():
    var st = 12345
    _key_section(st)
    _dir_section(st)
    _env_section(st)
    _open_section(st)
    _app_section(st)
    _handle_section(st)
    _save_section(st)
