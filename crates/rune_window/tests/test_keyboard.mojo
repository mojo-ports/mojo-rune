# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-window/src/keyboard_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Keyboard unit tests: modifiers, smol_str, key events, scancode tables and named keys."""

from std.testing import assert_equal, assert_false, assert_true, TestSuite
from rune_core.key_code import KeyCode
from rune_window.event_state import ElementState
from rune_window.keyboard import (
    Key,
    KeyEvent,
    KeyLocation,
    Modifiers,
    ModifiersKeyState,
    ModifiersKeys,
    ModifiersState,
    NativeKey,
    NativeKeyCode,
    PhysicalKey,
    from_evdev_scancode,
    from_macos_scancode,
    from_win32_scancode,
    from_xkb_keycode,
    key_code_from_scancode,
    key_code_to_scancode,
    to_evdev_scancode,
    to_macos_scancode,
    to_win32_scancode,
    to_win32_scancode_with_layout,
)
from rune_window.named_key import NamedKey
from rune_window.smol_str import SmolStr


def expect_some(value: Optional[UInt32], want: UInt32) -> Bool:
    return Bool(value) and value.value() == want


def expect_none(value: Optional[UInt32]) -> Bool:
    return not value


def modifier_query(state: ModifiersState, index: Int) -> Bool:
    if index == 0:
        return state.shift_key()
    if index == 1:
        return state.control_key()
    if index == 2:
        return state.alt_key()
    if index == 3:
        return state.super_key()
    if index == 4:
        return state.caps_lock()
    if index == 5:
        return state.num_lock()
    if index == 6:
        return state.scroll_lock()
    if index == 7:
        return state.alt_graph()
    if index == 8:
        return state.hyper_key()
    return state.xkb_meta_key()


def test_modifiers_state_all_ten_bits_are_distinct_and_queried_accurately() raises:
    var flags: List[UInt32] = [
        ModifiersState.SHIFT,
        ModifiersState.CONTROL,
        ModifiersState.ALT,
        ModifiersState.SUPER,
        ModifiersState.CAPS_LOCK,
        ModifiersState.NUM_LOCK,
        ModifiersState.SCROLL_LOCK,
        ModifiersState.ALT_GRAPH,
        ModifiersState.HYPER,
        ModifiersState.XKB_META,
    ]
    var combined = ModifiersState()
    for i in range(len(flags)):
        var flag = ModifiersState(flags[i])
        assert_true(flag.bits_value() != 0)
        assert_true((combined & flag).is_empty(), "duplicate modifier bit")
        combined = combined | flag
        assert_true(modifier_query(flag, i))
        for j in range(len(flags)):
            assert_equal(modifier_query(flag, j), i == j)
    assert_true(combined == ModifiersState(ModifiersState.SHIFT | ModifiersState.CONTROL | ModifiersState.ALT
        | ModifiersState.SUPER | ModifiersState.CAPS_LOCK | ModifiersState.NUM_LOCK
        | ModifiersState.SCROLL_LOCK | ModifiersState.ALT_GRAPH | ModifiersState.HYPER
        | ModifiersState.XKB_META))


def test_modifiers_sided_keys_and_from_state() raises:
    var mods = Modifiers(
        ModifiersState(ModifiersState.SHIFT | ModifiersState.SUPER),
        ModifiersKeys(ModifiersKeys.LSHIFT | ModifiersKeys.RSUPER),
    )
    assert_true(mods.state == ModifiersState(ModifiersState.SHIFT | ModifiersState.SUPER))
    assert_true(mods.lshift_state() == ModifiersKeyState.Pressed)
    assert_true(mods.rshift_state() == ModifiersKeyState.Unknown)
    assert_true(mods.lsuper_state() == ModifiersKeyState.Unknown)
    assert_true(mods.rsuper_state() == ModifiersKeyState.Pressed)

    var plain = Modifiers.from_state(ModifiersState(ModifiersState.ALT_GRAPH))
    assert_true(plain.state.alt_graph())
    assert_true(plain.lalt_state() == ModifiersKeyState.Unknown)


