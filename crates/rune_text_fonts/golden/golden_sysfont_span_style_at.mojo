# Rust-backed cases from windows_fast_path/state.rs::SpanStyleLookup::style_at.

def windows_span_style_at_cases() -> List[Tuple[Float32, Bool, List[Tuple[UInt32, UInt32, Optional[Float32], Bool]], UInt32, Tuple[Float32, Bool]]]:
    return [
        (Float32(400), False, List[Tuple[UInt32, UInt32, Optional[Float32], Bool]](), UInt32(0), (Float32(400), False)),
        (Float32(400), False, List[Tuple[UInt32, UInt32, Optional[Float32], Bool]]([(UInt32(5), UInt32(10), Optional[Float32](Float32(700)), False)]), UInt32(4), (Float32(400), False)),
        (Float32(400), False, List[Tuple[UInt32, UInt32, Optional[Float32], Bool]]([(UInt32(5), UInt32(10), Optional[Float32](Float32(700)), False)]), UInt32(5), (Float32(700), False)),
        (Float32(400), False, List[Tuple[UInt32, UInt32, Optional[Float32], Bool]]([(UInt32(0), UInt32(8), Optional[Float32](Float32(300)), False), (UInt32(4), UInt32(6), Optional[Float32](Float32(700)), False)]), UInt32(5), (Float32(700), False)),
        (Float32(400), False, List[Tuple[UInt32, UInt32, Optional[Float32], Bool]]([(UInt32(2), UInt32(4), Optional[Float32](), True)]), UInt32(2), (Float32(400), True)),
        (Float32(400), False, List[Tuple[UInt32, UInt32, Optional[Float32], Bool]]([(UInt32(2), UInt32(4), Optional[Float32](), True)]), UInt32(4), (Float32(400), False)),
        (Float32(500), True, List[Tuple[UInt32, UInt32, Optional[Float32], Bool]]([(UInt32(0), UInt32(3), Optional[Float32](Float32(300)), False)]), UInt32(1), (Float32(300), True)),
    ]
