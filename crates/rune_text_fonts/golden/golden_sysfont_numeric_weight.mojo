# Rust-backed clamp_weight boundary cases from installed.rs.

def numeric_weight_cases() -> List[Tuple[Float32, UInt16]]:
    return [
        (Float32(-1000), UInt16(100)),
        (Float32(99.49), UInt16(100)),
        (Float32(99.5), UInt16(100)),
        (Float32(100.49), UInt16(100)),
        (Float32(100.5), UInt16(101)),
        (Float32(400.4), UInt16(400)),
        (Float32(400.5), UInt16(401)),
        (Float32(899.49), UInt16(899)),
        (Float32(899.5), UInt16(900)),
        (Float32(900.5), UInt16(900)),
        (Float32(1000), UInt16(900)),
    ]
