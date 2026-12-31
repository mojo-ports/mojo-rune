// Stub of the rune facade crate for the menu golden: the items menu/mod.rs and the driver use.
// Built as its own crate (`--crate-name rune`), since upstream refers to it as an extern crate.
#![allow(dead_code)]

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Mods {
    pub shift: bool,
    pub cmd: bool,
    pub alt: bool,
    pub ctrl: bool,
}

#[derive(Clone, Debug, PartialEq)]
pub enum Key {
    Escape,
    Enter,
    Up,
    Down,
    Left,
    Right,
    Tab,
    Text(String),
}

#[derive(Clone, Debug, PartialEq)]
pub struct KeyEvent {
    pub key: Key,
    pub mods: Mods,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct TextEdit {
    pub text: String,
    pub focused: bool,
    composing: bool,
}

impl TextEdit {
    pub fn new(text: &str) -> Self {
        TextEdit { text: text.to_owned(), focused: false, composing: false }
    }
    pub fn is_composing(&self) -> bool {
        self.composing
    }
    pub fn set_selection(&mut self, _anchor: usize, _focus: usize) {}
}

#[derive(Default)]
pub struct Tx;

impl Tx {
    pub fn instant(&mut self) {}
    pub fn scroll_into_view(&mut self, _key: String) {}
}

