# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-gpu/src/wgsl_hooks_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# The Rust tests wire the table to the real `rune-wgsl` compiler (ported in step 103, not yet
# available). Here the same flow runs against fake hooks that follow the same contract: the
# idempotent install (first registration wins), parse then emit through the table, the
# "no single Vertex entry point" rejection for a missing stage, rejection of a foreign parsed
# representation, and the SPIR-V magic of an emitted word stream. The assertions about real
# compiler output (workgroup [4, 1, 1], HLSL text, custom-WGSL overrides compiled by rune-wgsl) and
# the Windows-only DX12/WARP tests are NOT ported and are left for step 103.
from std.testing import assert_equal, assert_true, assert_false, TestSuite

from rune_gpu.gpu_wgsl_hooks import *

comptime SPIRV_MAGIC: UInt32 = 0x07230203
comptime DOUBLE_COMPUTE_SHADER = "@compute @workgroup_size(4) fn main() {}"


def parse_msl_hook(label: String, source: String) -> ParseResult:
    if "@" not in source:
        return ParseResult(label + ": expected a shader")
    return ParseResult(ParsedWgsl("ValidatedModule", 7))


def emit_msl_hook(parsed: ParsedWgsl, req: MslEmitRequest) -> MslResult:
    if parsed.kind != "ValidatedModule":
        return MslResult("unexpected Metal shader IR representation")
    if req.stage != HookShaderStage.Compute:
        return MslResult(String("no single ") + req.stage.debug() + " entry point")
    var out = MslEmitResponse()
    out.source = "kernel void main0() {}"
    out.function = req.entry_point.or_else(String("main"))
    out.workgroup = SIMD[DType.uint32, 4](4, 1, 1, 0)
    return MslResult(out^)


def emit_hlsl_hook(req: HlslEmitRequest) -> HlslResult:
    return HlslResult(HlslEmitResponse(String("// hlsl for ") + req.entry_point.or_else(String("?"))))


def emit_spv_hook(req: SpvEmitRequest) -> SpvResult:
    var words = List[UInt32]()
    words.append(SPIRV_MAGIC)
    words.append(0x00010300)
    return SpvResult(SpvEmitResponse(words^))


def parse_spv_hook(label: String, source: String, shader_f16: Bool) -> ParseResult:
    return ParseResult(ParsedWgsl("ValidatedModule", 8))


def emit_spv_stage_hook(parsed: ParsedWgsl, req: SpvStageEmitRequest) -> SpvStageResult:
    var words = List[UInt32]()
    words.append(SPIRV_MAGIC)
    return SpvStageResult(SpvStageEmitResponse(words^, req.entry_point.or_else(String("main"))))


def make_table() -> WgslHookTable:
    return WgslHookTable(
        parse_msl_hook, emit_msl_hook, emit_hlsl_hook, emit_spv_hook, parse_spv_hook, emit_spv_stage_hook
    )


def test_runtime_hooks_register_idempotently() raises:
    var hooks = WgslHooks()
    assert_false(Bool(hooks.get()))
    assert_true(hooks.install_wgsl_hooks(make_table()))
    var table = hooks.get().value()
    assert_false(hooks.install_wgsl_hooks(table))  # first hook install must win
    assert_true(Bool(hooks.wgsl_hooks()))

    var parsed = table.parse_msl("double", DOUBLE_COMPUTE_SHADER)
    assert_true(parsed.ok)
    var msl_req = MslEmitRequest(HookShaderStage.Compute)
    var msl = table.emit_msl(parsed.value, msl_req)
    assert_true(msl.ok)
    assert_true(msl.value.source.byte_length() != 0 and msl.value.function.byte_length() != 0)
    assert_true(msl.value.workgroup == SIMD[DType.uint32, 4](4, 1, 1, 0))
    var wrong_stage = table.emit_msl(parsed.value, MslEmitRequest(HookShaderStage.Vertex))
    assert_false(wrong_stage.ok)
    assert_true("no single Vertex entry point" in wrong_stage.err)
    assert_false(table.emit_msl(ParsedWgsl("u8", 0), msl_req).ok)
    assert_false(table.parse_msl("bad", "no shader here").ok)

    var hlsl_req = HlslEmitRequest(DOUBLE_COMPUTE_SHADER)
    hlsl_req.entry_point = Optional[String]("main")
    var hlsl = table.emit_hlsl(hlsl_req)
    assert_true(hlsl.ok and hlsl.value.source.byte_length() != 0)

    var hook_spv = table.emit_spv(SpvEmitRequest(DOUBLE_COMPUTE_SHADER))
    assert_true(hook_spv.ok)
    assert_equal(hook_spv.value.words[0], SPIRV_MAGIC)


def test_spv_stage_and_parse_hooks_dispatch_through_the_table() raises:
    var hooks = WgslHooks()
    _ = hooks.install_wgsl_hooks(make_table())
    var table = hooks.get().value()
    var parsed = table.parse_spv("x", DOUBLE_COMPUTE_SHADER, False)
    assert_true(parsed.ok)
    var req = SpvStageEmitRequest(HookShaderStage.Fragment)
    req.entry_point = Optional[String]("fs")
    var out = table.emit_spv_stage(parsed.value, req)
    assert_true(out.ok)
    assert_equal(out.value.entry_point, "fs")
    assert_equal(out.value.words[0], SPIRV_MAGIC)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
