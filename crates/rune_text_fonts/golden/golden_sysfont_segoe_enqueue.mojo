# Rust-backed cases from windows_fast_path/state.rs::step_segoe Enqueue.

def segoe_enqueue_cases() -> List[Tuple[UInt8, UInt16, UInt16, Bool, Bool, UInt16, Bool, Tuple[UInt8, UInt16, UInt16, Bool, Bool]]]:
    return [
        (UInt8(0), UInt16(0), UInt16(0), False, False, UInt16(3), True, (UInt8(1), UInt16(0), UInt16(3), True, False)),
        (UInt8(2), UInt16(5), UInt16(0), False, False, UInt16(2), False, (UInt8(1), UInt16(5), UInt16(2), False, False)),
        (UInt8(1), UInt16(1), UInt16(2), False, False, UInt16(4), True, (UInt8(1), UInt16(1), UInt16(6), True, False)),
        (UInt8(1), UInt16(1), UInt16(2), True, True, UInt16(0), False, (UInt8(1), UInt16(1), UInt16(2), True, True)),
        (UInt8(1), UInt16(3), UInt16(4), False, True, UInt16(2), False, (UInt8(1), UInt16(3), UInt16(6), False, True)),
        (UInt8(9), UInt16(7), UInt16(8), True, True, UInt16(1), False, (UInt8(9), UInt16(7), UInt16(8), True, True)),
    ]
