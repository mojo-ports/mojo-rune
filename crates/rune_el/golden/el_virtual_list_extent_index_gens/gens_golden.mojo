# Golden driver: prints the same lines as golden/el_virtual_list_extent_index_gens/main.rs
# (upstream el/virtual_list/extent_index/gens.rs and tree.rs) for the same seeded op sequences.
from rune_el.el.virtual_list.extent_index.gens import (
    LeafGens,
    MergedLeaf,
    first_stale_in_node,
    last_stale_in_node,
    leaf_gens_append_from,
    leaf_gens_collapse,
    leaf_gens_get,
    leaf_gens_insert,
    leaf_gens_remove,
    leaf_gens_set,
    leaf_gens_splice_two,
    leaf_gens_split_off,
    merge_leaf_runs,
    normalize_generations_in_node,
    raw_extent_and_gen,
)
from rune_el.el.virtual_list.extent_index.tree import (
    Node,
    Run,
    build_tree_coalesced,
    extend_first_if_same,
    extend_last_if_same,
    join_opt,
    push_coalesced,
    set_run_in_node,
    split_tree,
)


def _exts() -> List[Float64]:
    return [-1.0, 0.0, 1.5, 2.0, 0.25]


struct Lcg(Movable):
    var state: UInt64

    def __init__(out self, seed: UInt64):
        self.state = seed

    def next(mut self) -> UInt64:
        self.state = (self.state * 1103515245 + 12345) % 2147483648
        return self.state

    def below(mut self, n: UInt64) -> UInt64:
        return self.next() % n


def show_gens(g: LeafGens, n: Int) -> String:
    match g:
        case LeafGens.Uniform(x):
            return "U" + String(x) + "/" + String(n)
        case LeafGens.Mixed(v):
            var s = String("M[")
            for i in range(len(v)):
                if i > 0:
                    s += ","
                s += String(v[i])
            return s + "]"


def show_runs(runs: List[Run]) -> String:
    var s = String("")
    for i in range(len(runs)):
        if i > 0:
            s += ","
        s += String(runs[i].count) + ":" + String(UInt64(runs[i].extent.to_bits()))
    return s


def opt_range(o: Optional[Tuple[Int, Int, UInt32]]) -> String:
    if o:
        var t = o.value()
        return String(t[0]) + ".." + String(t[1]) + "@" + String(t[2])
    return "-"


def opt_range2(o: Optional[Tuple[Int, Int]]) -> String:
    if o:
        var t = o.value()
        return String(t[0]) + ".." + String(t[1])
    return "-"


def summary_line(n: Node) -> String:
    var s = n.summary
    return (
        "count="
        + String(s.count)
        + " default="
        + String(s.default_count)
        + " custom="
        + String(UInt64(s.custom_extent.to_bits()))
        + " min_gen="
        + String(s.min_gen)
    )


def dump(root: Node) -> String:
    var n = root.summary.count
    var out = String("")
    var have = False
    var cur_key = UInt64(0)
    var cur_gn = UInt32(0)
    var cur_len = 0
    for i in range(n):
        var t = raw_extent_and_gen(root, i).value()
        var key = UInt64(t[0].to_bits())
        var gn = t[1]
        if have and key == cur_key and gn == cur_gn:
            cur_len += 1
            continue
        if have:
            if out.byte_length() > 0:
                out += ";"
            out += String(cur_key) + ":" + String(cur_gn) + "x" + String(cur_len)
        have = True
        cur_key = key
        cur_gn = gn
        cur_len = 1
    if have:
        if out.byte_length() > 0:
            out += ";"
        out += String(cur_key) + ":" + String(cur_gn) + "x" + String(cur_len)
    return out