def test_smol_str_inline_and_heap_behavior() raises:
    var space = SmolStr.new_inline(" ")
    assert_equal(space.as_str(), " ")
    assert_true(space == " ")
    assert_equal(space.len(), 1)
    assert_false(space.is_empty())
    assert_true(SmolStr().is_empty())

    var long_src = "this string is definitely longer than twenty-three bytes"
    var long = SmolStr.new(long_src)
    var long_from_string = SmolStr.new(String(long_src))
    assert_true(long == long_from_string)
    assert_true(long == long_src)
    assert_equal(long.as_str(), long_src)

    var seen = List[SmolStr]()
    seen.append(space.copy())
    seen.append(long.copy())
    var found_space = False
    var found_long = False
    for item in seen:
        if item == " ":
            found_space = True
        if item == long_src:
            found_long = True
    assert_true(found_space and found_long)


def test_key_event_modifier_supplement_and_key_helpers() raises:
    assert_true(NamedKey.Enter.to_text().value() == "\r")
    assert_true(NamedKey.Tab.to_text().value() == "\t")
    assert_true(NamedKey.Space.to_text().value() == " ")
    assert_true(NamedKey.Escape.to_text().value() == "\x1b")
    assert_true(NamedKey.Backspace.to_text().value() == "\x08")
    assert_false(Bool(NamedKey.Meta.to_text()))
    assert_false(Bool(NamedKey.Hyper.to_text()))
    for named in [
        NamedKey.Enter,
        NamedKey.Tab,
        NamedKey.Space,
        NamedKey.Escape,
        NamedKey.ArrowLeft,
        NamedKey.AltGraph,
        NamedKey.Control,
        NamedKey.Super,
        NamedKey.Hyper,
        NamedKey.Meta,
        NamedKey.CapsLock,
        NamedKey.F1,
        NamedKey.F12,
        NamedKey.F35,
        NamedKey.MediaPlayPause,
        NamedKey.TVInputHDMI1,
        NamedKey.BrowserBack,
    ]:
        assert_true(NamedKey.from_name(named.name()).value() == named)

    var key = Key.character("a")
    assert_true(key.to_text().value() == "a")
    assert_true(key == Key.character("a"))

    var event = KeyEvent(
        PhysicalKey.Code(KeyCode.KeyC),
        Key.character("c"),
        None,
        KeyLocation.Standard,
        ElementState.Pressed,
        False,
        SmolStr.new_inline("\x03"),
        Key.character("c"),
    )
    # Fields are read directly; the upstream extension trait is not needed in Mojo.
    assert_true(event.text_with_all_modifiers.value() == "\x03")
    assert_true(event.key_without_modifiers == Key.character("c"))


def test_win32_scancode_round_trips_aliases_and_korean_layout() raises:
    var samples: List[KeyCode] = [
        KeyCode.Escape,
        KeyCode.KeyA,
        KeyCode.KeyZ,
        KeyCode.Enter,
        KeyCode.Space,
        KeyCode.ArrowUp,
        KeyCode.SuperLeft,
        KeyCode.SuperRight,
        KeyCode.NumpadEnter,
        KeyCode.F12,
        KeyCode.PrintScreen,
        KeyCode.Pause,
    ]
    for key in samples:
        var sc = to_win32_scancode(PhysicalKey.Code(key))
        assert_true(Bool(sc))
        assert_true(from_win32_scancode(sc.value()) == PhysicalKey.Code(key))
    assert_true(from_win32_scancode(0x0054) == PhysicalKey.Code(KeyCode.PrintScreen))
    assert_true(from_win32_scancode(0xe046) == PhysicalKey.Code(KeyCode.Pause))

    # Layout-agnostic Lang1/Lang2 return None, while the layout-aware helper resolves Japanese vs Korean.
    assert_true(expect_none(to_win32_scancode(PhysicalKey.Code(KeyCode.Lang1))))
    assert_true(expect_none(to_win32_scancode(PhysicalKey.Code(KeyCode.Lang2))))
    assert_true(expect_some(to_win32_scancode_with_layout(PhysicalKey.Code(KeyCode.Lang1), False), 0x0072))
    assert_true(expect_some(to_win32_scancode_with_layout(PhysicalKey.Code(KeyCode.Lang1), True), 0xe0f2))
    assert_true(expect_some(to_win32_scancode_with_layout(PhysicalKey.Code(KeyCode.Lang2), False), 0x0071))
    assert_true(expect_some(to_win32_scancode_with_layout(PhysicalKey.Code(KeyCode.Lang2), True), 0xe0f1))
    assert_true(from_win32_scancode(0x0072) == PhysicalKey.Code(KeyCode.Lang1))
    assert_true(from_win32_scancode(0xe0f2) == PhysicalKey.Code(KeyCode.Lang1))
    assert_true(from_win32_scancode(0x0071) == PhysicalKey.Code(KeyCode.Lang2))
    assert_true(from_win32_scancode(0xe0f1) == PhysicalKey.Code(KeyCode.Lang2))

    assert_true(from_win32_scancode(0x1234) == PhysicalKey.Unidentified(NativeKeyCode.Windows(0x1234)))
    assert_true(expect_some(to_win32_scancode(PhysicalKey.Unidentified(NativeKeyCode.Windows(0x1234))), 0x1234))


