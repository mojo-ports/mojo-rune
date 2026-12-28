# Rust-backed cases from system_fonts/android.rs::normalize_query, normalize_base_stem and eq_normalized_query.

def android_font_query_cases() -> List[Tuple[String, String, String, Bool]]:
    return [
        ("Noto Sans", "notosans", "NotoSans-Regular.ttf", True),
        ("Roboto-Medium", "robotomedium", "Roboto-Medium.ttf", False),
        ("A.B.C", "abc", "A.B.C.ttf", True),
        ("A_B+12", "ab12", "A_B+12[wdth].ttf", True),
        ("Éclair", "clair", "Éclair.ttf", True),
        ("Foo", "foo", "Foo[wdth].ttf", True),
        ("foobar", "foobar", "Foo.ttf", False),
        ("Foo", "foo", "Foo", True),
        ("Foo", "foo", "Foo.bar-baz.ttf", False),
        ("", "", ".ttf", True),
    ]
