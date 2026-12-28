# Rust-backed cases from system_fonts/android/select.rs::default_script_for_lang.

def android_lang_script_cases() -> List[Tuple[String, Optional[String]]]:
    return [
        ("ar", Optional[String]("arab")), ("fa", Optional[String]("arab")),
        ("he", Optional[String]("hebr")), ("iw", Optional[String]("hebr")), ("yi", Optional[String]("hebr")),
        ("hi", Optional[String]("deva")), ("mr", Optional[String]("deva")), ("ne", Optional[String]("deva")),
        ("bn", Optional[String]("beng")), ("as", Optional[String]("beng")),
        ("th", Optional[String]("thai")), ("lo", Optional[String]("laoo")), ("my", Optional[String]("mymr")),
        ("km", Optional[String]("khmr")), ("bo", Optional[String]("tibt")), ("ti", Optional[String]("ethi")),
        ("ta", Optional[String]("taml")), ("te", Optional[String]("telu")), ("kn", Optional[String]("knda")),
        ("ml", Optional[String]("mlym")), ("gu", Optional[String]("gujr")), ("pa", Optional[String]("guru")),
        ("or", Optional[String]("orya")), ("si", Optional[String]("sinh")), ("ka", Optional[String]("geor")),
        ("hy", Optional[String]("armn")), ("el", Optional[String]("grek")),
        ("ru", Optional[String]("cyrl")), ("uk", Optional[String]("cyrl")), ("bg", Optional[String]("cyrl")),
        ("sr", Optional[String]("cyrl")), ("be", Optional[String]("cyrl")),
        ("ja", Optional[String]("jpan")), ("ko", Optional[String]("kore")), ("zh", Optional[String]("hani")),
        ("en", Optional[String]()), ("AR", Optional[String]()), ("zh-CN", Optional[String]()),
    ]
