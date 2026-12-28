# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-window/src/keyboard.rs and keyboard/scancode.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Layout-independent physical keys, platform scancodes, logical keys, modifiers and key events."""
#
# Deviations from Rust (recorded 2026-12-27):
# - Flat layout: keyboard.mojo, not a keyboard/ folder (matches the existing port).
# - The borrowed Key<&str> form is dropped; Key owns its text (SmolStr port in smol_str.mojo).
# - CursorGrabMode::None is NoGrab (cursor.mojo).

from std.hash import Hasher
from std.sys.info import CompilationTarget
from rune_core.key_code import KeyCode
from rune_window.event_state import ElementState
from rune_window.named_key import NamedKey
from rune_window.smol_str import SmolStr


union NativeKeyCode(Copyable, ImplicitlyCopyable, Equatable):
    case Unidentified()
    case Android(UInt32)
    case MacOS(UInt16)
    case Windows(UInt16)
    case Xkb(UInt32)

    def __eq__(self, other: Self) -> Bool:
        match self:
            case Self.Unidentified():
                match other:
                    case Self.Unidentified():
                        return True
                    case _:
                        return False
            case Self.Android(value):
                match other:
                    case Self.Android(actual):
                        return value == actual
                    case _:
                        return False
            case Self.MacOS(value):
                match other:
                    case Self.MacOS(actual):
                        return value == actual
                    case _:
                        return False
            case Self.Windows(value):
                match other:
                    case Self.Windows(actual):
                        return value == actual
                    case _:
                        return False
            case Self.Xkb(value):
                match other:
                    case Self.Xkb(actual):
                        return value == actual
                    case _:
                        return False


union PhysicalKey(Copyable, ImplicitlyCopyable, Equatable):
    case Code(KeyCode)
    case Unidentified(NativeKeyCode)

    def __eq__(self, other: Self) -> Bool:
        match self:
            case Self.Code(code):
                match other:
                    case Self.Code(actual):
                        return code == actual
                    case _:
                        return False
            case Self.Unidentified(code):
                match other:
                    case Self.Unidentified(actual):
                        return code == actual
                    case _:
                        return False

    def to_scancode(self) -> Optional[UInt32]:
        comptime if CompilationTarget.is_macos():
            return to_macos_scancode(self)
        else:
            return to_evdev_scancode(self)

    @staticmethod
    def from_scancode(scancode: UInt32) -> Self:
        comptime if CompilationTarget.is_macos():
            return from_macos_scancode(scancode)
        else:
            return from_evdev_scancode(scancode)


def from_win32_scancode(scancode: UInt32) -> PhysicalKey:
    var mapped = _from_win32(scancode)
    if mapped:
        return PhysicalKey.Code(mapped.value())
    return PhysicalKey.Unidentified(NativeKeyCode.Windows(UInt16(scancode)))


def to_win32_scancode(key: PhysicalKey) -> Optional[UInt32]:
    match key:
        case PhysicalKey.Code(code):
            return _to_win32(code)
        case PhysicalKey.Unidentified(NativeKeyCode.Windows(scancode)):
            return UInt32(scancode)
        case PhysicalKey.Unidentified(_):
            return None


def to_win32_scancode_with_layout(key: PhysicalKey, is_korean: Bool) -> Optional[UInt32]:
    match key:
        case PhysicalKey.Code(KeyCode.Lang1):
            return UInt32(0xe0f2) if is_korean else UInt32(0x0072)
        case PhysicalKey.Code(KeyCode.Lang2):
            return UInt32(0xe0f1) if is_korean else UInt32(0x0071)
        case _:
            return to_win32_scancode(key)


def from_macos_scancode(scancode: UInt32) -> PhysicalKey:
    var mapped = _from_macos(scancode)
    if mapped:
        return PhysicalKey.Code(mapped.value())
    return PhysicalKey.Unidentified(NativeKeyCode.MacOS(UInt16(scancode)))


def to_macos_scancode(key: PhysicalKey) -> Optional[UInt32]:
    match key:
        case PhysicalKey.Code(code):
            return _to_macos(code)
        case PhysicalKey.Unidentified(NativeKeyCode.MacOS(scancode)):
            return UInt32(scancode)
        case PhysicalKey.Unidentified(_):
            return None


def from_evdev_scancode(scancode: UInt32) -> PhysicalKey:
    if scancode == 240:
        return PhysicalKey.Unidentified(NativeKeyCode.Unidentified())
    var mapped = _from_evdev(scancode)
    if mapped:
        return PhysicalKey.Code(mapped.value())
    return PhysicalKey.Unidentified(NativeKeyCode.Xkb(scancode))


def from_xkb_keycode(keycode: UInt32) -> PhysicalKey:
    return from_evdev_scancode(max(keycode, UInt32(8)) - 8)


def to_evdev_scancode(key: PhysicalKey) -> Optional[UInt32]:
    match key:
        case PhysicalKey.Code(code):
            return _to_evdev(code)
        case PhysicalKey.Unidentified(NativeKeyCode.Unidentified()):
            return UInt32(240)
        case PhysicalKey.Unidentified(NativeKeyCode.Xkb(scancode)):
            return scancode
        case PhysicalKey.Unidentified(_):
            return None


