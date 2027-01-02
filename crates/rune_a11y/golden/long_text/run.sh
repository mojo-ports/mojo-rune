#!/bin/sh
set -eu
dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo=$(CDPATH= cd -- "$dir/../../../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
src="$repo/upstream/src/crates/rune-a11y/src"
# rune_core shim: fx map aliases (tree.rs, tx.rs), a stable sort by u64 key (drawn.rs), and the
# thread-local and rest-hook names long_text.rs uses for its checkpoint cache (std equivalents).
cat > "$tmp/rune_core.rs" <<'RS'
pub mod fx {
    pub type FxHashMap<K, V> = std::collections::HashMap<K, V>;
    pub type FxHashSet<T> = std::collections::HashSet<T>;
}
pub mod sort {
    pub fn sort_by_u64_key_stable<T>(v: &mut Vec<T>, key: impl Fn(&T) -> u64) {
        v.sort_by_key(|x| key(x));
    }
}
pub mod tls {
    pub use std::thread_local;
}
pub mod rest_hooks {
    pub fn register_thread_rest_hook(_f: fn()) {}
    pub fn run_thread_rest_hooks() {}
}
RS
rustc --edition=2024 --crate-type=rlib --crate-name rune_core -o "$tmp/librune_core.rlib" "$tmp/rune_core.rs"
# rune_text_types is only segmenter::is_word_segment, used by text.rs; the word-break Format test is
# omitted, which the golden texts never reach.
printf 'pub mod segmenter {\n    pub fn is_word_segment(seg: &str) -> bool {\n        seg.chars().any(|c| !c.is_whitespace())\n    }\n}\n' > "$tmp/rune_text_types.rs"
rustc --edition=2024 --crate-type=rlib --crate-name rune_text_types -o "$tmp/librune_text_types.rlib" "$tmp/rune_text_types.rs"
sed "s|@SRC@|$src|g; s|@TMP@|$tmp|g" "$dir/golden_rust.rs" > "$tmp/main.rs"
sed "s|^mod props;|#[path = \"$src/model/props.rs\"] mod props;|" "$src/model.rs" > "$tmp/model.rs"
sed -e "s|^mod iter;|#[path = \"$src/tree/iter.rs\"] mod iter;|" \
    -e "s|^mod node_ref;|#[path = \"$src/tree/node_ref.rs\"] mod node_ref;|" \
    -e "s|^mod tx;|#[path = \"$tmp/tx.rs\"] mod tx;|" "$src/tree.rs" > "$tmp/tree.rs"
sed "s|^mod patch;|#[path = \"$src/tree/tx/patch.rs\"] mod patch;|" "$src/tree/tx.rs" > "$tmp/tx.rs"
sed -e "s|^mod node;|#[path = \"$src/text/node.rs\"] mod node;|" \
    -e "s|^mod range;|#[path = \"$src/text/range.rs\"] mod range;|" "$src/text.rs" > "$tmp/text.rs"
sed "s|^mod drawn;|#[path = \"$src/long_text/drawn.rs\"] mod drawn;|" "$src/long_text.rs" > "$tmp/long_text.rs"
rustc --edition=2024 -A warnings --extern rune_core="$tmp/librune_core.rlib" --extern rune_text_types="$tmp/librune_text_types.rlib" "$tmp/main.rs" -o "$tmp/ref"
"$tmp/ref" > "$tmp/rust.txt"
cd "$repo"
pixi run mojo run --Werror --fp-mode contract=off -I crates "$dir/golden.mojo" > "$tmp/mojo.txt"
wc -l < "$tmp/rust.txt"
diff "$tmp/rust.txt" "$tmp/mojo.txt" | wc -l
cmp "$tmp/rust.txt" "$tmp/mojo.txt"
