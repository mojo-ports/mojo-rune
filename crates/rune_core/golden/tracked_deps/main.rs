#![allow(dead_code, unused)]

pub type HashMap<K, V> = std::collections::HashMap<K, V>;

#[path = "../../../../upstream/src/crates/rune-core/src/tracked/deps.rs"]
mod deps;

use deps::{check_deps_inline, dedup_deps, all_deps_hold, DepsCheck, InlineRev, PullDep, RecordedDep};
use std::cell::{Cell, RefCell};
use std::rc::Rc;

struct Node {
    revision: Cell<Option<u64>>,
    needs_pull: Cell<bool>,
    verified: Cell<(u64, u64)>,
    computed: bool,
    deps: RefCell<Vec<RecordedDep>>,
}

impl Node {
    fn new(revision: Option<u64>, needs_pull: bool, computed: bool) -> Self {
        Self {
            revision: Cell::new(revision),
            needs_pull: Cell::new(needs_pull),
            verified: Cell::new((0, 0)),
            computed,
            deps: RefCell::new(Vec::new()),
        }
    }
}

impl PullDep for Node {
    fn validated_rev(&self) -> Option<u64> {
        if self.needs_pull.get() { None } else { self.revision.get() }
    }

    fn is_verified_at(&self, epoch: (u64, u64)) -> bool {
        self.revision.get().is_some() && !self.needs_pull.get() && self.verified.get() == epoch
    }

    fn try_validated_rev_inline(&self, now: (u64, u64), depth: u8) -> InlineRev {
        if self.verified.get() == now { return InlineRev::Rev(self.revision.get().unwrap_or(0)); }
        let stale = if self.computed { InlineRev::NeedsPull } else { InlineRev::Empty };
        if self.needs_pull.get() { return stale; }
        if depth == 0 { return InlineRev::NeedsPull; }
        match self.revision.get() {
            None => stale,
            Some(revision) => {
                for dep in self.deps.borrow().iter() {
                    match dep.try_holds_inline(now, depth - 1) {
                        deps::InlineHold::Holds => {}
                        deps::InlineHold::Missed => return stale,
                        deps::InlineHold::NeedsPull => return InlineRev::NeedsPull,
                    }
                }
                self.verified.set(now);
                InlineRev::Rev(revision)
            }
        }
    }
}

fn recorded(id: u64, rev: u64, node: &Rc<Node>) -> RecordedDep {
    let trait_obj: Rc<dyn PullDep> = node.clone();
    RecordedDep::new(id, rev, Rc::downgrade(&trait_obj))
}

fn emit_check(label: &str, check: DepsCheck) {
    match check {
        DepsCheck::Hold => println!("{} hold", label),
        DepsCheck::Missed(id, rev) => println!("{} missed {} {}", label, id, rev),
        DepsCheck::NeedsPull => println!("{} needs_pull", label),
    }
}

fn main() {
    let n9 = Rc::new(Node::new(Some(2), false, false));
    let n4 = Rc::new(Node::new(Some(7), false, false));
    let n12 = Rc::new(Node::new(Some(1), false, false));
    let mut dedup = vec![
        recorded(9, 2, &n9), recorded(4, 7, &n4), recorded(9, 5, &n9),
        recorded(4, 3, &n4), recorded(12, 1, &n12),
    ];
    dedup_deps(&mut dedup);
    println!("dedup {}", dedup.len());
    for dep in &dedup { println!("{} {}", dep.id(), dep.rev()); }

    let deps = vec![recorded(9, 2, &n9), recorded(4, 7, &n4)];
    let epoch = (3, 11);
    emit_check("clean", check_deps_inline(&deps, epoch));
    println!("verified {} {} {}", n9.is_verified_at(epoch), n4.is_verified_at(epoch), all_deps_hold(&deps));

    n9.revision.set(Some(3));
    emit_check("changed", check_deps_inline(&deps, epoch));

    let n22 = Rc::new(Node::new(Some(1), true, true));
    let needs_pull = vec![recorded(22, 1, &n22)];
    emit_check("pull", check_deps_inline(&needs_pull, epoch));

    let dropped = {
        let n30 = Rc::new(Node::new(Some(8), false, false));
        recorded(30, 8, &n30)
    };
    println!("dropped {}", dropped.holds());
    emit_check("dropped_inline", check_deps_inline(&[dropped], epoch));

    let input = Rc::new(Node::new(Some(4), false, false));
    let computed = Rc::new(Node::new(Some(9), false, true));
    computed.deps.borrow_mut().push(recorded(1, 4, &input));
    let computed_deps = vec![recorded(2, 9, &computed)];
    emit_check("recursive", check_deps_inline(&computed_deps, epoch));
    println!("recursive_verified {} {}", input.is_verified_at(epoch), computed.is_verified_at(epoch));
    input.revision.set(Some(5));
    emit_check("recursive_changed", check_deps_inline(&computed_deps, (4, 11)));
}
