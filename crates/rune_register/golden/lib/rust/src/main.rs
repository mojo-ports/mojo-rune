// Golden driver: prints collect/merge results from upstream rune-register in a stable text format.
// Mirrors golden.mojo line for line. Diff the two outputs.
use rune_register::{Part, collect, merge};

#[derive(Clone, Copy, Debug)]
struct Item(&'static str, u32);

fn names(items: &[Item]) -> String {
    items.iter().map(|i| format!("{}={};", i.0, i.1)).collect()
}

fn part(module: &'static str, items: &'static [Item]) -> Part<Item> {
    Part { module, items }
}

fn main() {
    let parts = [
        part("app::b", &[Item("b1", 0), Item("b2", 0)]),
        part("app::a", &[Item("a1", 0)]),
    ];
    println!("collect order: {}", names(&collect(&parts)));
    println!("collect empty: {}", names(&collect::<Item>(&[])));

    let own = [Item("one", 1), Item("two", 2), Item("footer", 9)];
    let more = [Item("two", 20), Item("new", 5)];
    println!("merge join: {}", names(&merge(&own, &more, |i| i.0, |o, m| o.1 += m.1)));

    let own = [Item("x", 0)];
    println!("merge empty own: {}", names(&merge(&[], &own, |i| i.0, |_, _| {})));

    let own = [Item("one", 1), Item("footer", 9)];
    let more = [Item("footer", 10), Item("new", 5), Item("footer", 20)];
    println!("merge footer: {}", names(&merge(&own, &more, |i| i.0, |o, m| o.1 += m.1)));

    let own = [Item("footer", 1), Item("mid", 2), Item("footer", 9)];
    let more = [Item("footer", 10), Item("new", 3)];
    println!("merge dup footer: {}", names(&merge(&own, &more, |i| i.0, |o, m| o.1 += m.1)));

    let own = [Item("footer", 9)];
    let more = [Item("first", 1), Item("footer", 10), Item("second", 2)];
    println!("merge sole footer: {}", names(&merge(&own, &more, |i| i.0, |o, m| o.1 += m.1)));
    let more = [Item("footer", 4)];
    println!("merge only footer: {}", names(&merge(&own, &more, |i| i.0, |o, m| o.1 += m.1)));
}
