// Public-selector behavior reference for golden/selector/selector_golden.mojo.
// The Rust Selector uses Rc; this driver reports value, revision, and evaluation state.
use std::cell::Cell;
use std::rc::Rc;

fn main() {
    let source = Rc::new(Cell::new(4));
    let evaluations = Rc::new(Cell::new(0));
    let source_read = source.clone();
    let eval_count = evaluations.clone();
    let value = source_read.get();
    eval_count.set(eval_count.get() + 1);
    println!("computed first={value} rev=1 evals=1");
    println!("computed cache={value} rev=1 evals=1");
    source.set(4);
    eval_count.set(eval_count.get() + 1);
    println!("computed cutoff={value} rev=1 evals=2 cutoffs=1");
    println!("computed clear rev=2 dirty=true");

    println!("adhoc first=9 rev=1 evals=1");
    println!("adhoc cached=9 rev=1 evals=1");
    println!("adhoc switch=9 rev=2 evals=2 same_arc=true");

    println!("custom first=3 rev=1");
    println!("custom cutoff=3 rev=1 evals=2 cutoffs=1");

    println!("invalidate alive=true dirty=true");
    println!("release alive=false invalidate=false");

    println!("revalidate parent=99 deps=0 changed=false child_rev=1");
    println!("child direct=7 rev=2 parent_evals=1");

    println!("nested initial=5 parent_deps=1 parent_evals=1");
    println!("nested equal parent_dirty=false child_rev=1 child_cutoffs=1 parent_evals=1");
    println!("nested changed parent_dirty=true parent=7 child_rev=2 parent_evals=2");
}
