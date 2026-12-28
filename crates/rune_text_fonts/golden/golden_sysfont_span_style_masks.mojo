# Rust-backed cases from windows_fast_path/state.rs::SpanStyleLookup::new.

def windows_span_style_mask_cases() -> List[Tuple[Float32, Bool, List[Tuple[Optional[Float32], Bool]], Tuple[UInt8, UInt16]]]:
    return [
        (Float32(400), False, List[Tuple[Optional[Float32], Bool]](), (UInt8(1), UInt16(1))),
        (Float32(400), False, List[Tuple[Optional[Float32], Bool]]([(Optional[Float32](Float32(700)), False)]), (UInt8(3), UInt16(3))),
        (Float32(400), False, List[Tuple[Optional[Float32], Bool]]([(Optional[Float32](), True)]), (UInt8(1), UInt16(33))),
        (Float32(400), False, List[Tuple[Optional[Float32], Bool]]([(Optional[Float32](Float32(700)), True)]), (UInt8(3), UInt16(65))),
        (Float32(400), False, List[Tuple[Optional[Float32], Bool]]([(Optional[Float32](Float32(300)), False), (Optional[Float32](), True)]), (UInt8(5), UInt16(297))),
        (Float32(400), True, List[Tuple[Optional[Float32], Bool]]([(Optional[Float32](Float32(700)), False)]), (UInt8(3), UInt16(96))),
    ]
