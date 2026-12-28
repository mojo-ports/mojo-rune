# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-xkb/src/types.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""C ABI scalar typedefs, sentinels, rule-name struct, flag and enum values, and the
`XkbStateComponent` bit set for libxkbcommon.

Deviations from Rust:
- Opaque handles (`xkb_context`, `xkb_keymap`, `xkb_state`) are raw addresses (`Int`, 0 = null);
  no drop-time unref (see rune_unix/fd.mojo: callers call the explicit unref).
- C enums are `comptime` Int32 values (the value is what crosses the C ABI).
- Rust `xkb_keymap_key_iter_t` (a C callback type) is not ported.
- Rust `xkb_rule_names` pointers are `Int` addresses (0 = NULL); `XkbRuleNames()` is all-null.
- `XkbStateComponent` is a `UInt32` bit set with `|`, `&`, `^`, `|=`, `&=`, `^=`, `==`.
"""

comptime XKB_MOD_NAME_SHIFT = "Shift"
comptime XKB_MOD_NAME_CAPS = "Lock"
comptime XKB_MOD_NAME_CTRL = "Control"
comptime XKB_MOD_NAME_ALT = "Mod1"
comptime XKB_MOD_NAME_NUM = "Mod2"
comptime XKB_MOD_NAME_LOGO = "Mod4"

comptime XKB_LED_NAME_CAPS = "Caps Lock"
comptime XKB_LED_NAME_NUM = "Num Lock"
comptime XKB_LED_NAME_SCROLL = "Scroll Lock"

comptime UInt32Max: UInt32 = 0xFFFF_FFFF

comptime xkb_keycode_t = UInt32
comptime xkb_keysym_t = UInt32
comptime xkb_layout_index_t = UInt32
comptime xkb_layout_mask_t = UInt32
comptime xkb_level_index_t = UInt32
comptime xkb_mod_index_t = UInt32
comptime xkb_mod_mask_t = UInt32
comptime xkb_led_index_t = UInt32
comptime xkb_led_mask_t = UInt32

comptime XKB_KEYCODE_INVALID: UInt32 = 0xFFFF_FFFF
comptime XKB_LAYOUT_INVALID: UInt32 = 0xFFFF_FFFF
comptime XKB_LEVEL_INVALID: UInt32 = 0xFFFF_FFFF
comptime XKB_MOD_INVALID: UInt32 = 0xFFFF_FFFF
comptime XKB_LED_INVALID: UInt32 = 0xFFFF_FFFF
comptime XKB_KEYCODE_MAX: UInt32 = 0xFFFF_FFFE

comptime XKB_KEYSYM_NO_FLAGS: Int32 = 0
comptime XKB_KEYSYM_CASE_INSENSITIVE: Int32 = 1

comptime XKB_CONTEXT_NO_FLAGS: Int32 = 0
comptime XKB_CONTEXT_NO_DEFAULT_INCLUDES: Int32 = 1
comptime XKB_CONTEXT_NO_ENVIRONMENT_NAMES: Int32 = 2

comptime XKB_LOG_LEVEL_CRITICAL: Int32 = 10
comptime XKB_LOG_LEVEL_ERROR: Int32 = 20
comptime XKB_LOG_LEVEL_WARNING: Int32 = 30
comptime XKB_LOG_LEVEL_INFO: Int32 = 40
comptime XKB_LOG_LEVEL_DEBUG: Int32 = 50

comptime XKB_KEYMAP_COMPILE_NO_FLAGS: Int32 = 0

comptime XKB_KEYMAP_USE_ORIGINAL_FORMAT: Int32 = 0
comptime XKB_KEYMAP_FORMAT_TEXT_V1: Int32 = 1

comptime XKB_KEY_UP: Int32 = 0
comptime XKB_KEY_DOWN: Int32 = 1


struct XkbRuleNames(Copyable, ImplicitlyCopyable):
    """`xkb_rule_names`: five C string pointers (0 = NULL). Default is all NULL."""

    var rules: Int
    var model: Int
    var layout: Int
    var variant: Int
    var options: Int

    def __init__(out self):
        self.rules = 0
        self.model = 0
        self.layout = 0
        self.variant = 0
        self.options = 0


struct XkbStateComponent(Copyable, ImplicitlyCopyable, Equatable):
    """`xkb_state_component` bit set (`#[repr(transparent)] u32` in Rust)."""

    var bits_value: UInt32

    def __init__(out self, bits: UInt32):
        self.bits_value = bits

    @staticmethod
    def empty() -> XkbStateComponent:
        return XkbStateComponent(0)

    @staticmethod
    def all() -> XkbStateComponent:
        return XkbStateComponent(0x1FF)

    @staticmethod
    def from_bits_truncate(bits: UInt32) -> XkbStateComponent:
        return XkbStateComponent(bits & 0x1FF)

    @staticmethod
    def from_bits_retain(bits: UInt32) -> XkbStateComponent:
        return XkbStateComponent(bits)

    def bits(self) -> UInt32:
        return self.bits_value

    def is_empty(self) -> Bool:
        return self.bits_value == 0

    def contains(self, other: XkbStateComponent) -> Bool:
        return (self.bits_value & other.bits_value) == other.bits_value

    def intersects(self, other: XkbStateComponent) -> Bool:
        return (self.bits_value & other.bits_value) != 0

    def union_with(self, other: XkbStateComponent) -> XkbStateComponent:
        return XkbStateComponent(self.bits_value | other.bits_value)

    def intersection(self, other: XkbStateComponent) -> XkbStateComponent:
        return XkbStateComponent(self.bits_value & other.bits_value)

    def __eq__(self, other: XkbStateComponent) -> Bool:
        return self.bits_value == other.bits_value

    def __or__(self, other: XkbStateComponent) -> XkbStateComponent:
        return XkbStateComponent(self.bits_value | other.bits_value)

    def __and__(self, other: XkbStateComponent) -> XkbStateComponent:
        return XkbStateComponent(self.bits_value & other.bits_value)

    def __xor__(self, other: XkbStateComponent) -> XkbStateComponent:
        return XkbStateComponent(self.bits_value ^ other.bits_value)

    def __ior__(mut self, other: XkbStateComponent):
        self.bits_value |= other.bits_value

    def __iand__(mut self, other: XkbStateComponent):
        self.bits_value &= other.bits_value

    def __ixor__(mut self, other: XkbStateComponent):
        self.bits_value ^= other.bits_value


comptime XKB_STATE_MODS_DEPRESSED = XkbStateComponent(1)
comptime XKB_STATE_MODS_LATCHED = XkbStateComponent(1 << 1)
comptime XKB_STATE_MODS_LOCKED = XkbStateComponent(1 << 2)
comptime XKB_STATE_MODS_EFFECTIVE = XkbStateComponent(1 << 3)
comptime XKB_STATE_LAYOUT_DEPRESSED = XkbStateComponent(1 << 4)
comptime XKB_STATE_LAYOUT_LATCHED = XkbStateComponent(1 << 5)
comptime XKB_STATE_LAYOUT_LOCKED = XkbStateComponent(1 << 6)
comptime XKB_STATE_LAYOUT_EFFECTIVE = XkbStateComponent(1 << 7)
comptime XKB_STATE_LEDS = XkbStateComponent(1 << 8)
