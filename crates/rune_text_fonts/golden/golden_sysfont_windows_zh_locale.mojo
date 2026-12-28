# Rust-backed cases from system_fonts/windows_fast_path.rs::is_simplified_chinese_locale.

def windows_zh_locale_cases() -> List[Tuple[Optional[String], Bool]]:
    return [
        (Optional[String](), False),
        (Optional[String](""), False),
        (Optional[String]("zh"), True),
        (Optional[String]("ZH-cn"), True),
        (Optional[String]("zh_Hans"), True),
        (Optional[String]("zh-SG"), True),
        (Optional[String]("zh--CN"), True),
        (Optional[String]("_zh_CN"), True),
        (Optional[String]("en-US"), False),
        (Optional[String]("ja"), False),
        (Optional[String]("zh-TW"), False),
        (Optional[String]("zh-Hant-CN"), False),
        (Optional[String]("zh-HK"), False),
        (Optional[String]("zh-MO"), False),
        (Optional[String]("zh-TW-CN"), False),
        (Optional[String]("zh-Hantx"), True),
    ]
