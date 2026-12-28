# Rust-backed cases from system_fonts/coverage/load.rs::has_unloaded_mono_script.

def unloaded_mono_script_cases() -> List[Tuple[UInt64, List[UInt32], Bool]]:
    return [
        (UInt64(0), List[UInt32](), False),
        (UInt64(3), List[UInt32]([UInt32(0), UInt32(1)]), False),
        (UInt64(1), List[UInt32]([UInt32(0), UInt32(1)]), True),
        (UInt64(2), List[UInt32]([UInt32(0), UInt32(1)]), True),
        (UInt64.max, List[UInt32]([UInt32(63)]), False),
        (UInt64.max, List[UInt32]([UInt32(64)]), True),
        (UInt64(0), List[UInt32]([UInt32(64)]), True),
        (UInt64(0), List[UInt32]([UInt32(3), UInt32(5)]), True),
    ]
