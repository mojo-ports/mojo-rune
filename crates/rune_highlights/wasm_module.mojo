# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-highlights/vendor/highlights.wasm
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Parses the upstream highlights.wasm binary and precompiles every function body into fixed 4-word
instructions `(op, a, b, c)` for the interpreter in `wasm_interp.mojo`.

Opcodes are the wasm ones, except: `0xfd` sub-opcodes become `0x100 + sub`, `0xfc` sub-opcodes become
`0x300 + sub`, and control flow is resolved to the internal ops below. Only the opcodes the module uses
are accepted; any other opcode raises. Branch targets are instruction indices; a branch carries the
target's arity and the operand height (relative to the frame's operand base) it resets to.
"""

comptime OP_UNREACHABLE = 0x00
comptime OP_RETURN = 0x0F
comptime OP_BR = 0x200
comptime OP_BR_IF = 0x201
comptime OP_BR_TABLE = 0x202
comptime OP_IF = 0x203
comptime OP_JMP = 0x204
comptime OP_LOOP = 0x206
comptime OP_FD_BASE = 0x100
comptime OP_FC_BASE = 0x300

comptime K_FUNC = 0
comptime K_BLOCK = 1
comptime K_LOOP = 2
comptime K_IF = 3


struct Module(Movable):
    """A parsed module. `code` holds 4 words per instruction; `consts` holds i64 constants; `brt` holds
    `(pc, arity, height)` triples for `br_table`."""

    var code: List[Int32]
    var consts: List[UInt64]
    var brt: List[Int32]
    var type_np: List[Int]
    var type_nr: List[Int]
    var type_canon: List[Int]
    var func_np: List[Int]
    var func_nr: List[Int]
    var func_canon: List[Int]
    var func_nextra: List[Int]
    var func_entry: List[Int]
    var func_maxh: List[Int]
    var func_env: List[Int]
    var table: List[Int]
    var mem_pages: Int
    var global_init: List[UInt64]
    var exp_name: List[String]
    var exp_kind: List[Int]
    var exp_index: List[Int]
    var data_off: List[Int]
    var data_src: List[Int]
    var data_len: List[Int]
    var data_blob: List[UInt8]

    def __init__(out self):
        self.code = List[Int32]()
        self.consts = List[UInt64]()
        self.brt = List[Int32]()
        self.type_np = List[Int]()
        self.type_nr = List[Int]()
        self.type_canon = List[Int]()
        self.func_np = List[Int]()
        self.func_nr = List[Int]()
        self.func_canon = List[Int]()
        self.func_nextra = List[Int]()
        self.func_entry = List[Int]()
        self.func_maxh = List[Int]()
        self.func_env = List[Int]()
        self.table = List[Int]()
        self.mem_pages = 0
        self.global_init = List[UInt64]()
        self.exp_name = List[String]()
        self.exp_kind = List[Int]()
        self.exp_index = List[Int]()
        self.data_off = List[Int]()
        self.data_src = List[Int]()
        self.data_len = List[Int]()
        self.data_blob = List[UInt8]()


struct Ctl(Copyable, Movable):
    """An open control construct while precompiling a body."""

    var kind: Int
    var height: Int
    var arity: Int
    var loop_pc: Int
    var if_pc: Int
    var dead_outer: Bool
    var had_else: Bool
    var then_live: Bool
    var br_hit: Bool
    var patches: List[Int]

    def __init__(out self, kind: Int, height: Int, arity: Int, loop_pc: Int, if_pc: Int, dead_outer: Bool):
        self.kind = kind
        self.height = height
        self.arity = arity
        self.loop_pc = loop_pc
        self.if_pc = if_pc
        self.dead_outer = dead_outer
        self.had_else = False
        self.then_live = False
        self.br_hit = False
        self.patches = List[Int]()


# ---------------------------------------------------------------- binary reading

def rd_u8(b: List[UInt8], mut p: Int) raises -> Int:
    if p >= len(b):
        raise Error("highlights wasm: truncated module")
    var v = Int(b[p])
    p += 1
    return v


def rd_u32(b: List[UInt8], mut p: Int) raises -> Int:
    var result = 0
    var shift = 0
    while True:
        var byte = rd_u8(b, p)
        result |= (byte & 0x7F) << shift
        shift += 7
        if (byte & 0x80) == 0:
            break
        if shift > 35:
            raise Error("highlights wasm: bad LEB128")
    return result


def rd_s64(b: List[UInt8], mut p: Int) raises -> Int64:
    var result: Int64 = 0
    var shift: Int64 = 0
    var byte = 0x80
    while (byte & 0x80) != 0:
        byte = rd_u8(b, p)
        result |= Int64(byte & 0x7F) << shift
        shift += 7
        if shift > 70:
            raise Error("highlights wasm: bad LEB128")
    if (byte & 0x40) != 0 and shift < 64:
        result |= -(Int64(1) << shift)
    return result


def rd_name(b: List[UInt8], mut p: Int) raises -> String:
    var n = rd_u32(b, p)
    if p + n > len(b):
        raise Error("highlights wasm: truncated name")
    var s = String()
    for k in range(n):
        s += chr(Int(b[p + k]))
    p += n
    return s


def rd_results(mod: Module, b: List[UInt8], mut p: Int) raises -> Int:
    """A block type: the number of results. Blocks with parameters are not supported."""
    if p >= len(b):
        raise Error("highlights wasm: truncated block type")
    var first = Int(b[p])
    if first == 0x40:
        p += 1
        return 0
    if first >= 0x40 and first <= 0x7F:
        p += 1
        return 1
    var t = Int(rd_s64(b, p))
    if t < 0 or t >= len(mod.type_np):
        raise Error("highlights wasm: bad block type")
    if mod.type_np[t] != 0:
        raise Error("highlights wasm: block with parameters")
    return mod.type_nr[t]


def _env_id(name: String) raises -> Int:
    if name == "is_id_start":
        return 0
    if name == "is_id_continue":
        return 1
    if name == "fence_language":
        return 2
    if name == "fence_lex":
        return 3
    if name == "lex_line":
        return 4
    raise Error("highlights wasm: unknown import " + name)


# ---------------------------------------------------------------- precompile

def emit(mut mod: Module, op: Int, a: Int, b: Int, c: Int):
    mod.code.append(Int32(op))
    mod.code.append(Int32(a))
    mod.code.append(Int32(b))
    mod.code.append(Int32(c))


def n_instr(mod: Module) -> Int:
    return len(mod.code) // 4


def patch_at(mut mod: Module, pt: Int, target: Int):
    """A patch is a code word index (>= 0), or `-(k + 1)` for `brt` word `k`."""
    if pt >= 0:
        mod.code[pt] = Int32(target)
    else:
        mod.brt[-pt - 1] = Int32(target)


def _is_bin_i32(op: Int) -> Bool:
    return (op >= 0x46 and op <= 0x4F) or (op >= 0x6A and op <= 0x6C) or op == 0x6E or op == 0x70 or (op >= 0x71 and op <= 0x77)


def _is_bin_i64(op: Int) -> Bool:
    return op == 0x51 or op == 0x52 or op == 0x54 or op == 0x56 or op == 0x58 or op == 0x5A or op == 0x7C or op == 0x7D or op == 0x7E or (op >= 0x83 and op <= 0x86) or op == 0x88 or op == 0x89


def _branch_target(mut mod: Module, mut ctl: List[Ctl], depth: Int) raises -> Int:
    """Index of the control entry `depth` levels out."""
    var idx = len(ctl) - 1 - depth
    if idx < 0:
        raise Error("highlights wasm: branch depth")
    return idx


def precompile(mut mod: Module, b: List[UInt8], start: Int, end: Int, f: Int) raises:
    """Precompiles the body `b[start:end]` (after its locals) of function `f` and records its entry, its
    extra local count and its maximum operand height."""
    var nres = mod.func_nr[f]
    var entry = n_instr(mod)
    var ctl = List[Ctl]()
    ctl.append(Ctl(K_FUNC, 0, nres, -1, -1, False))
    var height = 0
    var maxh = 0
    var dead = False
    var p = start
    while p < end:
        var op = rd_u8(b, p)
        var top = len(ctl) - 1
        if op == 0x02 or op == 0x03 or op == 0x04:
            var nr = rd_results(mod, b, p)
            if op == 0x02:
                ctl.append(Ctl(K_BLOCK, height, nr, -1, -1, dead))
            elif op == 0x03:
                var lpc = n_instr(mod)
                ctl.append(Ctl(K_LOOP, height, nr, lpc, -1, dead))
                if not dead:
                    emit(mod, OP_LOOP, 0, 0, 0)
            else:
                if not dead:
                    height -= 1
                var ifpc = -1
                if not dead:
                    ifpc = n_instr(mod)
                    emit(mod, OP_IF, -1, 0, 0)
                ctl.append(Ctl(K_IF, height, nr, -1, ifpc, dead))
        elif op == 0x05:
            if top < 1 or ctl[top].kind != K_IF or ctl[top].had_else:
                raise Error("highlights wasm: else without if")
            var then_live = not dead
            if not dead:
                var j = n_instr(mod)
                emit(mod, OP_JMP, -1, 0, 0)
                ctl[top].patches.append(4 * j + 1)
            if ctl[top].if_pc >= 0:
                mod.code[4 * ctl[top].if_pc + 1] = Int32(n_instr(mod))
            ctl[top].had_else = True
            ctl[top].then_live = then_live
            height = ctl[top].height
            dead = ctl[top].dead_outer
        elif op == 0x0B:
            var fin = ctl.pop()
            var target = n_instr(mod)
            for pt in fin.patches:
                patch_at(mod, pt, target)
            if fin.kind == K_IF and not fin.had_else and fin.if_pc >= 0:
                mod.code[4 * fin.if_pc + 1] = Int32(target)
            if fin.kind == K_FUNC:
                if p != end:
                    raise Error("highlights wasm: code after function end")
                emit(mod, OP_RETURN, nres, 0, 0)
                break
            var reached: Bool
            if fin.dead_outer:
                reached = False
            elif fin.kind == K_LOOP:
                reached = not dead
            elif fin.kind == K_IF and not fin.had_else:
                reached = True
            elif fin.kind == K_IF:
                reached = fin.br_hit or (not dead) or fin.then_live
            else:
                reached = fin.br_hit or (not dead)
            if reached:
                height = fin.height + fin.arity
            else:
                height = fin.height
            dead = not reached
        elif op == 0x0C or op == 0x0D:
            var depth = rd_u32(b, p)
            if op == 0x0D and not dead:
                height -= 1
            if not dead:
                var idx = _branch_target(mod, ctl, depth)
                var is_loop = ctl[idx].kind == K_LOOP
                var arity = 0 if is_loop else ctl[idx].arity
                var target = ctl[idx].loop_pc if is_loop else -1
                var j = n_instr(mod)
                emit(mod, OP_BR if op == 0x0C else OP_BR_IF, target, arity, ctl[idx].height)
                if not is_loop:
                    ctl[idx].br_hit = True
                    ctl[idx].patches.append(4 * j + 1)
            if op == 0x0C:
                dead = True
        elif op == 0x0E:
            var n = rd_u32(b, p)
            var depths = List[Int]()
            for _ in range(n + 1):
                depths.append(rd_u32(b, p))
            if not dead:
                height -= 1
                var start_e = len(mod.brt) // 3
                for depth in depths:
                    var idx = _branch_target(mod, ctl, depth)
                    var is_loop = ctl[idx].kind == K_LOOP
                    var arity = 0 if is_loop else ctl[idx].arity
                    if is_loop:
                        mod.brt.append(Int32(ctl[idx].loop_pc))
                    else:
                        ctl[idx].br_hit = True
                        ctl[idx].patches.append(-(len(mod.brt)) - 1)
                        mod.brt.append(Int32(-1))
                    mod.brt.append(Int32(arity))
                    mod.brt.append(Int32(ctl[idx].height))
                emit(mod, OP_BR_TABLE, start_e, n + 1, 0)
            dead = True
        elif op == 0x0F:
            if not dead:
                emit(mod, OP_RETURN, nres, 0, 0)
            dead = True
        elif op == 0x00:
            if not dead:
                emit(mod, OP_UNREACHABLE, 0, 0, 0)
            dead = True
        elif op == 0x01:
            pass
        elif op == 0x10:
            var fi = rd_u32(b, p)
            if fi >= len(mod.func_np):
                raise Error("highlights wasm: bad call")
            if not dead:
                height += mod.func_nr[fi] - mod.func_np[fi]
                emit(mod, 0x10, fi, 0, 0)
        elif op == 0x11:
            var t = rd_u32(b, p)
            var tbl = rd_u8(b, p)
            if tbl != 0 or t >= len(mod.type_np):
                raise Error("highlights wasm: bad call_indirect")
            if not dead:
                height += mod.type_nr[t] - mod.type_np[t] - 1
                emit(mod, 0x11, mod.type_canon[t], 0, 0)
        elif op == 0x1A:
            if not dead:
                height -= 1
                emit(mod, 0x1A, 0, 0, 0)
        elif op == 0x1B:
            if not dead:
                height -= 2
                emit(mod, 0x1B, 0, 0, 0)
        elif op == 0x20 or op == 0x21 or op == 0x22 or op == 0x23 or op == 0x24:
            var idx = rd_u32(b, p)
            if not dead:
                if op == 0x20 or op == 0x23:
                    height += 1
                elif op == 0x21 or op == 0x24:
                    height -= 1
                emit(mod, op, idx, 0, 0)
        elif op == 0x28 or op == 0x29 or op == 0x2D or op == 0x2E or op == 0x2F:
            _ = rd_u32(b, p)
            var off = rd_u32(b, p)
            if not dead:
                emit(mod, op, off, 0, 0)
        elif op == 0x36 or op == 0x37 or op == 0x3A or op == 0x3B:
            _ = rd_u32(b, p)
            var off = rd_u32(b, p)
            if not dead:
                height -= 2
                emit(mod, op, off, 0, 0)
        elif op == 0x3F or op == 0x40:
            if rd_u8(b, p) != 0:
                raise Error("highlights wasm: memory index")
            if not dead:
                if op == 0x3F:
                    height += 1
                emit(mod, op, 0, 0, 0)
        elif op == 0x41:
            var v = rd_s64(b, p)
            if not dead:
                height += 1
                emit(mod, 0x41, Int(v) & 0xFFFFFFFF, 0, 0)
        elif op == 0x42:
            var v = rd_s64(b, p)
            if not dead:
                height += 1
                mod.consts.append(v.cast[DType.uint64]())
                emit(mod, 0x42, len(mod.consts) - 1, 0, 0)
        elif op == 0x45 or op == 0x50:
            if not dead:
                emit(mod, op, 0, 0, 0)
        elif op == 0x67 or op == 0x68 or op == 0x69 or op == 0xA7 or op == 0xAD:
            if not dead:
                emit(mod, op, 0, 0, 0)
        elif _is_bin_i32(op) or _is_bin_i64(op):
            if not dead:
                height -= 1
                emit(mod, op, 0, 0, 0)
        elif op == 0xFC:
            var sub = rd_u32(b, p)
            if sub == 10:
                _ = rd_u8(b, p)
                _ = rd_u8(b, p)
                if not dead:
                    height -= 3
                    emit(mod, OP_FC_BASE + 10, 0, 0, 0)
            elif sub == 11:
                _ = rd_u8(b, p)
                if not dead:
                    height -= 3
                    emit(mod, OP_FC_BASE + 11, 0, 0, 0)
            else:
                raise Error("highlights wasm: unsupported 0xfc opcode")
        elif op == 0xFD:
            var sub = rd_u32(b, p)
            if sub == 0x00:
                _ = rd_u32(b, p)
                var off = rd_u32(b, p)
                if not dead:
                    emit(mod, OP_FD_BASE + 0x00, off, 0, 0)
            elif sub == 0x0B:
                _ = rd_u32(b, p)
                var off = rd_u32(b, p)
                if not dead:
                    height -= 2
                    emit(mod, OP_FD_BASE + 0x0B, off, 0, 0)
            elif sub == 0x0F:
                if not dead:
                    emit(mod, OP_FD_BASE + 0x0F, 0, 0, 0)
            elif sub == 0x23 or sub == 0x24 or sub == 0x27 or sub == 0x2A or sub == 0x2C or sub == 0x4E or sub == 0x50 or sub == 0x51 or sub == 0x71:
                if not dead:
                    height -= 1
                    emit(mod, OP_FD_BASE + sub, 0, 0, 0)
            elif sub == 0x53 or sub == 0x64:
                if not dead:
                    emit(mod, OP_FD_BASE + sub, 0, 0, 0)
            else:
                raise Error("highlights wasm: unsupported 0xfd opcode")
        else:
            raise Error("highlights wasm: unsupported opcode")
        if height > maxh:
            maxh = height
    if len(ctl) != 0:
        raise Error("highlights wasm: unbalanced body")
    mod.func_entry[f] = entry
    mod.func_maxh[f] = maxh


# ---------------------------------------------------------------- module

def parse_module(b: List[UInt8]) raises -> Module:
    var mod = Module()
    if len(b) < 8 or b[0] != 0 or b[1] != 0x61 or b[2] != 0x73 or b[3] != 0x6D:
        raise Error("highlights wasm: bad magic")
    if b[4] != 1 or b[5] != 0 or b[6] != 0 or b[7] != 0:
        raise Error("highlights wasm: bad version")
    var n_imp = 0
    var n_def = 0
    var canon_keys = List[String]()
    var p = 8
    while p < len(b):
        var sid = rd_u8(b, p)
        var size = rd_u32(b, p)
        var sec_end = p + size
        if sec_end > len(b):
            raise Error("highlights wasm: section overruns module")
        if sid == 1:
            var n = rd_u32(b, p)
            for _ in range(n):
                if rd_u8(b, p) != 0x60:
                    raise Error("highlights wasm: bad type form")
                var np = rd_u32(b, p)
                var key = String(np) + ":"
                for _ in range(np):
                    key += String(rd_u8(b, p)) + ","
                var nr = rd_u32(b, p)
                key += "->"
                for _ in range(nr):
                    key += String(rd_u8(b, p)) + ","
                var canon = len(mod.type_np)
                for j in range(len(canon_keys)):
                    if canon_keys[j] == key:
                        canon = mod.type_canon[j]
                        break
                canon_keys.append(key)
                mod.type_np.append(np)
                mod.type_nr.append(nr)
                mod.type_canon.append(canon)
        elif sid == 2:
            var n = rd_u32(b, p)
            for _ in range(n):
                _ = rd_name(b, p)
                var field = rd_name(b, p)
                var kind = rd_u8(b, p)
                if kind != 0:
                    raise Error("highlights wasm: only function imports are supported")
                var t = rd_u32(b, p)
                mod.func_np.append(mod.type_np[t])
                mod.func_nr.append(mod.type_nr[t])
                mod.func_canon.append(mod.type_canon[t])
                mod.func_nextra.append(0)
                mod.func_entry.append(-1)
                mod.func_maxh.append(0)
                mod.func_env.append(_env_id(field))
                n_imp += 1
        elif sid == 3:
            var n = rd_u32(b, p)
            for _ in range(n):
                var t = rd_u32(b, p)
                mod.func_np.append(mod.type_np[t])
                mod.func_nr.append(mod.type_nr[t])
                mod.func_canon.append(mod.type_canon[t])
                mod.func_nextra.append(0)
                mod.func_entry.append(-1)
                mod.func_maxh.append(0)
                mod.func_env.append(-1)
                n_def += 1
        elif sid == 4:
            var n = rd_u32(b, p)
            if n != 1:
                raise Error("highlights wasm: expected one table")
            _ = rd_u8(b, p)
            var flags = rd_u8(b, p)
            var mn = rd_u32(b, p)
            if (flags & 1) != 0:
                _ = rd_u32(b, p)
            for _ in range(mn):
                mod.table.append(-1)
        elif sid == 5:
            var n = rd_u32(b, p)
            if n != 1:
                raise Error("highlights wasm: expected one memory")
            var flags = rd_u8(b, p)
            mod.mem_pages = rd_u32(b, p)
            if (flags & 1) != 0:
                _ = rd_u32(b, p)
        elif sid == 6:
            var n = rd_u32(b, p)
            for _ in range(n):
                _ = rd_u8(b, p)
                _ = rd_u8(b, p)
                var op = rd_u8(b, p)
                if op == 0x41:
                    var v = rd_s64(b, p)
                    mod.global_init.append(UInt64(Int(v) & 0xFFFFFFFF))
                elif op == 0x42:
                    var v = rd_s64(b, p)
                    mod.global_init.append(v.cast[DType.uint64]())
                else:
                    raise Error("highlights wasm: global init expression")
                if rd_u8(b, p) != 0x0B:
                    raise Error("highlights wasm: global init expression")
        elif sid == 7:
            var n = rd_u32(b, p)
            for _ in range(n):
                var name = rd_name(b, p)
                var kind = rd_u8(b, p)
                var idx = rd_u32(b, p)
                mod.exp_name.append(name)
                mod.exp_kind.append(kind)
                mod.exp_index.append(idx)
        elif sid == 8:
            raise Error("highlights wasm: start section is not supported")
        elif sid == 9:
            var n = rd_u32(b, p)
            for _ in range(n):
                if rd_u32(b, p) != 0:
                    raise Error("highlights wasm: element segment form")
                if rd_u8(b, p) != 0x41:
                    raise Error("highlights wasm: element offset")
                var off = Int(rd_s64(b, p))
                if rd_u8(b, p) != 0x0B:
                    raise Error("highlights wasm: element offset")
                var cnt = rd_u32(b, p)
                for k in range(cnt):
                    var f = rd_u32(b, p)
                    if off + k >= len(mod.table):
                        raise Error("highlights wasm: element overflows table")
                    mod.table[off + k] = f
        elif sid == 10:
            var n = rd_u32(b, p)
            if n != n_def:
                raise Error("highlights wasm: code and function counts differ")
            for i in range(n):
                var body_size = rd_u32(b, p)
                var body_end = p + body_size
                var f = n_imp + i
                var groups = rd_u32(b, p)
                var extra = 0
                for _ in range(groups):
                    extra += rd_u32(b, p)
                    _ = rd_u8(b, p)
                mod.func_nextra[f] = extra
                precompile(mod, b, p, body_end, f)
                p = body_end
        elif sid == 11:
            var n = rd_u32(b, p)
            for _ in range(n):
                if rd_u32(b, p) != 0:
                    raise Error("highlights wasm: data segment form")
                if rd_u8(b, p) != 0x41:
                    raise Error("highlights wasm: data offset")
                var off = Int(rd_s64(b, p))
                if rd_u8(b, p) != 0x0B:
                    raise Error("highlights wasm: data offset")
                var size = rd_u32(b, p)
                if p + size > len(b):
                    raise Error("highlights wasm: data overruns module")
                mod.data_off.append(off)
                mod.data_src.append(len(mod.data_blob))
                mod.data_len.append(size)
                for k in range(size):
                    mod.data_blob.append(b[p + k])
                p += size
        p = sec_end
    return mod^
