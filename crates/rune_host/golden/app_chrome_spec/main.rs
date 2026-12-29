// Golden reference: prints upstream app/flags.rs (flags() and dev_tooling_enabled()) in the default
// build with debug assertions and the `devtools` feature (see run.sh). The Mojo driver
// (flags_golden.mojo) prints the same lines. One line per flag, fields separated by tabs; an
// absent short alias or feature is an empty field.
#![allow(dead_code, unexpected_cfgs)]

#[path = "app/flags.rs"]
mod flags;

use flags::{FlagValue, dev_tooling_enabled, flags};

fn main() {
    println!("dev_tooling_enabled={}", dev_tooling_enabled());
    let list = flags();
    println!("count={}", list.len());
    for f in list {
        let (kind, placeholder) = match f.value {
            FlagValue::None => ("none", ""),
            FlagValue::Required(p) => ("required", p),
            FlagValue::Optional(p) => ("optional", p),
        };
        println!(
            "{}\t{}\t{}\t{}\t{}\t{}\t{}\t{}",
            f.name,
            f.short.unwrap_or(""),
            kind,
            placeholder,
            f.description,
            f.feature.unwrap_or(""),
            f.repeatable,
            f.experimental
        );
    }
}
