#![allow(dead_code)]

#[path = "../../../upstream/src/crates/rune-core/src/key_code.rs"]
mod key_code;
#[path = "../../../upstream/src/crates/rune-window/src/keyboard/scancode.rs"]
mod scancode;

use key_code::KeyCode;
use scancode::*;

#[derive(Clone, Copy)]
enum NativeKeyCode {
    Unidentified,
    Android(u32),
    MacOS(u16),
    Windows(u16),
    Xkb(u32),
}

#[derive(Clone, Copy)]
enum PhysicalKey {
    Code(KeyCode),
    Unidentified(NativeKeyCode),
}

fn scan(value: Option<u32>) -> i64 {
    value.map_or(-1, i64::from)
}

fn reverse(key: PhysicalKey) {
    println!(
        "{} {} {} {} {} {}",
        scan(to_win32_scancode(key)),
        scan(to_win32_scancode_with_layout(key, true)),
        scan(to_win32_scancode_with_layout(key, false)),
        scan(to_macos_scancode(key)),
        scan(to_evdev_scancode(key)),
        scan(key.to_scancode()),
    );
}

fn emit(key: PhysicalKey) {
    let (kind, value) = match key {
        PhysicalKey::Code(code) => (0, code as u32),
        PhysicalKey::Unidentified(native) => match native {
            NativeKeyCode::Unidentified => (1, 0),
            NativeKeyCode::Android(value) => (2, value),
            NativeKeyCode::MacOS(value) => (3, u32::from(value)),
            NativeKeyCode::Windows(value) => (4, u32::from(value)),
            NativeKeyCode::Xkb(value) => (5, value),
        },
    };
    print!("{kind} {value} ");
    reverse(key);
}

fn main() {
    for scan in (0..=65535).chain([65536, 0x1234_0032, 0x8000_0000, u32::MAX]) {
        emit(from_win32_scancode(scan));
        emit(from_macos_scancode(scan));
        emit(from_evdev_scancode(scan));
        emit(from_xkb_keycode(scan));
        emit(PhysicalKey::from_scancode(scan));
    }
    emit(PhysicalKey::Code(KeyCode::F35));
    emit(PhysicalKey::Unidentified(NativeKeyCode::Android(1)));
}
