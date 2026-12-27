# Rust-backed rank components from installed.rs::select_family_face_from_paths.

def installed_face_rank_cases() -> List[Tuple[Bool, UInt8, Float32, Float32, UInt64]]:
    return [
        (True, UInt8(0), Float32(1), Float32(400), UInt64(0)),
        (False, UInt8(0), Float32(1), Float32(400), UInt64(1) << UInt64(34)),
        (True, UInt8(1), Float32(1), Float32(400), UInt64(1) << UInt64(32)),
        (True, UInt8(2), Float32(1), Float32(400), UInt64(2) << UInt64(32)),
        (True, UInt8(0), Float32(1.1), Float32(400), UInt64(100) << UInt64(20)),
        (True, UInt8(0), Float32(1), Float32(500), UInt64(1000)),
        (True, UInt8(1), Float32(1.1), Float32(500), (UInt64(1) << UInt64(32)) | (UInt64(100) << UInt64(20)) | UInt64(1000)),
    ]
