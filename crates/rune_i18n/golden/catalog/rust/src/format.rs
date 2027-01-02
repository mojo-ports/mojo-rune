// Stub of upstream format.rs: only what catalog, codegen and icu need to compile (copied `PluralCategory`).
use crate::Decimal;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum PluralCategory { Zero, One, Two, Few, Many, Other }

impl PluralCategory {
    pub const ALL: [PluralCategory; 6] = [Self::Zero, Self::One, Self::Two, Self::Few, Self::Many, Self::Other];
    pub const fn suffix(self) -> &'static str {
        match self {
            Self::Zero => "zero",
            Self::One => "one",
            Self::Two => "two",
            Self::Few => "few",
            Self::Many => "many",
            Self::Other => "other",
        }
    }
}

pub struct Formats;
impl Formats {
    pub fn ordinal(&self, _n: u64) -> PluralCategory { unimplemented!() }
    pub fn plural_decimal(&self, _d: &Decimal) -> PluralCategory { unimplemented!() }
    pub fn format_decimal(&self, _d: &Decimal) -> String { unimplemented!() }
}
