# Rust-backed 64-bit cases from loaded_files.rs::cached_ids_heap_bytes.

def loaded_ids_heap_cases() -> List[Tuple[List[UInt32], UInt64]]:
    return [
        (List[UInt32](), UInt64(0)),
        (List[UInt32]([UInt32(1)]), UInt64(20)),
        (List[UInt32]([UInt32(2), UInt32(7), UInt32(11)]), UInt64(28)),
        (List[UInt32](length=8, fill=UInt32(0)), UInt64(48)),
    ]