def _from_win32(scancode: UInt32) -> Optional[KeyCode]:
    match scancode:
        case 0x0029:
            return KeyCode.Backquote
        case 0x002b:
            return KeyCode.Backslash
        case 0x000e:
            return KeyCode.Backspace
        case 0x001a:
            return KeyCode.BracketLeft
        case 0x001b:
            return KeyCode.BracketRight
        case 0x0033:
            return KeyCode.Comma
        case 0x000b:
            return KeyCode.Digit0
        case 0x0002:
            return KeyCode.Digit1
        case 0x0003:
            return KeyCode.Digit2
        case 0x0004:
            return KeyCode.Digit3
        case 0x0005:
            return KeyCode.Digit4
        case 0x0006:
            return KeyCode.Digit5
        case 0x0007:
            return KeyCode.Digit6
        case 0x0008:
            return KeyCode.Digit7
        case 0x0009:
            return KeyCode.Digit8
        case 0x000a:
            return KeyCode.Digit9
        case 0x000d:
            return KeyCode.Equal
        case 0x0056:
            return KeyCode.IntlBackslash
        case 0x0073:
            return KeyCode.IntlRo
        case 0x007d:
            return KeyCode.IntlYen
        case 0x001e:
            return KeyCode.KeyA
        case 0x0030:
            return KeyCode.KeyB
        case 0x002e:
            return KeyCode.KeyC
        case 0x0020:
            return KeyCode.KeyD
        case 0x0012:
            return KeyCode.KeyE
        case 0x0021:
            return KeyCode.KeyF
        case 0x0022:
            return KeyCode.KeyG
        case 0x0023:
            return KeyCode.KeyH
        case 0x0017:
            return KeyCode.KeyI
        case 0x0024:
            return KeyCode.KeyJ
        case 0x0025:
            return KeyCode.KeyK
        case 0x0026:
            return KeyCode.KeyL
        case 0x0032:
            return KeyCode.KeyM
        case 0x0031:
            return KeyCode.KeyN
        case 0x0018:
            return KeyCode.KeyO
        case 0x0019:
            return KeyCode.KeyP
        case 0x0010:
            return KeyCode.KeyQ
        case 0x0013:
            return KeyCode.KeyR
        case 0x001f:
            return KeyCode.KeyS
        case 0x0014:
            return KeyCode.KeyT
        case 0x0016:
            return KeyCode.KeyU
        case 0x002f:
            return KeyCode.KeyV
        case 0x0011:
            return KeyCode.KeyW
        case 0x002d:
            return KeyCode.KeyX
        case 0x0015:
            return KeyCode.KeyY
        case 0x002c:
            return KeyCode.KeyZ
        case 0x000c:
            return KeyCode.Minus
        case 0x0034:
            return KeyCode.Period
        case 0x0028:
            return KeyCode.Quote
        case 0x0027:
            return KeyCode.Semicolon
        case 0x0035:
            return KeyCode.Slash
        case 0x0038:
            return KeyCode.AltLeft
        case 0xe038:
            return KeyCode.AltRight
        case 0x003a:
            return KeyCode.CapsLock
        case 0xe05d:
            return KeyCode.ContextMenu
        case 0x001d:
            return KeyCode.ControlLeft
        case 0xe01d:
            return KeyCode.ControlRight
        case 0x001c:
            return KeyCode.Enter
        case 0xe05b:
            return KeyCode.SuperLeft
        case 0xe05c:
            return KeyCode.SuperRight
        case 0x002a:
            return KeyCode.ShiftLeft
        case 0x0036:
            return KeyCode.ShiftRight
        case 0x0039:
            return KeyCode.Space
        case 0x000f:
            return KeyCode.Tab
        case 0x0079:
            return KeyCode.Convert
        case 0x0072:
            return KeyCode.Lang1
        case 0xe0f2:
            return KeyCode.Lang1
        case 0x0071:
            return KeyCode.Lang2
        case 0xe0f1:
            return KeyCode.Lang2
        case 0x0070:
            return KeyCode.KanaMode
        case 0x007b:
            return KeyCode.NonConvert
        case 0xe053:
            return KeyCode.Delete
        case 0xe04f:
            return KeyCode.End
        case 0xe047:
            return KeyCode.Home
        case 0xe052:
            return KeyCode.Insert
        case 0xe051:
            return KeyCode.PageDown
        case 0xe049:
            return KeyCode.PageUp
        case 0xe050:
            return KeyCode.ArrowDown
        case 0xe04b:
            return KeyCode.ArrowLeft
        case 0xe04d:
            return KeyCode.ArrowRight
        case 0xe048:
            return KeyCode.ArrowUp
        case 0xe045:
            return KeyCode.NumLock
        case 0x0052:
            return KeyCode.Numpad0
        case 0x004f:
            return KeyCode.Numpad1
        case 0x0050:
            return KeyCode.Numpad2
        case 0x0051:
            return KeyCode.Numpad3
        case 0x004b:
            return KeyCode.Numpad4
        case 0x004c:
            return KeyCode.Numpad5
        case 0x004d:
            return KeyCode.Numpad6
        case 0x0047:
            return KeyCode.Numpad7
        case 0x0048:
            return KeyCode.Numpad8
        case 0x0049:
            return KeyCode.Numpad9
        case 0x004e:
            return KeyCode.NumpadAdd
        case 0x007e:
            return KeyCode.NumpadComma
        case 0x0053:
            return KeyCode.NumpadDecimal
        case 0xe035:
            return KeyCode.NumpadDivide
        case 0xe01c:
            return KeyCode.NumpadEnter
        case 0x0059:
            return KeyCode.NumpadEqual
        case 0x0037:
            return KeyCode.NumpadMultiply
        case 0x004a:
            return KeyCode.NumpadSubtract
        case 0x0001:
            return KeyCode.Escape
        case 0x003b:
            return KeyCode.F1
        case 0x003c:
            return KeyCode.F2
        case 0x003d:
            return KeyCode.F3
        case 0x003e:
            return KeyCode.F4
        case 0x003f:
            return KeyCode.F5
        case 0x0040:
            return KeyCode.F6
        case 0x0041:
            return KeyCode.F7
        case 0x0042:
            return KeyCode.F8
        case 0x0043:
            return KeyCode.F9
        case 0x0044:
            return KeyCode.F10
        case 0x0057:
            return KeyCode.F11
        case 0x0058:
            return KeyCode.F12
        case 0x0064:
            return KeyCode.F13
        case 0x0065:
            return KeyCode.F14
        case 0x0066:
            return KeyCode.F15
        case 0x0067:
            return KeyCode.F16
        case 0x0068:
            return KeyCode.F17
        case 0x0069:
            return KeyCode.F18
        case 0x006a:
            return KeyCode.F19
        case 0x006b:
            return KeyCode.F20
        case 0x006c:
            return KeyCode.F21
        case 0x006d:
            return KeyCode.F22
        case 0x006e:
            return KeyCode.F23
        case 0x0076:
            return KeyCode.F24
        case 0xe037:
            return KeyCode.PrintScreen
        case 0x0046:
            return KeyCode.ScrollLock
        case 0x0045:
            return KeyCode.Pause
        case 0xe06a:
            return KeyCode.BrowserBack
        case 0xe066:
            return KeyCode.BrowserFavorites
        case 0xe069:
            return KeyCode.BrowserForward
        case 0xe032:
            return KeyCode.BrowserHome
        case 0xe067:
            return KeyCode.BrowserRefresh
        case 0xe065:
            return KeyCode.BrowserSearch
        case 0xe068:
            return KeyCode.BrowserStop
        case 0xe06b:
            return KeyCode.LaunchApp1
        case 0xe021:
            return KeyCode.LaunchApp2
        case 0xe06c:
            return KeyCode.LaunchMail
        case 0xe022:
            return KeyCode.MediaPlayPause
        case 0xe06d:
            return KeyCode.MediaSelect
        case 0xe024:
            return KeyCode.MediaStop
        case 0xe019:
            return KeyCode.MediaTrackNext
        case 0xe010:
            return KeyCode.MediaTrackPrevious
        case 0xe05e:
            return KeyCode.Power
        case 0xe02e:
            return KeyCode.AudioVolumeDown
        case 0xe020:
            return KeyCode.AudioVolumeMute
        case 0xe030:
            return KeyCode.AudioVolumeUp
        case 0x0054:
            return KeyCode.PrintScreen
        case 0xe046:
            return KeyCode.Pause
        case _:
            return None


