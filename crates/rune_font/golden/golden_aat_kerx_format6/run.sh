#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - "$work_dir" > "$work_dir/cases.txt" <<'PY'
import pathlib,struct,sys
state=pathlib.Path('upstream/src/crates/rune-font/src/ot/aat/state.rs').read_text().splitlines()
s=next(i for i,line in enumerate(state) if line.startswith('pub(crate) fn lookup_u16'))
e=next(i for i,line in enumerate(state) if line.startswith('const MAX_EOT_DONT_ADVANCE'))
pathlib.Path(sys.argv[1],'lookup.rs').write_text('\n'.join(state[s:e])+'\n')
kerx=pathlib.Path('upstream/src/crates/rune-font/src/ot/aat/kerx.rs').read_text().splitlines()
s=next(i for i,line in enumerate(kerx) if line.startswith('fn lookup_format_6'))
depth=0;seen=False
for i in range(s,len(kerx)):
    depth+=kerx[i].count('{')-kerx[i].count('}')
    seen|='{' in kerx[i]
    if seen and depth==0:e=i+1;break
pathlib.Path(sys.argv[1],'lookup_format_6.rs').write_text('\n'.join(kerx[s:e])+'\n')
def lookup16(vals): return struct.pack('>H',0)+b''.join(struct.pack('>H',v) for v in vals)
def lookup32(vals): return struct.pack('>H',0)+b''.join(struct.pack('>I',v) for v in vals)
def make(long=False,tuples=0,raw=-20,bad=None):
    head=bytearray(36)
    struct.pack_into('>III',head,0,36,0,tuples)
    struct.pack_into('>I',head,12,1 if long else 0)
    row=lookup32([0,2,7]) if long else lookup16([0,2,5])
    col=lookup32([0,3,3]) if long else lookup16([0,3,3])
    row_off=36; col_off=row_off+len(row); arr_off=col_off+len(col)
    struct.pack_into('>III',head,20,row_off,col_off,arr_off)
    if long:
        arr=b''.join(struct.pack('>i',raw if i==(2+3) else i*10) for i in range(10))
    else:
        arr=b''.join(struct.pack('>h',raw if i==(2+3) else i*10) for i in range(10))
    vec_off=arr_off+len(arr)
    struct.pack_into('>I',head,32,vec_off)
    vector=bytearray(16)
    struct.pack_into('>h',vector,4,321)
    sub=bytes(head)+row+col+arr+bytes(vector)
    if bad=='short':return sub[:35]
    if bad=='row':
        b=bytearray(sub);struct.pack_into('>I',b,20,len(b)+1);return bytes(b)
    return sub
cases=[
    (make(),0,1,2), (make(),0,1,99), (make(),0,99,99),
    (make(raw=4,tuples=1),1,1,2), (make(raw=-4,tuples=1),1,1,2),
    (make(long=True,raw=-123456),0,1,2), (make(long=True,raw=4,tuples=1),1,1,2),
    (make(bad='short'),0,1,2), (make(bad='row'),0,1,2),
]
for data,t,l,r in cases:print(data.hex()+f'|{t}|{l}|{r}')
PY
KERX6_ORACLE_DIR="$work_dir" CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_kerx_format6/Cargo.toml < "$work_dir/cases.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_kerx_format6/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/cases.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s AAT kerx format-6 pair cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
