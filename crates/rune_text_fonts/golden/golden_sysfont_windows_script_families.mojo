# Rust-backed cases from script_fallbacks.rs::windows_script_default_families.

@fieldwise_init
struct WindowsScriptFamiliesCase(Movable):
    var script: String
    var expected: List[String]


def windows_script_families_cases() -> List[WindowsScriptFamiliesCase]:
    return [
        WindowsScriptFamiliesCase("Arab", ["Segoe UI", "Arial"]),
        WindowsScriptFamiliesCase("Hebr", ["Segoe UI", "Arial"]),
        WindowsScriptFamiliesCase("Deva", ["Nirmala UI", "Nirmala Text"]),
        WindowsScriptFamiliesCase("Beng", ["Nirmala UI", "Nirmala Text"]),
        WindowsScriptFamiliesCase("Taml", ["Nirmala UI", "Nirmala Text"]),
        WindowsScriptFamiliesCase("Thai", ["Leelawadee UI", "Tahoma"]),
        WindowsScriptFamiliesCase("Hani", []),
        WindowsScriptFamiliesCase("arab", []),
        WindowsScriptFamiliesCase("Arab ", []),
    ]
