# Golden side: prints the upstream Rust WGSL raw string (first occurrence), including the leading newline.
import sys

U = "upstream/src/crates/rune-render-fx/src/layers/cutout/wgsl.rs"
lines = open(U, encoding="utf-8").read().split("\n")
start = lines.index('pub const WGSL: &str = r#"') + 1
end = lines.index('"#;', start)
sys.stdout.write("\n" + "\n".join(lines[start:end]) + "\n")
