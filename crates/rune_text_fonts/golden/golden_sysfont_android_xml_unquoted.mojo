# Rust-backed cases from system_fonts/android/xml.rs unquoted attribute value scanner.

def android_xml_unquoted_cases() -> List[Tuple[String, Int, String, Int]]:
    return [
        ("400 weight", 0, "400", 3),
        ("normal/>", 0, "normal", 6),
        ("normal>tail", 0, "normal", 6),
        ("value\tstyle", 0, "value", 5),
        ("value\nstyle", 0, "value", 5),
        ("value\"quoted", 0, "value\"quoted", 12),
        ("value'quoted", 0, "value'quoted", 12),
        ("/tail", 0, "", 0),
        ("東京/", 0, "東京", 6),
        ("tail", 4, "", 4),
    ]
