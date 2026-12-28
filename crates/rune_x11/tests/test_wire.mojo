# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-x11/src/tests.rs (offline parts)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Offline X11 wire tests: request length guard, truncated replies, aux packing, setup parse,
event round trips, XI2 libxcb full_sequence splice, extension event and reply decoding, WM_HINTS."""

from std.testing import TestSuite, assert_equal, assert_true, assert_false, assert_raises

from rune_x11.errors import X11Error, ERROR_KIND_ACCESS, ERROR_KIND_SHM_BAD_SEG
from rune_x11.events import Event, parse_event, parse_xcb_event
from rune_x11.ext_cache import ExtensionInformation, ExtensionSet
from rune_x11.ffi import checked_request_wire_len, STANDARD_MAX_REQUEST_BYTES
from rune_x11.extensions.misc import parse_pict_formats
from rune_x11.extensions.randr import parse_monitors, parse_output_info, parse_screen_resources
from rune_x11.extensions.xinput import parse_xi_query_device, parse_xi_list_properties
from rune_x11.extensions.xkb import (
    XKB_EVENT_TYPE_NEW_KEYBOARD_NOTIFY, XKB_EVENT_TYPE_MAP_NOTIFY, XKB_EVENT_TYPE_STATE_NOTIFY,
    XKB_MAP_PART_ALL, XKB_MAP_PART_KEY_SYMS, XKB_MAP_PART_KEY_TYPES, XKB_MAP_PART_KEY_ACTIONS,
    XKB_MAP_PART_KEY_BEHAVIORS, XKB_MAP_PART_MODIFIER_MAP, XKB_MAP_PART_EXPLICIT_COMPONENTS,
    XKB_MAP_PART_VIRTUAL_MODS, XKB_MAP_PART_VIRTUAL_MOD_MAP, XKB_ID_USE_CORE_KBD,
    encode_select_events_header,
)
from rune_x11.props import (
    WmHints, WmSizeHints, Position, AspectRatio, wm_hints_from_reply,
    ResourceDatabase, resource_database_load_default_sources, local_hostname,
)
from rune_x11.setup import Setup
from rune_x11.wire import rd_u16, rd_u32, wr_i16, wr_i32, wr_u16, wr_u32
from rune_x11.xproto.events import (
    ConfigureNotifyEvent, client_message_data32, client_message_new, client_message_to_raw,
    configure_notify_serialize, selection_notify_to_raw,
)
from rune_x11.xproto.replies import GetPropertyReply
from rune_x11.xproto.types import (
    CreateWindowAux, ConfigureWindowAux, CreateGCAux, EVENT_MASK_EXPOSURE, EVENT_MASK_KEY_PRESS,
    ATOM_WM_HINTS, MAPPING_NOTIFY_EVENT, MAPPING_MODIFIER, MAPPING_KEYBOARD, MAPPING_POINTER,
)


def _zeros(n: Int) -> List[UInt8]:
    return List[UInt8](length=n, fill=0)


def _t2(a: Int, b: Int) -> Tuple[Int32, Int32]:
    return (Int32(a), Int32(b))


def _ext(first_event: UInt8, first_error: UInt8, opcode: UInt8) -> ExtensionInformation:
    return ExtensionInformation(opcode, first_event, first_error)


def test_request_guard_accounts_for_padding_and_big_requests() raises:
    var empty = List[List[UInt8]]()
    var exact = List[List[UInt8]]()
    exact.append(_zeros(STANDARD_MAX_REQUEST_BYTES - 4))
    assert_equal(checked_request_wire_len(4, exact, STANDARD_MAX_REQUEST_BYTES), STANDARD_MAX_REQUEST_BYTES)

    var over = List[List[UInt8]]()
    over.append(_zeros(STANDARD_MAX_REQUEST_BYTES - 3))
    var raised = False
    try:
        _ = checked_request_wire_len(4, over, STANDARD_MAX_REQUEST_BYTES + 4)
    except:
        raised = True
    assert_true(raised)
    assert_equal(checked_request_wire_len(4, over, STANDARD_MAX_REQUEST_BYTES + 8), STANDARD_MAX_REQUEST_BYTES + 8)

    var five = List[List[UInt8]]()
    five.append(_zeros(5))
    raised = False
    try:
        _ = checked_request_wire_len(8, five, 12)
    except:
        raised = True
    assert_true(raised)
    assert_equal(checked_request_wire_len(8, five, 16), 16)
    _ = empty


def test_truncated_replies_fail() raises:
    var pf = _zeros(32)
    wr_u32(pf, 8, 0xFFFF_FFFF)
    var r1 = False
    try:
        _ = parse_pict_formats(pf)
    except:
        r1 = True
    assert_true(r1)

    var mon = _zeros(32)
    wr_u32(mon, 12, 0xFFFF_FFFF)
    var r2 = False
    try:
        _ = parse_monitors(mon)
    except:
        r2 = True
    assert_true(r2)

    var sr = _zeros(32)
    wr_u16(sr, 20, 0xFFFF)
    var r3 = False
    try:
        _ = parse_screen_resources(sr)
    except:
        r3 = True
    assert_true(r3)

    var qd = _zeros(32)
    wr_u16(qd, 8, 0xFFFF)
    var r4 = False
    try:
        _ = parse_xi_query_device(qd)
    except:
        r4 = True
    assert_true(r4)

    var setup = _zeros(40)
    setup[29] = 0xFF
    var r5 = False
    try:
        _ = Setup.parse(setup)
    except:
        r5 = True
    assert_true(r5)


def test_aux_packers_keep_ascending_bit_order() raises:
    var cw = CreateWindowAux()
    cw.cursor = Optional[UInt32](99)
    cw.colormap = Optional[UInt32](77)
    cw.event_mask = Optional[UInt32](EVENT_MASK_EXPOSURE | EVENT_MASK_KEY_PRESS)
    cw.override_redirect = Optional[UInt32](1)
    cw.background_pixel = Optional[UInt32](0x112233)
    var packed = cw.pack()
    assert_equal(packed[0], (1 << 1) | (1 << 9) | (1 << 11) | (1 << 13) | (1 << 14))
    assert_equal(len(packed[1]), 5)
    assert_equal(packed[1][0], 0x112233)
    assert_equal(packed[1][4], 99)

    var cfg = ConfigureWindowAux()
    cfg.stack_mode = Optional[UInt8](0)
    cfg.height = Optional[UInt32](600)
    cfg.x = Optional[Int32](-10)
    cfg.width = Optional[UInt32](800)
    var cp = cfg.pack()
    assert_equal(cp[0], (1 << 0) | (1 << 2) | (1 << 3) | (1 << 6))
    assert_equal(cp[1][0], UInt32(0xFFFF_FFF6))
    assert_equal(cp[1][3], 0)

    var gc = CreateGCAux()
    gc.graphics_exposures = Optional[UInt32](0)
    var gp = gc.pack()
    assert_equal(gp[0], UInt32(1) << 16)
    assert_equal(len(gp[1]), 1)


def test_configure_notify_round_trip() raises:
    var cfg = ConfigureNotifyEvent(22, 19, 100, 101, 102, -24, 48, 1280, 720, 2, True)
    var wire = configure_notify_serialize(cfg)
    var parsed = parse_event(wire, ExtensionSet())
    var ok: Bool
    match parsed:
        case Event.ConfigureNotify(c):
            ok = c.window == 101 and c.x == -24 and c.width == 1280 and c.override_redirect
            assert_equal(c.sequence, 19)
        case _:
            ok = False
    assert_true(ok)


def test_client_message_round_trip() raises:
    var cm = client_message_new(32, 7, 88, client_message_data32([1, 2, 3, 4, 5]))
    var wire = client_message_to_raw(cm)
    var ok: Bool
    match parse_event(wire, ExtensionSet()):
        case Event.ClientMessage(got):
            ok = got.window == 7 and got.type_ == 88
            var words = List[UInt32]()
            for i in range(5):
                words.append(UInt32(got.data[i * 4]) | (UInt32(got.data[i * 4 + 1]) << 8) | (UInt32(got.data[i * 4 + 2]) << 16) | (UInt32(got.data[i * 4 + 3]) << 24))
            assert_equal(words[0], 1)
            assert_equal(words[4], 5)
        case _:
            ok = False
    assert_true(ok)


def test_access_error_and_shm_kind() raises:
    var exts = ExtensionSet()
    exts.shm = Optional[ExtensionInformation](_ext(65, 128, 130))
    var buf = _zeros(32)
    buf[0] = 0
    buf[1] = 10
    wr_u16(buf, 2, 42)
    wr_u32(buf, 4, 0xDEADBEEF)
    wr_u16(buf, 8, 1)
    buf[10] = 33
    var ok: Bool
    match parse_xcb_event(buf, exts):
        case Event.Error(e):
            ok = e.error_kind == ERROR_KIND_ACCESS and e.sequence == 42 and e.major_opcode == 33
        case _:
            ok = False
    assert_true(ok)
    buf[1] = 128
    var shm_ok: Bool
    match parse_xcb_event(buf, exts):
        case Event.Error(e):
            shm_ok = e.error_kind == ERROR_KIND_SHM_BAD_SEG
        case _:
            shm_ok = False
    assert_true(shm_ok)


def test_xi2_motion_respects_full_sequence_splice() raises:
    var exts = ExtensionSet()
    exts.xinput = Optional[ExtensionInformation](_ext(0, 0, 131))
    var dev = _zeros(108)
    dev[0] = 35
    dev[1] = 131
    wr_u16(dev, 2, 77)
    wr_u32(dev, 4, 18)
    wr_u16(dev, 8, 6)
    wr_u16(dev, 10, 2)
    wr_u32(dev, 12, 12345)
    wr_u32(dev, 24, 0x5555)
    wr_u32(dev, 32, 0xCAFEBABE)
    var t = 36
    wr_i32(dev, t + 8, 100 << 16)
    wr_i32(dev, t + 12, 200 << 16)
    wr_u16(dev, t + 16, 1)
    wr_u16(dev, t + 18, 1)
    wr_u16(dev, t + 20, 9)
    wr_u32(dev, t + 24, 1 << 16)
    wr_u32(dev, t + 48, 0b10)
    wr_u32(dev, t + 52, (1 << 2) | (1 << 3))
    wr_i32(dev, t + 56, 15)
    wr_u32(dev, t + 60, 0x8000_0000)
    wr_i32(dev, t + 64, -3)
    wr_u32(dev, t + 68, 0)
    var ok: Bool
    match parse_xcb_event(dev, exts):
        case Event.XinputMotion(m):
            ok = (
                m.sequence == 77 and m.deviceid == 2 and m.event == 0x5555
                and m.event_x == 100 << 16 and m.event_y == 200 << 16 and m.sourceid == 9
                and (m.flags & (1 << 16)) != 0 and m.valuator_mask[0] == ((1 << 2) | (1 << 3))
                and len(m.axisvalues) == 2 and m.axisvalues[0].integral == 15
                and m.axisvalues[0].frac == 0x8000_0000 and m.axisvalues[1].integral == -3
            )
        case _:
            ok = False
    assert_true(ok)


def test_xi2_raw_motion_skips_full_sequence() raises:
    var exts = ExtensionSet()
    exts.xinput = Optional[ExtensionInformation](_ext(0, 0, 131))
    var raw = _zeros(72)
    raw[0] = 35
    raw[1] = 131
    wr_u16(raw, 2, 88)
    wr_u32(raw, 4, 9)
    wr_u16(raw, 8, 17)
    wr_u16(raw, 10, 4)
    wr_u32(raw, 12, 54321)
    wr_u16(raw, 20, 11)
    wr_u16(raw, 22, 1)
    wr_u32(raw, 32, 0xFFFF_FFFF)
    wr_u32(raw, 36, 0b11)
    wr_i32(raw, 40, 1)
    wr_i32(raw, 48, 2)
    wr_i32(raw, 56, 10)
    wr_i32(raw, 64, -20)
    var ok: Bool
    match parse_xcb_event(raw, exts):
        case Event.XinputRawMotion(r):
            ok = (
                r.deviceid == 4 and r.valuator_mask[0] == 0b11 and len(r.axisvalues) == 2
                and r.axisvalues_raw[0].integral == 10 and r.axisvalues_raw[1].integral == -20
            )
        case _:
            ok = False
    assert_true(ok)


def test_extension_events_and_replies() raises:
    var exts = ExtensionSet()
    exts.xkb = Optional[ExtensionInformation](_ext(85, 137, 135))
    var xk = _zeros(32)
    xk[0] = 85
    xk[1] = 2
    wr_u16(xk, 2, 12)
    xk[10] = 0x05
    wr_i16(xk, 14, 1)
    xk[18] = 2
    var ok: Bool
    match parse_xcb_event(xk, exts):
        case Event.XkbStateNotify(s):
            ok = s.base_mods == 0x05 and s.base_group == 1 and s.locked_group == 2
        case _:
            ok = False
    assert_true(ok)

    var out = _zeros(48)
    wr_u32(out, 12, 77)
    wr_u16(out, 26, 1)
    wr_u16(out, 28, 1)
    wr_u16(out, 34, 4)
    wr_u32(out, 36, 77)
    wr_u32(out, 40, 1001)
    out[44] = 68
    out[45] = 80
    out[46] = 45
    out[47] = 49
    var oi = parse_output_info(out)
    assert_equal(oi.crtc, 77)
    assert_equal(oi.modes[0], 1001)
    assert_equal(len(oi.name), 4)

    var qd = _zeros(92)
    wr_u16(qd, 8, 1)
    wr_u16(qd, 32, 5)
    wr_u16(qd, 38, 2)
    wr_u16(qd, 40, 4)
    qd[44] = 109
    qd[45] = 105
    qd[46] = 99
    qd[47] = 101
    wr_u16(qd, 48, 99)
    wr_u16(qd, 50, 2)
    wr_u16(qd, 56, 3)
    wr_u16(qd, 58, 6)
    wr_u16(qd, 60, 5)
    wr_u16(qd, 62, 3)
    wr_u16(qd, 64, 1)
    wr_i32(qd, 72, 15)
    var parsed = parse_xi_query_device(qd)
    assert_true(parsed.infos[0].classes[1].has_scroll)
    assert_equal(parsed.infos[0].classes[1].scroll.number, 3)
    assert_equal(parsed.infos[0].classes[1].scroll.increment.integral, 15)


def test_wm_hints_legacy_and_standard() raises:
    var val = _zeros(36)
    wr_u32(val, 0, 1)
    wr_u32(val, 4, 1)
    var prop = GetPropertyReply(32, 0, 9, 35, 0, 9, val^)
    var h = wm_hints_from_reply(prop)
    assert_true(Bool(h))
    assert_false(h.value().urgent)
    assert_false(Bool(h.value().window_group))


def test_wm_size_hints_words() raises:
    var hints = WmSizeHints()
    hints.min_size = Optional[Tuple[Int32, Int32]](_t2(320, 240))
    hints.max_size = Optional[Tuple[Int32, Int32]](_t2(1920, 1080))
    hints.aspect = Optional[Tuple[AspectRatio, AspectRatio]](
        (AspectRatio(16, 9), AspectRatio(16, 9))
    )
    var w = hints.to_words()
    assert_equal(w[0], (1 << 4) | (1 << 5) | (1 << 7))
    assert_equal(w[5], 320)
    assert_equal(w[6], 240)
    assert_equal(w[11], 16)
    assert_equal(w[14], 9)


def _s(o: Optional[String]) -> String:
    if o:
        return o.value()
    return String("<none>")


def _b(text: String) -> List[UInt8]:
    var out = List[UInt8]()
    for c in text.as_bytes():
        out.append(c)
    return out^


def _words_reply(words: List[UInt32]) -> GetPropertyReply:
    var value = List[UInt8]()
    for w in words:
        var b = _zeros(4)
        wr_u32(b, 0, w)
        for k in range(4):
            value.append(b[k])
    return GetPropertyReply(32, 1, UInt32(len(words)), ATOM_WM_HINTS, 0, UInt32(len(words)), value^)


def test_properties_and_resource_db_and_hostname_work() raises:
    var hints = WmSizeHints()
    hints.min_size = Optional[Tuple[Int32, Int32]](_t2(320, 240))
    hints.max_size = Optional[Tuple[Int32, Int32]](_t2(1920, 1080))
    hints.aspect = Optional[Tuple[AspectRatio, AspectRatio]](
        (AspectRatio(16, 9), AspectRatio(16, 9))
    )
    var words = hints.to_words()
    assert_equal(words[0], (1 << 4) | (1 << 5) | (1 << 7))
    assert_equal(words[5], 320)
    assert_equal(words[6], 240)
    assert_equal(words[11], 16)
    assert_equal(words[12], 9)
    assert_equal(words[13], 16)
    assert_equal(words[14], 9)

    var raw = List[UInt32](length=9, fill=0)
    raw[0] = 1
    raw[1] = 1
    var prop = _words_reply(raw)
    var opt_wmh = wm_hints_from_reply(prop)
    var wmh = opt_wmh.take()
    assert_false(wmh.urgent)
    wmh.urgent = True
    var encoded = wmh.to_words()
    assert_equal(encoded[0], 1 | (1 << 8))
    assert_equal(encoded[1], 1)

    var db = ResourceDatabase.new_from_data(
        _b("! comment\nXft.dpi: 96\n*dpi: 144\nXcursor.theme: Adwaita\nXft.dpi: 192\n")
    )
    assert_equal(_s(db.get_string("Xft.dpi", "")), "192")
    assert_equal(_s(db.get_string("Xcursor.theme", "Xcursor.Theme")), "Adwaita")
    assert_equal(_s(db.get_string("foo.bar.dpi", "")), "144")

    # Xrm specificity: explicit tight name match beats a later loose wildcard.
    var spec = ResourceDatabase.new_from_data(_b("Xft.dpi: 144\n*dpi: 96\nXft*rgba: rgb\nXft.rgba: bgr\n"))
    assert_equal(_s(spec.get_string("Xft.dpi", "")), "144")
    assert_equal(_s(spec.get_string("Xft.rgba", "")), "bgr")
    assert_equal(_s(spec.get_string("Other.dpi", "")), "96")

    # Equal specificity tie-breaks to the later entry; tight name > tight class > ?.
    var prec = ResourceDatabase.new_from_data(
        _b("?.dpi: 72\nXftClass.dpi: 120\nXft.dpi: 144\nXft.dpi: 168\n*dpi: 96\n")
    )
    assert_equal(_s(prec.get_string("Xft.dpi", "XftClass.Dpi")), "168")
    var class_vs_q = ResourceDatabase.new_from_data(_b("XftClass.dpi: 120\n?.dpi: 72\n"))
    assert_equal(_s(class_vs_q.get_string("Other.dpi", "XftClass.Dpi")), "120")

    # Trailing wildcard without component is ignored.
    var trailing = ResourceDatabase.new_from_data(_b("Xft*: 99\n"))
    assert_equal(_s(trailing.get_string("Xft.dpi", "")), "<none>")

    var host = local_hostname()
    assert_true(Bool(host) and host.value().byte_length() > 0)


def _fs_default(path: String) -> Optional[List[UInt8]]:
    if path == "/h/.Xresources":
        return Optional[List[UInt8]](_b("Xft.dpi: 96\n"))
    if path == "/h/.Xdefaults":
        return Optional[List[UInt8]](_b("Xft.dpi: 72\n"))
    if path == "/h/.Xdefaults-workstation":
        return Optional[List[UInt8]](_b("Xcursor.size: 32\n"))
    return None


def _fs_no_resources(path: String) -> Optional[List[UInt8]]:
    if path == "/h/.Xdefaults":
        return Optional[List[UInt8]](_b("Xft.dpi: 120\nXcursor.theme: Breeze\n"))
    if path == "/h/.Xdefaults-workstation":
        return Optional[List[UInt8]](_b("Xcursor.theme: Adwaita\n"))
    return None


def _fs_xenvironment(path: String) -> Optional[List[UInt8]]:
    if path == "/h/.Xresources":
        return Optional[List[UInt8]](_b("Xft.dpi: 108\n"))
    if path == "/h/custom.xenv":
        return Optional[List[UInt8]](_b("Xft.dpi: 192\n"))
    if path == "/h/.Xdefaults-workstation":
        return Optional[List[UInt8]](_b("Xft.dpi: 48\nXcursor.size: 64\n"))
    return None


def test_xrm_default_sources_follow_xdefaults_and_xenvironment_precedence() raises:
    # 1. RESOURCE_MANAGER wins over .Xresources/.Xdefaults; .Xdefaults-<host> merges when XENVIRONMENT unset.
    var db1 = resource_database_load_default_sources(
        _b("Xft.dpi: 144\n"),
        Optional[String]("/h"),
        None,
        Optional[String]("workstation"),
        _fs_default,
    )
    assert_equal(_s(db1.get_string("Xft.dpi", "")), "144")
    assert_equal(_s(db1.get_string("Xcursor.size", "")), "32")

    # 2. Absent RESOURCE_MANAGER and .Xresources -> falls back to .Xdefaults + .Xdefaults-<host>.
    var db2 = resource_database_load_default_sources(
        List[UInt8](),
        Optional[String]("/h"),
        None,
        Optional[String]("workstation"),
        _fs_no_resources,
    )
    assert_equal(_s(db2.get_string("Xft.dpi", "")), "120")
    assert_equal(_s(db2.get_string("Xcursor.theme", "")), "Adwaita")

    # 3. When XENVIRONMENT is set, it is read instead of .Xdefaults-<host>.
    var db3 = resource_database_load_default_sources(
        List[UInt8](),
        Optional[String]("/h"),
        Optional[String]("/h/custom.xenv"),
        Optional[String]("workstation"),
        _fs_xenvironment,
    )
    assert_equal(_s(db3.get_string("Xft.dpi", "")), "192")
    assert_equal(_s(db3.get_string("Xcursor.size", "")), "<none>")


def test_wm_hints_accepts_8_word_legacy_and_9_word_properties() raises:
    # 7 words: too short -> None
    var seven = List[UInt32](length=7, fill=0)
    assert_false(Bool(wm_hints_from_reply(_words_reply(seven))))

    # 8 words (legacy ICCCM pre-R4): accepted, window_group is None, WINDOW_GROUP_HINT cleared
    var legacy = List[UInt32]()
    legacy.append(UInt32(1 | (1 << 6)))
    legacy.append(1)
    for _ in range(6):
        legacy.append(0)
    var opt_legacy = wm_hints_from_reply(_words_reply(legacy))
    var parsed_legacy = opt_legacy.take()
    assert_false(Bool(parsed_legacy.window_group))
    assert_false(parsed_legacy.urgent)
    parsed_legacy.urgent = True
    var out_legacy = parsed_legacy.to_words()
    assert_equal(out_legacy[0], 1 | (1 << 8))  # WINDOW_GROUP_HINT cleared, XUrgencyHint set
    assert_equal(out_legacy[1], 1)
    assert_equal(out_legacy[8], 0)

    # 9 words: preserves window_group
    var full = List[UInt32]()
    full.append(UInt32(1 | (1 << 6)))
    full.append(1)
    for _ in range(6):
        full.append(0)
    full.append(0x1234)
    var opt_full = wm_hints_from_reply(_words_reply(full))
    var parsed_full = opt_full.take()
    assert_true(Bool(parsed_full.window_group))
    assert_equal(parsed_full.window_group.value(), 0x1234)
    assert_equal(parsed_full.to_words()[8], 0x1234)
    assert_equal(parsed_full.to_words()[0] & (1 << 6), 1 << 6)


def test_xkb_select_events_header_and_mapping_notify_decode_correctly() raises:
    var all_parts = (
        XKB_MAP_PART_KEY_TYPES | XKB_MAP_PART_KEY_SYMS | XKB_MAP_PART_MODIFIER_MAP
        | XKB_MAP_PART_EXPLICIT_COMPONENTS | XKB_MAP_PART_KEY_ACTIONS | XKB_MAP_PART_KEY_BEHAVIORS
        | XKB_MAP_PART_VIRTUAL_MODS | XKB_MAP_PART_VIRTUAL_MOD_MAP
    )
    assert_equal(XKB_MAP_PART_ALL, all_parts)
    assert_equal(XKB_MAP_PART_ALL, UInt16(0x00FF))

    var events = (
        XKB_EVENT_TYPE_NEW_KEYBOARD_NOTIFY | XKB_EVENT_TYPE_MAP_NOTIFY | XKB_EVENT_TYPE_STATE_NOTIFY
    )
    var hdr = encode_select_events_header(
        135, XKB_ID_USE_CORE_KBD, 0, events, XKB_MAP_PART_ALL, XKB_MAP_PART_ALL
    )
    assert_equal(hdr[0], 135)
    assert_equal(hdr[1], 1)
    assert_equal(rd_u16(hdr, 4), 0x0100)
    assert_equal(rd_u16(hdr, 6), 0x0007)
    assert_equal(rd_u16(hdr, 8), 0x0000)
    assert_equal(rd_u16(hdr, 10), 0x0007)
    assert_equal(rd_u16(hdr, 12), 0x00FF)
    assert_equal(rd_u16(hdr, 14), 0x00FF)

    var exts = ExtensionSet()
    exts.xkb = Optional[ExtensionInformation](ExtensionInformation(135, 85, 137))
    var cases = List[Tuple[UInt8, UInt8, UInt8, UInt8]]()
    cases.append((MAPPING_NOTIFY_EVENT, MAPPING_MODIFIER, UInt8(0), UInt8(0)))
    cases.append((MAPPING_NOTIFY_EVENT, MAPPING_KEYBOARD, UInt8(255), UInt8(1)))
    cases.append((MAPPING_NOTIFY_EVENT | 0x80, MAPPING_POINTER, UInt8(0), UInt8(0)))
    for c in cases:
        var raw_type = c[0]
        var req = c[1]
        var first = c[2]
        var count = c[3]
        var raw = _zeros(32)
        raw[0] = raw_type
        wr_u16(raw, 2, 42)
        raw[4] = req
        raw[5] = first
        raw[6] = count
        match parse_xcb_event(raw, exts):
            case Event.MappingNotify(ev):
                assert_equal(ev.response_type, raw_type)
                assert_equal(ev.sequence, 42)
                assert_equal(ev.request, req)
                assert_equal(ev.first_keycode, first)
                assert_equal(ev.count, count)
            case _:
                raise Error("expected MappingNotify")

    var xkb_nkn = _zeros(32)
    xkb_nkn[0] = 85
    xkb_nkn[1] = 0
    wr_u16(xkb_nkn, 2, 7)
    wr_u32(xkb_nkn, 4, 99)
    xkb_nkn[8] = 3
    match parse_xcb_event(xkb_nkn, exts):
        case Event.XkbNewKeyboardNotify(ev):
            assert_equal(ev.sequence, 7)
            assert_equal(ev.time, 99)
            assert_equal(ev.device_id, 3)
        case _:
            raise Error("expected XkbNewKeyboardNotify")

    var xkb_map = xkb_nkn.copy()
    xkb_map[1] = 1
    match parse_xcb_event(xkb_map, exts):
        case Event.XkbMapNotify(ev):
            assert_equal(ev.sequence, 7)
            assert_equal(ev.time, 99)
            assert_equal(ev.device_id, 3)
        case _:
            raise Error("expected XkbMapNotify")


def test_parse_xi_list_properties_valid_empty_and_truncated() raises:
    var buf = _zeros(32 + 12)
    wr_u16(buf, 8, 3)
    wr_u32(buf, 32, 101)
    wr_u32(buf, 36, 202)
    wr_u32(buf, 40, 303)
    var parsed = parse_xi_list_properties(buf)
    assert_equal(len(parsed.properties), 3)
    assert_equal(parsed.properties[0], 101)
    assert_equal(parsed.properties[1], 202)
    assert_equal(parsed.properties[2], 303)

    var empty = _zeros(32)
    assert_equal(len(parse_xi_list_properties(empty).properties), 0)

    with assert_raises():
        _ = parse_xi_list_properties(_zeros(31))
    # Count says 3 properties but only 11 bytes follow the header.
    var truncated = _zeros(43)
    wr_u16(truncated, 8, 3)
    with assert_raises():
        _ = parse_xi_list_properties(truncated)

    var overflow = _zeros(32)
    wr_u16(overflow, 8, 65535)
    with assert_raises():
        _ = parse_xi_list_properties(overflow)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