def gens_fuzz(seed: UInt64, steps: Int) raises:
    var rng = Lcg(seed)
    var n = 5
    var g = LeafGens.Uniform(0)
    print("gens seed " + String(seed) + " start " + show_gens(g, n))
    for step in range(steps):
        var op = rng.below(7)
        if op == 0:
            if n > 0:
                var idx = Int(rng.below(UInt64(n)))
                var gn = UInt32(rng.below(3))
                leaf_gens_set(g, n, idx, gn)
        elif op == 1:
            var idx = Int(rng.below(UInt64(n + 1)))
            var gn = UInt32(rng.below(3))
            leaf_gens_insert(g, n, idx, gn)
            n += 1
        elif op == 2:
            if n > 0:
                var idx = Int(rng.below(UInt64(n)))
                leaf_gens_remove(g, idx)
                n -= 1
        elif op == 3:
            var idx = Int(rng.below(UInt64(n + 1)))
            var f = UInt32(rng.below(3))
            var s = UInt32(rng.below(3))
            leaf_gens_splice_two(g, n, idx, f, s)
            n += 2
        elif op == 4:
            var mid = Int(rng.below(UInt64(n + 1)))
            var right = leaf_gens_split_off(g, mid)
            var right_n = n - mid
            print("  split right " + show_gens(right, right_n))
            n = mid
        elif op == 5:
            var skip = rng.below(2) == 1
            var other: LeafGens
            var other_len: Int
            if rng.below(2) == 0:
                other_len = Int(rng.below(6))
                other = LeafGens.Uniform(UInt32(rng.below(3)))
            else:
                other_len = Int(rng.below(6))
                var v = List[UInt32]()
                for _ in range(other_len):
                    v.append(UInt32(rng.below(3)))
                other = LeafGens.Mixed(v^)
            leaf_gens_append_from(g, n, other, other_len, skip)
            var take = other_len
            if skip:
                take = other_len - 1 if other_len > 0 else 0
            n += take
        else:
            leaf_gens_collapse(g)
        print(String(step) + " op" + String(op) + " n=" + String(n) + " " + show_gens(g, n))


def merge_fuzz(seed: UInt64, cases: Int) raises:
    var rng = Lcg(seed)
    var exts = _exts()
    for c in range(cases):
        var a_len = Int(rng.below(70))
        var b_len = Int(rng.below(70))
        var a_runs = List[Run]()
        for _ in range(a_len):
            var count = 1 + Int(rng.below(3))
            var e = exts[Int(rng.below(UInt64(len(exts))))]
            a_runs.append(Run(count, e))
        var b_runs = List[Run]()
        for _ in range(b_len):
            var count = 1 + Int(rng.below(3))
            var e = exts[Int(rng.below(UInt64(len(exts))))]
            b_runs.append(Run(count, e))
        var a_gens: LeafGens
        if rng.below(2) == 0:
            a_gens = LeafGens.Uniform(UInt32(rng.below(2)))
        else:
            var v = List[UInt32]()
            for _ in range(a_len):
                v.append(UInt32(rng.below(2)))
            a_gens = LeafGens.Mixed(v^)
        var b_gens: LeafGens
        if rng.below(2) == 0:
            b_gens = LeafGens.Uniform(UInt32(rng.below(2)))
        else:
            var v = List[UInt32]()
            for _ in range(b_len):
                v.append(UInt32(rng.below(2)))
            b_gens = LeafGens.Mixed(v^)
        var a_disp = show_gens(a_gens, a_len)
        var b_disp = show_gens(b_gens, b_len)
        var merged = merge_leaf_runs(a_runs^, a_gens^, b_runs^, b_gens^)
        match merged:
            case MergedLeaf.One(r, g):
                print(
                    "merge " + String(c) + " " + a_disp + " " + b_disp + " -> One "
                    + show_runs(r) + " " + show_gens(g, len(r))
                )
            case MergedLeaf.Two(r, g, _, _):
                print(
                    "merge " + String(c) + " " + a_disp + " " + b_disp + " -> Two "
                    + show_runs(r) + " " + show_gens(g, len(r))
                )


