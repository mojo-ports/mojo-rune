# Rust-backed cases from script_fallbacks.rs::fallback_retry_locales.

@fieldwise_init
struct FallbackRetryLocaleCase(Movable):
    var chars: List[UInt32]
    var locale: Optional[String]
    var expected: List[String]


def fallback_retry_locale_cases() -> List[FallbackRetryLocaleCase]:
    return [
        FallbackRetryLocaleCase([UInt32(0x0628)], Optional[String]("pa-Arab-PK"), ["ar", ""]),
        FallbackRetryLocaleCase([UInt32(0x05D0), UInt32(0x0628)], Optional[String](), ["he", "ar", ""]),
        FallbackRetryLocaleCase([UInt32(0x0915)], Optional[String]("HI"), [""]),
        FallbackRetryLocaleCase([UInt32(0x0915)], Optional[String]("fr"), ["hi", ""]),
        FallbackRetryLocaleCase([UInt32(0x0985), UInt32(0x0B95), UInt32(0x0E01)], Optional[String](), ["bn", "ta", "th", ""]),
        FallbackRetryLocaleCase([], Optional[String](), [""]),
        FallbackRetryLocaleCase([UInt32(0x0041)], Optional[String](""), []),
        FallbackRetryLocaleCase([UInt32(0xFB1D)], Optional[String]("he"), [""]),
        FallbackRetryLocaleCase([UInt32(0xA8E0)], Optional[String]("fr"), ["hi", ""]),
        FallbackRetryLocaleCase([UInt32(0x0870)], Optional[String]("ar"), [""]),
        FallbackRetryLocaleCase([UInt32(0x0E80)], Optional[String]("fr"), [""]),
    ]