def test_macos_scancode_round_trips_and_iso_alias() raises:
    var keys: List[KeyCode] = [
        KeyCode.KeyA,
        KeyCode.KeyS,
        KeyCode.Enter,
        KeyCode.Escape,
        KeyCode.Space,
        KeyCode.Tab,
        KeyCode.SuperLeft,
        KeyCode.SuperRight,
        KeyCode.CapsLock,
        KeyCode.Fn,
        KeyCode.Backquote,
        KeyCode.ArrowLeft,
        KeyCode.F20,
    ]
    for key in keys:
        var sc = to_macos_scancode(PhysicalKey.Code(key))
        assert_true(Bool(sc))
        assert_true(from_macos_scancode(sc.value()) == PhysicalKey.Code(key))
    assert_true(from_macos_scancode(0x0A) == PhysicalKey.Code(KeyCode.Backquote))
    assert_true(from_macos_scancode(0xFF) == PhysicalKey.Unidentified(NativeKeyCode.MacOS(0xFF)))
    assert_true(expect_some(to_macos_scancode(PhysicalKey.Unidentified(NativeKeyCode.MacOS(0xFF))), 0xFF))


def test_evdev_and_xkb_scancode_round_trips() raises:
    var keys: List[KeyCode] = [
        KeyCode.Escape,
        KeyCode.Digit1,
        KeyCode.KeyW,
        KeyCode.Enter,
        KeyCode.ControlLeft,
        KeyCode.ControlRight,
        KeyCode.SuperLeft,
        KeyCode.ArrowDown,
        KeyCode.MediaPlayPause,
        KeyCode.F24,
    ]
    for key in keys:
        var sc = to_evdev_scancode(PhysicalKey.Code(key))
        assert_true(Bool(sc))
        assert_true(from_evdev_scancode(sc.value()) == PhysicalKey.Code(key))
        assert_true(from_xkb_keycode(sc.value() + 8) == PhysicalKey.Code(key))
    assert_true(from_evdev_scancode(0) == PhysicalKey.Unidentified(NativeKeyCode.Xkb(0)))
    assert_true(from_evdev_scancode(240) == PhysicalKey.Unidentified(NativeKeyCode.Unidentified()))
    assert_true(expect_some(to_evdev_scancode(PhysicalKey.Unidentified(NativeKeyCode.Unidentified())), 240))
    assert_true(expect_some(to_evdev_scancode(PhysicalKey.Unidentified(NativeKeyCode.Xkb(512))), 512))


def test_active_target_scancode_trait_round_trips_common_keys() raises:
    var keys: List[KeyCode] = [KeyCode.KeyA, KeyCode.Space, KeyCode.Escape, KeyCode.Enter]
    for key in keys:
        var sc = key_code_to_scancode(key)
        assert_true(Bool(sc))
        assert_true(PhysicalKey.from_scancode(sc.value()) == PhysicalKey.Code(key))
        assert_true(key_code_from_scancode(sc.value()) == PhysicalKey.Code(key))
    var web_key = NativeKey.Web(SmolStr.new_inline("CustomKey"))
    assert_true(Key.Unidentified(web_key.copy()) == Key.Unidentified(web_key.copy()))
    assert_true(NativeKey.from_native_key_code(NativeKeyCode.Xkb(42)) == NativeKey.Xkb(42))


