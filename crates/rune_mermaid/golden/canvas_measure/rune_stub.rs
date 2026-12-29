// Stand-in for the `rune` crate that rune-mermaid imports. Only the types the measure code
// touches are real: `text` is the mermaid shim's `text.rs`, compiled in place (its empty-cache
// path is `fallback_size`, which is what the Mojo port ports). The other types are plain
// stand-ins for names the model and builder files import; the measure code never reads them.
#![allow(dead_code, unused)]

#[path = "@REPO@/upstream/src/tools/mermaid-wasm/rune-shim/src/text.rs"]
pub mod text;

pub mod tok {
    #[derive(Clone, Copy, Debug, PartialEq)]
    pub enum Family {
        Sans,
        Mono,
        SystemMono,
        Named(&'static str),
    }

    #[derive(Clone, Copy, Debug, PartialEq)]
    pub enum OpticalSize {
        Auto,
        FontDefault,
        Fixed(f32),
    }
}

use tok::{Family, OpticalSize};

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct TextStyle {
    pub size: f32,
    pub weight: f32,
    pub family: Family,
    pub line_height: f32,
    pub tracking: f32,
    pub variations: &'static str,
    pub features: &'static str,
    pub optical_size: OpticalSize,
    pub italic: bool,
}

#[derive(Clone, Debug, PartialEq, Default)]
pub struct Span {
    pub start: usize,
    pub end: usize,
    pub size: Option<f32>,
    pub mono: bool,
    pub bg: Option<Color>,
    pub bg_pad: f32,
}

impl Span {
    pub fn new(start: usize, end: usize) -> Span {
        Span { start, end, ..Default::default() }
    }
    pub fn mono(mut self) -> Span {
        self.mono = true;
        self
    }
    pub fn size(mut self, size: f32) -> Span {
        self.size = Some(size);
        self
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Default)]
pub struct Color {
    pub r: f32,
    pub g: f32,
    pub b: f32,
    pub a: f32,
}

impl Color {
    pub const TRANSPARENT: Color = Color { r: 0.0, g: 0.0, b: 0.0, a: 0.0 };
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Align {
    Start,
    Center,
    End,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum LineCap {
    Butt,
    Round,
    Square,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Shape {
    Rect,
}
