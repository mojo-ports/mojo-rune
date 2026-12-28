# Rust-backed cases from system_fonts/android.rs::resolve_font_in_dirs.

def android_resolve_path_cases() -> List[Tuple[String, List[String], List[String], Optional[String]]]:
    return [
        ("/system/fonts/A.ttf", List[String](["/fonts"]), List[String](["/system/fonts/A.ttf"]), Optional[String]("/system/fonts/A.ttf")),
        ("/system/fonts/A.ttf", List[String](), List[String](), Optional[String]()),
        ("A.ttf", List[String](["/one", "/two"]), List[String](["/two/A.ttf"]), Optional[String]("/two/A.ttf")),
        ("A.ttf", List[String](["/one", "/two"]), List[String](["/one/A.ttf", "/two/A.ttf"]), Optional[String]("/one/A.ttf")),
        ("A.ttf", List[String](["/one"]), List[String](), Optional[String]()),
        ("../A.ttf", List[String](["/one"]), List[String](["/one/../A.ttf"]), Optional[String]()),
        ("dir/../A.ttf", List[String](["/one"]), List[String](["/one/dir/../A.ttf"]), Optional[String]()),
        ("..A.ttf", List[String](["/one"]), List[String](["/one/..A.ttf"]), Optional[String]("/one/..A.ttf")),
        ("A.ttf", List[String]([""]), List[String](["A.ttf"]), Optional[String]("A.ttf")),
    ]
