#[path = "../../../../../../../upstream/src/crates/rune-transfer/src/clipboard/macos/uti.rs"]
mod uti;

pub(super) fn custom_format_to_uti(format: &str) -> Option<String> {
    uti::custom_format_to_uti(format).map(|value| value.to_string())
}

pub(super) fn uti_to_mime(value: &str) -> String {
    uti::uti_to_mime(value)
}
