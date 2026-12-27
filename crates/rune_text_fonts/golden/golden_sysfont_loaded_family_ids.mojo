# Rust-backed cases from loaded_files.rs::extend_cached_ids.

@fieldwise_init
struct LoadedFamilyIdsCase(Movable):
    var cached: List[UInt32]
    var added: List[UInt32]
    var expected: List[UInt32]


def loaded_family_ids_cases() -> List[LoadedFamilyIdsCase]:
    return [
        LoadedFamilyIdsCase([UInt32(1), UInt32(3)], [UInt32(3), UInt32(2), UInt32(2)], [UInt32(1), UInt32(2), UInt32(3)]),
        LoadedFamilyIdsCase([UInt32(1), UInt32(3)], [], [UInt32(1), UInt32(3)]),
        LoadedFamilyIdsCase([UInt32(1), UInt32(3)], [UInt32(1), UInt32(3)], [UInt32(1), UInt32(3)]),
        LoadedFamilyIdsCase([], [UInt32(8), UInt32(4), UInt32(8)], [UInt32(4), UInt32(8)]),
        LoadedFamilyIdsCase([], [], []),
    ]
