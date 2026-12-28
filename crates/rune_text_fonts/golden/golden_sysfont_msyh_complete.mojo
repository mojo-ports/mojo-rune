# Rust-backed cases from windows_fast_path/state.rs::step_msyh Complete.

def msyh_complete_cases() -> List[Tuple[UInt8, UInt8, Bool, UInt8, Bool, UInt8, Bool, Tuple[UInt8, UInt8, Bool, UInt8, Bool, Bool, Bool]]]:
    return [
        (UInt8(0), UInt8(0), False, UInt8(0), False, UInt8(0), False, (UInt8(2), UInt8(0), False, UInt8(0), False, False, False)),
        (UInt8(0), UInt8(0), False, UInt8(0), False, UInt8(2), True, (UInt8(2), UInt8(2), True, UInt8(0), False, True, False)),
        (UInt8(2), UInt8(1), False, UInt8(0), False, UInt8(1), False, (UInt8(2), UInt8(1), False, UInt8(0), False, False, False)),
        (UInt8(2), UInt8(1), False, UInt8(0), False, UInt8(2), True, (UInt8(2), UInt8(3), True, UInt8(0), False, True, False)),
        (UInt8(1), UInt8(1), False, UInt8(6), False, UInt8(2), True, (UInt8(1), UInt8(3), True, UInt8(4), False, True, False)),
        (UInt8(1), UInt8(1), True, UInt8(2), True, UInt8(2), False, (UInt8(2), UInt8(3), True, UInt8(0), False, True, True)),
        (UInt8(1), UInt8(3), True, UInt8(2), False, UInt8(2), False, (UInt8(2), UInt8(3), True, UInt8(0), False, False, False)),
        (UInt8(1), UInt8(0), False, UInt8(4), True, UInt8(1), True, (UInt8(1), UInt8(1), True, UInt8(4), True, True, False)),
    ]
