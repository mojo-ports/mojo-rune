# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-highlights/src/wasmi_host.rs (an interpreter of the same wasm)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Runs upstream's `highlights.wasm` with a small interpreter, in place of the translated Mojo module.

The module is decoded from `wasm_bytes.mojo` and precompiled by `wasm_module.mojo`. Stack slots are
`SIMD[uint64, 2]`: scalars use lane 0 (i32 zero-extended), v128 values fill both lanes.

Fuel is counted as the generated code counts it: one tick on each function entry and each loop iteration.
Imports never tick. A trap raises, as `rt.trap` does.
"""

from std.memory import bitcast
from rune_highlights.rt import (
    V128,
    PAGE,
    bitmask,
    clz,
    ctz,
    ld8u,
    ld16s,
    ld16u,
    ld32,
    ld64,
    ld128,
    lanes_eq,
    lanes_ge,
    lanes_gt_i8,
    lanes_le,
    lanes_ne,
    mem_copy,
    mem_fill,
    mem_grow,
    popcnt,
    rotl,
    st8,
    st16,
    st32,
    st64,
    st128,
    trap,
    udiv,
    urem,
    wshl,
    wshr,
    fuel_budget,
)
from rune_highlights.env import (
    env_is_id_start,
    env_is_id_continue,
    env_fence_language,
    env_fence_lex,
    env_lex_line,
)
from rune_highlights.wasm_module import (
    Module,
    parse_module,
    OP_BR,
    OP_BR_IF,
    OP_BR_TABLE,
    OP_IF,
    OP_JMP,
    OP_LOOP,
    OP_RETURN,
    OP_FD_BASE,
    OP_FC_BASE,
)
from rune_highlights.wasm_bytes import WASM_HEX, WASM_LEN

comptime Slot = SIMD[DType.uint64, 2]
comptime STACK_SLOTS = 65536
comptime MAX_DEPTH = 2000
comptime INPUT_GLOBAL = 145
comptime INPUT_INIT = 86016


struct Wasm(Movable):
    """One instance: linear memory, fuel, globals, the precompiled module and the value stack."""

    var mem: List[UInt8]
    var fuel: Int64
    var globals: List[UInt64]
    var mod: Module
    var stk: List[Slot]
    var sp: Int
    var depth: Int

    def __init__(out self, var mem: List[UInt8], var globals: List[UInt64], var mod: Module, var stk: List[Slot]):
        self.mem = mem^
        self.fuel = 0
        self.globals = globals^
        self.mod = mod^
        self.stk = stk^
        self.sp = 0
        self.depth = 0


# ---------------------------------------------------------------- slot helpers

def _u32(s: Slot) -> UInt32:
    return UInt32(s[0])


def _i32(s: Slot) -> Int32:
    return UInt32(s[0]).cast[DType.int32]()


def _push(mut m: Wasm, v: Slot):
    m.stk[m.sp] = v
    m.sp += 1


def _pop(mut m: Wasm) -> Slot:
    m.sp -= 1
    return m.stk[m.sp]


def _p32(mut m: Wasm, x: UInt32):
    _push(m, Slot(UInt64(x), 0))


def _p64(mut m: Wasm, x: UInt64):
    _push(m, Slot(x, 0))


def _pbool(mut m: Wasm, c: Bool):
    _p32(m, UInt32(1) if c else UInt32(0))


def _vb(s: Slot) -> V128:
    return bitcast[DType.uint8, 16](s)


def _sv(v: V128) -> Slot:
    return bitcast[DType.uint64, 2](v)


def _shift_to(mut m: Wasm, base: Int, arity: Int, height: Int):
    """Moves the top `arity` slots down to the operand height `height` (relative to `base`)."""
    var dst = base + height
    var src = m.sp - arity
    if src != dst:
        for k in range(arity):
            m.stk[dst + k] = m.stk[src + k]
    m.sp = dst + arity


# ---------------------------------------------------------------- calls

def _call_env(mut m: Wasm, env: Int, f: Int) raises:
    var np = m.mod.func_np[f]
    var nr = m.mod.func_nr[f]
    var base = m.sp - np
    var r: Int32
    if env == 0:
        r = env_is_id_start(m.mem, _i32(m.stk[base]), _i32(m.stk[base + 1]))
    elif env == 1:
        r = env_is_id_continue(m.mem, _i32(m.stk[base]), _i32(m.stk[base + 1]))
    elif env == 2:
        r = env_fence_language(m.mem, _i32(m.stk[base]), _i32(m.stk[base + 1]))
    elif env == 3:
        r = env_fence_lex(
            m.mem,
            _i32(m.stk[base]),
            _i32(m.stk[base + 1]),
            _i32(m.stk[base + 2]),
            _i32(m.stk[base + 3]),
            _i32(m.stk[base + 4]),
            _i32(m.stk[base + 5]),
        )
    else:
        r = env_lex_line(
            m.mem,
            _i32(m.stk[base]),
            _i32(m.stk[base + 1]),
            _i32(m.stk[base + 2]),
            _i32(m.stk[base + 3]),
            _i32(m.stk[base + 4]),
        )
    m.sp = base
    if nr == 1:
        _p32(m, r.cast[DType.uint32]())
    elif nr != 0:
        raise Error("highlights wasm: import result arity")


def call_func(mut m: Wasm, f: Int) raises:
    var env = m.mod.func_env[f]
    if env >= 0:
        _call_env(m, env, f)
        return
    if m.depth >= MAX_DEPTH:
        trap()
    var np = m.mod.func_np[f]
    var nx = m.mod.func_nextra[f]
    var fp = m.sp - np
    var base = fp + np + nx
    if base + m.mod.func_maxh[f] > len(m.stk):
        trap()
    for i in range(np, np + nx):
        m.stk[fp + i] = Slot(0, 0)
    m.sp = base
    m.fuel -= 1
    if m.fuel < 0:
        trap()
    m.depth += 1
    _run(m, m.mod.func_entry[f], fp, base)
    m.depth -= 1


def _run(mut m: Wasm, entry: Int, fp: Int, base: Int) raises:
    var pc = entry
    while True:
        var i = 4 * pc
        var op = Int(m.mod.code[i])
        var a = Int(m.mod.code[i + 1])
        var bb = Int(m.mod.code[i + 2])
        var cc = Int(m.mod.code[i + 3])
        pc += 1

        # ------------------------------------------------ control
        if op == OP_BR:
            _shift_to(m, base, bb, cc)
            pc = a
        elif op == OP_BR_IF:
            var c = _u32(_pop(m))
            if c != 0:
                _shift_to(m, base, bb, cc)
                pc = a
        elif op == OP_BR_TABLE:
            var idx = Int(_u32(_pop(m)))
            if idx >= bb:
                idx = bb - 1
            var e = 3 * (a + idx)
            var target = Int(m.mod.brt[e])
            var arity = Int(m.mod.brt[e + 1])
            var height = Int(m.mod.brt[e + 2])
            _shift_to(m, base, arity, height)
            pc = target
        elif op == OP_IF:
            if _u32(_pop(m)) == 0:
                pc = a
        elif op == OP_JMP:
            pc = a
        elif op == OP_LOOP:
            m.fuel -= 1
            if m.fuel < 0:
                trap()
        elif op == OP_RETURN:
            var src = m.sp - a
            for k in range(a):
                m.stk[fp + k] = m.stk[src + k]
            m.sp = fp + a
            return
        elif op == 0x00:
            trap()
        elif op == 0x10:
            call_func(m, a)
        elif op == 0x11:
            var idx = Int(_u32(_pop(m)))
            if idx >= len(m.mod.table):
                trap()
            var f = m.mod.table[idx]
            if f < 0:
                trap()
            if m.mod.func_canon[f] != a:
                trap()
            call_func(m, f)

        # ------------------------------------------------ parametric and variables
        elif op == 0x1A:
            m.sp -= 1
        elif op == 0x1B:
            var c = _u32(_pop(m))
            var v2 = _pop(m)
            var v1 = _pop(m)
            _push(m, v1 if c != 0 else v2)
        elif op == 0x20:
            var v = m.stk[fp + a]
            _push(m, v)
        elif op == 0x21:
            var v = _pop(m)
            m.stk[fp + a] = v
        elif op == 0x22:
            m.stk[fp + a] = m.stk[m.sp - 1]
        elif op == 0x23:
            _p64(m, m.globals[a])
        elif op == 0x24:
            var v = _pop(m)
            m.globals[a] = v[0]

        # ------------------------------------------------ memory
        elif op == 0x28:
            var addr = _i32(_pop(m))
            var v = ld32(m.mem, addr, a)
            _p32(m, v.cast[DType.uint32]())
        elif op == 0x29:
            var addr = _i32(_pop(m))
            var v = ld64(m.mem, addr, a)
            _p64(m, v.cast[DType.uint64]())
        elif op == 0x2D:
            var addr = _i32(_pop(m))
            var v = ld8u(m.mem, addr, a)
            _p32(m, v.cast[DType.uint32]())
        elif op == 0x2E:
            var addr = _i32(_pop(m))
            var v = ld16s(m.mem, addr, a)
            _p32(m, v.cast[DType.uint32]())
        elif op == 0x2F:
            var addr = _i32(_pop(m))
            var v = ld16u(m.mem, addr, a)
            _p32(m, v.cast[DType.uint32]())
        elif op == 0x36:
            var v = _i32(_pop(m))
            var addr = _i32(_pop(m))
            st32(m.mem, addr, a, v)
        elif op == 0x37:
            var v = _pop(m)
            var addr = _i32(_pop(m))
            st64(m.mem, addr, a, v[0].cast[DType.int64]())
        elif op == 0x3A:
            var v = _i32(_pop(m))
            var addr = _i32(_pop(m))
            st8(m.mem, addr, a, v)
        elif op == 0x3B:
            var v = _i32(_pop(m))
            var addr = _i32(_pop(m))
            st16(m.mem, addr, a, v)
        elif op == 0x3F:
            _p32(m, UInt32(len(m.mem) // PAGE))
        elif op == 0x40:
            var n = _i32(_pop(m))
            var r = mem_grow(m.mem, n)
            _p32(m, r.cast[DType.uint32]())

        # ------------------------------------------------ constants
        elif op == 0x41:
            _p32(m, UInt32(a & 0xFFFFFFFF))
        elif op == 0x42:
            _p64(m, m.mod.consts[a])

        # ------------------------------------------------ i32 and i64 tests and comparisons
        elif op == 0x45:
            _pbool(m, _u32(_pop(m)) == 0)
        elif op == 0x46 or op == 0x47 or (op >= 0x48 and op <= 0x4F):
            var y = _pop(m)
            var x = _pop(m)
            var ux = _u32(x)
            var uy = _u32(y)
            var sx = _i32(x)
            var sy = _i32(y)
            var c: Bool
            if op == 0x46:
                c = ux == uy
            elif op == 0x47:
                c = ux != uy
            elif op == 0x48:
                c = sx < sy
            elif op == 0x49:
                c = ux < uy
            elif op == 0x4A:
                c = sx > sy
            elif op == 0x4B:
                c = ux > uy
            elif op == 0x4C:
                c = sx <= sy
            elif op == 0x4D:
                c = ux <= uy
            elif op == 0x4E:
                c = sx >= sy
            else:
                c = ux >= uy
            _pbool(m, c)
        elif op == 0x50:
            _pbool(m, _pop(m)[0] == 0)
        elif op == 0x51 or op == 0x52 or op == 0x54 or op == 0x56 or op == 0x58 or op == 0x5A:
            var y = _pop(m)[0]
            var x = _pop(m)[0]
            var c: Bool
            if op == 0x51:
                c = x == y
            elif op == 0x52:
                c = x != y
            elif op == 0x54:
                c = x < y
            elif op == 0x56:
                c = x > y
            elif op == 0x58:
                c = x <= y
            else:
                c = x >= y
            _pbool(m, c)

        # ------------------------------------------------ i32 arithmetic
        elif op == 0x67:
            _p32(m, clz(_u32(_pop(m))))
        elif op == 0x68:
            _p32(m, ctz(_u32(_pop(m))))
        elif op == 0x69:
            _p32(m, popcnt(_u32(_pop(m))))
        elif op == 0x6A or op == 0x6B or op == 0x6C or op == 0x6E or op == 0x70 or (op >= 0x71 and op <= 0x77):
            var y = _u32(_pop(m))
            var x = _u32(_pop(m))
            var r: UInt32
            if op == 0x6A:
                r = x + y
            elif op == 0x6B:
                r = x - y
            elif op == 0x6C:
                r = x * y
            elif op == 0x6E:
                r = udiv(x, y)
            elif op == 0x70:
                r = urem(x, y)
            elif op == 0x71:
                r = x & y
            elif op == 0x72:
                r = x | y
            elif op == 0x73:
                r = x ^ y
            elif op == 0x74:
                r = wshl(x, y)
            elif op == 0x75:
                r = wshr(_i32(Slot(UInt64(x), 0)), y).cast[DType.uint32]()
            elif op == 0x76:
                r = wshr(x, y)
            else:
                r = rotl(x, y)
            _p32(m, r)

        # ------------------------------------------------ i64 arithmetic
        elif op == 0x7C or op == 0x7D or op == 0x7E or (op >= 0x83 and op <= 0x86) or op == 0x88 or op == 0x89:
            var y = _pop(m)[0]
            var x = _pop(m)[0]
            var r: UInt64
            if op == 0x7C:
                r = x + y
            elif op == 0x7D:
                r = x - y
            elif op == 0x7E:
                r = x * y
            elif op == 0x83:
                r = x & y
            elif op == 0x84:
                r = x | y
            elif op == 0x85:
                r = x ^ y
            elif op == 0x86:
                r = wshl(x, UInt32(y & 0xFFFFFFFF))
            elif op == 0x88:
                r = wshr(x, UInt32(y & 0xFFFFFFFF))
            else:
                r = rotl(x, UInt32(y & 0xFFFFFFFF))
            _p64(m, r)

        # ------------------------------------------------ conversions
        elif op == 0xA7:
            _p32(m, UInt32(_pop(m)[0] & 0xFFFFFFFF))
        elif op == 0xAD:
            _p64(m, _pop(m)[0] & 0xFFFFFFFF)

        # ------------------------------------------------ bulk memory
        elif op == OP_FC_BASE + 10:
            var n = _i32(_pop(m))
            var src = _i32(_pop(m))
            var dst = _i32(_pop(m))
            mem_copy(m.mem, dst, src, n)
        elif op == OP_FC_BASE + 11:
            var n = _i32(_pop(m))
            var v = _i32(_pop(m))
            var dst = _i32(_pop(m))
            mem_fill(m.mem, dst, v, n)

        # ------------------------------------------------ v128
        elif op == OP_FD_BASE + 0x00:
            var addr = _i32(_pop(m))
            var v = ld128(m.mem, addr, a)
            _push(m, _sv(v))
        elif op == OP_FD_BASE + 0x0B:
            var v = _pop(m)
            var addr = _i32(_pop(m))
            st128(m.mem, addr, a, _vb(v))
        elif op == OP_FD_BASE + 0x0F:
            var x = _u32(_pop(m))
            _push(m, _sv(V128(UInt8(x & 0xFF))))
        elif op == OP_FD_BASE + 0x23 or op == OP_FD_BASE + 0x24 or op == OP_FD_BASE + 0x27 or op == OP_FD_BASE + 0x2A or op == OP_FD_BASE + 0x2C:
            var y = _vb(_pop(m))
            var x = _vb(_pop(m))
            var r: V128
            if op == OP_FD_BASE + 0x23:
                r = lanes_eq(x, y)
            elif op == OP_FD_BASE + 0x24:
                r = lanes_ne(x, y)
            elif op == OP_FD_BASE + 0x27:
                r = lanes_gt_i8(x, y)
            elif op == OP_FD_BASE + 0x2A:
                r = lanes_le(x, y)
            else:
                r = lanes_ge(x, y)
            _push(m, _sv(r))
        elif op == OP_FD_BASE + 0x4E:
            var y = _pop(m)
            var x = _pop(m)
            _push(m, x & y)
        elif op == OP_FD_BASE + 0x50:
            var y = _pop(m)
            var x = _pop(m)
            _push(m, x | y)
        elif op == OP_FD_BASE + 0x51:
            var y = _pop(m)
            var x = _pop(m)
            _push(m, x ^ y)
        elif op == OP_FD_BASE + 0x71:
            var y = _vb(_pop(m))
            var x = _vb(_pop(m))
            _push(m, _sv(x - y))
        elif op == OP_FD_BASE + 0x53:
            var s = _pop(m)
            _pbool(m, (s[0] | s[1]) != 0)
        elif op == OP_FD_BASE + 0x64:
            _p32(m, bitmask(_vb(_pop(m))).cast[DType.uint32]())
        else:
            raise Error("highlights wasm: unsupported opcode in interpreter")


# ---------------------------------------------------------------- module entry points

def _hexval(c: UInt8) -> Int:
    if c >= 97:
        return Int(c) - 87
    return Int(c) - 48


def _wasm_bytes() raises -> List[UInt8]:
    var hx = WASM_HEX.as_bytes()
    if len(hx) != 2 * WASM_LEN:
        raise Error("highlights wasm: embedded module length")
    var out = List[UInt8](length=WASM_LEN, fill=UInt8(0))
    for i in range(WASM_LEN):
        out[i] = UInt8(_hexval(hx[2 * i]) * 16 + _hexval(hx[2 * i + 1]))
    return out^


def _export(mod: Module, name: String, kind: Int) raises -> Int:
    for k in range(len(mod.exp_name)):
        if mod.exp_kind[k] == kind and mod.exp_name[k] == name:
            return mod.exp_index[k]
    raise Error("highlights wasm: missing export " + name)


def wasm_new() raises -> Wasm:
    var bin = _wasm_bytes()
    var mod = parse_module(bin)
    var mem = List[UInt8](length=mod.mem_pages * PAGE, fill=UInt8(0))
    for k in range(len(mod.data_off)):
        var at = mod.data_off[k]
        var n = mod.data_len[k]
        if at < 0 or at + n > len(mem):
            raise Error("highlights wasm: data segment out of bounds")
        var src = mod.data_src[k]
        for j in range(n):
            mem[at + j] = mod.data_blob[src + j]
    var globals = List[UInt64]()
    for g in mod.global_init:
        globals.append(g)
    if _export(mod, "inputPtr", 3) != INPUT_GLOBAL or globals[INPUT_GLOBAL] != UInt64(INPUT_INIT):
        raise Error("highlights wasm: input pointer global")
    var stk = List[Slot](length=STACK_SLOTS, fill=Slot(0, 0))
    return Wasm(mem^, globals^, mod^, stk^)


def wasm_highlight(mut m: Wasm) raises:
    """Refuels and runs the export `highlight`, as the translated module's entry point does."""
    m.fuel = fuel_budget(len(m.mem))
    var f = _export(m.mod, "highlight", 0)
    m.sp = 0
    m.depth = 0
    call_func(m, f)
    m.sp = 0


def wasm_input_ptr(m: Wasm) raises -> Int32:
    return Int32(m.globals[INPUT_GLOBAL])
