# Rust-backed rows from installed.rs::count_mapped_chars.

def cmap_mapping_count_cases() -> List[Tuple[List[Optional[UInt16]], Int]]:
    return [
        (List[Optional[UInt16]](), 0),
        (List[Optional[UInt16]]([Optional[UInt16](), Optional[UInt16](UInt16(0))]), 0),
        (List[Optional[UInt16]]([Optional[UInt16](UInt16(1))]), 1),
        (List[Optional[UInt16]]([Optional[UInt16](UInt16(0)), Optional[UInt16](UInt16(2)), Optional[UInt16](), Optional[UInt16](UInt16(3))]), 2),
        (List[Optional[UInt16]]([Optional[UInt16](UInt16.max)]), 1),
    ]
