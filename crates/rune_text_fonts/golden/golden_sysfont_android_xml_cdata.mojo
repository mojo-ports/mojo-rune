# Rust-backed cases from system_fonts/android/xml.rs XmlScanner::next_token CDATA branch.

def android_xml_cdata_cases() -> List[Tuple[String, Int, Optional[String], Int]]:
    return [
        ("<![CDATA[plain]]>tail", 0, Optional[String]("plain"), 17),
        ("before <![CDATA[a < b & c]]>after", 7, Optional[String]("a < b & c"), 28),
        ("<![CDATA[]]>", 0, Optional[String](""), 12),
        ("<![CDATA[東京]]>x", 0, Optional[String]("東京"), 18),
        ("<![CDATA[unfinished", 0, Optional[String](), 19),
        ("<![CDATA[x]", 0, Optional[String](), 11),
        ("<other>", 0, Optional[String](), 7),
        ("<![CDATA[x]]>", 3, Optional[String](), 13),
    ]