def _to_win32(code: KeyCode) -> Optional[UInt32]:
    match code:
        case KeyCode.Backquote:
            return UInt32(0x0029)
        case KeyCode.Backslash:
            return UInt32(0x002b)
        case KeyCode.Backspace:
            return UInt32(0x000e)
        case KeyCode.BracketLeft:
            return UInt32(0x001a)
        case KeyCode.BracketRight:
            return UInt32(0x001b)
        case KeyCode.Comma:
            return UInt32(0x0033)
        case KeyCode.Digit0:
            return UInt32(0x000b)
        case KeyCode.Digit1:
            return UInt32(0x0002)
        case KeyCode.Digit2:
            return UInt32(0x0003)
        case KeyCode.Digit3:
            return UInt32(0x0004)
        case KeyCode.Digit4:
            return UInt32(0x0005)
        case KeyCode.Digit5:
            return UInt32(0x0006)
        case KeyCode.Digit6:
            return UInt32(0x0007)
        case KeyCode.Digit7:
            return UInt32(0x0008)
        case KeyCode.Digit8:
            return UInt32(0x0009)
        case KeyCode.Digit9:
            return UInt32(0x000a)
        case KeyCode.Equal:
            return UInt32(0x000d)
        case KeyCode.IntlBackslash:
            return UInt32(0x0056)
        case KeyCode.IntlRo:
            return UInt32(0x0073)
        case KeyCode.IntlYen:
            return UInt32(0x007d)
        case KeyCode.KeyA:
            return UInt32(0x001e)
        case KeyCode.KeyB:
            return UInt32(0x0030)
        case KeyCode.KeyC:
            return UInt32(0x002e)
        case KeyCode.KeyD:
            return UInt32(0x0020)
        case KeyCode.KeyE:
            return UInt32(0x0012)
        case KeyCode.KeyF:
            return UInt32(0x0021)
        case KeyCode.KeyG:
            return UInt32(0x0022)
        case KeyCode.KeyH:
            return UInt32(0x0023)
        case KeyCode.KeyI:
            return UInt32(0x0017)
        case KeyCode.KeyJ:
            return UInt32(0x0024)
        case KeyCode.KeyK:
            return UInt32(0x0025)
        case KeyCode.KeyL:
            return UInt32(0x0026)
        case KeyCode.KeyM:
            return UInt32(0x0032)
        case KeyCode.KeyN:
            return UInt32(0x0031)
        case KeyCode.KeyO:
            return UInt32(0x0018)
        case KeyCode.KeyP:
            return UInt32(0x0019)
        case KeyCode.KeyQ:
            return UInt32(0x0010)
        case KeyCode.KeyR:
            return UInt32(0x0013)
        case KeyCode.KeyS:
            return UInt32(0x001f)
        case KeyCode.KeyT:
            return UInt32(0x0014)
        case KeyCode.KeyU:
            return UInt32(0x0016)
        case KeyCode.KeyV:
            return UInt32(0x002f)
        case KeyCode.KeyW:
            return UInt32(0x0011)
        case KeyCode.KeyX:
            return UInt32(0x002d)
        case KeyCode.KeyY:
            return UInt32(0x0015)
        case KeyCode.KeyZ:
            return UInt32(0x002c)
        case KeyCode.Minus:
            return UInt32(0x000c)
        case KeyCode.Period:
            return UInt32(0x0034)
        case KeyCode.Quote:
            return UInt32(0x0028)
        case KeyCode.Semicolon:
            return UInt32(0x0027)
        case KeyCode.Slash:
            return UInt32(0x0035)
        case KeyCode.AltLeft:
            return UInt32(0x0038)
        case KeyCode.AltRight:
            return UInt32(0xe038)
        case KeyCode.CapsLock:
            return UInt32(0x003a)
        case KeyCode.ContextMenu:
            return UInt32(0xe05d)
        case KeyCode.ControlLeft:
            return UInt32(0x001d)
        case KeyCode.ControlRight:
            return UInt32(0xe01d)
        case KeyCode.Enter:
            return UInt32(0x001c)
        case KeyCode.SuperLeft:
            return UInt32(0xe05b)
        case KeyCode.SuperRight:
            return UInt32(0xe05c)
        case KeyCode.ShiftLeft:
            return UInt32(0x002a)
        case KeyCode.ShiftRight:
            return UInt32(0x0036)
        case KeyCode.Space:
            return UInt32(0x0039)
        case KeyCode.Tab:
            return UInt32(0x000f)
        case KeyCode.Convert:
            return UInt32(0x0079)
        case KeyCode.KanaMode:
            return UInt32(0x0070)
        case KeyCode.NonConvert:
            return UInt32(0x007b)
        case KeyCode.Delete:
            return UInt32(0xe053)
        case KeyCode.End:
            return UInt32(0xe04f)
        case KeyCode.Home:
            return UInt32(0xe047)
        case KeyCode.Insert:
            return UInt32(0xe052)
        case KeyCode.PageDown:
            return UInt32(0xe051)
        case KeyCode.PageUp:
            return UInt32(0xe049)
        case KeyCode.ArrowDown:
            return UInt32(0xe050)
        case KeyCode.ArrowLeft:
            return UInt32(0xe04b)
        case KeyCode.ArrowRight:
            return UInt32(0xe04d)
        case KeyCode.ArrowUp:
            return UInt32(0xe048)
        case KeyCode.NumLock:
            return UInt32(0xe045)
        case KeyCode.Numpad0:
            return UInt32(0x0052)
        case KeyCode.Numpad1:
            return UInt32(0x004f)
        case KeyCode.Numpad2:
            return UInt32(0x0050)
        case KeyCode.Numpad3:
            return UInt32(0x0051)
        case KeyCode.Numpad4:
            return UInt32(0x004b)
        case KeyCode.Numpad5:
            return UInt32(0x004c)
        case KeyCode.Numpad6:
            return UInt32(0x004d)
        case KeyCode.Numpad7:
            return UInt32(0x0047)
        case KeyCode.Numpad8:
            return UInt32(0x0048)
        case KeyCode.Numpad9:
            return UInt32(0x0049)
        case KeyCode.NumpadAdd:
            return UInt32(0x004e)
        case KeyCode.NumpadComma:
            return UInt32(0x007e)
        case KeyCode.NumpadDecimal:
            return UInt32(0x0053)
        case KeyCode.NumpadDivide:
            return UInt32(0xe035)
        case KeyCode.NumpadEnter:
            return UInt32(0xe01c)
        case KeyCode.NumpadEqual:
            return UInt32(0x0059)
        case KeyCode.NumpadMultiply:
            return UInt32(0x0037)
        case KeyCode.NumpadSubtract:
            return UInt32(0x004a)
        case KeyCode.Escape:
            return UInt32(0x0001)
        case KeyCode.F1:
            return UInt32(0x003b)
        case KeyCode.F2:
            return UInt32(0x003c)
        case KeyCode.F3:
            return UInt32(0x003d)
        case KeyCode.F4:
            return UInt32(0x003e)
        case KeyCode.F5:
            return UInt32(0x003f)
        case KeyCode.F6:
            return UInt32(0x0040)
        case KeyCode.F7:
            return UInt32(0x0041)
        case KeyCode.F8:
            return UInt32(0x0042)
        case KeyCode.F9:
            return UInt32(0x0043)
        case KeyCode.F10:
            return UInt32(0x0044)
        case KeyCode.F11:
            return UInt32(0x0057)
        case KeyCode.F12:
            return UInt32(0x0058)
        case KeyCode.F13:
            return UInt32(0x0064)
        case KeyCode.F14:
            return UInt32(0x0065)
        case KeyCode.F15:
            return UInt32(0x0066)
        case KeyCode.F16:
            return UInt32(0x0067)
        case KeyCode.F17:
            return UInt32(0x0068)
        case KeyCode.F18:
            return UInt32(0x0069)
        case KeyCode.F19:
            return UInt32(0x006a)
        case KeyCode.F20:
            return UInt32(0x006b)
        case KeyCode.F21:
            return UInt32(0x006c)
        case KeyCode.F22:
            return UInt32(0x006d)
        case KeyCode.F23:
            return UInt32(0x006e)
        case KeyCode.F24:
            return UInt32(0x0076)
        case KeyCode.PrintScreen:
            return UInt32(0xe037)
        case KeyCode.ScrollLock:
            return UInt32(0x0046)
        case KeyCode.Pause:
            return UInt32(0x0045)
        case KeyCode.BrowserBack:
            return UInt32(0xe06a)
        case KeyCode.BrowserFavorites:
            return UInt32(0xe066)
        case KeyCode.BrowserForward:
            return UInt32(0xe069)
        case KeyCode.BrowserHome:
            return UInt32(0xe032)
        case KeyCode.BrowserRefresh:
            return UInt32(0xe067)
        case KeyCode.BrowserSearch:
            return UInt32(0xe065)
        case KeyCode.BrowserStop:
            return UInt32(0xe068)
        case KeyCode.LaunchApp1:
            return UInt32(0xe06b)
        case KeyCode.LaunchApp2:
            return UInt32(0xe021)
        case KeyCode.LaunchMail:
            return UInt32(0xe06c)
        case KeyCode.MediaPlayPause:
            return UInt32(0xe022)
        case KeyCode.MediaSelect:
            return UInt32(0xe06d)
        case KeyCode.MediaStop:
            return UInt32(0xe024)
        case KeyCode.MediaTrackNext:
            return UInt32(0xe019)
        case KeyCode.MediaTrackPrevious:
            return UInt32(0xe010)
        case KeyCode.Power:
            return UInt32(0xe05e)
        case KeyCode.AudioVolumeDown:
            return UInt32(0xe02e)
        case KeyCode.AudioVolumeMute:
            return UInt32(0xe020)
        case KeyCode.AudioVolumeUp:
            return UInt32(0xe030)
        case _:
            return None


