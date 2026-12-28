# Rust-backed cases from windows_fast_path/state.rs::step_segoe Request.

def segoe_request_cases() -> List[Tuple[UInt8, UInt16, UInt16, Bool, Bool, UInt16, Bool, Bool, Tuple[UInt8, UInt16, Bool, Bool]]]:
    return [
        (UInt8(0), UInt16(0), UInt16(0), False, False, UInt16(1), True, False, (UInt8(1), UInt16(1), True, False)),
        (UInt8(0), UInt16(0), UInt16(0), False, False, UInt16(1), True, True, (UInt8(0), UInt16(0), False, False)),
        (UInt8(1), UInt16(1), UInt16(2), True, False, UInt16(4), True, False, (UInt8(2), UInt16(0), False, True)),
        (UInt8(1), UInt16(1), UInt16(2), False, False, UInt16(4), True, False, (UInt8(1), UInt16(4), True, False)),
        (UInt8(1), UInt16(1), UInt16(2), True, False, UInt16(4), False, False, (UInt8(1), UInt16(4), False, False)),
        (UInt8(1), UInt16(0), UInt16(1), False, False, UInt16(1), False, False, (UInt8(2), UInt16(0), False, True)),
        (UInt8(1), UInt16(1), UInt16(2), False, False, UInt16(1), False, False, (UInt8(0), UInt16(0), False, False)),
        (UInt8(1), UInt16(1), UInt16(2), False, True, UInt16(2), False, True, (UInt8(2), UInt16(0), False, True)),
        (UInt8(2), UInt16(3), UInt16(0), False, False, UInt16(3), False, False, (UInt8(0), UInt16(0), False, False)),
    ]
