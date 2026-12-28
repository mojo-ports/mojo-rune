# Rust-backed scalar cases from system_fonts/android/select.rs::char_script_is_common_or_inherited.

def android_neutral_script_cases() -> List[Tuple[UInt32, Bool]]:
    return [
        (UInt32(0x0020), True),
        (UInt32(0x060C), True),
        (UInt32(0x0301), True),
        (UInt32(0xFE0F), True),
        (UInt32(0x0041), False),
        (UInt32(0x4E00), False),
        (UInt32(0x0378), False),
        (UInt32(0x10FFFF), False),
    ]
