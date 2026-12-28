# Rust-backed cases from windows_fast_path/direct.rs::primary_spec_for_locale.

def windows_primary_locale_cases() -> List[Tuple[Optional[String], Optional[List[String]]]]:
    return [
        (Optional[String](), Optional[List[String]]()),
        (Optional[String]("zh"), Optional[List[String]](["msyh.ttc", "msyh.ttf"])),
        (Optional[String]("zh-CN"), Optional[List[String]](["msyh.ttc", "msyh.ttf"])),
        (Optional[String]("ZH_Hans_SG"), Optional[List[String]](["msyh.ttc", "msyh.ttf"])),
        (Optional[String]("zh-TW"), Optional[List[String]](["msjh.ttc", "msjh.ttf"])),
        (Optional[String]("zh-Hant-HK"), Optional[List[String]](["msjh.ttc", "msjh.ttf"])),
        (Optional[String]("ja"), Optional[List[String]](["YuGothR.ttc", "YuGothM.ttc", "meiryo.ttc"])),
        (Optional[String]("_JA_jp"), Optional[List[String]](["YuGothR.ttc", "YuGothM.ttc", "meiryo.ttc"])),
        (Optional[String]("ko-KR"), Optional[List[String]](["malgun.ttf"])),
        (Optional[String]("en-US"), Optional[List[String]]()),
        (Optional[String](""), Optional[List[String]]()),
    ]
