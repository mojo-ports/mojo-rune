from rune_core.key_code import KeyCode
from rune_window.keyboard import NativeKeyCode, PhysicalKey
from rune_window.keyboard import from_win32_scancode, from_macos_scancode, from_evdev_scancode, from_xkb_keycode
from rune_window.keyboard import to_win32_scancode, to_win32_scancode_with_layout, to_macos_scancode, to_evdev_scancode


def scan(value: Optional[UInt32]) -> Int64:
    return Int64(value.value()) if value else Int64(-1)


def reverse(key: PhysicalKey):
    print(
        scan(to_win32_scancode(key)),
        scan(to_win32_scancode_with_layout(key, True)),
        scan(to_win32_scancode_with_layout(key, False)),
        scan(to_macos_scancode(key)),
        scan(to_evdev_scancode(key)),
        scan(key.to_scancode()),
    )


def emit(key: PhysicalKey):
    match key:
        case PhysicalKey.Code(code):
            print(0, code.ordinal(), end=" ")
        case PhysicalKey.Unidentified(native):
            match native:
                case NativeKeyCode.Unidentified():
                    print(1, 0, end=" ")
                case NativeKeyCode.Android(raw):
                    print(2, raw, end=" ")
                case NativeKeyCode.MacOS(raw):
                    print(3, raw, end=" ")
                case NativeKeyCode.Windows(raw):
                    print(4, raw, end=" ")
                case NativeKeyCode.Xkb(raw):
                    print(5, raw, end=" ")
    reverse(key)


def emit_scancode(raw: UInt32):
    emit(from_win32_scancode(raw))
    emit(from_macos_scancode(raw))
    emit(from_evdev_scancode(raw))
    emit(from_xkb_keycode(raw))
    emit(PhysicalKey.from_scancode(raw))


def main():
    for raw in range(65536):
        emit_scancode(UInt32(raw))
    emit_scancode(65536)
    emit_scancode(0x1234_0032)
    emit_scancode(0x8000_0000)
    emit_scancode(0xffff_ffff)
    emit(PhysicalKey.Code(KeyCode.F35))
    emit(PhysicalKey.Unidentified(NativeKeyCode.Android(1)))
