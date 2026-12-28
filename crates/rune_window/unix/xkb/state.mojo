# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-window/src/unix/xkb/state.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""XKB keyboard state and virtual-modifier resolution (libxkbcommon 1.5 to 1.7 compatible).

Slice 2 of part 127.6 (2026-12-28). Deviations from Rust:
- `XkbState` keeps its keymap as a retained handle (`keymap()` returns a clone). The Rust
  `Drop` / `xkb_state_unref` pair is `__deinit__`.
- The x11-only pieces are deferred to the x11 slice (feature `x11`): `XkbStateSnapshot`,
  `snapshot_and_apply_x11_state`, `restore_x11_state`, `new_x11`, the cached `layouts` field and
  `clear_cached_layouts_for_test`. Without `layouts`, `update_modifiers` always reloads
  when the effective mask changes, which is what the non-x11 build does.
- `new_wayland` is `new`, as in the Rust wayland alias.
- `key_get_utf8` and `make_string_with` are written out here, not taken as closures (no
  closures in Mojo 1.3). `read_utf8_snprintf` and `make_string_with` mirror the Rust helpers.
- libxkbcommon entry points that `rune_xkb.ffi` lists but does not wrap (serialize_mods,
  serialize_layout, key_get_utf8) are called through `XkbCommon.lib.call`.
