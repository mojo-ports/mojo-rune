# Rust-backed cases from system_fonts/android/xml.rs malformed token recovery (`char::len_utf8`).

def android_xml_recovery_char_step_cases() -> List[Tuple[String, Int, Int]]:
    return [
        ("abc", 0, 1),
        ("東京", 0, 3),
        ("東京", 3, 3),
        ("éx", 0, 2),
        ("🧭x", 0, 4),
        ("x", 1, 1),
        ("", 0, 1),
        ("a", -1, 1),
    ]
