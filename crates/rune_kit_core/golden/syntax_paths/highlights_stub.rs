// Stub of rune-highlights for the syntax/paths golden (step 138.6). Includes upstream langs.rs unchanged and
// reproduces the Lang wrapper of upstream lib.rs (from_name, name, PLAIN, DISABLED_LANG_IDS) without the wasm
// runtime. Built as an rlib by run.sh in this directory.
#![allow(dead_code)]

#[path = "../../../../upstream/src/crates/rune-highlights/src/langs.rs"]
mod langs;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub struct Lang(u8);

const DISABLED_LANG_IDS: [u8; 4] = [9, 80, 105, 143];

impl Lang {
    pub const PLAIN: Lang = Lang(0);

    pub fn from_name(name: &str) -> Option<Lang> {
        langs::lookup_alias_ignore_ascii_case(name)
            .filter(|id| !DISABLED_LANG_IDS.contains(id))
            .map(Lang)
    }

    pub fn name(self) -> &'static str {
        langs::name(usize::from(self.0))
    }
}
