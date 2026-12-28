# Rust-backed cases from windows_fast_path/state.rs::MsyhState::used.

def msyh_used_cases() -> List[Tuple[UInt8, Bool, Bool]]:
    return [
        (UInt8(0), False, False),
        (UInt8(0), True, False),
        (UInt8(1), False, False),
        (UInt8(1), True, True),
        (UInt8(2), False, False),
        (UInt8(2), True, True),
    ]
