# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/hint/exec.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""TrueType bytecode dispatch loop: `run`, `dispatch`, stack and call opcodes, `do_call`,
`skip_next_op`, `GETVARIATION`, `GETDATA`.

Deviations:
- Rust `impl Vm { fn run(&mut self, .., fpgm, prep, glyph, ..) }` becomes `run(mut vm, ..)`. The
  three bytecode slices are copied into `vm.programs` (Mojo has no borrowed slices).
- Rust `dispatch` is a `match`; here it is an `if`/`elif` chain in the same opcode order.
- Rust `programs: &[&[u8]; 3]` argument is dropped; the programs live in `vm.programs`.
- Rust `do_call` charges the instruction steps before reporting a missing definition (kept).
  An `IDEF` miss reports `UnhandledOpcode(key as u8)` as Rust does.
- `u8` / `u16` arithmetic on the opcode is done in Int.
"""
from rune_font.hint.error import *
from rune_font.hint.math import *
from rune_font.hint.state import *
from rune_font.hint.zone import *
from rune_font.hint.mode import *
from rune_font.hint.misc import *
from rune_font.hint.ops_math import *
from rune_font.hint.ops_point import *
from rune_font.hint.delta import *


def vm_run(
    mut vm: Vm,
    kind: Int,
    var fpgm: List[UInt8],
    var prep: List[UInt8],
    var glyph: List[UInt8],
    is_composite: Bool,
) raises HintError:
    """`Vm::run`: resets the program state and executes `kind` until its end."""
    vm.reset_program(kind, is_composite)
    vm.programs[PROG_FONT] = fpgm^
    vm.programs[PROG_PREP] = prep^
    vm.programs[PROG_GLYPH] = glyph^
    while True:
        var cur = vm.current_program
        var code_len = len(vm.programs[cur])
        if vm.pc >= code_len:
            if vm.call_depth > 0:
                raise HintError(HE_UNEXPECTED_EOF, 0)
            break
        vm.charge_instruction()
        var op_pc = vm.pc
        var op = vm.programs[cur][op_pc]
        vm.pc = op_pc + 1
        dispatch(vm, op, op_pc)


def dispatch(mut vm: Vm, op: UInt8, op_pc: Int) raises HintError:
    var o = Int(op)
    if o <= 0x05:
        op_svtca(vm, op)
    elif o >= 0x06 and o <= 0x09:
        op_svtl(vm, op)
    elif o == 0x0A:
        op_spvfs(vm)
    elif o == 0x0B:
        op_sfvfs(vm)
    elif o == 0x0C:
        op_gpv(vm)
    elif o == 0x0D:
        op_gfv(vm)
    elif o == 0x0E:
        op_sfvtpv(vm)
    elif o == 0x0F:
        op_isect(vm)
    elif o == 0x10:
        op_srp0(vm)
    elif o == 0x11:
        op_srp1(vm)
    elif o == 0x12:
        op_srp2(vm)
    elif o == 0x13:
        op_szp0(vm)
    elif o == 0x14:
        op_szp1(vm)
    elif o == 0x15:
        op_szp2(vm)
    elif o == 0x16:
        op_szps(vm)
    elif o == 0x17:
        op_sloop(vm)
    elif o == 0x18:
        op_rtg(vm)
    elif o == 0x19:
        op_rthg(vm)
    elif o == 0x1A:
        op_smd(vm)
    elif o == 0x1B:
        op_else(vm)
    elif o == 0x1C:
        do_jump(vm, True, op_pc)
    elif o == 0x1D:
        op_scvtci(vm)
    elif o == 0x1E:
        op_sswci(vm)
    elif o == 0x1F:
        op_ssw(vm)
    elif o == 0x20:
        op_dup(vm)
    elif o == 0x21:
        _ = vm.pop()
    elif o == 0x22:
        vm.sp = 0
    elif o == 0x23:
        op_swap(vm)
    elif o == 0x24:
        vm.push(Int32(vm.sp))
    elif o == 0x25:
        op_cindex(vm)
    elif o == 0x26:
        op_mindex(vm)
    elif o == 0x27:
        op_alignpts(vm)
    elif o == 0x29:
        op_utp(vm)
    elif o == 0x2A:
        op_loopcall(vm)
    elif o == 0x2B:
        op_call(vm)
    elif o == 0x2C:
        op_def(vm, False)
    elif o == 0x2D:
        op_endf(vm)
    elif o >= 0x2E and o <= 0x2F:
        op_mdap(vm, op)
    elif o >= 0x30 and o <= 0x31:
        op_iup(vm, op)
    elif o >= 0x32 and o <= 0x33:
        op_shp(vm, op)
    elif o >= 0x34 and o <= 0x35:
        op_shc(vm, op)
    elif o >= 0x36 and o <= 0x37:
        op_shz(vm, op)
    elif o == 0x38:
        op_shpix(vm)
    elif o == 0x39:
        op_ip(vm)
    elif o >= 0x3A and o <= 0x3B:
        op_msirp(vm, op)
    elif o == 0x3C:
        op_alignrp(vm)
    elif o == 0x3D:
        op_rtdg(vm)
    elif o >= 0x3E and o <= 0x3F:
        op_miap(vm, op)
    elif o == 0x40:
        op_npushb(vm)
    elif o == 0x41:
        op_npushw(vm)
    elif o == 0x42:
        op_ws(vm)
    elif o == 0x43:
        op_rs(vm)
    elif o == 0x44:
        op_wcvtp(vm)
    elif o == 0x45:
        op_rcvt(vm)
    elif o >= 0x46 and o <= 0x47:
        op_gc(vm, op)
    elif o == 0x48:
        op_scfs(vm)
    elif o >= 0x49 and o <= 0x4A:
        op_md(vm, op)
    elif o == 0x4B:
        op_mppem(vm)
    elif o == 0x4C:
        op_mps(vm)
    elif o == 0x4D:
        vm.graphics.retained.auto_flip = True
    elif o == 0x4E:
        vm.graphics.retained.auto_flip = False
    elif o == 0x4F:
        _ = vm.pop()
    elif o == 0x50:
        op_lt(vm)
    elif o == 0x51:
        op_lteq(vm)
    elif o == 0x52:
        op_gt(vm)
    elif o == 0x53:
        op_gteq(vm)
    elif o == 0x54:
        op_eq(vm)
    elif o == 0x55:
        op_neq(vm)
    elif o == 0x56:
        op_odd(vm)
    elif o == 0x57:
        op_even(vm)
    elif o == 0x58:
        op_if(vm)
    elif o == 0x59:
        pass
    elif o == 0x5A:
        op_and(vm)
    elif o == 0x5B:
        op_or(vm)
    elif o == 0x5C:
        op_not(vm)
    elif o == 0x5D:
        op_deltap(vm, 0)
    elif o == 0x5E:
        op_sdb(vm)
    elif o == 0x5F:
        op_sds(vm)
    elif o == 0x60:
        op_add(vm)
    elif o == 0x61:
        op_sub(vm)
    elif o == 0x62:
        op_div(vm)
    elif o == 0x63:
        op_mul(vm)
    elif o == 0x64:
        op_abs(vm)
    elif o == 0x65:
        op_neg(vm)
    elif o == 0x66:
        op_floor(vm)
    elif o == 0x67:
        op_ceiling(vm)
    elif o >= 0x68 and o <= 0x6B:
        op_round(vm)
    elif o >= 0x6C and o <= 0x6F:
        pass
    elif o == 0x70:
        op_wcvtf(vm)
    elif o == 0x71:
        op_deltap(vm, 16)
    elif o == 0x72:
        op_deltap(vm, 32)
    elif o == 0x73:
        op_deltac(vm, 0)
    elif o == 0x74:
        op_deltac(vm, 16)
    elif o == 0x75:
        op_deltac(vm, 32)
    elif o == 0x76:
        op_sround(vm, False)
    elif o == 0x77:
        op_sround(vm, True)
    elif o == 0x78:
        var cond = vm.pop()
        do_jump(vm, cond != 0, op_pc)
    elif o == 0x79:
        var cond = vm.pop()
        do_jump(vm, cond == 0, op_pc)
    elif o == 0x7A:
        op_roff(vm)
    elif o == 0x7C:
        op_rutg(vm)
    elif o == 0x7D:
        op_rdtg(vm)
    elif o == 0x7E:
        op_sangw(vm)
    elif o == 0x7F:
        pass
    elif o == 0x80:
        op_flippt(vm)
    elif o == 0x81:
        op_fliprg(vm, True)
    elif o == 0x82:
        op_fliprg(vm, False)
    elif o == 0x85:
        op_scanctrl(vm)
    elif o >= 0x86 and o <= 0x87:
        op_sdpvtl(vm, op)
    elif o == 0x88:
        op_getinfo(vm)
    elif o == 0x89:
        op_def(vm, True)
    elif o == 0x8A:
        op_roll(vm)
    elif o == 0x8B:
        op_max(vm)
    elif o == 0x8C:
        op_min(vm)
    elif o == 0x8D:
        op_scantype(vm)
    elif o == 0x8E:
        op_instctrl(vm)
    elif o == 0x91:
        op_getvariation(vm)
    elif o == 0x92:
        op_getdata(vm)
    elif o >= 0xB0 and o <= 0xB7:
        push_inline_bytes(vm, o - 0xB0 + 1)
    elif o >= 0xB8 and o <= 0xBF:
        push_inline_words(vm, o - 0xB8 + 1)
    elif o >= 0xC0 and o <= 0xDF:
        op_mdrp(vm, op)
    elif o >= 0xE0:
        op_mirp(vm, op)
    else:
        do_call(vm, True, 1, Int32(o))


def op_npushb(mut vm: Vm) raises HintError:
    var code_len = len(vm.programs[vm.current_program])
    if vm.pc >= code_len:
        raise HintError(HE_UNEXPECTED_EOF, 0)
    var count = Int(vm.programs[vm.current_program][vm.pc])
    vm.pc += 1
    push_inline_bytes(vm, count)


def op_npushw(mut vm: Vm) raises HintError:
    var code_len = len(vm.programs[vm.current_program])
    if vm.pc >= code_len:
        raise HintError(HE_UNEXPECTED_EOF, 0)
    var count = Int(vm.programs[vm.current_program][vm.pc])
    vm.pc += 1
    push_inline_words(vm, count)


def push_inline_bytes(mut vm: Vm, count: Int) raises HintError:
    var cur = vm.current_program
    var end = vm.pc + count
    if end > len(vm.programs[cur]):
        raise HintError(HE_UNEXPECTED_EOF, 0)
    var sp_end = vm.sp + count
    if sp_end > len(vm.stack):
        raise HintError(HE_STACK_OVERFLOW, 0)
    for k in range(count):
        vm.stack[vm.sp + k] = Int32(vm.programs[cur][vm.pc + k])
    vm.sp = sp_end
    vm.pc = end


def push_inline_words(mut vm: Vm, count: Int) raises HintError:
    var cur = vm.current_program
    var end = vm.pc + count * 2
    if end > len(vm.programs[cur]):
        raise HintError(HE_UNEXPECTED_EOF, 0)
    var sp_end = vm.sp + count
    if sp_end > len(vm.stack):
        raise HintError(HE_STACK_OVERFLOW, 0)
    for k in range(count):
        var v = Int(vm.programs[cur][vm.pc + 2 * k]) * 256 + Int(vm.programs[cur][vm.pc + 2 * k + 1])
        if v >= 32768:
            v -= 65536
        vm.stack[vm.sp + k] = Int32(v)
    vm.sp = sp_end
    vm.pc = end


def op_dup(mut vm: Vm) raises HintError:
    var v: Int32 = 0
    if vm.sp > 0:
        v = vm.stack[vm.sp - 1]
    elif vm.graphics.pedantic:
        raise HintError(HE_STACK_UNDERFLOW, 0)
    vm.push(v)


def op_swap(mut vm: Vm) raises HintError:
    var a = vm.pop()
    var b = vm.pop()
    vm.push(a)
    vm.push(b)


def op_cindex(mut vm: Vm) raises HintError:
    if vm.sp == 0:
        raise HintError(HE_STACK_UNDERFLOW, 0)
    var top_ix = vm.sp - 1
    var raw = vm.stack[top_ix]
    if raw <= 0 or Int(raw) > top_ix:
        raise HintError(HE_STACK_UNDERFLOW, 0)
    var src = top_ix - Int(raw)
    vm.stack[top_ix] = vm.stack[src]


def op_mindex(mut vm: Vm) raises HintError:
    if vm.sp < 2:
        raise HintError(HE_STACK_UNDERFLOW, 0)
    var top_ix = vm.sp - 1
    var raw = vm.stack[top_ix]
    if raw <= 0 or Int(raw) > top_ix:
        raise HintError(HE_STACK_UNDERFLOW, 0)
    var src = top_ix - Int(raw)
    var value = vm.stack[src]
    for k in range(src + 1, top_ix):
        vm.stack[k - 1] = vm.stack[k]
    vm.stack[top_ix - 1] = value
    vm.sp -= 1


def op_roll(mut vm: Vm) raises HintError:
    var a = vm.pop()
    var b = vm.pop()
    var c = vm.pop()
    vm.push(b)
    vm.push(a)
    vm.push(c)


def op_if(mut vm: Vm) raises HintError:
    if vm.pop() != 0:
        return
    var depth = 1
    while depth > 0:
        var r = skip_next_op(vm)
        var op = r[1]
        if op == 0x58:
            depth += 1
        elif op == 0x1B and depth == 1:
            break
        elif op == 0x59:
            depth -= 1


def op_else(mut vm: Vm) raises HintError:
    var depth = 1
    while depth > 0:
        var r = skip_next_op(vm)
        var op = r[1]
        if op == 0x58:
            depth += 1
        elif op == 0x59:
            depth -= 1


def do_jump(mut vm: Vm, take: Bool, op_pc: Int) raises HintError:
    var offset = vm.pop()
    if not take:
        return
    var cur = vm.current_program
    var code_len = len(vm.programs[cur])
    var target = op_pc + Int(offset)
    if target < 0 or target > code_len:
        raise HintError(HE_INVALID_JUMP, 0)
    if offset <= 0:
        vm.backward_jumps += 1
        if vm.backward_jumps > vm.loop_limit:
            raise HintError(HE_INSTRUCTION_BUDGET, 0)
    vm.pc = target


def op_def(mut vm: Vm, is_idef: Bool) raises HintError:
    var key = vm.pop()
    if vm.initial_program == PROG_GLYPH:
        raise HintError(HE_DEFINITION_IN_GLYPH, 0)
    var slot: Int
    if is_idef:
        slot = def_allocate(vm.idefs, key, vm.idefs_mut)
    else:
        slot = def_allocate(vm.fdefs, key, vm.fdefs_mut)
    var start = vm.pc
    var end_pc = _find_endf(vm)
    var d = FuncDef(
        UInt32(start), UInt32(end_pc + 1), key, vm.current_program, True
    )
    if is_idef:
        def_set(vm.idefs, slot, d, vm.idefs_mut)
    else:
        def_set(vm.fdefs, slot, d, vm.fdefs_mut)


def _find_endf(mut vm: Vm) raises HintError -> Int:
    """Steps over a function body up to its ENDF; returns the ENDF position."""
    while True:
        var r = skip_next_op(vm)
        var op_pc = r[0]
        var op = r[1]
        if op == 0x2C or op == 0x89:
            raise HintError(HE_NESTED_DEFINITION, 0)
        if op == 0x2D:
            return op_pc


def op_call(mut vm: Vm) raises HintError:
    var key = vm.pop()
    do_call(vm, False, 1, key)


def op_loopcall(mut vm: Vm) raises HintError:
    var key = vm.pop()
    var count = vm.pop()
    if count <= 0:
        return
    vm.loop_calls += Int(count)
    if vm.loop_calls > vm.loop_limit:
        raise HintError(HE_INSTRUCTION_BUDGET, 0)
    do_call(vm, False, Int(count), key)


def do_call(mut vm: Vm, is_idef: Bool, count: Int, key: Int32) raises HintError:
    """`Vm::do_call`: pushes a call frame for the FDEF or IDEF `key`."""
    var found: Bool
    var d: FuncDef
    var steps: Int
    if is_idef:
        var r = def_lookup(vm.idefs, key)
        found = r[0]
        d = r[1]
        steps = r[2]
    else:
        var r = def_lookup(vm.fdefs, key)
        found = r[0]
        d = r[1]
        steps = r[2]
    vm.charge_items(steps)
    if not found:
        if is_idef:
            raise HintError(HE_UNHANDLED_OPCODE, Int(key) & 0xFF)
        raise HintError(HE_INVALID_DEFINITION, Int(key))
    var target_len = len(vm.programs[d.program])
    if Int(d.start) > target_len:
        raise HintError(HE_UNEXPECTED_EOF, 0)
    if vm.call_depth >= MAX_CALL_DEPTH:
        raise HintError(HE_CALL_STACK_OVERFLOW, 0)
    vm.call_stack[vm.call_depth] = CallFrame(
        vm.current_program, vm.pc, UInt32(count), d
    )
    vm.call_depth += 1
    vm.current_program = d.program
    vm.pc = Int(d.start)


def op_endf(mut vm: Vm) raises HintError:
    if vm.call_depth == 0:
        raise HintError(HE_CALL_STACK_UNDERFLOW, 0)
    var ix = vm.call_depth - 1
    var frame = vm.call_stack[ix]
    if frame.count > 1:
        frame.count -= 1
        vm.call_stack[ix] = frame
        vm.pc = Int(frame.def_.start)
    else:
        vm.call_depth -= 1
        vm.current_program = frame.caller
        vm.pc = frame.return_pc


def skip_next_op(mut vm: Vm) raises HintError -> Tuple[Int, UInt8]:
    """`skip_next_op`: steps over one instruction (and its inline data) without executing it."""
    vm.charge_instruction()
    var cur = vm.current_program
    var code_len = len(vm.programs[cur])
    var op_pc = vm.pc
    if op_pc >= code_len:
        raise HintError(HE_UNEXPECTED_EOF, 0)
    var op = vm.programs[cur][op_pc]
    var next = op_pc + 1
    var o = Int(op)
    if o == 0x40:
        if next >= code_len:
            raise HintError(HE_UNEXPECTED_EOF, 0)
        var n = Int(vm.programs[cur][next])
        next = next + 1 + n
    elif o == 0x41:
        if next >= code_len:
            raise HintError(HE_UNEXPECTED_EOF, 0)
        var n = Int(vm.programs[cur][next])
        next = next + n * 2 + 1
    elif o >= 0xB0 and o <= 0xB7:
        next = next + (o - 0xB0) + 1
    elif o >= 0xB8 and o <= 0xBF:
        next = next + ((o - 0xB8) + 1) * 2
    if next > code_len:
        raise HintError(HE_UNEXPECTED_EOF, 0)
    vm.pc = next
    return (op_pc, op)


def op_getvariation(mut vm: Vm) raises HintError:
    if vm.axis_count == 0:
        do_call(vm, True, 1, 0x91)
        return
    var count = Int(vm.axis_count)
    for i in range(count):
        var coord: Int32 = 0
        if i < len(vm.coords):
            coord = Int32(vm.coords[i])
        vm.push(coord)


def op_getdata(mut vm: Vm) raises HintError:
    if vm.axis_count == 0:
        do_call(vm, True, 1, 0x92)
        return
    vm.push(17)
