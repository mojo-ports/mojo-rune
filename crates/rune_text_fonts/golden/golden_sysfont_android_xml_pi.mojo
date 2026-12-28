# Rust-backed cases from system_fonts/android/xml.rs XmlScanner::next_token processing-instruction branch.

def android_xml_processing_instruction_cases() -> List[Tuple[String, Int, Bool, Int]]:
    return [
        ("<?xml version='1.0'?>tail", 0, True, 21),
        ("x<?target data?>z", 1, True, 16),
        ("<?p?>", 0, True, 5),
        ("<?東京?>x", 0, True, 10),
        ("<?unfinished", 0, False, 12),
        ("<?x?", 0, False, 4),
        ("<other>", 0, False, 7),
        ("<?ok?>", 1, False, 6),
    ]