def test_named_key_packed_names_round_trip_and_reject_unknown() raises:
    var all: List[String] = [
        "AVRInput",
        "AVRPower",
        "Accept",
        "Again",
        "AllCandidates",
        "Alphanumeric",
        "Alt",
        "AltGraph",
        "AppSwitch",
        "ArrowDown",
        "ArrowLeft",
        "ArrowRight",
        "ArrowUp",
        "Attn",
        "AudioBalanceLeft",
        "AudioBalanceRight",
        "AudioBassBoostDown",
        "AudioBassBoostToggle",
        "AudioBassBoostUp",
        "AudioFaderFront",
        "AudioFaderRear",
        "AudioSurroundModeNext",
        "AudioTrebleDown",
        "AudioTrebleUp",
        "AudioVolumeDown",
        "AudioVolumeMute",
        "AudioVolumeUp",
        "Backspace",
        "BrightnessDown",
        "BrightnessUp",
        "BrowserBack",
        "BrowserFavorites",
        "BrowserForward",
        "BrowserHome",
        "BrowserRefresh",
        "BrowserSearch",
        "BrowserStop",
        "Call",
        "Camera",
        "CameraFocus",
        "Cancel",
        "CapsLock",
        "ChannelDown",
        "ChannelUp",
        "Clear",
        "Close",
        "ClosedCaptionToggle",
        "CodeInput",
        "ColorF0Red",
        "ColorF1Green",
        "ColorF2Yellow",
        "ColorF3Blue",
        "ColorF4Grey",
        "ColorF5Brown",
        "Compose",
        "ContextMenu",
        "Control",
        "Convert",
        "Copy",
        "CrSel",
        "Cut",
        "DVR",
        "Delete",
        "Dimmer",
        "DisplaySwap",
        "Eisu",
        "Eject",
        "End",
        "EndCall",
        "Enter",
        "EraseEof",
        "Escape",
        "ExSel",
        "Execute",
        "Exit",
        "F1",
        "F10",
        "F11",
        "F12",
        "F13",
        "F14",
        "F15",
        "F16",
        "F17",
        "F18",
        "F19",
        "F2",
        "F20",
        "F21",
        "F22",
        "F23",
        "F24",
        "F25",
        "F26",
        "F27",
        "F28",
        "F29",
        "F3",
        "F30",
        "F31",
        "F32",
        "F33",
        "F34",
        "F35",
        "F4",
        "F5",
        "F6",
        "F7",
        "F8",
        "F9",
        "FavoriteClear0",
        "FavoriteClear1",
        "FavoriteClear2",
        "FavoriteClear3",
        "FavoriteRecall0",
        "FavoriteRecall1",
        "FavoriteRecall2",
        "FavoriteRecall3",
        "FavoriteStore0",
        "FavoriteStore1",
        "FavoriteStore2",
        "FavoriteStore3",
        "FinalMode",
        "Find",
        "Fn",
        "FnLock",
        "GoBack",
        "GoHome",
        "GroupFirst",
        "GroupLast",
        "GroupNext",
        "GroupPrevious",
        "Guide",
        "GuideNextDay",
        "GuidePreviousDay",
        "HangulMode",
        "HanjaMode",
        "Hankaku",
        "HeadsetHook",
        "Help",
        "Hibernate",
        "Hiragana",
        "HiraganaKatakana",
        "Home",
        "Hyper",
        "Info",
        "Insert",
        "InstantReplay",
        "JunjaMode",
        "KanaMode",
        "KanjiMode",
        "Katakana",
        "Key11",
        "Key12",
        "LastNumberRedial",
        "LaunchApplication1",
        "LaunchApplication2",
        "LaunchCalendar",
        "LaunchContacts",
        "LaunchMail",
        "LaunchMediaPlayer",
        "LaunchMusicPlayer",
        "LaunchPhone",
        "LaunchScreenSaver",
        "LaunchSpreadsheet",
        "LaunchWebBrowser",
        "LaunchWebCam",
        "LaunchWordProcessor",
        "Link",
        "ListProgram",
        "LiveContent",
        "Lock",
        "LogOff",
        "MailForward",
        "MailReply",
        "MailSend",
        "MannerMode",
        "MediaApps",
        "MediaAudioTrack",
        "MediaClose",
        "MediaFastForward",
        "MediaLast",
        "MediaPause",
        "MediaPlay",
        "MediaPlayPause",
        "MediaRecord",
        "MediaRewind",
        "MediaSkipBackward",
        "MediaSkipForward",
        "MediaStepBackward",
        "MediaStepForward",
        "MediaStop",
        "MediaTopMenu",
        "MediaTrackNext",
        "MediaTrackPrevious",
        "Meta",
        "MicrophoneToggle",
        "MicrophoneVolumeDown",
        "MicrophoneVolumeMute",
        "MicrophoneVolumeUp",
        "ModeChange",
        "NavigateIn",
        "NavigateNext",
        "NavigateOut",
        "NavigatePrevious",
        "New",
        "NextCandidate",
        "NextFavoriteChannel",
        "NextUserProfile",
        "NonConvert",
        "Notification",
        "NumLock",
        "OnDemand",
        "Open",
        "PageDown",
        "PageUp",
        "Pairing",
        "Paste",
        "Pause",
        "PinPDown",
        "PinPMove",
        "PinPToggle",
        "PinPUp",
        "Play",
        "PlaySpeedDown",
        "PlaySpeedReset",
        "PlaySpeedUp",
        "Power",
        "PowerOff",
        "PreviousCandidate",
        "Print",
        "PrintScreen",
        "Process",
        "Props",
        "RandomToggle",
        "RcLowBattery",
        "RecordSpeedNext",
        "Redo",
        "RfBypass",
        "Romaji",
        "STBInput",
        "STBPower",
        "Save",
        "ScanChannelsToggle",
        "ScreenModeNext",
        "ScrollLock",
        "Select",
        "Settings",
        "Shift",
        "SingleCandidate",
        "Soft1",
        "Soft2",
        "Soft3",
        "Soft4",
        "Space",
        "SpeechCorrectionList",
        "SpeechInputToggle",
        "SpellCheck",
        "SplitScreenToggle",
        "Standby",
        "Subtitle",
        "Super",
        "Symbol",
        "SymbolLock",
        "TV",
        "TV3DMode",
        "TVAntennaCable",
        "TVAudioDescription",
        "TVAudioDescriptionMixDown",
        "TVAudioDescriptionMixUp",
        "TVContentsMenu",
        "TVDataService",
        "TVInput",
        "TVInputComponent1",
        "TVInputComponent2",
        "TVInputComposite1",
        "TVInputComposite2",
        "TVInputHDMI1",
        "TVInputHDMI2",
        "TVInputHDMI3",
        "TVInputHDMI4",
        "TVInputVGA1",
        "TVMediaContext",
        "TVNetwork",
        "TVNumberEntry",
        "TVPower",
        "TVRadioService",
        "TVSatellite",
        "TVSatelliteBS",
        "TVSatelliteCS",
        "TVSatelliteToggle",
        "TVTerrestrialAnalog",
        "TVTerrestrialDigital",
        "TVTimer",
        "Tab",
        "Teletext",
        "Undo",
        "VideoModeNext",
        "VoiceDial",
        "WakeUp",
        "Wink",
        "Zenkaku",
        "ZenkakuHankaku",
        "ZoomIn",
        "ZoomOut",
        "ZoomToggle",
    ]
    assert_equal(len(all), 306)
    assert_true(NamedKey.AVRInput.name() == "AVRInput")
    assert_true(NamedKey.ZoomToggle.name() == "ZoomToggle")
    assert_true(NamedKey.TVAudioDescriptionMixDown.name() == "TVAudioDescriptionMixDown")

    var prev = String("")
    for i in range(len(all)):
        var expected = all[i]
        var found = NamedKey.from_name(expected)
        assert_true(Bool(found), "from_name miss")
        assert_true(found.value().name() == expected, "name mismatch")
        if i > 0:
            assert_true(prev < expected, "names not sorted")
        for j in range(i):
            assert_true(all[j] != expected, "duplicate name")
        prev = expected

    assert_true(NamedKey.from_name("Meta").value() == NamedKey.Meta)
    assert_true(NamedKey.from_name("Space").value() == NamedKey.Space)
    var unknown: List[String] = [
        "",
        " ",
        "a",
        "F",
        "Unidentified",
        "Dead",
        "alt",
        "ENTER",
        "meta",
        "space",
        "f1",
        "Al",
        "Alt2",
        "F0",
        "F36",
        "AVRInpu",
        "AVRInput0",
        "TVInputHDMI5",
        "TVAudioDescriptionMixDownX",
        "ZoomToggl",
        "ZoomToggle0",
        "\u00e9",
    ]
    for name in unknown:
        assert_false(Bool(NamedKey.from_name(name)), "unexpected hit")


