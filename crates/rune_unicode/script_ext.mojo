# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-unicode/src/script_ext.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""UAX #24 `Script_Extensions` lookup."""
from rune_unicode.script import Script
from rune_unicode.tables import SCRIPT_EXT_META, SCRIPT_EXT_OFF, SCRIPT_EXT_POOL, N_SCRIPT_EXT_META
from rune_unicode.tabread import rd, partition_point_le
from rune_unicode.lookup import lookup


def _find_extension(cp: UInt32, mut off: Int, mut count: Int) -> Bool:
    """Locates the explicit extension slice (`SCRIPT_EXT_POOL[off..off + count]`) for `cp`."""
    var meta_t = SCRIPT_EXT_META.as_bytes()
    var pos = partition_point_le(meta_t, N_SCRIPT_EXT_META, 4, UInt64(cp), 0x001F_FFFF)
    if pos == 0:
        return False
    var idx = pos - 1
    var meta = rd(meta_t, idx, 4)
    var lo = meta & 0x001F_FFFF
    var len_m1 = (meta >> 21) & 0x3F
    if UInt64(cp) > lo + len_m1:
        return False
    off = Int(rd(SCRIPT_EXT_OFF.as_bytes(), idx, 2))
    count = Int((meta >> 27) & 0x1F)
    return True


def script_extensions(cp: UInt32) -> List[Script]:
    """The sorted UAX #24 `Script_Extensions` set for `cp` (`[script(cp)]` without an override)."""
    var off = 0
    var count = 0
    var out = List[Script]()
    if _find_extension(cp, off, count):
        var pool = SCRIPT_EXT_POOL.as_bytes()
        for i in range(count):
            out.append(Script.from_u8(UInt8(rd(pool, off + i, 1))))
        return out^
    out.append(lookup(cp).script())
    return out^


def has_script_extension(cp: UInt32, target: Script) -> Bool:
    var off = 0
    var count = 0
    if _find_extension(cp, off, count):
        var pool = SCRIPT_EXT_POOL.as_bytes()
        for i in range(count):
            if Script.from_u8(UInt8(rd(pool, off + i, 1))) == target:
                return True
        return False
    return lookup(cp).script() == target
