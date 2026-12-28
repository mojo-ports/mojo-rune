# Rust-backed cases from windows_fast_path/state.rs::SegoeState::{has_loaded,known,text_symbols_pending}.

def segoe_state_info_cases() -> List[Tuple[UInt8, UInt16, UInt16, Bool, Tuple[Bool, UInt16, Bool]]]:
    return [
        (UInt8(0), UInt16(0), UInt16(0), False, (False, UInt16(0), False)),
        (UInt8(1), UInt16(0), UInt16(3), True, (False, UInt16(3), True)),
        (UInt8(1), UInt16(4), UInt16(2), False, (True, UInt16(6), False)),
        (UInt8(2), UInt16(0), UInt16(7), True, (False, UInt16(0), False)),
        (UInt8(2), UInt16(8), UInt16(0), True, (True, UInt16(8), False)),
        (UInt8(7), UInt16(3), UInt16(5), True, (False, UInt16(0), False)),
    ]