def tree_fuzz(seed: UInt64, n_rows: Int, steps: Int) raises:
    var rng = Lcg(seed)
    var exts = _exts()
    var runs = List[Run]()
    var total = 0
    while total < n_rows:
        var c = min(1 + Int(rng.below(4)), n_rows - total)
        var e = exts[Int(rng.below(UInt64(len(exts))))]
        push_coalesced(runs, Run(c, e))
        total += c
    var root = build_tree_coalesced(runs, 0)
    print("tree seed " + String(seed) + " rows " + String(n_rows) + " runs " + show_runs(runs))
    for step in range(steps):
        var op = rng.below(10)
        var n = root.value().summary.count
        if op <= 4:
            var idx = Int(rng.below(UInt64(n)))
            var raw = exts[Int(rng.below(UInt64(len(exts))))]
            var gn = UInt32(rng.below(3))
            var r = root.take()
            var res = set_run_in_node(r, idx, raw, gn, True)
            var old = res[0]
            if res[1]:
                var right = res[1].take()
                var h = r.height + 1
                var kids = List[Node]()
                kids.append(r^)
                kids.append(right^)
                r = Node.internal(h, kids^)
            print(
                String(step) + " set idx=" + String(idx) + " raw=" + String(UInt64(raw.to_bits()))
                + " gn=" + String(gn) + " old=" + String(UInt64(old.to_bits()))
                + " | " + summary_line(r) + " | " + dump(r)
            )
            root = Optional[Node](r^)
        elif op == 5:
            var at = Int(rng.below(UInt64(n + 1)))
            var r = root.take()
            var pair = split_tree(r^, at)
            var ls = String("-")
            var rs = String("-")
            if pair.left:
                ls = summary_line(pair.left.value())
            if pair.right:
                rs = summary_line(pair.right.value())
            var pl = Optional[Node]()
            var pr = Optional[Node]()
            if pair.left:
                pl = Optional[Node](pair.left.take())
            if pair.right:
                pr = Optional[Node](pair.right.take())
            var joined = join_opt(pl^, pr^)
            if joined:
                var jr = joined.take()
                print(
                    String(step) + " split at=" + String(at) + " left[" + ls + "] right[" + rs + "] | "
                    + summary_line(jr) + " | " + dump(jr)
                )
                root = Optional[Node](jr^)
            else:
                print(String(step) + " split at=" + String(at) + " empty")
                root = Optional[Node]()
        elif op == 6:
            var c = 1 + Int(rng.below(3))
            var e = exts[Int(rng.below(UInt64(len(exts))))]
            var gn = UInt32(rng.below(3))
            var r = root.take()
            var ok = extend_last_if_same(r, Run(c, e), gn)
            print(
                String(step) + " extend_last c=" + String(c) + " e=" + String(UInt64(e.to_bits()))
                + " gn=" + String(gn) + " ok=" + ("true" if ok else "false") + " | " + summary_line(r) + " | " + dump(r)
            )
            root = Optional[Node](r^)
        elif op == 7:
            var c = 1 + Int(rng.below(3))
            var e = exts[Int(rng.below(UInt64(len(exts))))]
            var gn = UInt32(rng.below(3))
            var r = root.take()
            var ok = extend_first_if_same(r, Run(c, e), gn)
            print(
                String(step) + " extend_first c=" + String(c) + " e=" + String(UInt64(e.to_bits()))
                + " gn=" + String(gn) + " ok=" + ("true" if ok else "false") + " | " + summary_line(r) + " | " + dump(r)
            )
            root = Optional[Node](r^)
        elif op == 8:
            var cur = UInt32(rng.below(3))
            var r = root.take()
            normalize_generations_in_node(r, cur)
            print(String(step) + " normalize cur=" + String(cur) + " | " + summary_line(r) + " | " + dump(r))
            root = Optional[Node](r^)
        else:
            var cur = UInt32(rng.below(3))
            var a = Int(rng.below(UInt64(n + 1)))
            var b = Int(rng.below(UInt64(n + 1)))
            var qs = a if a <= b else b
            var qe = b if a <= b else a
            var r = root.take()
            var f = first_stale_in_node(r, 0, qs, qe, cur)
            var l = last_stale_in_node(r, 0, qs, qe, cur)
            print(
                String(step) + " stale q=" + String(qs) + ".." + String(qe) + " cur=" + String(cur)
                + " first=" + opt_range(f) + " last=" + opt_range2(l)
            )
            root = Optional[Node](r^)


def main() raises:
    for seed in range(1, 7):
        gens_fuzz(UInt64(seed), 200)
    merge_fuzz(9, 40)
    for seed in range(1, 9):
        tree_fuzz(UInt64(seed), 200, 60)
