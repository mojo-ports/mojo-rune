# Rust-backed cases from windows_fast_path/direct.rs::primary_spec_for_script.

def windows_primary_script_cases() -> List[Tuple[String, Optional[List[String]]]]:
    return [
        ("Arab", Optional[List[String]](["segoeui.ttf"])),
        ("Hebr", Optional[List[String]](["segoeui.ttf"])),
        ("Deva", Optional[List[String]](["Nirmala.ttf", "Nirmala.ttc"])),
        ("Beng", Optional[List[String]](["Nirmala.ttf", "Nirmala.ttc"])),
        ("Taml", Optional[List[String]](["Nirmala.ttf", "Nirmala.ttc"])),
        ("Thai", Optional[List[String]](["LeelawUI.ttf"])),
        ("Hani", Optional[List[String]]()),
        ("arab", Optional[List[String]]()),
        ("Latn", Optional[List[String]]()),
    ]
