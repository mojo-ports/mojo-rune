// Golden-only stand-in for the `rune` crate names that rune-embed's types.rs and props.rs use.
// Colour math comes from rune-core (the real implementation); the three enums only need their
// variant names here because the to_rune() mappings are not compared by the golden.
#![allow(dead_code)]
pub use rune_core::color::Color;

pub mod color {
    pub use rune_core::color::{hex, srgb_decode};
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Align { Start, Center, End }

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Cursor {
    Default, Pointer, Text, Grab, Grabbing, NotAllowed, Move, AllScroll, ResizeColumn, ResizeRow,
    ResizeEw, ResizeNs,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum InputMode { Text, Email, Url, Search, Numeric, Decimal, Tel, None }
