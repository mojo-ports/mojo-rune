# Rust-backed cases from loaded_files.rs::LoadedFiles::load_files.

def loaded_file_state_ids() -> List[List[UInt32]]:
    return [
        [UInt32(3), UInt32(1)],
        [UInt32(1), UInt32(2)],
        [UInt32(9)],
        [],
        [UInt32(7)],
    ]


def loaded_file_state_expected() -> List[List[UInt32]]:
    return [
        [UInt32(3), UInt32(1)],
        [UInt32(1), UInt32(2)],
        [UInt32(3), UInt32(1)],
        [],
        [],
    ]
