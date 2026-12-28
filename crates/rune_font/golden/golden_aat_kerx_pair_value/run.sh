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
def extract(start,path,wrap=''):
    s=next(i for i,line in enumerate(kerx) if line.strip().startswith(start))
    depth=0;seen=False
    for i in range(s,len(kerx)):
        depth+=kerx[i].count('{')-kerx[i].count('}')
        seen|='{' in kerx[i]
        if seen and depth==0:e=i+1;break
    target=pathlib.Path(sys.argv[1],path)
    content=target.read_text() if target.exists() else ''
    suffix='}\n' if path=='pair_value.rs' else ''
    target.write_text(content+wrap+'\n'.join(kerx[s:e])+'\n'+suffix)
extract('fn lookup_format_0','format_helpers.rs')
extract('fn lookup_format_2','format_helpers.rs')
extract('fn lookup_format_6','format_helpers.rs')
extract('pub fn pair_value','pair_value.rs',"impl Kerx<'_> {\n")
body0=struct.pack('>IIII',2,0,0,0)+struct.pack('>Ih',1*65536+2,-7)+struct.pack('>Ih',2*65536+3,11)
def sub0(cov=0,tuples=0,body=body0):return struct.pack('>III',12+len(body),cov,tuples)+body
def lookup(vals):return struct.pack('>H',0)+b''.join(struct.pack('>H',v) for v in vals)
def sub2(cov=2,tuples=0,val=-13):
    left_off,right_off,array_off=28,40,52
    body=struct.pack('>IIII',0,left_off,right_off,array_off)+lookup([0,1,2,3,4])+lookup([0,2,1,3,4])+struct.pack('>hhhh',val,22,33,44)
    return struct.pack('>III',12+len(body),cov,tuples)+body
def lookup32(vals):return struct.pack('>H',0)+b''.join(struct.pack('>I',v) for v in vals)
def sub6(cov=6,tuples=0,long=False,val=-17):
    row_off,col_off,arr_off,vec_off=36,50,64,104
    body=bytearray(24);struct.pack_into('>I',body,0,1 if long else 0);struct.pack_into('>III',body,8,row_off,col_off,arr_off);struct.pack_into('>I',body,20,vec_off)
    row=lookup32([0,2,5]) if long else lookup([0,2,5]);col=lookup32([0,3,3]) if long else lookup([0,3,3])
    if tuples: val=4
    array=b''.join(struct.pack('>i' if long else '>h',val if i==5 else i*10) for i in range(10))
    vector=bytearray(16);struct.pack_into('>h',vector,4,321)
    return struct.pack('>III',12+24+len(row)+len(col)+len(array)+len(vector),cov,tuples)+body+row+col+array+bytes(vector)
def kerx(*subs,count=None,version=2):return struct.pack('>HHI',version,0,len(subs) if count is None else count)+b''.join(subs)
cases=[
 (kerx(sub0(),sub2(),sub6()),1,2),
 (kerx(sub0(),sub2()),2,3),
 (kerx(sub0(cov=0x80000000),sub0(cov=0x40000000),sub0()),1,2),
 (kerx(sub0(cov=0x10000002)),1,2),
 (kerx(sub2(tuples=1),sub6(tuples=1,long=True)),1,2),
 (kerx(sub6(long=True,val=2147483647),sub6(long=True,val=2147483647)),1,2),
 (kerx(sub6(long=True,val=-2147483648),sub6(long=True,val=-2147483648)),1,2),
 (kerx(sub0(),count=2),1,2),
 (kerx(sub0(),version=1),1,2),
 (kerx(sub0()[:-1],count=1),1,2),
]
for data,l,r in cases:print(data.hex()+f'|{l}|{r}')
PY
KERX_PAIR_ORACLE_DIR="$work_dir" CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_kerx_pair_value/Cargo.toml < "$work_dir/cases.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_kerx_pair_value/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/cases.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s AAT kerx pair-value cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