def _from_macos(scancode: UInt32) -> Optional[KeyCode]:
    match scancode:
        case 0x00:
            return KeyCode.KeyA
        case 0x01:
            return KeyCode.KeyS
        case 0x02:
            return KeyCode.KeyD
        case 0x03:
            return KeyCode.KeyF
        case 0x04:
            return KeyCode.KeyH
        case 0x05:
            return KeyCode.KeyG
        case 0x06:
            return KeyCode.KeyZ
        case 0x07:
            return KeyCode.KeyX
        case 0x08:
            return KeyCode.KeyC
        case 0x09:
            return KeyCode.KeyV
        case 0x0b:
            return KeyCode.KeyB
        case 0x0c:
            return KeyCode.KeyQ
        case 0x0d:
            return KeyCode.KeyW
        case 0x0e:
            return KeyCode.KeyE
        case 0x0f:
            return KeyCode.KeyR
        case 0x10:
            return KeyCode.KeyY
        case 0x11:
            return KeyCode.KeyT
        case 0x12:
            return KeyCode.Digit1
        case 0x13:
            return KeyCode.Digit2
        case 0x14:
            return KeyCode.Digit3
        case 0x15:
            return KeyCode.Digit4
        case 0x16:
            return KeyCode.Digit6
        case 0x17:
            return KeyCode.Digit5
        case 0x18:
            return KeyCode.Equal
        case 0x19:
            return KeyCode.Digit9
        case 0x1a:
            return KeyCode.Digit7
        case 0x1b:
            return KeyCode.Minus
        case 0x1c:
            return KeyCode.Digit8
        case 0x1d:
            return KeyCode.Digit0
        case 0x1e:
            return KeyCode.BracketRight
        case 0x1f:
            return KeyCode.KeyO
        case 0x20:
            return KeyCode.KeyU
        case 0x21:
            return KeyCode.BracketLeft
        case 0x22:
            return KeyCode.KeyI
        case 0x23:
            return KeyCode.KeyP
        case 0x24:
            return KeyCode.Enter
        case 0x25:
            return KeyCode.KeyL
        case 0x26:
            return KeyCode.KeyJ
        case 0x27:
            return KeyCode.Quote
        case 0x28:
            return KeyCode.KeyK
        case 0x29:
            return KeyCode.Semicolon
        case 0x2a:
            return KeyCode.Backslash
        case 0x2b:
            return KeyCode.Comma
        case 0x2c:
            return KeyCode.Slash
        case 0x2d:
            return KeyCode.KeyN
        case 0x2e:
            return KeyCode.KeyM
        case 0x2f:
            return KeyCode.Period
        case 0x30:
            return KeyCode.Tab
        case 0x31:
            return KeyCode.Space
        case 0x32:
            return KeyCode.Backquote
        case 0x33:
            return KeyCode.Backspace
        case 0x35:
            return KeyCode.Escape
        case 0x36:
            return KeyCode.SuperRight
        case 0x37:
            return KeyCode.SuperLeft
        case 0x38:
            return KeyCode.ShiftLeft
        case 0x39:
            return KeyCode.CapsLock
        case 0x3a:
            return KeyCode.AltLeft
        case 0x3b:
            return KeyCode.ControlLeft
        case 0x3c:
            return KeyCode.ShiftRight
        case 0x3d:
            return KeyCode.AltRight
        case 0x3e:
            return KeyCode.ControlRight
        case 0x3f:
            return KeyCode.Fn
        case 0x40:
            return KeyCode.F17
        case 0x41:
            return KeyCode.NumpadDecimal
        case 0x43:
            return KeyCode.NumpadMultiply
        case 0x45:
            return KeyCode.NumpadAdd
        case 0x47:
            return KeyCode.NumLock
        case 0x49:
            return KeyCode.AudioVolumeUp
        case 0x4a:
            return KeyCode.AudioVolumeDown
        case 0x4b:
            return KeyCode.NumpadDivide
        case 0x4c:
            return KeyCode.NumpadEnter
        case 0x4e:
            return KeyCode.NumpadSubtract
        case 0x4f:
            return KeyCode.F18
        case 0x50:
            return KeyCode.F19
        case 0x51:
            return KeyCode.NumpadEqual
        case 0x52:
            return KeyCode.Numpad0
        case 0x53:
            return KeyCode.Numpad1
        case 0x54:
            return KeyCode.Numpad2
        case 0x55:
            return KeyCode.Numpad3
        case 0x56:
            return KeyCode.Numpad4
        case 0x57:
            return KeyCode.Numpad5
        case 0x58:
            return KeyCode.Numpad6
        case 0x59:
            return KeyCode.Numpad7
        case 0x5a:
            return KeyCode.F20
        case 0x5b:
            return KeyCode.Numpad8
        case 0x5c:
            return KeyCode.Numpad9
        case 0x5d:
            return KeyCode.IntlYen
        case 0x60:
            return KeyCode.F5
        case 0x61:
            return KeyCode.F6
        case 0x62:
            return KeyCode.F7
        case 0x63:
            return KeyCode.F3
        case 0x64:
            return KeyCode.F8
        case 0x65:
            return KeyCode.F9
        case 0x67:
            return KeyCode.F11
        case 0x69:
            return KeyCode.F13
        case 0x6a:
            return KeyCode.F16
        case 0x6b:
            return KeyCode.F14
        case 0x6d:
            return KeyCode.F10
        case 0x6f:
            return KeyCode.F12
        case 0x71:
            return KeyCode.F15
        case 0x72:
            return KeyCode.Insert
        case 0x73:
            return KeyCode.Home
        case 0x74:
            return KeyCode.PageUp
        case 0x75:
            return KeyCode.Delete
        case 0x76:
            return KeyCode.F4
        case 0x77:
            return KeyCode.End
        case 0x78:
            return KeyCode.F2
        case 0x79:
            return KeyCode.PageDown
        case 0x7a:
            return KeyCode.F1
        case 0x7b:
            return KeyCode.ArrowLeft
        case 0x7c:
            return KeyCode.ArrowRight
        case 0x7d:
            return KeyCode.ArrowDown
        case 0x7e:
            return KeyCode.ArrowUp
        case 0xa:
            return KeyCode.Backquote
        case _:
            return None


