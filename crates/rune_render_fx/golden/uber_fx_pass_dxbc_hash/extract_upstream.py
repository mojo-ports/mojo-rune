# Golden side: prints every DXBC hash constant from the upstream Rust source as NAME value.
import re

U = "upstream/src/crates/rune-render-fx/src/uber/fx_pass_dxbc_hash.rs"
src = open(U, encoding="utf-8").read()
for m in re.finditer(r'pub const (\w+): (&str|u64) = (?:"([0-9a-f]+)"|(0x[0-9a-f]+));', src):
    value = m.group(3) if m.group(2) == "&str" else str(int(m.group(4), 16))
    print(f"{m.group(1)} {value}")
