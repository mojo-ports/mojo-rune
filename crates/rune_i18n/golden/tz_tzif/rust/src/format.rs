// Stub of upstream `format::TimeZone` (the only item `tz.rs` takes from `format`).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash)]
pub enum TimeZone {
    #[default]
    Local,
    Utc,
    FixedOffset(i32),
}
