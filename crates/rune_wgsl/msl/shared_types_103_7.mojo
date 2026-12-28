# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-wgsl/src/msl/helper_scope.rs (Indent), crates/rune-wgsl/src/msl/ext_sizes.rs (RtaAlias), crates/rune-wgsl/src/msl/stage_in.rs (IoStructRoles, RetWrap, StageInPlan)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared MSL types from part 103.7, the self-contained subset.

Not ported yet: FnScope, PrivateGlobal, ResolvedGlobals, MslHelperNames.allocate, ScopeLog, DeclIndexes,
MslHelperNames fields that depend on check::Type, and the ptr_ident / bindings / helper_scope functions.
They need check::Type, ValidatedModule, GlobalSlot and MslWriter (parts 103.2 and 103.9)."""

from std.collections import Dict, Set
from rune_wgsl.lib import WgslStage


comptime RtaAlias = Tuple[Int, UInt32, String]
"""Tracked storage runtime-sized array pointer alias: (binding_idx, byte_offset, msl_elem_ty)."""


struct Indent(Copyable, ImplicitlyCopyable, Writable):
    """MSL indentation: four spaces per level (upstream helper_scope.rs `Indent`)."""

    var level: Int

    def __init__(out self, level: Int):
        self.level = level

    def write_to[W: Writer](self, mut writer: W):
        writer.write(self.render())

    def render(self) -> String:
        if self.level <= 0:
            return String("")
        return " " * (self.level * 4)


struct IoStructRoles(Copyable, Movable):
    """Entry-point I/O struct classifications and reachable helper function names for one module."""

    var io_structs: Dict[String, WgslStage]
    var vs_out_structs: Set[String]
    var frag_out_structs: Set[String]
    var conflicting_io_structs: Set[String]
    var helper_names: Set[String]

    def __init__(out self):
        self.io_structs = Dict[String, WgslStage]()
        self.vs_out_structs = Set[String]()
        self.frag_out_structs = Set[String]()
        self.conflicting_io_structs = Set[String]()
        self.helper_names = Set[String]()


struct RetWrapStruct(Copyable, Movable):
    """Payload of RetWrap.Struct: a conflicting I/O struct packed field-by-field."""

    var wrap_name: String
    var src_name: String
    var fields: List[String]

    def __init__(out self, wrap_name: String, src_name: String, var fields: List[String]):
        self.wrap_name = wrap_name
        self.src_name = src_name
        self.fields = fields^


union RetWrap(Copyable):
    """Synthesized wrapper struct for an entry-point return value."""

    case Bare(String)
    case Struct(RetWrapStruct)

    def msl_type(self) -> String:
        match self:
            case RetWrap.Bare(name):
                return name
            case RetWrap.Struct(s):
                return s.wrap_name


struct StageInPlan(Copyable, Movable):
    """Synthesized [[stage_in]] plan for an entry point with bare @location params, multiple struct params,
    or a struct param containing a parameter-only @builtin."""

    var struct_name: String
    var param_name: String
    var fields: List[Tuple[String, String, String]]
    var extra_params: List[String]
    var unpacks: List[String]

    def __init__(
        out self,
        struct_name: String,
        param_name: String,
        var fields: List[Tuple[String, String, String]],
        var extra_params: List[String],
        var unpacks: List[String],
    ):
        self.struct_name = struct_name
        self.param_name = param_name
        self.fields = fields^
        self.extra_params = extra_params^
        self.unpacks = unpacks^