def _to_macos(code: KeyCode) -> Optional[UInt32]:
    match code:
        case KeyCode.KeyA:
            return UInt32(0x00)
        case KeyCode.KeyS:
            return UInt32(0x01)
        case KeyCode.KeyD:
            return UInt32(0x02)
        case KeyCode.KeyF:
            return UInt32(0x03)
        case KeyCode.KeyH:
            return UInt32(0x04)
        case KeyCode.KeyG:
            return UInt32(0x05)
        case KeyCode.KeyZ:
            return UInt32(0x06)
        case KeyCode.KeyX:
            return UInt32(0x07)
        case KeyCode.KeyC:
            return UInt32(0x08)
        case KeyCode.KeyV:
            return UInt32(0x09)
        case KeyCode.KeyB:
            return UInt32(0x0b)
        case KeyCode.KeyQ:
            return UInt32(0x0c)
        case KeyCode.KeyW:
            return UInt32(0x0d)
        case KeyCode.KeyE:
            return UInt32(0x0e)
        case KeyCode.KeyR:
            return UInt32(0x0f)
        case KeyCode.KeyY:
            return UInt32(0x10)
        case KeyCode.KeyT:
            return UInt32(0x11)
        case KeyCode.Digit1:
            return UInt32(0x12)
        case KeyCode.Digit2:
            return UInt32(0x13)
        case KeyCode.Digit3:
            return UInt32(0x14)
        case KeyCode.Digit4:
            return UInt32(0x15)
        case KeyCode.Digit6:
            return UInt32(0x16)
        case KeyCode.Digit5:
            return UInt32(0x17)
        case KeyCode.Equal:
            return UInt32(0x18)
        case KeyCode.Digit9:
            return UInt32(0x19)
        case KeyCode.Digit7:
            return UInt32(0x1a)
        case KeyCode.Minus:
            return UInt32(0x1b)
        case KeyCode.Digit8:
            return UInt32(0x1c)
        case KeyCode.Digit0:
            return UInt32(0x1d)
        case KeyCode.BracketRight:
            return UInt32(0x1e)
        case KeyCode.KeyO:
            return UInt32(0x1f)
        case KeyCode.KeyU:
            return UInt32(0x20)
        case KeyCode.BracketLeft:
            return UInt32(0x21)
        case KeyCode.KeyI:
            return UInt32(0x22)
        case KeyCode.KeyP:
            return UInt32(0x23)
        case KeyCode.Enter:
            return UInt32(0x24)
        case KeyCode.KeyL:
            return UInt32(0x25)
        case KeyCode.KeyJ:
            return UInt32(0x26)
        case KeyCode.Quote:
            return UInt32(0x27)
        case KeyCode.KeyK:
            return UInt32(0x28)
        case KeyCode.Semicolon:
            return UInt32(0x29)
        case KeyCode.Backslash:
            return UInt32(0x2a)
        case KeyCode.Comma:
            return UInt32(0x2b)
        case KeyCode.Slash:
            return UInt32(0x2c)
        case KeyCode.KeyN:
            return UInt32(0x2d)
        case KeyCode.KeyM:
            return UInt32(0x2e)
        case KeyCode.Period:
            return UInt32(0x2f)
        case KeyCode.Tab:
            return UInt32(0x30)
        case KeyCode.Space:
            return UInt32(0x31)
        case KeyCode.Backquote:
            return UInt32(0x32)
        case KeyCode.Backspace:
            return UInt32(0x33)
        case KeyCode.Escape:
            return UInt32(0x35)
        case KeyCode.SuperRight:
            return UInt32(0x36)
        case KeyCode.SuperLeft:
            return UInt32(0x37)
        case KeyCode.ShiftLeft:
            return UInt32(0x38)
        case KeyCode.CapsLock:
            return UInt32(0x39)
        case KeyCode.AltLeft:
            return UInt32(0x3a)
        case KeyCode.ControlLeft:
            return UInt32(0x3b)
        case KeyCode.ShiftRight:
            return UInt32(0x3c)
        case KeyCode.AltRight:
            return UInt32(0x3d)
        case KeyCode.ControlRight:
            return UInt32(0x3e)
        case KeyCode.Fn:
            return UInt32(0x3f)
        case KeyCode.F17:
            return UInt32(0x40)
        case KeyCode.NumpadDecimal:
            return UInt32(0x41)
        case KeyCode.NumpadMultiply:
            return UInt32(0x43)
        case KeyCode.NumpadAdd:
            return UInt32(0x45)
        case KeyCode.NumLock:
            return UInt32(0x47)
        case KeyCode.AudioVolumeUp:
            return UInt32(0x49)
        case KeyCode.AudioVolumeDown:
            return UInt32(0x4a)
        case KeyCode.NumpadDivide:
            return UInt32(0x4b)
        case KeyCode.NumpadEnter:
            return UInt32(0x4c)
        case KeyCode.NumpadSubtract:
            return UInt32(0x4e)
        case KeyCode.F18:
            return UInt32(0x4f)
        case KeyCode.F19:
            return UInt32(0x50)
        case KeyCode.NumpadEqual:
            return UInt32(0x51)
        case KeyCode.Numpad0:
            return UInt32(0x52)
        case KeyCode.Numpad1:
            return UInt32(0x53)
        case KeyCode.Numpad2:
            return UInt32(0x54)
        case KeyCode.Numpad3:
            return UInt32(0x55)
        case KeyCode.Numpad4:
            return UInt32(0x56)
        case KeyCode.Numpad5:
            return UInt32(0x57)
        case KeyCode.Numpad6:
            return UInt32(0x58)
        case KeyCode.Numpad7:
            return UInt32(0x59)
        case KeyCode.F20:
            return UInt32(0x5a)
        case KeyCode.Numpad8:
            return UInt32(0x5b)
        case KeyCode.Numpad9:
            return UInt32(0x5c)
        case KeyCode.IntlYen:
            return UInt32(0x5d)
        case KeyCode.F5:
            return UInt32(0x60)
        case KeyCode.F6:
            return UInt32(0x61)
        case KeyCode.F7:
            return UInt32(0x62)
        case KeyCode.F3:
            return UInt32(0x63)
        case KeyCode.F8:
            return UInt32(0x64)
        case KeyCode.F9:
            return UInt32(0x65)
        case KeyCode.F11:
            return UInt32(0x67)
        case KeyCode.F13:
            return UInt32(0x69)
        case KeyCode.F16:
            return UInt32(0x6a)
        case KeyCode.F14:
            return UInt32(0x6b)
        case KeyCode.F10:
            return UInt32(0x6d)
        case KeyCode.F12:
            return UInt32(0x6f)
        case KeyCode.F15:
            return UInt32(0x71)
        case KeyCode.Insert:
            return UInt32(0x72)
        case KeyCode.Home:
            return UInt32(0x73)
        case KeyCode.PageUp:
            return UInt32(0x74)
        case KeyCode.Delete:
            return UInt32(0x75)
        case KeyCode.F4:
            return UInt32(0x76)
        case KeyCode.End:
            return UInt32(0x77)
        case KeyCode.F2:
            return UInt32(0x78)
        case KeyCode.PageDown:
            return UInt32(0x79)
        case KeyCode.F1:
            return UInt32(0x7a)
        case KeyCode.ArrowLeft:
            return UInt32(0x7b)
        case KeyCode.ArrowRight:
            return UInt32(0x7c)
        case KeyCode.ArrowDown:
            return UInt32(0x7d)
        case KeyCode.ArrowUp:
            return UInt32(0x7e)
        case _:
            return None


