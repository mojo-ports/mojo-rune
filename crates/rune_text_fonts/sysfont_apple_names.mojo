# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/apple_names.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

@fieldwise_init
struct SystemFace(Copyable):
    """A recognized Apple system UI font alias and its sibling suffix."""

    var kind: UInt8
    var sibling: String


comptime SYSTEM_UI = UInt8(0)
comptime SYSTEM_UI_MONO = UInt8(1)
comptime SYSTEM_UI_SIBLING = UInt8(2)


def system_family(name: String) -> Optional[SystemFace]:
    if name == "System Font":
        return SystemFace(SYSTEM_UI, "")
    if name.startswith(".SF NS"):
        return _family_from_ui_rest(String(name[byte=6:]))
    if name.startswith(".SF UI"):
        return _family_from_ui_rest(String(name[byte=6:]))
    return None


def _family_from_ui_rest(rest: String) -> Optional[SystemFace]:
    if not rest:
        return SystemFace(SYSTEM_UI, "")
    if not rest.startswith(" "):
        return None
    var family = String(rest[byte=1:])
    if family == "Mono":
        return SystemFace(SYSTEM_UI_MONO, "Mono")
    if not family.strip():
        return None
    return SystemFace(SYSTEM_UI_SIBLING, family)


def system_face_suffix(face: SystemFace) -> Optional[String]:
    if face.kind == SYSTEM_UI:
        return None
    if face.kind == SYSTEM_UI_MONO:
        return String("Mono")
    return face.sibling.replace(" ", "")


def sibling_file(ui_stem: String, suffix: String) -> String:
    return ui_stem + suffix + ".ttf"


def is_hidden(name: String) -> Bool:
    return name.startswith(".")


def is_last_resort(family: String) -> Bool:
    var public_name = family.copy()
    while public_name.startswith("."):
        var stripped = String(public_name[byte=1:])
        public_name = stripped^
    return public_name == "LastResort"
