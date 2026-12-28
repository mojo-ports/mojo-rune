#!/bin/sh
# Golden check: Rust printer (upstream sys.rs, shimmed) vs Mojo driver output (expect an empty diff).
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo=$(CDPATH= cd -- "$here/../../../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/ref/src"
cp "$here/main.rs" "$tmp/ref/src/main.rs"
# macOS compile shim (copy only): upstream sys.rs uses Linux-only socket flags. The printed cases
# fail before those flags matter (ENOENT / protocol / poll), so the output is unaffected.
sed -e 's/rune_core::time/crate::shim::time/' \
    -e 's/libc::SOCK_NONBLOCK | libc::SOCK_CLOEXEC/0/' \
    -e 's/libc::MSG_CMSG_CLOEXEC/0/' \
    "$repo/upstream/src/crates/rune-dbus/src/sys.rs" > "$tmp/ref/src/sys.rs"
cat > "$tmp/ref/Cargo.toml" <<'TOML'
[package]
name = "rune_dbus_sys_golden"
version = "0.0.0"
edition = "2024"

[dependencies]
libc = "=0.2.191"

[workspace]
TOML
cargo run -q --offline --manifest-path "$tmp/ref/Cargo.toml" > "$tmp/rust.txt"
cd "$repo"
pixi run mojo run --Werror --fp-mode contract=off -I crates -I port \
    crates/rune_dbus/golden/sys/sys_golden.mojo > "$tmp/mojo.txt"
cmp "$tmp/rust.txt" "$tmp/mojo.txt"
echo "sys golden: empty diff ($(wc -l < "$tmp/mojo.txt" | tr -d ' ') lines)"