def _from_evdev(scancode: UInt32) -> Optional[KeyCode]:
    match scancode:
        case 1:
            return KeyCode.Escape
        case 2:
            return KeyCode.Digit1
        case 3:
            return KeyCode.Digit2
        case 4:
            return KeyCode.Digit3
        case 5:
            return KeyCode.Digit4
        case 6:
            return KeyCode.Digit5
        case 7:
            return KeyCode.Digit6
        case 8:
            return KeyCode.Digit7
        case 9:
            return KeyCode.Digit8
        case 10:
            return KeyCode.Digit9
        case 11:
            return KeyCode.Digit0
        case 12:
            return KeyCode.Minus
        case 13:
            return KeyCode.Equal
        case 14:
            return KeyCode.Backspace
        case 15:
            return KeyCode.Tab
        case 16:
            return KeyCode.KeyQ
        case 17:
            return KeyCode.KeyW
        case 18:
            return KeyCode.KeyE
        case 19:
            return KeyCode.KeyR
        case 20:
            return KeyCode.KeyT
        case 21:
            return KeyCode.KeyY
        case 22:
            return KeyCode.KeyU
        case 23:
            return KeyCode.KeyI
        case 24:
            return KeyCode.KeyO
        case 25:
            return KeyCode.KeyP
        case 26:
            return KeyCode.BracketLeft
        case 27:
            return KeyCode.BracketRight
        case 28:
            return KeyCode.Enter
        case 29:
            return KeyCode.ControlLeft
        case 30:
            return KeyCode.KeyA
        case 31:
            return KeyCode.KeyS
        case 32:
            return KeyCode.KeyD
        case 33:
            return KeyCode.KeyF
        case 34:
            return KeyCode.KeyG
        case 35:
            return KeyCode.KeyH
        case 36:
            return KeyCode.KeyJ
        case 37:
            return KeyCode.KeyK
        case 38:
            return KeyCode.KeyL
        case 39:
            return KeyCode.Semicolon
        case 40:
            return KeyCode.Quote
        case 41:
            return KeyCode.Backquote
        case 42:
            return KeyCode.ShiftLeft
        case 43:
            return KeyCode.Backslash
        case 44:
            return KeyCode.KeyZ
        case 45:
            return KeyCode.KeyX
        case 46:
            return KeyCode.KeyC
        case 47:
            return KeyCode.KeyV
        case 48:
            return KeyCode.KeyB
        case 49:
            return KeyCode.KeyN
        case 50:
            return KeyCode.KeyM
        case 51:
            return KeyCode.Comma
        case 52:
            return KeyCode.Period
        case 53:
            return KeyCode.Slash
        case 54:
            return KeyCode.ShiftRight
        case 55:
            return KeyCode.NumpadMultiply
        case 56:
            return KeyCode.AltLeft
        case 57:
            return KeyCode.Space
        case 58:
            return KeyCode.CapsLock
        case 59:
            return KeyCode.F1
        case 60:
            return KeyCode.F2
        case 61:
            return KeyCode.F3
        case 62:
            return KeyCode.F4
        case 63:
            return KeyCode.F5
        case 64:
            return KeyCode.F6
        case 65:
            return KeyCode.F7
        case 66:
            return KeyCode.F8
        case 67:
            return KeyCode.F9
        case 68:
            return KeyCode.F10
        case 69:
            return KeyCode.NumLock
        case 70:
            return KeyCode.ScrollLock
        case 71:
            return KeyCode.Numpad7
        case 72:
            return KeyCode.Numpad8
        case 73:
            return KeyCode.Numpad9
        case 74:
            return KeyCode.NumpadSubtract
        case 75:
            return KeyCode.Numpad4
        case 76:
            return KeyCode.Numpad5
        case 77:
            return KeyCode.Numpad6
        case 78:
            return KeyCode.NumpadAdd
        case 79:
            return KeyCode.Numpad1
        case 80:
            return KeyCode.Numpad2
        case 81:
            return KeyCode.Numpad3
        case 82:
            return KeyCode.Numpad0
        case 83:
            return KeyCode.NumpadDecimal
        case 85:
            return KeyCode.Lang5
        case 86:
            return KeyCode.IntlBackslash
        case 87:
            return KeyCode.F11
        case 88:
            return KeyCode.F12
        case 89:
            return KeyCode.IntlRo
        case 90:
            return KeyCode.Lang3
        case 91:
            return KeyCode.Lang4
        case 92:
            return KeyCode.Convert
        case 93:
            return KeyCode.KanaMode
        case 94:
            return KeyCode.NonConvert
        case 96:
            return KeyCode.NumpadEnter
        case 97:
            return KeyCode.ControlRight
        case 98:
            return KeyCode.NumpadDivide
        case 99:
            return KeyCode.PrintScreen
        case 100:
            return KeyCode.AltRight
        case 102:
            return KeyCode.Home
        case 103:
            return KeyCode.ArrowUp
        case 104:
            return KeyCode.PageUp
        case 105:
            return KeyCode.ArrowLeft
        case 106:
            return KeyCode.ArrowRight
        case 107:
            return KeyCode.End
        case 108:
            return KeyCode.ArrowDown
        case 109:
            return KeyCode.PageDown
        case 110:
            return KeyCode.Insert
        case 111:
            return KeyCode.Delete
        case 113:
            return KeyCode.AudioVolumeMute
        case 114:
            return KeyCode.AudioVolumeDown
        case 115:
            return KeyCode.AudioVolumeUp
        case 117:
            return KeyCode.NumpadEqual
        case 119:
            return KeyCode.Pause
        case 121:
            return KeyCode.NumpadComma
        case 122:
            return KeyCode.Lang1
        case 123:
            return KeyCode.Lang2
        case 124:
            return KeyCode.IntlYen
        case 125:
            return KeyCode.SuperLeft
        case 126:
            return KeyCode.SuperRight
        case 127:
            return KeyCode.ContextMenu
        case 163:
            return KeyCode.MediaTrackNext
        case 164:
            return KeyCode.MediaPlayPause
        case 165:
            return KeyCode.MediaTrackPrevious
        case 166:
            return KeyCode.MediaStop
        case 183:
            return KeyCode.F13
        case 184:
            return KeyCode.F14
        case 185:
            return KeyCode.F15
        case 186:
            return KeyCode.F16
        case 187:
            return KeyCode.F17
        case 188:
            return KeyCode.F18
        case 189:
            return KeyCode.F19
        case 190:
            return KeyCode.F20
        case 191:
            return KeyCode.F21
        case 192:
            return KeyCode.F22
        case 193:
            return KeyCode.F23
        case 194:
            return KeyCode.F24
        case _:
            return None


