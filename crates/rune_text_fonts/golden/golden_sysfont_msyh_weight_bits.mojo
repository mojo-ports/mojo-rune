# Rust-backed cases from windows_fast_path/state.rs::MsyhWeights::for_weight.
from std.math import inf, nan


def msyh_weight_cases() -> List[Tuple[Float32, UInt8]]:
    return [
        (Float32(0), UInt8(4)),
        (Float32(345), UInt8(4)),
        (Float32(345.01), UInt8(1)),
        (Float32(400), UInt8(1)),
        (Float32(549.99), UInt8(1)),
        (Float32(550), UInt8(2)),
        (Float32(1000), UInt8(2)),
        (Float32(-1), UInt8(4)),
        (inf[DType.float32](), UInt8(1)),
        (nan[DType.float32](), UInt8(1)),
    ]
