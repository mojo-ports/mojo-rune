# Rust-backed cases from system_fonts/android/xml.rs parse_familyset font index mapping.

def android_font_index_cases() -> List[Tuple[String, UInt32]]:
    return [
        ("0", UInt32(0)),
        ("7", UInt32(7)),
        (" 42 \t", UInt32(42)),
        ("4294967295", UInt32(4294967295)),
        ("4294967296", UInt32(0)),
        ("-1", UInt32(0)),
        ("1.5", UInt32(0)),
        ("", UInt32(0)),
        ("12x", UInt32(0)),
    ]
