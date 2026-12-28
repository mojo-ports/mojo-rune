# Rust-backed cases from system_fonts/windows_fast_path.rs::needs_windows_text_symbols.

def windows_symbol_policy_cases() -> List[Tuple[List[UInt32], Bool]]:
    return [
        (List[UInt32](), False),
        (List[UInt32]([UInt32(0x41)]), False),
        (List[UInt32]([UInt32(0x2605)]), True),
        (List[UInt32]([UInt32(0x1D400)]), True),
        (List[UInt32]([UInt32(0x1F600)]), False),
        (List[UInt32]([UInt32(0x2764)]), True),
        (List[UInt32]([UInt32(0x1F1FA)]), False),
        (List[UInt32]([UInt32(0x41), UInt32(0x1F600)]), False),
        (List[UInt32]([UInt32(0x41), UInt32(0x2605)]), True),
    ]
