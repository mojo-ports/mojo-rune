# Rust-backed cases from system_fonts/installed.rs::push_weight_range.
from std.math import inf, nan

def installed_weight_range_cases() -> List[Tuple[Float32, Float32, List[UInt16]]]:
    return [
        (Float32(0), Float32(1000), List[UInt16]([UInt16(100), UInt16(200), UInt16(300), UInt16(400), UInt16(500), UInt16(600), UInt16(700), UInt16(800), UInt16(900)])),
        (Float32(100), Float32(100), List[UInt16]()),
        (Float32(100), Float32(200), List[UInt16]([UInt16(100), UInt16(200)])),
        (Float32(199.99), Float32(200.01), List[UInt16]([UInt16(200)])),
        (Float32(200.01), Float32(899.99), List[UInt16]([UInt16(300), UInt16(400), UInt16(500), UInt16(600), UInt16(700), UInt16(800)])),
        (Float32(901), Float32(1200), List[UInt16]()),
        (Float32(-100), Float32(99.99), List[UInt16]()),
        (Float32(500), Float32(400), List[UInt16]()),
        (inf[DType.float32](), Float32(900), List[UInt16]()),
        (Float32(100), nan[DType.float32](), List[UInt16]()),
    ]
