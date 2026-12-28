# Rust-backed cases from windows_fast_path/state.rs::SegoeStyles::for_style.
from std.math import inf, nan

def segoe_style_cases() -> List[Tuple[Float32, Bool, UInt16]]:
    return [
        (Float32(300), False, UInt16(8)),
        (Float32(325), False, UInt16(8)),
        (Float32(325.01), False, UInt16(16)),
        (Float32(375), False, UInt16(16)),
        (Float32(375.01), False, UInt16(1)),
        (Float32(499.99), False, UInt16(1)),
        (Float32(500), False, UInt16(4)),
        (Float32(649.99), False, UInt16(4)),
        (Float32(650), False, UInt16(2)),
        (Float32(325), True, UInt16(256)),
        (Float32(325.01), True, UInt16(512)),
        (Float32(375.01), True, UInt16(32)),
        (Float32(500), True, UInt16(128)),
        (Float32(650), True, UInt16(64)),
        (inf[DType.float32](), False, UInt16(1)),
        (nan[DType.float32](), True, UInt16(32)),
    ]
