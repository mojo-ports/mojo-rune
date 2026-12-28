# Rust-backed cases from windows_fast_path/state.rs::step_segoe Complete.

def segoe_complete_cases() -> List[Tuple[UInt8, UInt16, UInt16, Bool, Bool, UInt16, Bool, Tuple[UInt8, UInt16, UInt16, Bool, Bool, Bool, Bool]]]:
    return [
        (UInt8(0), UInt16(0), UInt16(0), False, False, UInt16(0), False, (UInt8(2), UInt16(0), UInt16(0), False, False, False, False)),
        (UInt8(0), UInt16(0), UInt16(0), False, False, UInt16(2), True, (UInt8(2), UInt16(2), UInt16(0), False, False, True, False)),
        (UInt8(2), UInt16(1), UInt16(0), False, False, UInt16(1), False, (UInt8(2), UInt16(1), UInt16(0), False, False, False, False)),
        (UInt8(2), UInt16(1), UInt16(0), False, False, UInt16(2), False, (UInt8(2), UInt16(3), UInt16(0), False, False, True, False)),
        (UInt8(1), UInt16(1), UInt16(6), True, False, UInt16(2), False, (UInt8(1), UInt16(3), UInt16(4), True, False, True, False)),
        (UInt8(1), UInt16(1), UInt16(2), True, True, UInt16(2), False, (UInt8(2), UInt16(3), UInt16(0), False, False, True, True)),
        (UInt8(1), UInt16(3), UInt16(2), True, False, UInt16(2), True, (UInt8(2), UInt16(3), UInt16(0), False, False, False, False)),
        (UInt8(1), UInt16(1), UInt16(2), True, False, UInt16(1), True, (UInt8(1), UInt16(1), UInt16(2), False, False, False, False)),
    ]
