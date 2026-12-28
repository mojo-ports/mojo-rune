# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-wgsl/src/msl/helper_scope.rs, crates/rune-wgsl/src/msl/stage_in.rs (shared-type tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_equal, assert_true, TestSuite
from rune_wgsl.msl.shared_types_103_7 import Indent, IoStructRoles, RetWrap, RetWrapStruct, StageInPlan
from rune_wgsl.lib import WgslStage


def test_indent_levels() raises:
    assert_equal(Indent(0).render(), "")
    assert_equal(Indent(1).render(), "    ")
    assert_equal(Indent(3).render(), "            ")


def test_io_struct_roles_empty() raises:
    var roles = IoStructRoles()
    assert_equal(len(roles.io_structs), 0)
    assert_equal(len(roles.vs_out_structs), 0)
    assert_equal(len(roles.frag_out_structs), 0)
    assert_equal(len(roles.conflicting_io_structs), 0)
    assert_equal(len(roles.helper_names), 0)
    roles.io_structs["VsOut"] = WgslStage.Vertex
    assert_true(roles.io_structs["VsOut"] == WgslStage.Vertex)


def test_ret_wrap_msl_type() raises:
    var bare = RetWrap.Bare("_mslPosOut")
    assert_equal(bare.msl_type(), "_mslPosOut")
    var packed = RetWrap.Struct(RetWrapStruct("_mslRetWrap", "FsOut", List[String]()))
    assert_equal(packed.msl_type(), "_mslRetWrap")


def test_stage_in_plan_fields() raises:
    var fields = List[Tuple[String, String, String]]()
    fields.append(("pos", "float4", "[[attribute(0)]]"))
    var plan = StageInPlan("_mslStageIn", "in", fields^, List[String](), List[String]())
    assert_equal(plan.struct_name, "_mslStageIn")
    assert_equal(plan.param_name, "in")
    assert_equal(len(plan.fields), 1)
    assert_equal(plan.fields[0][0], "pos")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