def test_scancode_lut_primary_aliases_ime_and_bounds() raises:
    # Primary codes win over trailing aliases on reverse lookup, while aliases still decode forward.
    assert_true(expect_some(to_win32_scancode(PhysicalKey.Code(KeyCode.PrintScreen)), 0xe037))
    assert_true(from_win32_scancode(0xe037) == PhysicalKey.Code(KeyCode.PrintScreen))
    assert_true(from_win32_scancode(0x0054) == PhysicalKey.Code(KeyCode.PrintScreen))
    assert_true(expect_some(to_win32_scancode(PhysicalKey.Code(KeyCode.Pause)), 0x0045))
    assert_true(from_win32_scancode(0x0045) == PhysicalKey.Code(KeyCode.Pause))
    assert_true(from_win32_scancode(0xe046) == PhysicalKey.Code(KeyCode.Pause))
    assert_true(expect_some(to_macos_scancode(PhysicalKey.Code(KeyCode.Backquote)), 0x32))
    assert_true(from_macos_scancode(0x32) == PhysicalKey.Code(KeyCode.Backquote))
    assert_true(from_macos_scancode(0x0A) == PhysicalKey.Code(KeyCode.Backquote))

    # Ambiguous Win32 IME keys stay None in the reverse LUT; unmapped trailing variants stay None.
    var none_win32: List[KeyCode] = [KeyCode.Lang1, KeyCode.Lang2, KeyCode.F25, KeyCode.F35]
    for key in none_win32:
        assert_true(expect_none(to_win32_scancode(PhysicalKey.Code(key))))
    assert_true(expect_none(to_macos_scancode(PhysicalKey.Code(KeyCode.F21))))
    assert_true(expect_none(to_macos_scancode(PhysicalKey.Code(KeyCode.F35))))
    assert_true(expect_none(to_evdev_scancode(PhysicalKey.Code(KeyCode.F25))))
    assert_true(expect_none(to_evdev_scancode(PhysicalKey.Code(KeyCode.F35))))
    assert_true(expect_none(to_win32_scancode(PhysicalKey.Unidentified(NativeKeyCode.MacOS(0x00)))))
    assert_true(expect_none(to_macos_scancode(PhysicalKey.Unidentified(NativeKeyCode.Windows(0x1E)))))
    assert_true(expect_none(to_evdev_scancode(PhysicalKey.Unidentified(NativeKeyCode.Windows(0x1E)))))

    # Table edge hits and out-of-bounds or high-bit-set scancodes stay unidentified.
    assert_true(from_win32_scancode(0x007E) == PhysicalKey.Code(KeyCode.NumpadComma))
    assert_true(from_win32_scancode(0xe0f2) == PhysicalKey.Code(KeyCode.Lang1))
    assert_true(from_macos_scancode(0x00) == PhysicalKey.Code(KeyCode.KeyA))
    assert_true(from_macos_scancode(0x7E) == PhysicalKey.Code(KeyCode.ArrowUp))
    assert_true(from_evdev_scancode(194) == PhysicalKey.Code(KeyCode.F24))
    var win32_bounds: List[UInt32] = [0x0000, 0x007F, 0x0080, 0xDFFF, 0xE000, 0xE0FF, 0xE100, 0x1_001E, 0xFFFF_FFFF]
    for sc in win32_bounds:
        assert_true(from_win32_scancode(sc) == PhysicalKey.Unidentified(NativeKeyCode.Windows(UInt16(sc))))
    var macos_bounds: List[UInt32] = [0x7F, 0x80, 0x0100, 0x1_0000, 0xFFFF_FFFF]
    for sc in macos_bounds:
        assert_true(from_macos_scancode(sc) == PhysicalKey.Unidentified(NativeKeyCode.MacOS(UInt16(sc))))
    var evdev_bounds: List[UInt32] = [195, 196, 239, 241, 0x1_0001, 0xFFFF_FFFF]
    for sc in evdev_bounds:
        assert_true(from_evdev_scancode(sc) == PhysicalKey.Unidentified(NativeKeyCode.Xkb(sc)))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