def _to_evdev(code: KeyCode) -> Optional[UInt32]:
    match code:
        case KeyCode.Escape:
            return UInt32(1)
        case KeyCode.Digit1:
            return UInt32(2)
        case KeyCode.Digit2:
            return UInt32(3)
        case KeyCode.Digit3:
            return UInt32(4)
        case KeyCode.Digit4:
            return UInt32(5)
        case KeyCode.Digit5:
            return UInt32(6)
        case KeyCode.Digit6:
            return UInt32(7)
        case KeyCode.Digit7:
            return UInt32(8)
        case KeyCode.Digit8:
            return UInt32(9)
        case KeyCode.Digit9:
            return UInt32(10)
        case KeyCode.Digit0:
            return UInt32(11)
        case KeyCode.Minus:
            return UInt32(12)
        case KeyCode.Equal:
            return UInt32(13)
        case KeyCode.Backspace:
            return UInt32(14)
        case KeyCode.Tab:
            return UInt32(15)
        case KeyCode.KeyQ:
            return UInt32(16)
        case KeyCode.KeyW:
            return UInt32(17)
        case KeyCode.KeyE:
            return UInt32(18)
        case KeyCode.KeyR:
            return UInt32(19)
        case KeyCode.KeyT:
            return UInt32(20)
        case KeyCode.KeyY:
            return UInt32(21)
        case KeyCode.KeyU:
            return UInt32(22)
        case KeyCode.KeyI:
            return UInt32(23)
        case KeyCode.KeyO:
            return UInt32(24)
        case KeyCode.KeyP:
            return UInt32(25)
        case KeyCode.BracketLeft:
            return UInt32(26)
        case KeyCode.BracketRight:
            return UInt32(27)
        case KeyCode.Enter:
            return UInt32(28)
        case KeyCode.ControlLeft:
            return UInt32(29)
        case KeyCode.KeyA:
            return UInt32(30)
        case KeyCode.KeyS:
            return UInt32(31)
        case KeyCode.KeyD:
            return UInt32(32)
        case KeyCode.KeyF:
            return UInt32(33)
        case KeyCode.KeyG:
            return UInt32(34)
        case KeyCode.KeyH:
            return UInt32(35)
        case KeyCode.KeyJ:
            return UInt32(36)
        case KeyCode.KeyK:
            return UInt32(37)
        case KeyCode.KeyL:
            return UInt32(38)
        case KeyCode.Semicolon:
            return UInt32(39)
        case KeyCode.Quote:
            return UInt32(40)
        case KeyCode.Backquote:
            return UInt32(41)
        case KeyCode.ShiftLeft:
            return UInt32(42)
        case KeyCode.Backslash:
            return UInt32(43)
        case KeyCode.KeyZ:
            return UInt32(44)
        case KeyCode.KeyX:
            return UInt32(45)
        case KeyCode.KeyC:
            return UInt32(46)
        case KeyCode.KeyV:
            return UInt32(47)
        case KeyCode.KeyB:
            return UInt32(48)
        case KeyCode.KeyN:
            return UInt32(49)
        case KeyCode.KeyM:
            return UInt32(50)
        case KeyCode.Comma:
            return UInt32(51)
        case KeyCode.Period:
            return UInt32(52)
        case KeyCode.Slash:
            return UInt32(53)
        case KeyCode.ShiftRight:
            return UInt32(54)
        case KeyCode.NumpadMultiply:
            return UInt32(55)
        case KeyCode.AltLeft:
            return UInt32(56)
        case KeyCode.Space:
            return UInt32(57)
        case KeyCode.CapsLock:
            return UInt32(58)
        case KeyCode.F1:
            return UInt32(59)
        case KeyCode.F2:
            return UInt32(60)
        case KeyCode.F3:
            return UInt32(61)
        case KeyCode.F4:
            return UInt32(62)
        case KeyCode.F5:
            return UInt32(63)
        case KeyCode.F6:
            return UInt32(64)
        case KeyCode.F7:
            return UInt32(65)
        case KeyCode.F8:
            return UInt32(66)
        case KeyCode.F9:
            return UInt32(67)
        case KeyCode.F10:
            return UInt32(68)
        case KeyCode.NumLock:
            return UInt32(69)
        case KeyCode.ScrollLock:
            return UInt32(70)
        case KeyCode.Numpad7:
            return UInt32(71)
        case KeyCode.Numpad8:
            return UInt32(72)
        case KeyCode.Numpad9:
            return UInt32(73)
        case KeyCode.NumpadSubtract:
            return UInt32(74)
        case KeyCode.Numpad4:
            return UInt32(75)
        case KeyCode.Numpad5:
            return UInt32(76)
        case KeyCode.Numpad6:
            return UInt32(77)
        case KeyCode.NumpadAdd:
            return UInt32(78)
        case KeyCode.Numpad1:
            return UInt32(79)
        case KeyCode.Numpad2:
            return UInt32(80)
        case KeyCode.Numpad3:
            return UInt32(81)
        case KeyCode.Numpad0:
            return UInt32(82)
        case KeyCode.NumpadDecimal:
            return UInt32(83)
        case KeyCode.Lang5:
            return UInt32(85)
        case KeyCode.IntlBackslash:
            return UInt32(86)
        case KeyCode.F11:
            return UInt32(87)
        case KeyCode.F12:
            return UInt32(88)
        case KeyCode.IntlRo:
            return UInt32(89)
        case KeyCode.Lang3:
            return UInt32(90)
        case KeyCode.Lang4:
            return UInt32(91)
        case KeyCode.Convert:
            return UInt32(92)
        case KeyCode.KanaMode:
            return UInt32(93)
        case KeyCode.NonConvert:
            return UInt32(94)
        case KeyCode.NumpadEnter:
            return UInt32(96)
        case KeyCode.ControlRight:
            return UInt32(97)
        case KeyCode.NumpadDivide:
            return UInt32(98)
        case KeyCode.PrintScreen:
            return UInt32(99)
        case KeyCode.AltRight:
            return UInt32(100)
        case KeyCode.Home:
            return UInt32(102)
        case KeyCode.ArrowUp:
            return UInt32(103)
        case KeyCode.PageUp:
            return UInt32(104)
        case KeyCode.ArrowLeft:
            return UInt32(105)
        case KeyCode.ArrowRight:
            return UInt32(106)
        case KeyCode.End:
            return UInt32(107)
        case KeyCode.ArrowDown:
            return UInt32(108)
        case KeyCode.PageDown:
            return UInt32(109)
        case KeyCode.Insert:
            return UInt32(110)
        case KeyCode.Delete:
            return UInt32(111)
        case KeyCode.AudioVolumeMute:
            return UInt32(113)
        case KeyCode.AudioVolumeDown:
            return UInt32(114)
        case KeyCode.AudioVolumeUp:
            return UInt32(115)
        case KeyCode.NumpadEqual:
            return UInt32(117)
        case KeyCode.Pause:
            return UInt32(119)
        case KeyCode.NumpadComma:
            return UInt32(121)
        case KeyCode.Lang1:
            return UInt32(122)
        case KeyCode.Lang2:
            return UInt32(123)
        case KeyCode.IntlYen:
            return UInt32(124)
        case KeyCode.SuperLeft:
            return UInt32(125)
        case KeyCode.SuperRight:
            return UInt32(126)
        case KeyCode.ContextMenu:
            return UInt32(127)
        case KeyCode.MediaTrackNext:
            return UInt32(163)
        case KeyCode.MediaPlayPause:
            return UInt32(164)
        case KeyCode.MediaTrackPrevious:
            return UInt32(165)
        case KeyCode.MediaStop:
            return UInt32(166)
        case KeyCode.F13:
            return UInt32(183)
        case KeyCode.F14:
            return UInt32(184)
        case KeyCode.F15:
            return UInt32(185)
        case KeyCode.F16:
            return UInt32(186)
        case KeyCode.F17:
            return UInt32(187)
        case KeyCode.F18:
            return UInt32(188)
        case KeyCode.F19:
            return UInt32(189)
        case KeyCode.F20:
            return UInt32(190)
        case KeyCode.F21:
            return UInt32(191)
        case KeyCode.F22:
            return UInt32(192)
        case KeyCode.F23:
            return UInt32(193)
        case KeyCode.F24:
            return UInt32(194)
        case _:
            return None


union NativeKey(Copyable, Equatable):
    case Unidentified()
    case Android(UInt32)
    case MacOS(UInt16)
    case Windows(UInt16)
    case Xkb(UInt32)
    case Web(SmolStr)

    def __eq__(self, other: Self) -> Bool:
        match self:
            case Self.Unidentified():
                return other.is_unidentified()
            case Self.Android(value):
                match other:
                    case Self.Android(actual):
                        return value == actual
                    case _:
                        return False
            case Self.MacOS(value):
                match other:
                    case Self.MacOS(actual):
                        return value == actual
                    case _:
                        return False
            case Self.Windows(value):
                match other:
                    case Self.Windows(actual):
                        return value == actual
                    case _:
                        return False
            case Self.Xkb(value):
                match other:
                    case Self.Xkb(actual):
                        return value == actual
                    case _:
                        return False
            case Self.Web(value):
                match other:
                    case Self.Web(actual):
                        return value == actual
                    case _:
                        return False

    def is_unidentified(self) -> Bool:
        match self:
            case Self.Unidentified():
                return True
            case _:
                return False

    @staticmethod
    def from_native_key_code(code: NativeKeyCode) -> Self:
        match code:
            case NativeKeyCode.Unidentified():
                return Self.Unidentified()
            case NativeKeyCode.Android(n):
                return Self.Android(n)
            case NativeKeyCode.MacOS(n):
                return Self.MacOS(n)
            case NativeKeyCode.Windows(n):
                return Self.Windows(n)
            case NativeKeyCode.Xkb(n):
                return Self.Xkb(n)

    def eq_native_key_code(self, other: NativeKeyCode) -> Bool:
        match self:
            case Self.Unidentified():
                return other == NativeKeyCode.Unidentified()
            case Self.Android(value):
                return other == NativeKeyCode.Android(value)
            case Self.MacOS(value):
                return other == NativeKeyCode.MacOS(value)
            case Self.Windows(value):
                return other == NativeKeyCode.Windows(value)
            case Self.Xkb(value):
                return other == NativeKeyCode.Xkb(value)
            case Self.Web(_):
                return False


union Key(Copyable, Equatable):
    """Logical meaning of a key press after layout translation.

    Upstream is `Key<Str = SmolStr>`. The borrowed `Key<&str>` form exists only for Rust lifetimes,
    so the port has one form that owns its `SmolStr`.
    """

    case Named(NamedKey)
    case Character(SmolStr)
    case Unidentified(NativeKey)
    case Dead(Optional[Codepoint])

    def __eq__(self, other: Self) -> Bool:
        match self:
            case Self.Named(value):
                match other:
                    case Self.Named(actual):
                        return value == actual
                    case _:
                        return False
            case Self.Character(value):
                match other:
                    case Self.Character(actual):
                        return value == actual
                    case _:
                        return False
            case Self.Unidentified(value):
                match other:
                    case Self.Unidentified(actual):
                        return value == actual
                    case _:
                        return False
            case Self.Dead(value):
                match other:
                    case Self.Dead(actual):
                        return value == actual
                    case _:
                        return False

    @staticmethod
    def character(s: String) -> Self:
        return Self.Character(SmolStr.new(s))

    def to_text(self) -> Optional[String]:
        match self:
            case Self.Character(value):
                return value.as_str()
            case Self.Named(named):
                var text = named.to_text()
                if text:
                    return String(text.value())
                return None
            case _:
                return None