"""

from std.memory import ArcPointer
from rune_window.keyboard import ModifiersState
from rune_window.smol_str import SmolStr
from rune_window.unix.xkb.keymap import XkbKeymap, c_string
from rune_window.unix.xkb.mod import Keycode, Keysym, smol_str_from_bytes, utf8_string_from_bytes
from rune_xkb.ffi import XkbCommon
from rune_xkb.types import (
    XKB_MOD_INVALID,
    XKB_MOD_NAME_ALT,
    XKB_MOD_NAME_CAPS,
    XKB_MOD_NAME_CTRL,
    XKB_MOD_NAME_LOGO,
    XKB_MOD_NAME_NUM,
    XKB_MOD_NAME_SHIFT,
    XKB_STATE_MODS_EFFECTIVE,
    XkbStateComponent,
)


def _some_eq(value: Optional[UInt32], expected: UInt32) -> Bool:
    if value:
        return value.value() == expected
    return False


def _or0(value: Optional[UInt32]) -> UInt32:
    if value:
        return value.value()
    return 0


def _mask_active(mask: UInt32, effective: UInt32) -> Bool:
    """Upstream `ResolvedModMasks::active`: a zero mask is never active."""
    return mask != 0 and (effective & mask) == mask


def _serialize_mods(lib: XkbCommon, state: Int, comp: XkbStateComponent) -> UInt32:
    return lib.lib.call["xkb_state_serialize_mods", UInt32](state, comp.bits())


def _serialize_layout(lib: XkbCommon, state: Int, comp: XkbStateComponent) -> UInt32:
    return lib.lib.call["xkb_state_serialize_layout", UInt32](state, comp.bits())


def _utf8_call(lib: XkbCommon, state: Int, keycode: UInt32, buf: Int, size: Int) -> Int32:
    """`xkb_state_key_get_utf8(state, keycode, buf, size)`: returns the byte count, not NUL."""
    return lib.lib.call["xkb_state_key_get_utf8", Int32](state, keycode, buf, size)


def _prefix(src: List[UInt8], n: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(n):
        out.append(src[i])
    return out^


def _mask_for(keymap: XkbKeymap, probe: Int, name: String) -> Optional[UInt32]:
    """Upstream `mask_for`: real-modifier mask of `name`, forward-probed for virtual modifiers."""
    var idx = keymap.mod_get_index(name)
    if idx == XKB_MOD_INVALID:
        return None
    if idx < 8:
        return Optional[UInt32](UInt32(1) << idx)
    if probe == 0:
        return None
    if idx >= 32:
        return Optional[UInt32](0)
    # Forward-probe: depress the virtual modifier's own bit and read back its effective
    # real-modifier mask. This works on libxkbcommon 1.5 to 1.7, where
    # `xkb_state_mod_index_is_active` returns 0 for every virtual modifier.
    var vmod_bit = UInt32(1) << idx
    _ = keymap.core[].state_update_mask(probe, vmod_bit, 0, 0, 0, 0, 0)
    var effective = _serialize_mods(keymap.core[], probe, XKB_STATE_MODS_EFFECTIVE)
    return Optional[UInt32](effective & 0xFF)


struct ResolvedModMasks(Copyable, ImplicitlyCopyable, Movable):
    """Resolved real-modifier bitmasks for virtual modifiers (Alt, Super, Hyper, Meta, AltGraph,
    ScrollLock), computed by forward-probing a fresh `xkb_state`."""

    var alt: UInt32
    var super_mod: UInt32
    var hyper: UInt32
    var meta: UInt32
    var alt_graph: UInt32
    var scroll_lock: UInt32

    def __init__(
        out self,
        alt: UInt32,
        super_mod: UInt32,
        hyper: UInt32,
        meta: UInt32,
        alt_graph: UInt32,
        scroll_lock: UInt32,
    ):
        self.alt = alt
        self.super_mod = super_mod
        self.hyper = hyper
        self.meta = meta
        self.alt_graph = alt_graph
        self.scroll_lock = scroll_lock

    @staticmethod
    def from_keymap(keymap: XkbKeymap) -> ResolvedModMasks:
        var probe = keymap.core[].state_new(keymap.keymap)
        var raw_alt = _mask_for(keymap, probe, "Alt")
        var raw_super = _mask_for(keymap, probe, "Super")
        var raw_hyper = _mask_for(keymap, probe, "Hyper")
        var raw_meta = _mask_for(keymap, probe, "Meta")
        var raw_level3 = _mask_for(keymap, probe, "LevelThree")
        var raw_scroll_lock = _mask_for(keymap, probe, "ScrollLock")
        var mod1 = _or0(_mask_for(keymap, probe, XKB_MOD_NAME_ALT))
        var mod4 = _or0(_mask_for(keymap, probe, XKB_MOD_NAME_LOGO))
        var mod5 = _or0(_mask_for(keymap, probe, "Mod5"))
        if probe != 0:
            keymap.core[].state_unref(probe)

        var alt: UInt32
        if raw_alt:
            alt = raw_alt.value()
        elif mod1 != 0 and _some_eq(raw_meta, mod1):
            alt = 0
        else:
            alt = mod1

        var super_mod: UInt32
        if raw_super:
            super_mod = raw_super.value()
        elif mod4 != 0 and (_some_eq(raw_hyper, mod4) or _some_eq(raw_meta, mod4)):
            super_mod = 0
        else:
            super_mod = mod4

        var hyper = _or0(raw_hyper) & ~super_mod & ~alt
        var meta = _or0(raw_meta) & ~alt & ~super_mod & ~hyper

        var alt_graph: UInt32
        if raw_level3:
            alt_graph = raw_level3.value()
        elif mod5 != 0 and (_some_eq(raw_hyper, mod5) or _some_eq(raw_meta, mod5)):
            alt_graph = 0
        else:
            alt_graph = mod5

        var scroll_lock = _or0(raw_scroll_lock)
        return ResolvedModMasks(alt, super_mod, hyper, meta, alt_graph, scroll_lock)


struct XkbState(Movable):
    """Owned `xkb_state` handle paired with a retained reference to its `XkbKeymap`."""

    var retained: XkbKeymap
    var state: Int
    var modifiers: ModifiersState
    var mod_masks: ResolvedModMasks

    def __init__(
        out self,
        var retained: XkbKeymap,
        state: Int,
        modifiers: ModifiersState,
        mod_masks: ResolvedModMasks,
    ):
        self.retained = retained^
        self.state = state
        self.modifiers = modifiers
        self.mod_masks = mod_masks

    @staticmethod
    def new(keymap: XkbKeymap) -> Optional[XkbState]:
        """Creates a new `xkb_state` from `keymap` (the Rust `XkbState::new`)."""
        var state = keymap.core[].state_new(keymap.keymap)
        if state == 0:
            return None
        return XkbState._new_inner(state, keymap)

    @staticmethod
    def new_wayland(keymap: XkbKeymap) -> Optional[XkbState]:
        return XkbState.new(keymap)

    @staticmethod
    def _new_inner(state: Int, keymap: XkbKeymap) -> XkbState:
        var mod_masks = ResolvedModMasks.from_keymap(keymap)
        var this = XkbState(keymap.clone(), state, ModifiersState(), mod_masks)
        this.reload_modifiers()
        return this^

    def keymap(self) -> XkbKeymap:
        """Returns another handle to the retained `XkbKeymap` backing this state."""
        return self.retained.clone()

    def update_mask(
        mut self,
        depressed_mods: UInt32,
        latched_mods: UInt32,
        locked_mods: UInt32,
        depressed_layout: UInt32,
        latched_layout: UInt32,
        locked_layout: UInt32,
    ):
        """Updates modifier and layout masks directly (`xkb_state_update_mask`)."""
        self.update_modifiers(
            depressed_mods,
            latched_mods,
            locked_mods,
            depressed_layout,
            latched_layout,
            locked_layout,
        )

    def serialize_mods(self, components: XkbStateComponent) -> UInt32:
        """Serializes modifier bits matching `components`."""
        return _serialize_mods(self.retained.core[], self.state, components)

    def serialize_layout(self, components: XkbStateComponent) -> UInt32:
        """Serializes the layout index matching `components`."""
        return _serialize_layout(self.retained.core[], self.state, components)

    def mod_name_is_active(self, name: String, components: XkbStateComponent) -> Bool:
        """Returns whether modifier `name` is active in `components`."""
        var cname = c_string(name)
        return (
            self.retained.core[].state_mod_name_is_active(
                self.state, Int(cname.unsafe_ptr()), components.bits()
            )
            == 1
        )

    def led_index_is_active(self, idx: UInt32) -> Bool:
        """Returns whether LED index `idx` is active (False if invalid)."""
        return self.retained.core[].state_led_index_is_active(self.state, idx) == 1

    def key_get_layout(self, key: Keycode) -> UInt32:
        """Returns the active layout index for `key`."""
        return self.retained.core[].state_key_get_layout(self.state, key.raw())

    def key_get_one_sym(self, key: Keycode) -> Keysym:
        """Returns the single resolved `Keysym` for `key`."""
        return Keysym(self.retained.core[].state_key_get_one_sym(self.state, key.raw()))

    def key_get_utf8(self, key: Keycode) -> String:
        """Returns the UTF-8 string produced by `key` in the current state (empty if none)."""
        return self._read_utf8(key.raw()).or_else("")

    def get_one_sym_raw(self, keycode: UInt32) -> UInt32:
        return self.retained.core[].state_key_get_one_sym(self.state, keycode)

    def get_utf8_raw(mut self, keycode: UInt32, mut scratch_buffer: List[UInt8]) -> Optional[SmolStr]:
        """Upstream `make_string_with`: size probe, then fill `scratch_buffer`."""
        var size = _utf8_call(self.retained.core[], self.state, keycode, 0, 0)
        if size <= 0:
            return None
        var n = Int(size)
        scratch_buffer = List[UInt8](length=n + 1, fill=0)
        var written = _utf8_call(
            self.retained.core[], self.state, keycode, Int(scratch_buffer.unsafe_ptr()), n + 1
        )
        if Int(written) != n:
            return None
        return smol_str_from_bytes(Span(_prefix(scratch_buffer, n)))

    def layout(self, keycode: UInt32) -> UInt32:
        return self.retained.core[].state_key_get_layout(self.state, keycode)

    def modifiers_state(self) -> ModifiersState:
        return self.modifiers

    def update_modifiers(
        mut self,
        mods_depressed: UInt32,
        mods_latched: UInt32,
        mods_locked: UInt32,
        depressed_group: UInt32,
        latched_group: UInt32,
        locked_group: UInt32,
    ):
        var mask = self.retained.core[].state_update_mask(
            self.state,
            mods_depressed,
            mods_latched,
            mods_locked,
            depressed_group,
            latched_group,
            locked_group,
        )
        if XkbStateComponent.from_bits_retain(mask).contains(XKB_STATE_MODS_EFFECTIVE):
            self.reload_modifiers()

    def reload_modifiers(mut self):
        var effective = _serialize_mods(self.retained.core[], self.state, XKB_STATE_MODS_EFFECTIVE)
        var bits: UInt32 = 0
        if self._mod_bytes_active(XKB_MOD_NAME_CTRL):
            bits |= ModifiersState.CONTROL
        if _mask_active(self.mod_masks.alt, effective):
            bits |= ModifiersState.ALT
        if self._mod_bytes_active(XKB_MOD_NAME_SHIFT):
            bits |= ModifiersState.SHIFT
        if self._mod_bytes_active(XKB_MOD_NAME_CAPS):
            bits |= ModifiersState.CAPS_LOCK
        if _mask_active(self.mod_masks.super_mod, effective):
            bits |= ModifiersState.SUPER
        if _mask_active(self.mod_masks.hyper, effective):
            bits |= ModifiersState.HYPER
        if _mask_active(self.mod_masks.meta, effective):
            bits |= ModifiersState.XKB_META
        if self._mod_bytes_active(XKB_MOD_NAME_NUM):
            bits |= ModifiersState.NUM_LOCK
        if _mask_active(self.mod_masks.scroll_lock, effective):
            bits |= ModifiersState.SCROLL_LOCK
        if _mask_active(self.mod_masks.alt_graph, effective):
            bits |= ModifiersState.ALT_GRAPH
        self.modifiers = ModifiersState(bits)

    def _mod_bytes_active(self, name: String) -> Bool:
        var cname = c_string(name)
        return (
            self.retained.core[].state_mod_name_is_active(
                self.state, Int(cname.unsafe_ptr()), XKB_STATE_MODS_EFFECTIVE.bits()
            )
            > 0
        )

    def _read_utf8(self, keycode: UInt32) -> Optional[String]:
        """Upstream `read_utf8_snprintf`: 64-byte stack buffer, then a heap buffer if longer."""
        var lib = self.retained.core[]
        var stack = List[UInt8](length=64, fill=0)
        var n = _utf8_call(lib, self.state, keycode, Int(stack.unsafe_ptr()), 64)
        if n <= 0:
            return None
        var length = Int(n)
        if length < 64:
            return utf8_string_from_bytes(Span(_prefix(stack, length)))
        var cap = length + 1
        var heap = List[UInt8](length=cap, fill=0)
        var written = _utf8_call(lib, self.state, keycode, Int(heap.unsafe_ptr()), cap)
        if written <= 0:
            return None
        var keep = Int(written)
        if keep > length:
            keep = length
        return utf8_string_from_bytes(Span(_prefix(heap, keep)))

    def __deinit__(deinit self):
        self.retained.core[].state_unref(self.state)
