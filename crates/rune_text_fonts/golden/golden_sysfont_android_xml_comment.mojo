# Rust-backed cases from system_fonts/android/xml.rs XmlScanner::next_token comment branch.

def android_xml_comment_cases() -> List[Tuple[String, Int, Bool, Int]]:
    return [
        ("<!--ok-->tail", 0, True, 9),
        ("before<!-- two -->x", 6, True, 18),
        ("<!---->", 0, True, 7),
        ("<!--東京-->x", 0, True, 13),
        ("<!--unfinished", 0, False, 14),
        ("<!--one--", 0, False, 9),
        ("<other>", 0, False, 7),
        ("<!--ok-->", 2, False, 9),
    ]
