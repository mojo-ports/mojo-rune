# Rust-backed rows from system_fonts/android/select.rs::tag_matches_cjk.

def android_cjk_bucket_cases() -> List[Tuple[String, Optional[String], Optional[String], String, Bool]]:
    return [
        ("zh", Optional[String](), Optional[String](), "hans", True),
        ("zh", Optional[String](), Optional[String]("cn"), "hans", True),
        ("zh", Optional[String](), Optional[String]("sg"), "hans", True),
        ("zh", Optional[String]("hans"), Optional[String]("tw"), "hans", True),
        ("zh", Optional[String](), Optional[String]("tw"), "hans", False),
        ("zh", Optional[String]("hant"), Optional[String](), "hant", True),
        ("zh", Optional[String](), Optional[String]("tw"), "hant", True),
        ("zh", Optional[String](), Optional[String]("hk"), "hant", True),
        ("zh", Optional[String](), Optional[String]("mo"), "hanthk", True),
        ("zh", Optional[String]("hant"), Optional[String]("cn"), "hanthk", False),
        ("ja", Optional[String](), Optional[String](), "jpan", True),
        ("en", Optional[String]("kana"), Optional[String](), "jpan", True),
        ("ko", Optional[String](), Optional[String](), "kore", True),
        ("en", Optional[String]("hang"), Optional[String](), "kore", True),
        ("en", Optional[String]("latn"), Optional[String](), "kore", False),
        ("zh", Optional[String](), Optional[String]("us"), "hant", False),
        ("zh", Optional[String]("hans"), Optional[String](), "hant", False),
        ("zh", Optional[String](), Optional[String]("hk"), "hanthk", True),
        ("ja", Optional[String](), Optional[String](), "unknown", False),
    ]
