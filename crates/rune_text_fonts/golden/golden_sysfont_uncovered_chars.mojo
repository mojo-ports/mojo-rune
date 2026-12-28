# Rust-backed cases from system_fonts/windows_fast_path.rs::uncovered_chars_in_blobs.

def windows_uncovered_char_cases() -> List[Tuple[List[String], UInt32, List[UInt32], List[UInt32]]]:
    return [
        (List[String](["Inter-Regular.ttf"]), UInt32(0), List[UInt32]([UInt32(0x41), UInt32(0x20), UInt32(0x378)]), List[UInt32]([UInt32(0x378)])),
        (List[String](["Inter-Regular.ttf", "IBMPlexMono-Regular.ttf"]), UInt32(0), List[UInt32]([UInt32(0x41), UInt32(0x20), UInt32(0x378)]), List[UInt32]([UInt32(0x378)])),
        (List[String](["Inter-Regular.ttf"]), UInt32(1), List[UInt32]([UInt32(0x41), UInt32(0x378)]), List[UInt32]([UInt32(0x41), UInt32(0x378)])),
        (List[String](), UInt32(0), List[UInt32]([UInt32(0x41), UInt32(0x378)]), List[UInt32]([UInt32(0x41), UInt32(0x378)])),
    ]
