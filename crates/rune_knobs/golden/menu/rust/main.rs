// Golden driver: prints popover-menu results from upstream rune-knobs menu/mod.rs in a stable text
// format. menu/mod.rs is included as-is (its `view` submodule is `panel`-gated and left out). The
// crate root supplies stubs: `rune` (Key, KeyEvent, Mods, TextEdit, Tx), `Group` and `Knob` (the
// fields the menu reads), `tree` (the query and substring helpers copied verbatim from tree.rs,
// and a Node type), `keys::group_step_chord` (no chord here), and a `Knobs` value store whose
// `get`, `set`, `checkpoint`, `change`, `pick` and `current` copy state.rs. Build with --edition
// 2015, no --cfg. Mirrors golden.mojo line for line.
#![allow(dead_code)]

use std::collections::{BTreeMap, BTreeSet};

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Knob {
    pub name: &'static str,
    pub label: &'static str,
    pub min: f32,
    pub max: f32,
    pub default: f32,
    pub step: f32,
    pub labels: &'static [&'static str],
    pub about: &'static str,
}

impl Knob {
    pub(crate) fn title(&self) -> &'static str {
        if self.label.is_empty() { self.name } else { self.label }
    }
    pub(crate) fn describe(&self) -> &'static str {
        self.about
    }
    pub(crate) fn choice_value(&self, idx: usize) -> f32 {
        if !self.min.is_finite() {
            return self.clamp(self.min);
        }
        let idx = idx.min(self.labels.len().saturating_sub(1));
        self.min + idx as f32
    }
    pub(crate) fn bounds(&self) -> (f32, f32) {
        if self.min.is_nan() || self.max.is_nan() || self.min >= self.max {
            let v = if self.min.is_finite() {
                self.min
            } else if self.max.is_finite() {
                self.max
            } else if self.default.is_finite() {
                self.default
            } else {
                0.0
            };
            return (v, v);
        }
        (self.min.clamp(-f32::MAX, f32::MAX), self.max.clamp(-f32::MAX, f32::MAX))
    }
    pub(crate) fn clamp(&self, v: f32) -> f32 {
        const MAX_EXACT_STEPS: f64 = (1u64 << 52) as f64;
        let (lo, hi) = self.bounds();
        let v = if v.is_nan() { lo } else { v.clamp(lo, hi) };
        if self.min.is_finite() && self.step > 0.0 && self.step.is_finite() {
            let (lo64, hi64, step64, v64) = (lo as f64, hi as f64, self.step as f64, v as f64);
            let steps = (v64 - lo64) / step64;
            let scale = v64.abs().max(lo64.abs());
            if steps.is_finite() && steps.abs() < MAX_EXACT_STEPS && scale / step64 < MAX_EXACT_STEPS {
                let snapped = lo64 + steps.round() * step64;
                if snapped.is_finite() {
                    return snapped.clamp(lo64, hi64) as f32;
                }
            }
        }
        v
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Group {
    pub name: &'static str,
    pub under: &'static str,
    pub knobs: &'static [Knob],
}

mod tree {
    use std::borrow::Cow;

    // Copied verbatim from tree.rs (`query_words`, `contains_icase`).
    pub(crate) fn query_words(query: &str) -> Vec<Cow<'_, str>> {
        query
            .split_whitespace()
            .map(|w| {
                if w.bytes().all(|b| b.is_ascii() && !b.is_ascii_uppercase()) {
                    Cow::Borrowed(w)
                } else {
                    Cow::Owned(w.to_lowercase())
                }
            })
            .collect()
    }

    pub(crate) fn contains_icase(haystack: &str, needle_lower: &str) -> bool {
        if needle_lower.is_empty() {
            return true;
        }
        if haystack.is_ascii() && needle_lower.is_ascii() {
            let hb = haystack.as_bytes();
            let nb = needle_lower.as_bytes();
            hb.windows(nb.len()).any(|w| w.eq_ignore_ascii_case(nb))
        } else {
            haystack.to_lowercase().contains(needle_lower)
        }
    }

    // Stub: the tree's row plan is not exercised by this golden.
    #[derive(Clone, Copy, Debug, PartialEq, Eq)]
    pub(crate) enum Node {
        Page(&'static str),
        Group(usize),
        Knob(usize, usize),
    }

    pub(crate) struct Plan;

    pub(crate) fn rows(_plan: &Plan) -> Vec<Node> {
        Vec::new()
    }
}

mod keys {
    use rune::{KeyEvent, Tx};

    // Stub: no group-step chord is sent by this golden.
    pub(crate) fn group_step_chord(_ev: &KeyEvent, _tx: Option<&Tx>) -> Option<bool> {
        None
    }
}

#[path = "../../../../../upstream/src/crates/rune-knobs/src/menu/mod.rs"]
mod menu;

use menu::{Event, Hit, Menu};
use rune::{Key, KeyEvent, Mods, TextEdit, Tx};
use tree::Node;

#[derive(Default)]
pub(crate) struct Knobs {
    pub(crate) menu: Menu,
    pub edit: TextEdit,
    pub picking: bool,
    pub group: Option<String>,
    pub hover: Option<String>,
    pub hot: Option<String>,
    pub hot_opt: Option<(String, usize)>,
    pub(crate) at: Option<Node>,
    pub kbd: bool,
    pub cursor: usize,
    pub values: BTreeMap<String, f32>,
    pub undo: Vec<BTreeMap<String, f32>>,
    pub folded: BTreeSet<String>,
    pub unfolded: BTreeSet<String>,
}

impl Knobs {
    pub fn get(&self, k: &Knob) -> f32 {
        k.clamp(self.values.get(k.name).copied().unwrap_or(k.default))
    }
    pub fn set(&mut self, k: &Knob, v: f32) {
        let v = k.clamp(v);
        self.values.insert(k.name.to_owned(), v);
    }
    pub fn checkpoint(&mut self) {
        if self.undo.last() != Some(&self.values) {
            self.undo.push(self.values.clone());
        }
    }
    // Copied from state.rs `change`.
    pub fn change(&mut self, k: &Knob, v: f32) {
        if (self.get(k) - k.clamp(v)).abs() > 1e-6 {
            self.checkpoint();
            self.set(k, v);
        }
    }
    // Copied from state.rs `set_folded` (the folds are not printed here).
    pub fn set_folded(&mut self, name: &str, fold: bool) {
        if fold {
            self.unfolded.remove(name);
            self.folded.insert(name.to_owned());
        } else {
            self.folded.remove(name);
            self.unfolded.insert(name.to_owned());
        }
    }
    // Copied from state.rs `current`.
    pub fn current(&self, groups: &[Group]) -> Option<Group> {
        if self.picking {
            return None;
        }
        self.group.as_deref().and_then(|n| groups.iter().find(|g| g.name == n)).or(groups.first()).copied()
    }
    // Copied from state.rs `pick`.
    pub fn pick(&mut self, group: &str) {
        if self.group.as_deref() != Some(group) {
            self.cursor = 0;
        }
        group.clone_into(self.group.get_or_insert_with(String::new));
        self.set_folded(group, false);
        self.picking = false;
        self.close_menu();
    }
    // Stub: keys.rs `step_group` is reached only from handle_menu_key, which this golden does not call.
    pub fn step_group(&mut self, _groups: &[Group], _back: bool) -> bool {
        false
    }
}

const ALPHA_KNOBS: &[Knob] = &[
    Knob { name: "Amp", label: "Amplitude", min: 0.0, max: 1.0, default: 0.5, step: 0.0, labels: &[], about: "loudness" },
    Knob { name: "Tone", label: "", min: 0.0, max: 1.0, default: 0.5, step: 0.0, labels: &[], about: "brightness" },
];
const BETA_KNOBS: &[Knob] = &[
    Knob { name: "Gain", label: "", min: 0.0, max: 2.0, default: 1.0, step: 0.0, labels: &[], about: "volume" },
];
const GAMMA_KNOBS: &[Knob] = &[
    Knob { name: "Mode", label: "", min: 0.0, max: 1.0, default: 0.0, step: 1.0, labels: &["Soft", "Hard"], about: "" },
    Knob { name: "Pad", label: "", min: 0.0, max: 20.0, default: 4.0, step: 1.0, labels: &[], about: "" },
];
const GROUPS: &[Group] = &[
    Group { name: "Alpha", under: "", knobs: ALPHA_KNOBS },
    Group { name: "Beta", under: "Page A", knobs: BETA_KNOBS },
    Group { name: "Gamma", under: "", knobs: GAMMA_KNOBS },
];

fn opt(o: &Option<String>) -> String {
    match o {
        Some(s) => s.clone(),
        None => "-".to_owned(),
    }
}

fn show(label: &str, k: &Knobs) {
    let m = match &k.menu {
        Menu::Closed => "Closed".to_owned(),
        Menu::Groups { cursor, .. } => format!("Groups/{}", cursor),
        Menu::Choice { group, knob, cursor } => format!("Choice/{}/{}/{}", group, knob, cursor),
    };
    println!(
        "{}: menu={} group={} hover={} hot={} kcursor={}",
        label,
        m,
        opt(&k.group),
        opt(&k.hover),
        opt(&k.hot),
        k.cursor
    );
}

fn hit_name(h: &Hit) -> String {
    match h {
        Hit::Group(g) => format!("G{}", g),
        Hit::Knob(g, i) => format!("K{}.{}", g, i),
    }
}

fn plain(key: Key) -> KeyEvent {
    KeyEvent { key, mods: Mods::default() }
}

fn outcome(label: &str, handled: bool, scroll: Option<String>) {
    println!("{}: handled={} scroll={}", label, handled, scroll.unwrap_or_else(|| "-".to_owned()));
}

fn main() {
    for q in ["", "gam", "amp", "pad", "page", "soft", "zzz", "volume brightness"].iter() {
        let hits: Vec<String> = menu::group_hits(GROUPS, q).iter().map(hit_name).collect();
        println!("hits[{}]: {}", q, hits.join(" "));
    }
    println!("anchor: {} {}", menu::choice_anchor_key(0, 0), menu::choice_anchor_key(2, 5));

    let mut k = Knobs::default();
    k.step_menu(Event::ToggleGroups { groups: GROUPS, current: Some("Beta"), return_to: Some("knobs-panel") });
    show("toggle groups", &k);
    let mut tx = Tx::default();
    let _ = &mut tx;
    let o = k.menu_key(GROUPS, &plain(Key::Down));
    outcome("down", o.handled, o.scroll_to);
    show("after down", &k);
    let o = k.menu_key(GROUPS, &plain(Key::Enter));
    outcome("enter", o.handled, o.scroll_to);
    show("after enter", &k);

    k.step_menu(Event::ToggleChoice { group: "Gamma", knob: "Mode", current: 0 });
    show("toggle choice", &k);
    let o = k.menu_key(GROUPS, &plain(Key::Down));
    outcome("down choice", o.handled, o.scroll_to);
    let o = k.menu_key(GROUPS, &plain(Key::Text("1".to_owned())));
    outcome("pick 1", o.handled, o.scroll_to);
    println!("Mode={}", k.values.get("Mode").copied().unwrap_or(-1.0) as i64);
    show("after pick", &k);
    k.step_menu(Event::ToggleChoice { group: "Gamma", knob: "Mode", current: 0 });
    k.step_menu(Event::ToggleChoice { group: "Gamma", knob: "Mode", current: 0 });
    show("choice toggled twice", &k);

    k.step_menu(Event::OpenGroupsWith { groups: GROUPS, query: "gam", return_to: None });
    show("open with gam", &k);
    let o = k.menu_key(GROUPS, &plain(Key::Enter));
    outcome("enter gam", o.handled, o.scroll_to);
    show("after gam", &k);

    k.step_menu(Event::ToggleGroups { groups: GROUPS, current: None, return_to: None });
    if let Menu::Groups { edit, .. } = &mut k.menu {
        edit.text = "pad".to_owned();
    }
    k.step_menu(Event::QueryEdited { groups: GROUPS });
    show("query pad", &k);
    let o = k.menu_key(GROUPS, &plain(Key::Enter));
    outcome("enter pad", o.handled, o.scroll_to);
    show("after pad", &k);

    let o = k.menu_key(GROUPS, &plain(Key::Escape));
    outcome("escape closed", o.handled, o.scroll_to);
    k.step_menu(Event::ToggleGroups { groups: &GROUPS[..1], current: None, return_to: None });
    show("single group", &k);
    k.step_menu(Event::Close);
    show("close", &k);
}
