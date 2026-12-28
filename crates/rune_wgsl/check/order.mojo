# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-wgsl/src/check/order.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Unified topological dependency ordering and cycle checking for WGSL module-scope declarations.

Validates uniqueness across const/alias/struct names, runs a min-heap Kahn topological sort keyed
by ascending source position (ties by kind rank then index), resolves constants, aliases and
structs in dependency order, and rewrites Module consts/aliases/structs so downstream passes see
dependencies first.

Representation change: upstream stores dependency edges as CSR arrays; here they are
List[List[Int]] (same rows, same order)."""

from std.collections import Dict, Set

from rune_wgsl.ast import AddressSpace, AliasDecl, AttrArg, ConstDecl, Module, StructDecl, TypeExpr
from rune_wgsl.check.eval import ConstEnv, LocalConst, ScalarEnv, env_check
from rune_wgsl.check.io import attr_u32, resolve_io_item
from rune_wgsl.check.matrix import (
    collect_expr_idents,
    collect_space_structs,
    collect_type_idents,
    contains_runtime_sized_array,
    resolve_field_align_size,
    resolve_type_at_depth,
    size_and_align_for,
)
from rune_wgsl.check.shared_types_103_3 import (
    CheckCtx,
    FieldLayout,
    Scalar,
    StructLayout,
    Type,
    checked_round_up,
)
from rune_wgsl.lexer import Span, WgslError


enum DeclKind(Copyable, ImplicitlyCopyable, Equatable):
    """Kind of a module-scope declaration."""

    case Const
    case Alias
    case Struct


def decl_label(k: DeclKind) -> String:
    if k == DeclKind.Const:
        return "const"
    if k == DeclKind.Alias:
        return "alias"
    return "struct"


def decl_tie_rank(k: DeclKind) -> Int:
    if k == DeclKind.Const:
        return 0
    if k == DeclKind.Struct:
        return 1
    return 2


@fieldwise_init
struct DeclNode(Copyable, Movable):
    """One declaration: its kind and its index in the matching Module list."""

    var kind: DeclKind
    var index: Int


def _node_meta(node: DeclNode, ast: Module) -> Tuple[DeclKind, String, Span]:
    if node.kind == DeclKind.Const:
        var c = ast.consts[node.index].copy()
        return (DeclKind.Const, c.name, c.span)
    if node.kind == DeclKind.Alias:
        var a = ast.aliases[node.index].copy()
        return (DeclKind.Alias, a.name, a.span)
    var s = ast.structs[node.index].copy()
    return (DeclKind.Struct, s.name, s.span)


def _node_lt(a: DeclNode, b: DeclNode, ast: Module) -> Bool:
    var ma = _node_meta(a, ast)
    var mb = _node_meta(b, ast)
    var sa = ma[2]
    var sb = mb[2]
    if sa.start != sb.start:
        return sa.start < sb.start
    if sa.end != sb.end:
        return sa.end < sb.end
    var ra = decl_tie_rank(ma[0])
    var rb = decl_tie_rank(mb[0])
    if ra != rb:
        return ra < rb
    return a.index < b.index


def _sift_down(mut s: List[DeclNode], start_root: Int, end: Int, ast: Module):
    var root = start_root
    while True:
        var left = root * 2 + 1
        if left >= end:
            break
        var right = left + 1
        var largest = left
        if right < end and _node_lt(s[left], s[right], ast):
            largest = right
        if not _node_lt(s[root], s[largest], ast):
            break
        var tmp = s[root].copy()
        s[root] = s[largest].copy()
        s[largest] = tmp^
        root = largest


def _sort_decl_nodes(mut slice: List[DeclNode], ast: Module):
    """Sorts by (span start, span end, kind rank, index): insertion sort up to 20, heap sort above."""
    var n = len(slice)
    if n <= 20:
        for i in range(1, n):
            var j = i
            while j > 0 and _node_lt(slice[j], slice[j - 1], ast):
                var tmp = slice[j - 1].copy()
                slice[j - 1] = slice[j].copy()
                slice[j] = tmp^
                j -= 1
        return
    var start = n // 2 - 1
    while start >= 0:
        _sift_down(slice, start, n, ast)
        start -= 1
    var end = n - 1
    while end > 0:
        var tmp = slice[0].copy()
        slice[0] = slice[end].copy()
        slice[end] = tmp^
        _sift_down(slice, 0, end, ast)
        end -= 1


def _heap_push(mut h: List[Int], v: Int):
    """Min-heap push on a List[Int]."""
    h.append(v)
    var i = len(h) - 1
    while i > 0:
        var parent = (i - 1) // 2
        if h[parent] <= h[i]:
            break
        var tmp = h[parent]
        h[parent] = h[i]
        h[i] = tmp
        i = parent


def _heap_pop(mut h: List[Int]) -> Int:
    """Min-heap pop; caller guarantees the heap is non-empty."""
    var top = h[0]
    var last = h.pop()
    if len(h) == 0:
        return top
    h[0] = last
    var i = 0
    var n = len(h)
    while True:
        var l = 2 * i + 1
        var r = l + 1
        var m = i
        if l < n and h[l] < h[m]:
            m = l
        if r < n and h[r] < h[m]:
            m = r
        if m == i:
            break
        var tmp = h[i]
        h[i] = h[m]
        h[m] = tmp
        i = m
    return top


def _collect_decl_refs(node: DeclNode, ast: Module, mut out: List[String]):
    out = List[String]()
    if node.kind == DeclKind.Const:
        var c = ast.consts[node.index].copy()
        if c.ty:
            collect_type_idents(c.ty.value(), out)
        collect_expr_idents(c.init, out)
    elif node.kind == DeclKind.Alias:
        var a = ast.aliases[node.index].copy()
        collect_type_idents(a.ty, out)
    else:
        var s = ast.structs[node.index].copy()
        for f in s.fields:
            for attr in f.attrs:
                for arg in attr.args:
                    match arg:
                        case AttrArg.ExprArg(e):
                            collect_expr_idents(e, out)
                        case _:
                            pass
            collect_type_idents(f.ty, out)


def _find_cycle_error(
    ast: Module, ordered_roots: List[DeclNode], deps: List[List[Int]], in_degree: List[Int]
) -> WgslError:
    var cur = 0
    for i in range(len(in_degree)):
        if in_degree[i] > 0:
            cur = i
            break
    var visited = List[Bool]()
    for _ in range(len(ordered_roots)):
        visited.append(False)
    while not visited[cur]:
        visited[cur] = True
        var next_node = -1
        for d in deps[cur]:
            if in_degree[d] > 0:
                next_node = d
                break
        if next_node < 0:
            break
        cur = next_node
    var meta = _node_meta(ordered_roots[cur], ast)
    var what = "type"
    if meta[0] == DeclKind.Const:
        what = "constant"
    return WgslError.at(meta[2], "cyclic " + what + " declaration involving '" + meta[1] + "'")


def resolve_type_with_uniform(ctx: CheckCtx, expr: TypeExpr, span: Span, in_uniform: Bool) raises WgslError -> Type:
    return resolve_type_at_depth(ctx, expr, span, in_uniform, 0)[0]


def layout_struct(ctx: CheckCtx, decl: StructDecl, in_uniform: Bool) raises WgslError -> StructLayout:
    """Exact WGSL/std140/std430 layout of one struct (upstream CheckCtx::layout_struct)."""
    var fields = List[FieldLayout]()
    var offset: UInt32 = 0
    var max_align: UInt32 = 1
    var n = len(decl.fields)
    for idx in range(n):
        var f = decl.fields[idx].copy()
        var ty = resolve_type_with_uniform(ctx, f.ty, f.span, in_uniform)
        var has_rta = contains_runtime_sized_array(ctx.structs, ty)
        if has_rta and idx + 1 != n:
            raise WgslError.at(
                f.span,
                "runtime-sized array field '" + f.name + "' must be the last field of struct '" + decl.name + "'",
            )
        var sa = size_and_align_for(ctx, ty, in_uniform)
        var base_size = sa[0]
        var base_align = sa[1]
        var is_array = False
        match ty:
            case Type.Array(_, _, _):
                is_array = True
            case _:
                pass
        if in_uniform and is_array:
            base_align = checked_round_up(base_align, 16)
        var explicit_align = attr_u32(ctx, f.attrs, "align")
        var explicit_size = attr_u32(ctx, f.attrs, "size")
        var sz = resolve_field_align_size(base_size, base_align, explicit_align, explicit_size, has_rta, f.span)
        var size = sz[0]
        var align = sz[1]
        offset = checked_round_up(offset, align)
        if align > max_align:
            max_align = align
        var io = resolve_io_item(ctx, f.attrs, ty, f.span)
        var binding = io[0]
        var ioa = io[1].copy()
        fields.append(FieldLayout(f.name, offset, size, align, ty, binding, ioa.interpolation, ioa.sampling, ioa.invariant))
        var nxt = UInt64(offset) + UInt64(size)
        if nxt > 4294967295:
            raise WgslError.at(f.span, "struct size overflowed u32")
        offset = UInt32(nxt)
    var total = checked_round_up(offset, max_align)
    return StructLayout(decl.name, total, max_align, fields^)


def _scalar_hint_name(t: Type) -> Optional[TypeExpr]:
    match t:
        case Type.Scalar(s):
            if s == Scalar.U32:
                return TypeExpr.Named("u32")
            if s == Scalar.I32:
                return TypeExpr.Named("i32")
            if s == Scalar.F32:
                return TypeExpr.Named("f32")
            if s == Scalar.F16:
                return TypeExpr.Named("f16")
            return None
        case _:
            return None


def _resolved_const_hint(ctx: CheckCtx, c: ConstDecl) -> Optional[TypeExpr]:
    """Scalar hint from a const's declared type (upstream resolved_hint). A failed resolve gives None."""
    if not c.ty:
        return None
    var t = c.ty.value().copy()
    match t:
        case TypeExpr.Named(n):
            if n == "u32" or n == "i32" or n == "f32" or n == "f16":
                return None
        case _:
            pass
    try:
        var resolved = resolve_type_with_uniform(ctx, t, c.span, False)
        return _scalar_hint_name(resolved)
    except:
        return None


