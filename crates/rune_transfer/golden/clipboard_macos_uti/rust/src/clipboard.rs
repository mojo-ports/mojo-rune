#[path = "../../../../../../upstream/src/crates/rune-transfer/src/clipboard/mime.rs"]
pub(super) mod mime;

pub(super) mod macos;

pub(super) fn custom_format_to_uti(format: &str) -> Option<String> {
    macos::custom_format_to_uti(format)
}

pub(super) fn uti_to_mime(value: &str) -> String {
    macos::uti_to_mime(value)
}
