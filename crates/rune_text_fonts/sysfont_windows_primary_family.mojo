# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/windows_fast_path/direct.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def _windows_ascii_name_eq(left: String, right: String) -> Bool:
    var a = left.as_bytes()
    var b = right.as_bytes()
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        var aa = a[i]
        var bb = b[i]
        if aa >= UInt8(65) and aa <= UInt8(90):
            aa += UInt8(32)
        if bb >= UInt8(65) and bb <= UInt8(90):
            bb += UInt8(32)
        if aa != bb:
            return False
    return True


def windows_primary_files_for_family(name: String) -> Optional[List[String]]:
    """Return the direct primary-font file candidates for a known Windows family name."""
    var trimmed = String(name.strip())
    if _windows_ascii_name_eq(trimmed, "Microsoft YaHei") or _windows_ascii_name_eq(trimmed, "Microsoft YaHei UI") or trimmed == "微软雅黑":
        return Optional[List[String]](["msyh.ttc", "msyh.ttf"])
    if _windows_ascii_name_eq(trimmed, "Microsoft JhengHei") or _windows_ascii_name_eq(trimmed, "Microsoft JhengHei UI") or trimmed == "微軟正黑體":
        return Optional[List[String]](["msjh.ttc", "msjh.ttf"])
    if _windows_ascii_name_eq(trimmed, "Yu Gothic") or _windows_ascii_name_eq(trimmed, "Yu Gothic UI"):
        return Optional[List[String]](["YuGothR.ttc", "YuGothM.ttc", "meiryo.ttc"])
    if _windows_ascii_name_eq(trimmed, "Meiryo") or _windows_ascii_name_eq(trimmed, "Meiryo UI"):
        return Optional[List[String]](["meiryo.ttc"])
    if _windows_ascii_name_eq(trimmed, "Malgun Gothic"):
        return Optional[List[String]](["malgun.ttf"])
    if _windows_ascii_name_eq(trimmed, "Segoe UI"):
        return Optional[List[String]](["segoeui.ttf"])
    if _windows_ascii_name_eq(trimmed, "Nirmala UI"):
        return Optional[List[String]](["Nirmala.ttf", "Nirmala.ttc"])
    if _windows_ascii_name_eq(trimmed, "Leelawadee UI"):
        return Optional[List[String]](["LeelawUI.ttf"])
    if _windows_ascii_name_eq(trimmed, "Consolas"):
        return Optional[List[String]](["consola.ttf"])
    if _windows_ascii_name_eq(trimmed, "Cascadia Mono"):
        return Optional[List[String]](["CascadiaMono.ttf"])
    if _windows_ascii_name_eq(trimmed, "Cascadia Code"):
        return Optional[List[String]](["CascadiaCode.ttf"])
    return Optional[List[String]]()