enum KeyLocation(Copyable, ImplicitlyCopyable, Equatable):
    """Physical region of the keyboard where a key is located."""

    case Standard
    case Left
    case Right
    case Numpad


struct ModifiersState(Copyable, Defaultable, Equatable, ImplicitlyCopyable, Writable):
    """Active keyboard modifier and lock bits (upstream bitflags, 10 modifiers)."""

    comptime SHIFT: UInt32 = 0b100
    comptime CONTROL: UInt32 = 0b100 << 3
    comptime ALT: UInt32 = 0b100 << 6
    comptime SUPER: UInt32 = 0b100 << 9
    comptime CAPS_LOCK: UInt32 = 0b100 << 12
    comptime NUM_LOCK: UInt32 = 0b100 << 15
    comptime SCROLL_LOCK: UInt32 = 0b100 << 18
    comptime ALT_GRAPH: UInt32 = 0b100 << 21
    comptime HYPER: UInt32 = 0b100 << 24
    comptime XKB_META: UInt32 = 0b100 << 27

    var bits: UInt32

    def __init__(out self):
        self.bits = 0

    def __init__(out self, bits: UInt32):
        self.bits = bits

    def bits_value(self) -> UInt32:
        return self.bits

    def is_empty(self) -> Bool:
        return self.bits == 0

    def intersects(self, flags: UInt32) -> Bool:
        return (self.bits & flags) != 0

    def contains(self, flags: UInt32) -> Bool:
        return (self.bits & flags) == flags

    def __or__(self, other: Self) -> Self:
        return Self(self.bits | other.bits)

    def __and__(self, other: Self) -> Self:
        return Self(self.bits & other.bits)

    def __eq__(self, other: Self) -> Bool:
        return self.bits == other.bits

    def shift_key(self) -> Bool:
        return self.intersects(Self.SHIFT)

    def control_key(self) -> Bool:
        return self.intersects(Self.CONTROL)

    def alt_key(self) -> Bool:
        return self.intersects(Self.ALT)

    def super_key(self) -> Bool:
        return self.intersects(Self.SUPER)

    def caps_lock(self) -> Bool:
        return self.intersects(Self.CAPS_LOCK)

    def num_lock(self) -> Bool:
        return self.intersects(Self.NUM_LOCK)

    def scroll_lock(self) -> Bool:
        return self.intersects(Self.SCROLL_LOCK)

    def alt_graph(self) -> Bool:
        return self.intersects(Self.ALT_GRAPH)

    def hyper_key(self) -> Bool:
        return self.intersects(Self.HYPER)

    def xkb_meta_key(self) -> Bool:
        return self.intersects(Self.XKB_META)

    def write_to[W: Writer](self, mut writer: W):
        writer.write("ModifiersState(", self.bits, ")")


enum ModifiersKeyState(Copyable, ImplicitlyCopyable, Equatable):
    """Press state reported for an individual left/right modifier key."""

    case Pressed
    case Unknown


struct ModifiersKeys(Copyable, Defaultable, Equatable, ImplicitlyCopyable):
    """Sided modifier key press metadata carried by `Modifiers`."""

    comptime LSHIFT: UInt8 = 1 << 0
    comptime RSHIFT: UInt8 = 1 << 1
    comptime LALT: UInt8 = 1 << 2
    comptime RALT: UInt8 = 1 << 3
    comptime LCONTROL: UInt8 = 1 << 4
    comptime RCONTROL: UInt8 = 1 << 5
    comptime LSUPER: UInt8 = 1 << 6
    comptime RSUPER: UInt8 = 1 << 7

    var bits: UInt8

    def __init__(out self):
        self.bits = 0

    def __init__(out self, bits: UInt8):
        self.bits = bits

    def contains(self, flags: UInt8) -> Bool:
        return (self.bits & flags) == flags

    def __eq__(self, other: Self) -> Bool:
        return self.bits == other.bits


struct Modifiers(Copyable, Defaultable, Equatable, ImplicitlyCopyable):
    """Snapshot of modifier flags plus optional left/right modifier key states."""

    var state: ModifiersState
    var pressed_mods: ModifiersKeys

    def __init__(out self):
        self.state = ModifiersState()
        self.pressed_mods = ModifiersKeys()

    def __init__(out self, var state: ModifiersState, var pressed_mods: ModifiersKeys):
        self.state = state^
        self.pressed_mods = pressed_mods^

    @staticmethod
    def from_state(var state: ModifiersState) -> Self:
        return Self(state^, ModifiersKeys())

    def __eq__(self, other: Self) -> Bool:
        return self.state == other.state and self.pressed_mods == other.pressed_mods

    def mod_state(self, key: UInt8) -> ModifiersKeyState:
        if self.pressed_mods.contains(key):
            return ModifiersKeyState.Pressed
        return ModifiersKeyState.Unknown

    def lshift_state(self) -> ModifiersKeyState:
        return self.mod_state(ModifiersKeys.LSHIFT)

    def rshift_state(self) -> ModifiersKeyState:
        return self.mod_state(ModifiersKeys.RSHIFT)

    def lalt_state(self) -> ModifiersKeyState:
        return self.mod_state(ModifiersKeys.LALT)

    def ralt_state(self) -> ModifiersKeyState:
        return self.mod_state(ModifiersKeys.RALT)

    def lcontrol_state(self) -> ModifiersKeyState:
        return self.mod_state(ModifiersKeys.LCONTROL)

    def rcontrol_state(self) -> ModifiersKeyState:
        return self.mod_state(ModifiersKeys.RCONTROL)

    def lsuper_state(self) -> ModifiersKeyState:
        return self.mod_state(ModifiersKeys.LSUPER)

    def rsuper_state(self) -> ModifiersKeyState:
        return self.mod_state(ModifiersKeys.RSUPER)


struct KeyEvent(Copyable, Equatable):
    """A keyboard press or release event targeting a window.

    `text_with_all_modifiers` and `key_without_modifiers` are plain fields here. Upstream's
    `KeyEventExtModifierSupplement` trait only exists to avoid a field/method name clash, which
    Mojo fields do not have.
    """

    var physical_key: PhysicalKey
    var logical_key: Key
    var text: Optional[SmolStr]
    var location: KeyLocation
    var state: ElementState
    var repeat: Bool
    var text_with_all_modifiers: Optional[SmolStr]
    var key_without_modifiers: Key

    def __init__(
        out self,
        var physical_key: PhysicalKey,
        var logical_key: Key,
        var text: Optional[SmolStr],
        var location: KeyLocation,
        var state: ElementState,
        var repeat: Bool,
        var text_with_all_modifiers: Optional[SmolStr],
        var key_without_modifiers: Key,
    ):
        self.physical_key = physical_key^
        self.logical_key = logical_key^
        self.text = text^
        self.location = location
        self.state = state
        self.repeat = repeat
        self.text_with_all_modifiers = text_with_all_modifiers^
        self.key_without_modifiers = key_without_modifiers^

    def __eq__(self, other: Self) -> Bool:
        return (
            self.physical_key == other.physical_key
            and self.logical_key == other.logical_key
            and self.text == other.text
            and self.location == other.location
            and self.state == other.state
            and self.repeat == other.repeat
            and self.text_with_all_modifiers == other.text_with_all_modifiers
            and self.key_without_modifiers == other.key_without_modifiers
        )


def key_code_to_scancode(code: KeyCode) -> Optional[UInt32]:
    """Upstream `PhysicalKeyExtScancode for KeyCode::to_scancode`."""
    return PhysicalKey.Code(code).to_scancode()


def key_code_from_scancode(scancode: UInt32) -> PhysicalKey:
    """Upstream `PhysicalKeyExtScancode for KeyCode::from_scancode`."""
    return PhysicalKey.from_scancode(scancode)
