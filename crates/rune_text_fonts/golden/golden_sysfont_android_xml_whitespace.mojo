# Rust-backed cases from system_fonts/android/xml.rs::XmlScanner::skip_ws.

def android_xml_whitespace_cases() -> List[Tuple[String, Int, Int]]:
    return [
        ("abc", 0, 0),
        (" \t\n\r\v\f<font", 0, 6),
        ("<font", 1, 1),
        ("  <font", 0, 2),
        ("\u00a0 <font", 0, 0),
        ("\u2003<font", 0, 0),
    ]
