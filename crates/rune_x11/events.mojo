# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-x11/src/events.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""X11 event union and wire decoder for the 20 Core events, the extension events, `Error`, and the
XI2 `GenericEvent`s (accounting for `libxcb`'s byte-32 `full_sequence` splice).

Deviations from Rust:
- `Event` is a Mojo `union` (one case per Rust variant). `Unknown(code)` keeps the raw code.
- `Event::parse` / `parse_xcb_event` raise on short buffers (Rust `ParseError`).
- The Rust `RandrNotify` etc. payloads are the extension structs from `extensions/`."""

from std.collections import Optional

from rune_x11.errors import X11Error, error_kind_from_wire
from rune_x11.ext_cache import ExtensionSet
from rune_x11.extensions.misc import ShmCompletionEvent, XfixesSelectionNotifyEvent
from rune_x11.extensions.randr import NotifyEvent as RandrNotifyEvent, ScreenChangeNotifyEvent
from rune_x11.extensions.xinput import (
    DeviceChangedEvent, DeviceEvent, EnterEvent, Fp1616, Fp3232, HierarchyEvent, RawEvent,
)
from rune_x11.extensions.xkb import NewKeyboardNotifyEvent, StateNotifyEvent, XkbMapNotifyEvent
from rune_x11.wire import rd_i16, rd_i32, rd_u8, rd_u16, rd_u32, rd_u32_vec
from rune_x11.xproto.events import (
    ButtonPressEvent, ButtonReleaseEvent, ClientMessageEvent, ConfigureNotifyEvent,
    CreateNotifyEvent, DestroyNotifyEvent, EnterNotifyEvent, ExposeEvent, FocusInEvent, FocusOutEvent,
    KeyPressEvent, KeyReleaseEvent, LeaveNotifyEvent, MapNotifyEvent, MappingNotifyEvent,
    MotionNotifyEvent, PropertyNotifyEvent, ReparentNotifyEvent, SelectionClearEvent,
    SelectionNotifyEvent, SelectionRequestEvent, UnmapNotifyEvent, VisibilityNotifyEvent,
    parse_configure_notify,
)
from rune_x11.xproto.types import (
    CLIENT_MESSAGE_EVENT, BUTTON_PRESS_EVENT, BUTTON_RELEASE_EVENT, CONFIGURE_NOTIFY_EVENT,
    CREATE_NOTIFY_EVENT, DESTROY_NOTIFY_EVENT, ENTER_NOTIFY_EVENT, EXPOSE_EVENT, FOCUS_IN_EVENT,
    FOCUS_OUT_EVENT, KEY_PRESS_EVENT, KEY_RELEASE_EVENT, LEAVE_NOTIFY_EVENT, MAP_NOTIFY_EVENT,
    MAPPING_NOTIFY_EVENT, MOTION_NOTIFY_EVENT, PROPERTY_NOTIFY_EVENT, REPARENT_NOTIFY_EVENT,
    SELECTION_CLEAR_EVENT, SELECTION_NOTIFY_EVENT, SELECTION_REQUEST_EVENT, UNMAP_NOTIFY_EVENT,
    VISIBILITY_NOTIFY_EVENT,
)


union Event(Copyable, Movable):
    case Error(X11Error)
    case KeyPress(KeyPressEvent)
    case KeyRelease(KeyReleaseEvent)
    case ButtonPress(ButtonPressEvent)
    case ButtonRelease(ButtonReleaseEvent)
    case MotionNotify(MotionNotifyEvent)
    case EnterNotify(EnterNotifyEvent)
    case LeaveNotify(LeaveNotifyEvent)
    case FocusIn(FocusInEvent)
    case FocusOut(FocusOutEvent)
    case Expose(ExposeEvent)
    case VisibilityNotify(VisibilityNotifyEvent)
    case CreateNotify(CreateNotifyEvent)
    case DestroyNotify(DestroyNotifyEvent)
    case UnmapNotify(UnmapNotifyEvent)
    case MapNotify(MapNotifyEvent)
    case ReparentNotify(ReparentNotifyEvent)
    case ConfigureNotify(ConfigureNotifyEvent)
    case PropertyNotify(PropertyNotifyEvent)
    case SelectionClear(SelectionClearEvent)
    case SelectionRequest(SelectionRequestEvent)
    case SelectionNotify(SelectionNotifyEvent)
    case ClientMessage(ClientMessageEvent)
    case MappingNotify(MappingNotifyEvent)
    case RandrScreenChangeNotify(ScreenChangeNotifyEvent)
    case RandrNotify(RandrNotifyEvent)
    case ShmCompletion(ShmCompletionEvent)
    case XfixesSelectionNotify(XfixesSelectionNotifyEvent)
    case XkbNewKeyboardNotify(NewKeyboardNotifyEvent)
    case XkbMapNotify(XkbMapNotifyEvent)
    case XkbStateNotify(StateNotifyEvent)
    case XinputDeviceChanged(DeviceChangedEvent)
    case XinputButtonPress(DeviceEvent)
    case XinputButtonRelease(DeviceEvent)
    case XinputMotion(DeviceEvent)
    case XinputEnter(EnterEvent)
    case XinputLeave(EnterEvent)
    case XinputFocusIn(EnterEvent)
    case XinputFocusOut(EnterEvent)
    case XinputHierarchy(HierarchyEvent)
    case XinputRawKeyPress(RawEvent)
    case XinputRawKeyRelease(RawEvent)
    case XinputRawButtonPress(RawEvent)
    case XinputRawButtonRelease(RawEvent)
    case XinputRawMotion(RawEvent)
    case XinputTouchBegin(DeviceEvent)
    case XinputTouchUpdate(DeviceEvent)
    case XinputTouchEnd(DeviceEvent)
    case Unknown(UInt8)


def _short() -> Error:
    return Error("X11 wire parse error: insufficient X11 wire data")


def parse_event(buf: List[UInt8], exts: ExtensionSet) raises -> Event:
    """Parses a raw X11 wire event packet (no `libxcb` byte-32 `full_sequence` splice)."""
    return _parse_event_inner(buf, exts, False)


def parse_xcb_event(buf: List[UInt8], exts: ExtensionSet) raises -> Event:
    """Parses an event buffer returned by `libxcb`'s poll/wait calls, where `xcb_ge_generic_event_t`
    carries a 4-byte `full_sequence` field at bytes 32..36."""
    return _parse_event_inner(buf, exts, True)


def _parse_event_inner(buf: List[UInt8], exts: ExtensionSet, has_xcb_full_sequence: Bool) raises -> Event:
    if len(buf) < 32:
        raise _short()
    var raw_type = buf[0]
    var code = raw_type & 0x7F

    if code == 0:
        var error_code = buf[1]
        var shm_base = Optional[UInt8]()
        if exts.shm:
            shm_base = Optional[UInt8](exts.shm.value().first_error)
        return Event.Error(
            X11Error(
                error_kind_from_wire(error_code, shm_base),
                error_code,
                rd_u16(buf, 2),
                rd_u32(buf, 4),
                rd_u16(buf, 8),
                rd_u8(buf, 10),
            )
        )

    if code == 35:
        return _parse_generic_event(buf, exts, has_xcb_full_sequence)

    if code == KEY_PRESS_EVENT:
        return Event.KeyPress(_parse_key_button_motion(buf))
    if code == KEY_RELEASE_EVENT:
        return Event.KeyRelease(_parse_key_button_motion(buf))
    if code == BUTTON_PRESS_EVENT:
        return Event.ButtonPress(_parse_key_button_motion(buf))
    if code == BUTTON_RELEASE_EVENT:
        return Event.ButtonRelease(_parse_key_button_motion(buf))
    if code == MOTION_NOTIFY_EVENT:
        return Event.MotionNotify(_parse_key_button_motion(buf))
    if code == ENTER_NOTIFY_EVENT:
        return Event.EnterNotify(_parse_enter_leave(buf))
    if code == LEAVE_NOTIFY_EVENT:
        return Event.LeaveNotify(_parse_enter_leave(buf))
    if code == FOCUS_IN_EVENT:
        return Event.FocusIn(_parse_focus(buf))
    if code == FOCUS_OUT_EVENT:
        return Event.FocusOut(_parse_focus(buf))
    if code == EXPOSE_EVENT:
        return Event.Expose(
            ExposeEvent(
                raw_type,
                rd_u16(buf, 2),
                rd_u32(buf, 4),
                rd_u16(buf, 8),
                rd_u16(buf, 10),
                rd_u16(buf, 12),
                rd_u16(buf, 14),
                rd_u16(buf, 16),
            )
        )
    if code == VISIBILITY_NOTIFY_EVENT:
        return Event.VisibilityNotify(
            VisibilityNotifyEvent(raw_type, rd_u16(buf, 2), rd_u32(buf, 4), rd_u8(buf, 8))
        )
    if code == CREATE_NOTIFY_EVENT:
        return Event.CreateNotify(
            CreateNotifyEvent(
                raw_type,
                rd_u16(buf, 2),
                rd_u32(buf, 4),
                rd_u32(buf, 8),
                rd_i16(buf, 12),
                rd_i16(buf, 14),
                rd_u16(buf, 16),
                rd_u16(buf, 18),
                rd_u16(buf, 20),
                rd_u8(buf, 22) != 0,
            )
        )
    if code == DESTROY_NOTIFY_EVENT:
        return Event.DestroyNotify(
            DestroyNotifyEvent(raw_type, rd_u16(buf, 2), rd_u32(buf, 4), rd_u32(buf, 8))
        )
    if code == UNMAP_NOTIFY_EVENT:
        return Event.UnmapNotify(
            UnmapNotifyEvent(raw_type, rd_u16(buf, 2), rd_u32(buf, 4), rd_u32(buf, 8), rd_u8(buf, 12) != 0)
        )
    if code == MAP_NOTIFY_EVENT:
        return Event.MapNotify(
            MapNotifyEvent(raw_type, rd_u16(buf, 2), rd_u32(buf, 4), rd_u32(buf, 8), rd_u8(buf, 12) != 0)
        )
    if code == REPARENT_NOTIFY_EVENT:
        return Event.ReparentNotify(
            ReparentNotifyEvent(
                raw_type,
                rd_u16(buf, 2),
                rd_u32(buf, 4),
                rd_u32(buf, 8),
                rd_u32(buf, 12),
                rd_i16(buf, 16),
                rd_i16(buf, 18),
                rd_u8(buf, 20) != 0,
            )
        )
    if code == CONFIGURE_NOTIFY_EVENT:
        return Event.ConfigureNotify(parse_configure_notify(buf))
    if code == PROPERTY_NOTIFY_EVENT:
        return Event.PropertyNotify(
            PropertyNotifyEvent(
                raw_type, rd_u16(buf, 2), rd_u32(buf, 4), rd_u32(buf, 8), rd_u32(buf, 12), rd_u8(buf, 16)
            )
        )
    if code == SELECTION_CLEAR_EVENT:
        return Event.SelectionClear(
            SelectionClearEvent(raw_type, rd_u16(buf, 2), rd_u32(buf, 4), rd_u32(buf, 8), rd_u32(buf, 12))
        )
    if code == SELECTION_REQUEST_EVENT:
        return Event.SelectionRequest(
            SelectionRequestEvent(
                raw_type,
                rd_u16(buf, 2),
                rd_u32(buf, 4),
                rd_u32(buf, 8),
                rd_u32(buf, 12),
                rd_u32(buf, 16),
                rd_u32(buf, 20),
                rd_u32(buf, 24),
            )
        )
    if code == SELECTION_NOTIFY_EVENT:
        return Event.SelectionNotify(
            SelectionNotifyEvent(
                raw_type,
                rd_u16(buf, 2),
                rd_u32(buf, 4),
                rd_u32(buf, 8),
                rd_u32(buf, 12),
                rd_u32(buf, 16),
                rd_u32(buf, 20),
            )
        )
    if code == CLIENT_MESSAGE_EVENT:
        var data = List[UInt8](capacity=20)
        for i in range(12, 32):
            data.append(buf[i])
        return Event.ClientMessage(
            ClientMessageEvent(raw_type, rd_u8(buf, 1), rd_u16(buf, 2), rd_u32(buf, 4), rd_u32(buf, 8), data^)
        )
    if code == MAPPING_NOTIFY_EVENT:
        return Event.MappingNotify(
            MappingNotifyEvent(raw_type, rd_u16(buf, 2), rd_u8(buf, 4), rd_u8(buf, 5), rd_u8(buf, 6))
        )

    # Extension base-offset events
    if exts.randr:
        var rr = exts.randr.value()
        if code == rr.first_event:
            return Event.RandrScreenChangeNotify(
                ScreenChangeNotifyEvent(
                    raw_type,
                    rd_u8(buf, 1),
                    rd_u16(buf, 2),
                    rd_u32(buf, 4),
                    rd_u32(buf, 8),
                    rd_u32(buf, 12),
                    rd_u32(buf, 16),
                    rd_u16(buf, 20),
                    rd_u16(buf, 22),
                    rd_u16(buf, 24),
                    rd_u16(buf, 26),
                    rd_u16(buf, 28),
                    rd_u16(buf, 30),
                )
            )
        if code == UInt8((UInt16(rr.first_event) + 1) & 0xFF):
            return Event.RandrNotify(RandrNotifyEvent(raw_type, rd_u8(buf, 1), rd_u16(buf, 2)))

    if exts.shm:
        if code == exts.shm.value().first_event:
            return Event.ShmCompletion(
                ShmCompletionEvent(
                    raw_type,
                    rd_u16(buf, 2),
                    rd_u32(buf, 4),
                    rd_u16(buf, 8),
                    rd_u8(buf, 10),
                    rd_u32(buf, 12),
                    rd_u32(buf, 16),
                )
            )

    if exts.xfixes:
        if code == exts.xfixes.value().first_event:
            return Event.XfixesSelectionNotify(
                XfixesSelectionNotifyEvent(
                    raw_type,
                    rd_u8(buf, 1),
                    rd_u16(buf, 2),
                    rd_u32(buf, 4),
                    rd_u32(buf, 8),
                    rd_u32(buf, 12),
                    rd_u32(buf, 16),
                    rd_u32(buf, 20),
                )
            )

    if exts.xkb:
        if code == exts.xkb.value().first_event:
            var xkb_type = rd_u8(buf, 1)
            var sequence = rd_u16(buf, 2)
            var time = rd_u32(buf, 4)
            var device_id = rd_u8(buf, 8)
            if xkb_type == 0:
                return Event.XkbNewKeyboardNotify(NewKeyboardNotifyEvent(sequence, time, device_id))
            if xkb_type == 1:
                return Event.XkbMapNotify(XkbMapNotifyEvent(sequence, time, device_id))
            if xkb_type == 2:
                return Event.XkbStateNotify(
                    StateNotifyEvent(
                        sequence,
                        time,
                        device_id,
                        UInt16(rd_u8(buf, 9)),
                        UInt16(rd_u8(buf, 10)),
                        UInt16(rd_u8(buf, 11)),
                        UInt16(rd_u8(buf, 12)),
                        rd_u8(buf, 13),
                        rd_i16(buf, 14),
                        rd_i16(buf, 16),
                        rd_u8(buf, 18),
                    )
                )
            return Event.Unknown(code)

    return Event.Unknown(code)


def _parse_key_button_motion(buf: List[UInt8]) raises -> KeyPressEvent:
    return KeyPressEvent(
        rd_u8(buf, 0),
        rd_u8(buf, 1),
        rd_u16(buf, 2),
        rd_u32(buf, 4),
        rd_u32(buf, 8),
        rd_u32(buf, 12),
        rd_u32(buf, 16),
        rd_i16(buf, 20),
        rd_i16(buf, 22),
        rd_i16(buf, 24),
        rd_i16(buf, 26),
        rd_u16(buf, 28),
        rd_u8(buf, 30) != 0,
    )


def _parse_enter_leave(buf: List[UInt8]) raises -> EnterNotifyEvent:
    return EnterNotifyEvent(
        rd_u8(buf, 0),
        rd_u8(buf, 1),
        rd_u16(buf, 2),
        rd_u32(buf, 4),
        rd_u32(buf, 8),
        rd_u32(buf, 12),
        rd_u32(buf, 16),
        rd_i16(buf, 20),
        rd_i16(buf, 22),
        rd_i16(buf, 24),
        rd_i16(buf, 26),
        rd_u16(buf, 28),
        rd_u8(buf, 30),
        rd_u8(buf, 31),
    )


def _parse_focus(buf: List[UInt8]) raises -> FocusInEvent:
    return FocusInEvent(rd_u8(buf, 0), rd_u8(buf, 1), rd_u16(buf, 2), rd_u32(buf, 4), rd_u8(buf, 8))


def _rd_fp3232_vec(buf: List[UInt8], pos: Int, count: Int) raises -> List[Fp3232]:
    var bytes = count * 8
    if len(buf) - pos < bytes:
        raise _short()
    var out = List[Fp3232]()
    for i in range(count):
        var p = pos + 8 * i
        out.append(Fp3232(rd_i32(buf, p), rd_u32(buf, p + 4)))
    return out^


def _popcount_sum(masks: List[UInt32]) -> Int:
    var n = 0
    for i in range(len(masks)):
        var w = masks[i]
        while w != 0:
            n += Int(w & 1)
            w >>= 1
    return n


def _parse_generic_event(buf: List[UInt8], exts: ExtensionSet, has_xcb_full_sequence: Bool) raises -> Event:
    var extension = rd_u8(buf, 1)
    if not exts.xinput:
        return Event.Unknown(35)
    var xi2 = exts.xinput.value()
    if extension != xi2.major_opcode:
        return Event.Unknown(35)

    var sequence = rd_u16(buf, 2)
    var evtype = rd_u16(buf, 8)
    # CRITICAL `libxcb` invariant: `xcb_ge_generic_event_t` splices a 4-byte `full_sequence` at
    # byte offset 32..36, shifting all payload fields past byte 32 by +4 bytes compared to raw wire.
    var tail = 36 if has_xcb_full_sequence else 32

    if evtype == 1:
        return Event.XinputDeviceChanged(
            DeviceChangedEvent(sequence, rd_u16(buf, 10), rd_u32(buf, 12), rd_u16(buf, 18))
        )
    if evtype == 11:
        return Event.XinputHierarchy(HierarchyEvent(sequence, rd_u16(buf, 10), rd_u32(buf, 12)))
    if (evtype >= 4 and evtype <= 6) or (evtype >= 18 and evtype <= 20):
        if len(buf) < tail + 48:
            raise _short()
        var buttons_len = Int(rd_u16(buf, tail + 16))
        var valuators_len = Int(rd_u16(buf, tail + 18))
        var sourceid = rd_u16(buf, tail + 20)
        var flags = rd_u32(buf, tail + 24)
        var button_mask = rd_u32_vec(buf, tail + 48, buttons_len)
        var pos = tail + 48 + 4 * buttons_len
        var valuator_mask = rd_u32_vec(buf, pos, valuators_len)
        pos += 4 * valuators_len
        var axisvalues = _rd_fp3232_vec(buf, pos, _popcount_sum(valuator_mask))
        var dev = DeviceEvent(
            sequence,
            evtype,
            rd_u16(buf, 10),
            rd_u32(buf, 12),
            rd_u32(buf, 16),
            rd_u32(buf, 20),
            rd_u32(buf, 24),
            rd_u32(buf, 28),
            rd_i32(buf, tail),
            rd_i32(buf, tail + 4),
            rd_i32(buf, tail + 8),
            rd_i32(buf, tail + 12),
            sourceid,
            flags,
            button_mask^,
            valuator_mask^,
            axisvalues^,
        )
        if evtype == 4:
            return Event.XinputButtonPress(dev^)
        if evtype == 5:
            return Event.XinputButtonRelease(dev^)
        if evtype == 6:
            return Event.XinputMotion(dev^)
        if evtype == 18:
            return Event.XinputTouchBegin(dev^)
        if evtype == 19:
            return Event.XinputTouchUpdate(dev^)
        return Event.XinputTouchEnd(dev^)
    if evtype >= 7 and evtype <= 10:
        if len(buf) < tail + 40:
            raise _short()
        var enter = EnterEvent(
            sequence,
            evtype,
            rd_u16(buf, 10),
            rd_u32(buf, 12),
            rd_u16(buf, 16),
            rd_u8(buf, 18),
            rd_u8(buf, 19),
            rd_u32(buf, 20),
            rd_u32(buf, 24),
            rd_u32(buf, 28),
            rd_i32(buf, tail),
            rd_i32(buf, tail + 4),
            rd_i32(buf, tail + 8),
            rd_i32(buf, tail + 12),
            rd_u8(buf, tail + 16) != 0,
            rd_u8(buf, tail + 17) != 0,
        )
        if evtype == 7:
            return Event.XinputEnter(enter)
        if evtype == 8:
            return Event.XinputLeave(enter)
        if evtype == 9:
            return Event.XinputFocusIn(enter)
        return Event.XinputFocusOut(enter)
    if evtype >= 13 and evtype <= 17:
        if len(buf) < tail:
            raise _short()
        var valuators_len = Int(rd_u16(buf, 22))
        var valuator_mask = rd_u32_vec(buf, tail, valuators_len)
        var pos = tail + 4 * valuators_len
        var n_vals = _popcount_sum(valuator_mask)
        var axisvalues = _rd_fp3232_vec(buf, pos, n_vals)
        pos += 8 * n_vals
        var axisvalues_raw = _rd_fp3232_vec(buf, pos, n_vals)
        var raw = RawEvent(
            sequence,
            evtype,
            rd_u16(buf, 10),
            rd_u32(buf, 12),
            rd_u32(buf, 16),
            rd_u16(buf, 20),
            rd_u32(buf, 24),
            valuator_mask^,
            axisvalues^,
            axisvalues_raw^,
        )
        if evtype == 13:
            return Event.XinputRawKeyPress(raw^)
        if evtype == 14:
            return Event.XinputRawKeyRelease(raw^)
        if evtype == 15:
            return Event.XinputRawButtonPress(raw^)
        if evtype == 16:
            return Event.XinputRawButtonRelease(raw^)
        return Event.XinputRawMotion(raw^)
    return Event.Unknown(35)
