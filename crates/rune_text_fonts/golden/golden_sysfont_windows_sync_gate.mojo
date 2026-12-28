# Rust-backed cases from windows_fast_path/direct.rs::FontState::should_sync_windows_primary.

def windows_sync_gate_cases() -> List[Tuple[Bool, Bool, Bool]]:
    return [
        (False, False, False),
        (False, True, False),
        (True, False, False),
        (True, True, True),
    ]
