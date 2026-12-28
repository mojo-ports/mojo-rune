# Rust-backed cases from windows_fast_path/state.rs::MsyhState::known.

def msyh_known_weight_cases() -> List[Tuple[UInt8, UInt8, UInt8, UInt8]]:
    return [
        (UInt8(0), UInt8(0), UInt8(0), UInt8(0)),
        (UInt8(1), UInt8(1), UInt8(2), UInt8(3)),
        (UInt8(1), UInt8(5), UInt8(2), UInt8(7)),
        (UInt8(2), UInt8(5), UInt8(2), UInt8(5)),
        (UInt8(2), UInt8(0), UInt8(4), UInt8(0)),
        (UInt8(9), UInt8(7), UInt8(3), UInt8(0)),
    ]
