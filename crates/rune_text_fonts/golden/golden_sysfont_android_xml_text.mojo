# Rust-backed cases from system_fonts/android/xml.rs XmlScanner::next_token text branch.

def android_xml_text_segment_cases() -> List[Tuple[String, Int, String, Int]]:
    return [
        ("alpha<tag>", 0, "alpha", 5),
        ("before 東京<name", 0, "before 東京", 13),
        ("left&amp;right<end>", 0, "left&amp;right", 14),
        ("head<body", 4, "", 4),
        ("body", 1, "ody", 4),
        ("", 0, "", 0),
        ("abc", 8, "", 3),
    ]
