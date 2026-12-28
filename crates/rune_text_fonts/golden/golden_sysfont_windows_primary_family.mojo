# Rust-backed cases from windows_fast_path/direct.rs::primary_files_for_family.

def windows_primary_family_cases() -> List[Tuple[String, Optional[List[String]]]]:
    return [
        ("Microsoft YaHei", Optional[List[String]](["msyh.ttc", "msyh.ttf"])),
        (" microsoft yahei ui ", Optional[List[String]](["msyh.ttc", "msyh.ttf"])),
        ("微软雅黑", Optional[List[String]](["msyh.ttc", "msyh.ttf"])),
        ("Microsoft JhengHei UI", Optional[List[String]](["msjh.ttc", "msjh.ttf"])),
        ("微軟正黑體", Optional[List[String]](["msjh.ttc", "msjh.ttf"])),
        ("Yu Gothic UI", Optional[List[String]](["YuGothR.ttc", "YuGothM.ttc", "meiryo.ttc"])),
        ("Meiryo UI", Optional[List[String]](["meiryo.ttc"])),
        ("Malgun Gothic", Optional[List[String]](["malgun.ttf"])),
        ("Segoe UI", Optional[List[String]](["segoeui.ttf"])),
        ("Nirmala UI", Optional[List[String]](["Nirmala.ttf", "Nirmala.ttc"])),
        ("Leelawadee UI", Optional[List[String]](["LeelawUI.ttf"])),
        ("Consolas", Optional[List[String]](["consola.ttf"])),
        ("Cascadia Mono", Optional[List[String]](["CascadiaMono.ttf"])),
        ("Cascadia Code", Optional[List[String]](["CascadiaCode.ttf"])),
        ("Segoe UI Emoji", Optional[List[String]]()),
        ("cascadia code extra", Optional[List[String]]()),
    ]
