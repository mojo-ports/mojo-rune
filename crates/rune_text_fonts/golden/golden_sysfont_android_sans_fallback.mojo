# Rust-backed cases from system_fonts/android.rs::sans_fallback_fonts and push_sans_fallback_fonts.

def android_sans_fallback_cases() -> List[Tuple[List[Tuple[String, Optional[String]]], List[String]]]:
    return [
        (List[Tuple[String, Optional[String]]](), List[String]()),
        (
            List[Tuple[String, Optional[String]]]([("/a.ttf", Optional[String]()), ("/b.ttf", Optional[String]("serif"))]),
            List[String](["/a.ttf"]),
        ),
        (
            List[Tuple[String, Optional[String]]]([("/a.ttf", Optional[String]("serif")), ("/b.ttf", Optional[String]("SANS-SERIF")), ("/c.ttf", Optional[String]("emoji"))]),
            List[String](["/b.ttf"]),
        ),
        (
            List[Tuple[String, Optional[String]]]([("/a.ttf", Optional[String]("serif")), ("/b.ttf", Optional[String]("emoji"))]),
            List[String](["/a.ttf", "/b.ttf"]),
        ),
        (
            List[Tuple[String, Optional[String]]]([("/same.ttf", Optional[String]()), ("/same.ttf", Optional[String]("sans-serif")), ("/other.ttf", Optional[String]())]),
            List[String](["/same.ttf", "/other.ttf"]),
        ),
        (
            List[Tuple[String, Optional[String]]]([("/a.ttf", Optional[String]("serif")), ("/b.ttf", Optional[String]("sans-serif")), ("/c.ttf", Optional[String]())]),
            List[String](["/b.ttf", "/c.ttf"]),
        ),
    ]
