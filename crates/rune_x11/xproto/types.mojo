# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-x11/src/xproto/types.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Core X11 `xproto` enums, bitmasks, aux builders and predefined atoms.

Deviations from Rust:
- Rust newtype enums (`PropMode(u8)` and friends) become `comptime` constants of the wire type.
  Rust `bits()` / `contains()` / `intersects()` become free functions on the wire integer.
- `Option<T>` fields become `Optional[T]`. Rust `Vec<u32>` from `pack()` becomes `List[UInt32]`.
- `Setup`, `Screen`, `Depth`, `Format` and `Visualtype` are re-exported from rune_x11.setup.
- `impl Into<Atom>` arguments are plain `UInt32` (AtomEnum constants are `comptime` UInt32)."""

from std.collections import Optional
from std.memory import bitcast

comptime Window = UInt32
comptime Pixmap = UInt32
comptime Cursor = UInt32
comptime Font = UInt32
comptime Gcontext = UInt32
comptime Colormap = UInt32
comptime Atom = UInt32
comptime Drawable = UInt32
comptime Visualid = UInt32
comptime Timestamp = UInt32
comptime Keycode = UInt8
comptime Keysym = UInt32

comptime KEY_PRESS_EVENT: UInt8 = 2
comptime KEY_RELEASE_EVENT: UInt8 = 3
comptime BUTTON_PRESS_EVENT: UInt8 = 4
comptime BUTTON_RELEASE_EVENT: UInt8 = 5
comptime MOTION_NOTIFY_EVENT: UInt8 = 6
comptime ENTER_NOTIFY_EVENT: UInt8 = 7
comptime LEAVE_NOTIFY_EVENT: UInt8 = 8
comptime FOCUS_IN_EVENT: UInt8 = 9
comptime FOCUS_OUT_EVENT: UInt8 = 10
comptime EXPOSE_EVENT: UInt8 = 12
comptime VISIBILITY_NOTIFY_EVENT: UInt8 = 15
comptime CREATE_NOTIFY_EVENT: UInt8 = 16
comptime DESTROY_NOTIFY_EVENT: UInt8 = 17
comptime UNMAP_NOTIFY_EVENT: UInt8 = 18
comptime MAP_NOTIFY_EVENT: UInt8 = 19
comptime REPARENT_NOTIFY_EVENT: UInt8 = 21
comptime CONFIGURE_NOTIFY_EVENT: UInt8 = 22
comptime PROPERTY_NOTIFY_EVENT: UInt8 = 28
comptime SELECTION_CLEAR_EVENT: UInt8 = 29
comptime SELECTION_REQUEST_EVENT: UInt8 = 30
comptime SELECTION_NOTIFY_EVENT: UInt8 = 31
comptime CLIENT_MESSAGE_EVENT: UInt8 = 33
comptime MAPPING_NOTIFY_EVENT: UInt8 = 34

# Predefined core atoms (AtomEnum).
comptime ATOM_NONE: UInt32 = 0
comptime ATOM_ANY: UInt32 = 0
comptime ATOM_PRIMARY: UInt32 = 1
comptime ATOM_SECONDARY: UInt32 = 2
comptime ATOM_ATOM: UInt32 = 4
comptime ATOM_BITMAP: UInt32 = 5
comptime ATOM_CARDINAL: UInt32 = 6
comptime ATOM_COLORMAP: UInt32 = 7
comptime ATOM_CURSOR: UInt32 = 8
comptime ATOM_DRAWABLE: UInt32 = 17
comptime ATOM_FONT: UInt32 = 18
comptime ATOM_INTEGER: UInt32 = 19
comptime ATOM_PIXMAP: UInt32 = 20
comptime ATOM_RESOURCE_MANAGER: UInt32 = 23
comptime ATOM_STRING: UInt32 = 31
comptime ATOM_VISUALID: UInt32 = 32
comptime ATOM_WINDOW: UInt32 = 33
comptime ATOM_WM_COMMAND: UInt32 = 34
comptime ATOM_WM_HINTS: UInt32 = 35
comptime ATOM_WM_CLIENT_MACHINE: UInt32 = 36
comptime ATOM_WM_ICON_NAME: UInt32 = 37
comptime ATOM_WM_ICON_SIZE: UInt32 = 38
comptime ATOM_WM_NAME: UInt32 = 39
comptime ATOM_WM_NORMAL_HINTS: UInt32 = 40
comptime ATOM_WM_SIZE_HINTS: UInt32 = 41
comptime ATOM_WM_ZOOM_HINTS: UInt32 = 42
comptime ATOM_WM_CLASS: UInt32 = 67
comptime ATOM_WM_TRANSIENT_FOR: UInt32 = 68

# EventMask bits (Rust `EventMask` associated constants).
comptime EVENT_MASK_NO_EVENT: UInt32 = 0
comptime EVENT_MASK_KEY_PRESS: UInt32 = 1 << 0
comptime EVENT_MASK_KEY_RELEASE: UInt32 = 1 << 1
comptime EVENT_MASK_BUTTON_PRESS: UInt32 = 1 << 2
comptime EVENT_MASK_BUTTON_RELEASE: UInt32 = 1 << 3
comptime EVENT_MASK_ENTER_WINDOW: UInt32 = 1 << 4
comptime EVENT_MASK_LEAVE_WINDOW: UInt32 = 1 << 5
comptime EVENT_MASK_POINTER_MOTION: UInt32 = 1 << 6
comptime EVENT_MASK_POINTER_MOTION_HINT: UInt32 = 1 << 7
comptime EVENT_MASK_BUTTON1_MOTION: UInt32 = 1 << 8
comptime EVENT_MASK_BUTTON2_MOTION: UInt32 = 1 << 9
comptime EVENT_MASK_BUTTON3_MOTION: UInt32 = 1 << 10
comptime EVENT_MASK_BUTTON4_MOTION: UInt32 = 1 << 11
comptime EVENT_MASK_BUTTON5_MOTION: UInt32 = 1 << 12
comptime EVENT_MASK_BUTTON_MOTION: UInt32 = 1 << 13
comptime EVENT_MASK_KEYMAP_STATE: UInt32 = 1 << 14
comptime EVENT_MASK_EXPOSURE: UInt32 = 1 << 15
comptime EVENT_MASK_VISIBILITY_CHANGE: UInt32 = 1 << 16
comptime EVENT_MASK_STRUCTURE_NOTIFY: UInt32 = 1 << 17
comptime EVENT_MASK_RESIZE_REDIRECT: UInt32 = 1 << 18
comptime EVENT_MASK_SUBSTRUCTURE_NOTIFY: UInt32 = 1 << 19
comptime EVENT_MASK_SUBSTRUCTURE_REDIRECT: UInt32 = 1 << 20
comptime EVENT_MASK_FOCUS_CHANGE: UInt32 = 1 << 21
comptime EVENT_MASK_PROPERTY_CHANGE: UInt32 = 1 << 22
comptime EVENT_MASK_COLOR_MAP_CHANGE: UInt32 = 1 << 23
comptime EVENT_MASK_OWNER_GRAB_BUTTON: UInt32 = 1 << 24

# KeyButMask bits (u16).
comptime KEY_BUT_MASK_SHIFT: UInt16 = 1 << 0
comptime KEY_BUT_MASK_LOCK: UInt16 = 1 << 1
comptime KEY_BUT_MASK_CONTROL: UInt16 = 1 << 2
comptime KEY_BUT_MASK_MOD1: UInt16 = 1 << 3
comptime KEY_BUT_MASK_MOD2: UInt16 = 1 << 4
comptime KEY_BUT_MASK_MOD3: UInt16 = 1 << 5
comptime KEY_BUT_MASK_MOD4: UInt16 = 1 << 6
comptime KEY_BUT_MASK_MOD5: UInt16 = 1 << 7
comptime KEY_BUT_MASK_BUTTON1: UInt16 = 1 << 8
comptime KEY_BUT_MASK_BUTTON2: UInt16 = 1 << 9
comptime KEY_BUT_MASK_BUTTON3: UInt16 = 1 << 10
comptime KEY_BUT_MASK_BUTTON4: UInt16 = 1 << 11
comptime KEY_BUT_MASK_BUTTON5: UInt16 = 1 << 12

# ModMask bits (u16).
comptime MOD_MASK_SHIFT: UInt16 = 1 << 0
comptime MOD_MASK_LOCK: UInt16 = 1 << 1
comptime MOD_MASK_CONTROL: UInt16 = 1 << 2
comptime MOD_MASK_M1: UInt16 = 1 << 3
comptime MOD_MASK_M2: UInt16 = 1 << 4
comptime MOD_MASK_M3: UInt16 = 1 << 5
comptime MOD_MASK_M4: UInt16 = 1 << 6
comptime MOD_MASK_M5: UInt16 = 1 << 7
comptime MOD_MASK_ANY: UInt16 = 1 << 15

comptime PROP_MODE_REPLACE: UInt8 = 0
comptime PROP_MODE_PREPEND: UInt8 = 1
comptime PROP_MODE_APPEND: UInt8 = 2

comptime PROPERTY_NEW_VALUE: UInt8 = 0
comptime PROPERTY_DELETE: UInt8 = 1

comptime MAPPING_MODIFIER: UInt8 = 0
comptime MAPPING_KEYBOARD: UInt8 = 1
comptime MAPPING_POINTER: UInt8 = 2

comptime WINDOW_CLASS_COPY_FROM_PARENT: UInt16 = 0
comptime WINDOW_CLASS_INPUT_OUTPUT: UInt16 = 1
comptime WINDOW_CLASS_INPUT_ONLY: UInt16 = 2

comptime MAP_STATE_UNMAPPED: UInt8 = 0
comptime MAP_STATE_UNVIEWABLE: UInt8 = 1
comptime MAP_STATE_VIEWABLE: UInt8 = 2

comptime INPUT_FOCUS_NONE: UInt8 = 0
comptime INPUT_FOCUS_POINTER_ROOT: UInt8 = 1
comptime INPUT_FOCUS_PARENT: UInt8 = 2
comptime INPUT_FOCUS_FOLLOW_KEYBOARD: UInt8 = 3

comptime STACK_MODE_ABOVE: UInt8 = 0
comptime STACK_MODE_BELOW: UInt8 = 1
comptime STACK_MODE_TOP_IF: UInt8 = 2
comptime STACK_MODE_BOTTOM_IF: UInt8 = 3
comptime STACK_MODE_OPPOSITE: UInt8 = 4

comptime GRAB_MODE_SYNC: UInt8 = 0
comptime GRAB_MODE_ASYNC: UInt8 = 1

comptime GRAB_STATUS_SUCCESS: UInt8 = 0
comptime GRAB_STATUS_ALREADY_GRABBED: UInt8 = 1
comptime GRAB_STATUS_INVALID_TIME: UInt8 = 2
comptime GRAB_STATUS_NOT_VIEWABLE: UInt8 = 3
comptime GRAB_STATUS_FROZEN: UInt8 = 4

comptime CLIP_ORDERING_UNSORTED: UInt8 = 0
comptime CLIP_ORDERING_Y_SORTED: UInt8 = 1
comptime CLIP_ORDERING_YX_SORTED: UInt8 = 2
comptime CLIP_ORDERING_YX_BANDED: UInt8 = 3

comptime COLORMAP_ALLOC_NONE: UInt8 = 0
comptime COLORMAP_ALLOC_ALL: UInt8 = 1

comptime IMAGE_FORMAT_XY_BITMAP: UInt8 = 0
comptime IMAGE_FORMAT_XY_PIXMAP: UInt8 = 1
comptime IMAGE_FORMAT_Z_PIXMAP: UInt8 = 2

comptime NOTIFY_MODE_NORMAL: UInt8 = 0
comptime NOTIFY_MODE_GRAB: UInt8 = 1
comptime NOTIFY_MODE_UNGRAB: UInt8 = 2
comptime NOTIFY_MODE_WHILE_GRABBED: UInt8 = 3

comptime NOTIFY_DETAIL_ANCESTOR: UInt8 = 0
comptime NOTIFY_DETAIL_VIRTUAL: UInt8 = 1
comptime NOTIFY_DETAIL_INFERIOR: UInt8 = 2
comptime NOTIFY_DETAIL_NONLINEAR: UInt8 = 3
comptime NOTIFY_DETAIL_NONLINEAR_VIRTUAL: UInt8 = 4
comptime NOTIFY_DETAIL_POINTER: UInt8 = 5
comptime NOTIFY_DETAIL_POINTER_ROOT: UInt8 = 6
comptime NOTIFY_DETAIL_NONE: UInt8 = 7


@fieldwise_init
struct Rectangle(Copyable, ImplicitlyCopyable):
    var x: Int16
    var y: Int16
    var width: UInt16
    var height: UInt16


def pack_values(
    masks: List[Optional[UInt32]],
) -> Tuple[UInt32, List[UInt32]]:
    """Shared CW-style packing: bit i set when masks[i] has a value, values in ascending bit order."""
    var mask: UInt32 = 0
    var vals = List[UInt32]()
    for i in range(len(masks)):
        if masks[i]:
            mask |= UInt32(1) << UInt32(i)
            vals.append(masks[i].value())
    return (mask, vals^)


struct CreateWindowAux(Copyable, Movable):
    """Optional attributes for `CreateWindow` (CW bits 0..14 in ascending order)."""

    var background_pixmap: Optional[UInt32]
    var background_pixel: Optional[UInt32]
    var border_pixmap: Optional[UInt32]
    var border_pixel: Optional[UInt32]
    var bit_gravity: Optional[UInt32]
    var win_gravity: Optional[UInt32]
    var backing_store: Optional[UInt32]
    var backing_planes: Optional[UInt32]
    var backing_pixel: Optional[UInt32]
    var override_redirect: Optional[UInt32]
    var save_under: Optional[UInt32]
    var event_mask: Optional[UInt32]
    var do_not_propagate_mask: Optional[UInt32]
    var colormap: Optional[UInt32]
    var cursor: Optional[UInt32]

    def __init__(out self):
        self.background_pixmap = None
        self.background_pixel = None
        self.border_pixmap = None
        self.border_pixel = None
        self.bit_gravity = None
        self.win_gravity = None
        self.backing_store = None
        self.backing_planes = None
        self.backing_pixel = None
        self.override_redirect = None
        self.save_under = None
        self.event_mask = None
        self.do_not_propagate_mask = None
        self.colormap = None
        self.cursor = None

    def pack(self) -> Tuple[UInt32, List[UInt32]]:
        var masks = List[Optional[UInt32]]()
        masks.append(self.background_pixmap)
        masks.append(self.background_pixel)
        masks.append(self.border_pixmap)
        masks.append(self.border_pixel)
        masks.append(self.bit_gravity)
        masks.append(self.win_gravity)
        masks.append(self.backing_store)
        masks.append(self.backing_planes)
        masks.append(self.backing_pixel)
        masks.append(self.override_redirect)
        masks.append(self.save_under)
        masks.append(self.event_mask)
        masks.append(self.do_not_propagate_mask)
        masks.append(self.colormap)
        masks.append(self.cursor)
        return pack_values(masks)


# Rust `ChangeWindowAttributesAux` is the same CW layout as `CreateWindowAux`.
comptime ChangeWindowAttributesAux = CreateWindowAux


struct ConfigureWindowAux(Copyable, Movable):
    """Optional fields for `ConfigureWindow` (bits 0..6 in ascending order; x and y stored as raw bits)."""

    var x: Optional[Int32]
    var y: Optional[Int32]
    var width: Optional[UInt32]
    var height: Optional[UInt32]
    var border_width: Optional[UInt32]
    var sibling: Optional[UInt32]
    var stack_mode: Optional[UInt8]

    def __init__(out self):
        self.x = None
        self.y = None
        self.width = None
        self.height = None
        self.border_width = None
        self.sibling = None
        self.stack_mode = None

    def pack(self) -> Tuple[UInt16, List[UInt32]]:
        var mask: UInt16 = 0
        var vals = List[UInt32]()
        if self.x:
            mask |= 1 << 0
            vals.append(bitcast[DType.uint32](self.x.value()))
        if self.y:
            mask |= 1 << 1
            vals.append(bitcast[DType.uint32](self.y.value()))
        if self.width:
            mask |= 1 << 2
            vals.append(self.width.value())
        if self.height:
            mask |= 1 << 3
            vals.append(self.height.value())
        if self.border_width:
            mask |= 1 << 4
            vals.append(self.border_width.value())
        if self.sibling:
            mask |= 1 << 5
            vals.append(self.sibling.value())
        if self.stack_mode:
            mask |= 1 << 6
            vals.append(UInt32(self.stack_mode.value()))
        return (mask, vals^)


struct CreateGCAux(Copyable, Movable):
    var graphics_exposures: Optional[UInt32]

    def __init__(out self):
        self.graphics_exposures = None

    def pack(self) -> Tuple[UInt32, List[UInt32]]:
        var masks = List[Optional[UInt32]]()
        for _ in range(17):
            masks.append(None)
        masks[16] = self.graphics_exposures
        return pack_values(masks)
