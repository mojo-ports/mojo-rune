# Rust-backed cases from windows_fast_path/state.rs::step_msyh Request.

def msyh_request_cases() -> List[Tuple[UInt8, UInt8, Bool, UInt8, Bool, UInt8, Tuple[UInt8, UInt8, Bool]]]:
    return [
        (UInt8(0), UInt8(0), False, UInt8(0), False, UInt8(1), (UInt8(1), UInt8(1), False)),
        (UInt8(1), UInt8(1), True, UInt8(2), False, UInt8(4), (UInt8(1), UInt8(4), False)),
        (UInt8(1), UInt8(0), False, UInt8(2), False, UInt8(2), (UInt8(2), UInt8(0), True)),
        (UInt8(1), UInt8(1), True, UInt8(2), False, UInt8(2), (UInt8(2), UInt8(0), True)),
        (UInt8(1), UInt8(3), True, UInt8(0), False, UInt8(1), (UInt8(0), UInt8(0), False)),
        (UInt8(2), UInt8(3), True, UInt8(0), False, UInt8(3), (UInt8(0), UInt8(0), False)),
        (UInt8(1), UInt8(1), True, UInt8(2), True, UInt8(1), (UInt8(0), UInt8(0), True)),
        (UInt8(1), UInt8(1), False, UInt8(2), False, UInt8(4), (UInt8(1), UInt8(4), False)),
    ]
