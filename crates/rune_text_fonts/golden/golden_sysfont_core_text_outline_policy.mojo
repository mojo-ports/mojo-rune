# Rust-backed cases from core_text.rs::is_unsupported_pingfang_with.

@fieldwise_init
struct CoreTextOutlinePolicyCase(Copyable):
    var family: String
    var path: String
    var has_supported_outlines: Bool
    var expected: Bool


def core_text_outline_policy_cases() -> List[CoreTextOutlinePolicyCase]:
    return [
        CoreTextOutlinePolicyCase("PingFang SC", "", False, True),
        CoreTextOutlinePolicyCase(".pInGfAnG UI TC", "/Fonts/Hiragino.ttc", False, True),
        CoreTextOutlinePolicyCase("Heiti SC", "/Fonts/PingFangUI.ttc", False, True),
        CoreTextOutlinePolicyCase("Heiti SC", "/Fonts/PingFangUI.ttc", True, False),
        CoreTextOutlinePolicyCase("Hiragino Sans GB", "/Fonts/STHeiti.ttc", False, False),
        CoreTextOutlinePolicyCase("Heiti SC", "/Fonts/PingFang/Other.ttc", False, False),
        CoreTextOutlinePolicyCase("Heiti SC", "/Fonts/PingFang.ttc/..", False, False),
        CoreTextOutlinePolicyCase("PingFang SC", "/Fonts/Other.ttc", True, False),
    ]
