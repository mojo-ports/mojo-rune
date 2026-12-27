# Rust-backed cases from core_text.rs::try_cached_family_files and try_cached_fallback_family_files.

@fieldwise_init
struct CoreTextCachePolicyCase(Movable):
    var names: List[String]
    var chars: List[UInt32]
    var expect_family: Bool
    var expect_fallback: Bool


def core_text_cache_policy_cases() -> List[CoreTextCachePolicyCase]:
    return [
        CoreTextCachePolicyCase([], [], True, True),
        CoreTextCachePolicyCase(["Arial"], [], False, True),
        CoreTextCachePolicyCase([], [UInt32(0x41)], True, False),
        CoreTextCachePolicyCase(["Menlo"], [UInt32(0x4E00)], False, False),
    ]