def resolve_module_declarations(mut ast: Module, mut ctx: CheckCtx) raises WgslError:
    """Orders and resolves module-scope declarations, filling ctx and rewriting ast in dependency order."""
    var total = len(ast.consts) + len(ast.aliases) + len(ast.structs)
    var ordered_roots = List[DeclNode]()
    for i in range(len(ast.consts)):
        ordered_roots.append(DeclNode(DeclKind.Const, i))
    for i in range(len(ast.aliases)):
        ordered_roots.append(DeclNode(DeclKind.Alias, i))
    for i in range(len(ast.structs)):
        ordered_roots.append(DeclNode(DeclKind.Struct, i))
    _sort_decl_nodes(ordered_roots, ast)

    var nodes = Dict[String, Int]()
    for rank in range(len(ordered_roots)):
        var meta = _node_meta(ordered_roots[rank], ast)
        var name = meta[1]
        var prev = nodes.get(name)
        if prev:
            var prev_rank = prev.value()
            var prev_kind = _node_meta(ordered_roots[prev_rank], ast)[0]
            var msg: String
            if prev_kind == meta[0]:
                msg = "duplicate " + decl_label(meta[0]) + " '" + name + "'"
            else:
                msg = (
                    "duplicate " + decl_label(meta[0]) + " declaration '" + name + "' (conflicts with "
                    + decl_label(prev_kind) + ")"
                )
            raise WgslError.at(meta[2], msg)
        nodes[name] = rank

    var deps = List[List[Int]]()
    var dependents = List[List[Int]]()
    var in_degree = List[Int]()
    var out_degree = List[Int]()
    for _ in range(total):
        deps.append(List[Int]())
        dependents.append(List[Int]())
        in_degree.append(0)
        out_degree.append(0)
    var seen_stamp = List[Int]()
    for _ in range(total):
        seen_stamp.append(-1)
    var refs = List[String]()
    for rank in range(total):
        _collect_decl_refs(ordered_roots[rank], ast, refs)
        for dep_name in refs:
            var dep_opt = nodes.get(dep_name)
            if dep_opt:
                var dep = dep_opt.value()
                if seen_stamp[dep] != rank:
                    seen_stamp[dep] = rank
                    deps[rank].append(dep)
                    out_degree[dep] += 1
        in_degree[rank] = len(deps[rank])
    for rank in range(total):
        for dep in deps[rank]:
            dependents[dep].append(rank)

    var ready = List[Int]()
    for rank in range(total):
        if in_degree[rank] == 0:
            _heap_push(ready, rank)

    var post_order = List[Int]()
    while len(ready) > 0:
        var rank2 = _heap_pop(ready)
        post_order.append(rank2)
        for nxt in dependents[rank2]:
            in_degree[nxt] -= 1
            if in_degree[nxt] == 0:
                _heap_push(ready, nxt)
    if len(post_order) < total:
        raise _find_cycle_error(ast, ordered_roots, deps, in_degree)

    var uniform_names = collect_space_structs(ast, AddressSpace.Uniform)
    var storage_names = collect_space_structs(ast, AddressSpace.Storage)
    var override_names = Set[String]()
    for o in ast.overrides:
        override_names.add(o.name)
    var const_order = List[Int]()
    var alias_order = List[Int]()
    var struct_order = List[Int]()

    for pos in range(len(post_order)):
        var node = ordered_roots[post_order[pos]].copy()
        if node.kind == DeclKind.Const:
            var c = ast.consts[node.index].copy()
            var resolved_hint = _resolved_const_hint(ctx, c)
            var hint = resolved_hint.copy()
            if not hint:
                hint = c.ty.copy()
            var env = ConstEnv(
                ScalarEnv(ctx.consts.copy(), List[LocalConst](), ctx.f16_consts.copy()),
                ctx.composite_consts.copy(),
                True,
                override_names.copy(),
                ctx.structs.copy(),
                ctx.aliases.copy(),
                c.span,
            )
            var res = env_check(env, c.init, hint, UInt32(0))
            var is_f16_hint = False
            if hint:
                match hint.value():
                    case TypeExpr.Named(hn):
                        is_f16_hint = hn == "f16"
                    case _:
                        pass
            if (res and res.value().f16) or is_f16_hint:
                ctx.f16_consts.add(c.name)
            if res:
                ctx.consts[c.name] = res.value().v
            else:
                ctx.composite_consts.add(c.name)
            const_order.append(node.index)
        elif node.kind == DeclKind.Alias:
            var a = ast.aliases[node.index].copy()
            var rd = resolve_type_at_depth(ctx, a.ty, a.span, False, 0)
            ctx.aliases[a.name] = rd[0]
            ctx.alias_depths[a.name] = rd[1]
            alias_order.append(node.index)
        else:
            var s = ast.structs[node.index].copy()
            var in_u = s.name in uniform_names
            var in_s = s.name in storage_names
            var std_layout: StructLayout
            if in_u:
                var u_layout = layout_struct(ctx, s, True)
                ctx.uniform_structs[s.name] = u_layout.copy()
                if in_s:
                    std_layout = layout_struct(ctx, s, False)
                else:
                    std_layout = u_layout^
            else:
                std_layout = layout_struct(ctx, s, False)
            ctx.structs[s.name] = std_layout^
            struct_order.append(node.index)

    _reorder_consts(ast, const_order)
    _reorder_aliases(ast, alias_order)
    _reorder_structs(ast, struct_order)


def _reorder_consts(mut ast: Module, order: List[Int]):
    var old = ast.consts.copy()
    var new_list = List[ConstDecl]()
    for i in order:
        new_list.append(old[i].copy())
    ast.consts = new_list^


def _reorder_aliases(mut ast: Module, order: List[Int]):
    var old = ast.aliases.copy()
    var new_list = List[AliasDecl]()
    for i in order:
        new_list.append(old[i].copy())
    ast.aliases = new_list^


def _reorder_structs(mut ast: Module, order: List[Int]):
    var old = ast.structs.copy()
    var new_list = List[StructDecl]()
    for i in order:
        new_list.append(old[i].copy())
    ast.structs = new_list^
