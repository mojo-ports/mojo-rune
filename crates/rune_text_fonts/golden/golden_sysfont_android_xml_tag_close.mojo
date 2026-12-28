# Rust-backed cases from system_fonts/android/xml.rs XmlScanner::next_token start-tag loop.

def android_xml_tag_close_cases() -> List[Tuple[String, Int, Bool, Bool, Int]]:
    return [
        (">tail", 0, True, False, 1),
        ("/>tail", 0, True, True, 2),
        ("attrs />", 6, True, True, 8),
        ("/ >", 0, False, False, 0),
        ("x>", 0, False, False, 0),
        ("", 0, False, False, 0),
        ("東京/>", 6, True, True, 8),
        ("/", 0, False, False, 0),
    ]
