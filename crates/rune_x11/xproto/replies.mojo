# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-x11/src/xproto/replies.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Core X11 `xproto` reply structs and wire parsers.

Deviations from Rust: parsers `raise` on short buffers (Rust `Result<_, ParseError>`), and
`GetPropertyReply.value32()` returns a `List[UInt32]` instead of an iterator.
`Vec<u8>` / `Vec<Window>` fields are `List`s; `bool` fields stay `Bool`."""

from rune_x11.wire import rd_i16, rd_u8, rd_u16, rd_u32, rd_u32_vec
from rune_x11.xproto.types import Atom, Colormap, Keycode, Keysym, Visualid, Window


@fieldwise_init
struct GetWindowAttributesReply(Copyable, ImplicitlyCopyable):
    var backing_store: UInt8
    var visual: Visualid
    var class_: UInt16
    var map_state: UInt8
    var override_redirect: Bool
    var colormap: Colormap


@fieldwise_init
struct GetGeometryReply(Copyable, ImplicitlyCopyable):
    var depth: UInt8
    var root: Window
    var x: Int16
    var y: Int16
    var width: UInt16
    var height: UInt16
    var border_width: UInt16


struct QueryTreeReply(Copyable, Movable):
    var root: Window
    var parent: Window
    var children: List[Window]

    def __init__(out self, root: Window, parent: Window, var children: List[Window]):
        self.root = root
        self.parent = parent
        self.children = children^


@fieldwise_init
struct InternAtomReply(Copyable, ImplicitlyCopyable):
    var atom: Atom


struct GetAtomNameReply(Copyable, Movable):
    var name: List[UInt8]

    def __init__(out self, var name: List[UInt8]):
        self.name = name^


struct GetPropertyReply(Copyable, Movable):
    var format: UInt8
    var sequence: UInt16
    var length: UInt32
    var type_: Atom
    var bytes_after: UInt32
    var value_len: UInt32
    var value: List[UInt8]

    def __init__(
        out self,
        format: UInt8,
        sequence: UInt16,
        length: UInt32,
        type_: Atom,
        bytes_after: UInt32,
        value_len: UInt32,
        var value: List[UInt8],
    ):
        self.format = format
        self.sequence = sequence
        self.length = length
        self.type_ = type_
        self.bytes_after = bytes_after
        self.value_len = value_len
        self.value = value^

    def value32(self) raises -> List[UInt32]:
        """The 32-bit values when `format == 32`; raises otherwise (Rust returned `None`)."""
        if self.format != 32:
            raise Error("X11 GetProperty reply is not format 32")
        var out = List[UInt32]()
        var n = len(self.value) // 4
        for i in range(n):
            out.append(rd_u32(self.value, 4 * i))
        return out^


@fieldwise_init
struct GetSelectionOwnerReply(Copyable, ImplicitlyCopyable):
    var owner: Window


@fieldwise_init
struct GrabPointerReply(Copyable, ImplicitlyCopyable):
    var status: UInt8


@fieldwise_init
struct GrabKeyboardReply(Copyable, ImplicitlyCopyable):
    var status: UInt8


@fieldwise_init
struct QueryPointerReply(Copyable, ImplicitlyCopyable):
    var same_screen: Bool
    var root: Window
    var child: Window
    var root_x: Int16
    var root_y: Int16
    var win_x: Int16
    var win_y: Int16
    var mask: UInt16


@fieldwise_init
struct TranslateCoordinatesReply(Copyable, ImplicitlyCopyable):
    var same_screen: Bool
    var child: Window
    var dst_x: Int16
    var dst_y: Int16


@fieldwise_init
struct GetInputFocusReply(Copyable, ImplicitlyCopyable):
    var revert_to: UInt8
    var focus: Window


@fieldwise_init
struct QueryExtensionReply(Copyable, ImplicitlyCopyable):
    var present: Bool
    var major_opcode: UInt8
    var first_event: UInt8
    var first_error: UInt8


struct GetKeyboardMappingReply(Copyable, Movable):
    var keysyms_per_keycode: UInt8
    var keysyms: List[Keysym]

    def __init__(out self, keysyms_per_keycode: UInt8, var keysyms: List[Keysym]):
        self.keysyms_per_keycode = keysyms_per_keycode
        self.keysyms = keysyms^


struct GetModifierMappingReply(Copyable, Movable):
    var keycodes_per_modifier: UInt8
    var keycodes: List[Keycode]

    def __init__(out self, keycodes_per_modifier: UInt8, var keycodes: List[Keycode]):
        self.keycodes_per_modifier = keycodes_per_modifier
        self.keycodes = keycodes^


def _need32(buf: List[UInt8]) raises:
    if len(buf) < 32:
        raise Error("X11 wire parse error: insufficient X11 wire data")


def parse_get_window_attributes(buf: List[UInt8]) raises -> GetWindowAttributesReply:
    if len(buf) < 44:
        raise Error("X11 wire parse error: insufficient X11 wire data")
    return GetWindowAttributesReply(
        rd_u8(buf, 1),
        rd_u32(buf, 8),
        rd_u16(buf, 12),
        rd_u8(buf, 26),
        rd_u8(buf, 27) != 0,
        rd_u32(buf, 28),
    )


def parse_get_geometry(buf: List[UInt8]) raises -> GetGeometryReply:
    _need32(buf)
    if len(buf) < 32:
        raise Error("X11 wire parse error: insufficient X11 wire data")
    return GetGeometryReply(
        rd_u8(buf, 1),
        rd_u32(buf, 8),
        rd_i16(buf, 12),
        rd_i16(buf, 14),
        rd_u16(buf, 16),
        rd_u16(buf, 18),
        rd_u16(buf, 20),
    )


def parse_query_tree(buf: List[UInt8]) raises -> QueryTreeReply:
    _need32(buf)
    var root = rd_u32(buf, 8)
    var parent = rd_u32(buf, 12)
    var children_len = Int(rd_u16(buf, 16))
    var children = rd_u32_vec(buf, 32, children_len)
    return QueryTreeReply(root, parent, children^)


def parse_intern_atom(buf: List[UInt8]) raises -> InternAtomReply:
    _need32(buf)
    return InternAtomReply(rd_u32(buf, 8))


def parse_get_atom_name(buf: List[UInt8]) raises -> GetAtomNameReply:
    _need32(buf)
    var name_len = Int(rd_u16(buf, 8))
    var end = 32 + name_len
    if end > len(buf):
        raise Error("X11 wire parse error: insufficient X11 wire data")
    var name = List[UInt8](capacity=name_len)
    for i in range(32, end):
        name.append(buf[i])
    return GetAtomNameReply(name^)


def parse_get_property(buf: List[UInt8]) raises -> GetPropertyReply:
    _need32(buf)
    var format = rd_u8(buf, 1)
    var sequence = rd_u16(buf, 2)
    var length = rd_u32(buf, 4)
    var type_ = rd_u32(buf, 8)
    var bytes_after = rd_u32(buf, 12)
    var value_len = rd_u32(buf, 16)
    var elem_bytes: Int
    if format == 0:
        elem_bytes = 0
    elif format == 8:
        elem_bytes = 1
    elif format == 16:
        elem_bytes = 2
    elif format == 32:
        elem_bytes = 4
    else:
        raise Error("X11 wire parse error: invalid X11 wire value")
    var total = Int(value_len) * elem_bytes
    var end = 32 + total
    if end > len(buf):
        raise Error("X11 wire parse error: insufficient X11 wire data")
    var value = List[UInt8](capacity=total)
    for i in range(32, end):
        value.append(buf[i])
    return GetPropertyReply(format, sequence, length, type_, bytes_after, value_len, value^)


def parse_get_selection_owner(buf: List[UInt8]) raises -> GetSelectionOwnerReply:
    _need32(buf)
    return GetSelectionOwnerReply(rd_u32(buf, 8))


def parse_grab_pointer(buf: List[UInt8]) raises -> GrabPointerReply:
    _need32(buf)
    return GrabPointerReply(rd_u8(buf, 1))


def parse_grab_keyboard(buf: List[UInt8]) raises -> GrabKeyboardReply:
    _need32(buf)
    return GrabKeyboardReply(rd_u8(buf, 1))


def parse_query_pointer(buf: List[UInt8]) raises -> QueryPointerReply:
    _need32(buf)
    return QueryPointerReply(
        rd_u8(buf, 1) != 0,
        rd_u32(buf, 8),
        rd_u32(buf, 12),
        rd_i16(buf, 16),
        rd_i16(buf, 18),
        rd_i16(buf, 20),
        rd_i16(buf, 22),
        rd_u16(buf, 24),
    )


def parse_translate_coordinates(buf: List[UInt8]) raises -> TranslateCoordinatesReply:
    _need32(buf)
    return TranslateCoordinatesReply(
        rd_u8(buf, 1) != 0,
        rd_u32(buf, 8),
        rd_i16(buf, 12),
        rd_i16(buf, 14),
    )


def parse_get_input_focus(buf: List[UInt8]) raises -> GetInputFocusReply:
    _need32(buf)
    return GetInputFocusReply(rd_u8(buf, 1), rd_u32(buf, 8))


def parse_query_extension(buf: List[UInt8]) raises -> QueryExtensionReply:
    _need32(buf)
    return QueryExtensionReply(
        rd_u8(buf, 8) != 0,
        rd_u8(buf, 9),
        rd_u8(buf, 10),
        rd_u8(buf, 11),
    )


def parse_get_keyboard_mapping(buf: List[UInt8]) raises -> GetKeyboardMappingReply:
    _need32(buf)
    var per = rd_u8(buf, 1)
    var count = Int(rd_u32(buf, 4))
    var syms = rd_u32_vec(buf, 32, count)
    return GetKeyboardMappingReply(per, syms^)


def parse_get_modifier_mapping(buf: List[UInt8]) raises -> GetModifierMappingReply:
    _need32(buf)
    var per = rd_u8(buf, 1)
    var count = Int(per) * 8
    var end = 32 + count
    if end > len(buf):
        raise Error("X11 wire parse error: insufficient X11 wire data")
    var codes = List[UInt8](capacity=count)
    for i in range(32, end):
        codes.append(buf[i])
    return GetModifierMappingReply(per, codes^)
