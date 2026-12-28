# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-xkb/src/keysyms.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""X11/XKB keysym constants and the `Keysym` newtype with its classification and Unicode helpers.

Deviations from Rust:
- Rust `Keysym(RawKeysym)` is a struct over `UInt32`; `Debug` formatting is `Keysym(0x....)`.
- `key_char` returns `Optional[UInt32]` (the scalar value) instead of `Option<char>`; `from_char`
  takes a `UInt32` code point (Mojo has no separate char type in this port).
- Range `matches!` tests are written as explicit comparisons.
- Constants are `comptime` values (the Rust `pub const` names are kept).
"""

from std.collections import Optional
from rune_xkb.keysym_utf import keysym_to_ucs, ucs_to_legacy_keysym

comptime RawKeysym = UInt32


struct Keysym(Copyable, ImplicitlyCopyable, Equatable):
    """Typed wrapper around an X11/XKB keysym (`xkb_keysym_t`)."""

    var raw_value: UInt32

    def __init__(out self, raw: UInt32):
        self.raw_value = raw

    @staticmethod
    def no_symbol() -> Keysym:
        return Keysym(NoSymbol)

    def raw(self) -> UInt32:
        return self.raw_value

    def __eq__(self, other: Keysym) -> Bool:
        return self.raw_value == other.raw_value

    def is_keypad_key(self) -> Bool:
        return KP_Space <= self.raw_value and self.raw_value <= KP_Equal

    def is_private_keypad_key(self) -> Bool:
        return 0x1100_0000 <= self.raw_value and self.raw_value <= 0x1100_FFFF

    def is_cursor_key(self) -> Bool:
        return Home <= self.raw_value and self.raw_value <= Select

    def is_pf_key(self) -> Bool:
        return KP_F1 <= self.raw_value and self.raw_value <= KP_F4

    def is_function_key(self) -> Bool:
        return F1 <= self.raw_value and self.raw_value <= F35

    def is_misc_function_key(self) -> Bool:
        return Select <= self.raw_value and self.raw_value <= Break

    def is_modifier_key(self) -> Bool:
        var k = self.raw_value
        return (
            (Shift_L <= k and k <= Hyper_R)
            or (ISO_Lock <= k and k <= ISO_Level5_Lock)
            or k == Mode_switch
            or k == Num_Lock
        )

    def key_char(self) -> Optional[UInt32]:
        """Unicode scalar value for this keysym (`xkb_keysym_to_utf32`), or None."""
        var k = self.raw_value
        # Latin-1 characters map 1:1.
        if (0x0020 <= k and k <= 0x007E) or (0x00A0 <= k and k <= 0x00FF):
            return Optional[UInt32](k)
        if k == KP_Space:
            return Optional[UInt32](UInt32(0x20))
        if (BackSpace <= k and k <= Clear) or (KP_Multiply <= k and k <= KP_9) or k == Return \
            or k == Escape or k == Delete or k == KP_Tab or k == KP_Enter or k == KP_Equal:
            return Optional[UInt32](k & 0x7F)
        if 0x0100_0000 <= k and k <= 0x0110_FFFF:
            var cp = k - 0x0100_0000
            if cp >= 0xD800 and cp <= 0xDFFF:
                return None
            return Optional[UInt32](cp)
        return keysym_to_ucs(k)

    @staticmethod
    def from_char(ucs: UInt32) -> Keysym:
        """Converts a Unicode scalar value to a keysym (`xkb_utf32_to_keysym`)."""
        if (0x0020 <= ucs and ucs <= 0x007E) or (0x00A0 <= ucs and ucs <= 0x00FF):
            return Keysym(ucs)
        if (0x08 <= ucs and ucs <= 0x0B) or ucs == 0x0D or ucs == 0x1B:
            return Keysym(ucs | 0xFF00)
        if ucs == 0x7F:
            return Keysym(Delete)
        if (0xFDD0 <= ucs and ucs <= 0xFDEF) or (ucs & 0xFFFE) == 0xFFFE:
            return Keysym(NoSymbol)
        var legacy = ucs_to_legacy_keysym(ucs)
        if legacy:
            return Keysym(legacy.value())
        return Keysym(ucs | 0x0100_0000)


# Keysym constants (values from keysyms.rs, sorted by value upstream).
comptime NoSymbol: UInt32 = 0x0000
comptime space: UInt32 = 0x0020
comptime _3270_EraseEOF: UInt32 = 0xfd06
comptime _3270_Attn: UInt32 = 0xfd0e
comptime _3270_Play: UInt32 = 0xfd16
comptime _3270_ExSelect: UInt32 = 0xfd1b
comptime _3270_CursorSelect: UInt32 = 0xfd1c
comptime _3270_PrintScreen: UInt32 = 0xfd1d
comptime _3270_Enter: UInt32 = 0xfd1e
comptime ISO_Lock: UInt32 = 0xfe01
comptime ISO_Level3_Shift: UInt32 = 0xfe03
comptime ISO_Level3_Latch: UInt32 = 0xfe04
comptime ISO_Level3_Lock: UInt32 = 0xfe05
comptime ISO_Next_Group: UInt32 = 0xfe08
comptime ISO_Prev_Group: UInt32 = 0xfe0a
comptime ISO_First_Group: UInt32 = 0xfe0c
comptime ISO_Last_Group: UInt32 = 0xfe0e
comptime ISO_Level5_Lock: UInt32 = 0xfe13
comptime ISO_Left_Tab: UInt32 = 0xfe20
comptime ISO_Enter: UInt32 = 0xfe34
comptime dead_acute: UInt32 = 0xfe51
comptime dead_cedilla: UInt32 = 0xfe5b
comptime BackSpace: UInt32 = 0xff08
comptime Tab: UInt32 = 0xff09
comptime Clear: UInt32 = 0xff0b
comptime Return: UInt32 = 0xff0d
comptime Pause: UInt32 = 0xff13
comptime Scroll_Lock: UInt32 = 0xff14
comptime Sys_Req: UInt32 = 0xff15
comptime Escape: UInt32 = 0xff1b
comptime Multi_key: UInt32 = 0xff20
comptime Kanji: UInt32 = 0xff21
comptime Muhenkan: UInt32 = 0xff22
comptime Henkan_Mode: UInt32 = 0xff23
comptime Romaji: UInt32 = 0xff24
comptime Hiragana: UInt32 = 0xff25
comptime Hiragana_Katakana: UInt32 = 0xff27
comptime Zenkaku: UInt32 = 0xff28
comptime Hankaku: UInt32 = 0xff29
comptime Zenkaku_Hankaku: UInt32 = 0xff2a
comptime Kana_Lock: UInt32 = 0xff2d
comptime Kana_Shift: UInt32 = 0xff2e
comptime Eisu_Shift: UInt32 = 0xff2f
comptime Eisu_toggle: UInt32 = 0xff30
comptime Codeinput: UInt32 = 0xff37
comptime SingleCandidate: UInt32 = 0xff3c
comptime MultipleCandidate: UInt32 = 0xff3d
comptime PreviousCandidate: UInt32 = 0xff3e
comptime Home: UInt32 = 0xff50
comptime Left: UInt32 = 0xff51
comptime Up: UInt32 = 0xff52
comptime Right: UInt32 = 0xff53
comptime Down: UInt32 = 0xff54
comptime Page_Up: UInt32 = 0xff55
comptime Page_Down: UInt32 = 0xff56
comptime End: UInt32 = 0xff57
comptime Select: UInt32 = 0xff60
comptime Print: UInt32 = 0xff61
comptime Execute: UInt32 = 0xff62
comptime Insert: UInt32 = 0xff63
comptime Undo: UInt32 = 0xff65
comptime Redo: UInt32 = 0xff66
comptime Menu: UInt32 = 0xff67
comptime Find: UInt32 = 0xff68
comptime Cancel: UInt32 = 0xff69
comptime Help: UInt32 = 0xff6a
comptime Break: UInt32 = 0xff6b
comptime Mode_switch: UInt32 = 0xff7e
comptime Num_Lock: UInt32 = 0xff7f
comptime KP_Space: UInt32 = 0xff80
comptime KP_Tab: UInt32 = 0xff89
comptime KP_Enter: UInt32 = 0xff8d
comptime KP_F1: UInt32 = 0xff91
comptime KP_F2: UInt32 = 0xff92
comptime KP_F3: UInt32 = 0xff93
comptime KP_F4: UInt32 = 0xff94
comptime KP_Home: UInt32 = 0xff95
comptime KP_Left: UInt32 = 0xff96
comptime KP_Up: UInt32 = 0xff97
comptime KP_Right: UInt32 = 0xff98
comptime KP_Down: UInt32 = 0xff99
comptime KP_Page_Up: UInt32 = 0xff9a
comptime KP_Page_Down: UInt32 = 0xff9b
comptime KP_End: UInt32 = 0xff9c
comptime KP_Begin: UInt32 = 0xff9d
comptime KP_Insert: UInt32 = 0xff9e
comptime KP_Delete: UInt32 = 0xff9f
comptime KP_Multiply: UInt32 = 0xffaa
comptime KP_Add: UInt32 = 0xffab
comptime KP_Separator: UInt32 = 0xffac
comptime KP_Subtract: UInt32 = 0xffad
comptime KP_Decimal: UInt32 = 0xffae
comptime KP_Divide: UInt32 = 0xffaf
comptime KP_0: UInt32 = 0xffb0
comptime KP_1: UInt32 = 0xffb1
comptime KP_2: UInt32 = 0xffb2
comptime KP_3: UInt32 = 0xffb3
comptime KP_4: UInt32 = 0xffb4
comptime KP_5: UInt32 = 0xffb5
comptime KP_6: UInt32 = 0xffb6
comptime KP_7: UInt32 = 0xffb7
comptime KP_8: UInt32 = 0xffb8
comptime KP_9: UInt32 = 0xffb9
comptime KP_Equal: UInt32 = 0xffbd
comptime F1: UInt32 = 0xffbe
comptime F2: UInt32 = 0xffbf
comptime F3: UInt32 = 0xffc0
comptime F4: UInt32 = 0xffc1
comptime F5: UInt32 = 0xffc2
comptime F6: UInt32 = 0xffc3
comptime F7: UInt32 = 0xffc4
comptime F8: UInt32 = 0xffc5
comptime F9: UInt32 = 0xffc6
comptime F10: UInt32 = 0xffc7
comptime F11: UInt32 = 0xffc8
comptime F12: UInt32 = 0xffc9
comptime F13: UInt32 = 0xffca
comptime F14: UInt32 = 0xffcb
comptime F15: UInt32 = 0xffcc
comptime F16: UInt32 = 0xffcd
comptime F17: UInt32 = 0xffce
comptime F18: UInt32 = 0xffcf
comptime F19: UInt32 = 0xffd0
comptime F20: UInt32 = 0xffd1
comptime F21: UInt32 = 0xffd2
comptime F22: UInt32 = 0xffd3
comptime F23: UInt32 = 0xffd4
comptime F24: UInt32 = 0xffd5
comptime F25: UInt32 = 0xffd6
comptime F26: UInt32 = 0xffd7
comptime F27: UInt32 = 0xffd8
comptime F28: UInt32 = 0xffd9
comptime F29: UInt32 = 0xffda
comptime F30: UInt32 = 0xffdb
comptime F31: UInt32 = 0xffdc
comptime F32: UInt32 = 0xffdd
comptime F33: UInt32 = 0xffde
comptime F34: UInt32 = 0xffdf
comptime F35: UInt32 = 0xffe0
comptime Shift_L: UInt32 = 0xffe1
comptime Shift_R: UInt32 = 0xffe2
comptime Control_L: UInt32 = 0xffe3
comptime Control_R: UInt32 = 0xffe4
comptime Caps_Lock: UInt32 = 0xffe5
comptime Meta_L: UInt32 = 0xffe7
comptime Meta_R: UInt32 = 0xffe8
comptime Alt_L: UInt32 = 0xffe9
comptime Alt_R: UInt32 = 0xffea
comptime Super_L: UInt32 = 0xffeb
comptime Super_R: UInt32 = 0xffec
comptime Hyper_L: UInt32 = 0xffed
comptime Hyper_R: UInt32 = 0xffee
comptime Delete: UInt32 = 0xffff
comptime VoidSymbol: UInt32 = 0x00ffffff
comptime SUN_Copy: UInt32 = 0x1005ff72
comptime SUN_Open: UInt32 = 0x1005ff73
comptime SUN_Paste: UInt32 = 0x1005ff74
comptime SUN_Cut: UInt32 = 0x1005ff75
comptime SUN_AudioLowerVolume: UInt32 = 0x1005ff77
comptime SUN_AudioMute: UInt32 = 0x1005ff78
comptime SUN_AudioRaiseVolume: UInt32 = 0x1005ff79
comptime SUN_VideoLowerBrightness: UInt32 = 0x1005ff7b
comptime SUN_VideoRaiseBrightness: UInt32 = 0x1005ff7c
comptime XF86_Next_VMode: UInt32 = 0x1008fe22
comptime XF86_MonBrightnessUp: UInt32 = 0x1008ff02
comptime XF86_MonBrightnessDown: UInt32 = 0x1008ff03
comptime XF86_Standby: UInt32 = 0x1008ff10
comptime XF86_AudioLowerVolume: UInt32 = 0x1008ff11
comptime XF86_AudioMute: UInt32 = 0x1008ff12
comptime XF86_AudioRaiseVolume: UInt32 = 0x1008ff13
comptime XF86_AudioPlay: UInt32 = 0x1008ff14
comptime XF86_AudioStop: UInt32 = 0x1008ff15
comptime XF86_AudioPrev: UInt32 = 0x1008ff16
comptime XF86_AudioNext: UInt32 = 0x1008ff17
comptime XF86_HomePage: UInt32 = 0x1008ff18
comptime XF86_Mail: UInt32 = 0x1008ff19
comptime XF86_Search: UInt32 = 0x1008ff1b
comptime XF86_AudioRecord: UInt32 = 0x1008ff1c
comptime XF86_Calculator: UInt32 = 0x1008ff1d
comptime XF86_Calendar: UInt32 = 0x1008ff20
comptime XF86_PowerDown: UInt32 = 0x1008ff21
comptime XF86_Back: UInt32 = 0x1008ff26
comptime XF86_Forward: UInt32 = 0x1008ff27
comptime XF86_Refresh: UInt32 = 0x1008ff29
comptime XF86_PowerOff: UInt32 = 0x1008ff2a
comptime XF86_WakeUp: UInt32 = 0x1008ff2b
comptime XF86_Eject: UInt32 = 0x1008ff2c
comptime XF86_ScreenSaver: UInt32 = 0x1008ff2d
comptime XF86_WWW: UInt32 = 0x1008ff2e
comptime XF86_Sleep: UInt32 = 0x1008ff2f
comptime XF86_Favorites: UInt32 = 0x1008ff30
comptime XF86_AudioPause: UInt32 = 0x1008ff31
comptime XF86_MyComputer: UInt32 = 0x1008ff33
comptime XF86_AudioRewind: UInt32 = 0x1008ff3e
comptime XF86_Calculater: UInt32 = 0x1008ff54
comptime XF86_Close: UInt32 = 0x1008ff56
comptime XF86_Copy: UInt32 = 0x1008ff57
comptime XF86_Cut: UInt32 = 0x1008ff58
comptime XF86_Excel: UInt32 = 0x1008ff5c
comptime XF86_LogOff: UInt32 = 0x1008ff61
comptime XF86_MySites: UInt32 = 0x1008ff67
comptime XF86_New: UInt32 = 0x1008ff68
comptime XF86_Open: UInt32 = 0x1008ff6b
comptime XF86_Paste: UInt32 = 0x1008ff6d
comptime XF86_Phone: UInt32 = 0x1008ff6e
comptime XF86_Reply: UInt32 = 0x1008ff72
comptime XF86_Reload: UInt32 = 0x1008ff73
comptime XF86_Save: UInt32 = 0x1008ff77
comptime XF86_Send: UInt32 = 0x1008ff7b
comptime XF86_Spell: UInt32 = 0x1008ff7c
comptime XF86_SplitScreen: UInt32 = 0x1008ff7d
comptime XF86_Video: UInt32 = 0x1008ff87
comptime XF86_Word: UInt32 = 0x1008ff89
comptime XF86_ZoomIn: UInt32 = 0x1008ff8b
comptime XF86_ZoomOut: UInt32 = 0x1008ff8c
comptime XF86_WebCam: UInt32 = 0x1008ff8f
comptime XF86_MailForward: UInt32 = 0x1008ff90
comptime XF86_Music: UInt32 = 0x1008ff92
comptime XF86_AudioForward: UInt32 = 0x1008ff97
comptime XF86_AudioRandomPlay: UInt32 = 0x1008ff99
comptime XF86_Subtitle: UInt32 = 0x1008ff9a
comptime XF86_AudioCycleTrack: UInt32 = 0x1008ff9b
comptime XF86_Suspend: UInt32 = 0x1008ffa7
comptime XF86_Hibernate: UInt32 = 0x1008ffa8
