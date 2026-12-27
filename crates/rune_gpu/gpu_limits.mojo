# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-gpu/src/types/limits.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""GPU resource limits (generated from the Rust source, see the header of gpu_types.mojo).

Deviation: Rust's `with_limits!` macro visits every field with a "better" direction; here the same
list is the `LIMIT_COUNT` indexed accessors `get(i)` / `set_at(i, v)` and `limit_name(i)` /
`limit_wants_larger(i)`. `check_limits_with_fail_fn` returns the failures as a list instead of
calling a closure.
"""


@fieldwise_init
struct LimitFailure(Copyable, ImplicitlyCopyable):
    var name: String
    var requested: UInt64
    var allowed: UInt64


comptime LIMIT_COUNT = 34


def limit_name(i: Int) -> String:
    if i == 0:
        return "max_texture_dimension_1d"
    elif i == 1:
        return "max_texture_dimension_2d"
    elif i == 2:
        return "max_texture_dimension_3d"
    elif i == 3:
        return "max_texture_array_layers"
    elif i == 4:
        return "max_bind_groups"
    elif i == 5:
        return "max_bind_groups_plus_vertex_buffers"
    elif i == 6:
        return "max_bindings_per_bind_group"
    elif i == 7:
        return "max_dynamic_uniform_buffers_per_pipeline_layout"
    elif i == 8:
        return "max_dynamic_storage_buffers_per_pipeline_layout"
    elif i == 9:
        return "max_sampled_textures_per_shader_stage"
    elif i == 10:
        return "max_samplers_per_shader_stage"
    elif i == 11:
        return "max_storage_buffers_per_shader_stage"
    elif i == 12:
        return "max_storage_textures_per_shader_stage"
    elif i == 13:
        return "max_uniform_buffers_per_shader_stage"
    elif i == 14:
        return "max_uniform_buffer_binding_size"
    elif i == 15:
        return "max_storage_buffer_binding_size"
    elif i == 16:
        return "max_vertex_buffers"
    elif i == 17:
        return "max_buffer_size"
    elif i == 18:
        return "max_vertex_attributes"
    elif i == 19:
        return "max_vertex_buffer_array_stride"
    elif i == 20:
        return "max_inter_stage_shader_variables"
    elif i == 21:
        return "min_uniform_buffer_offset_alignment"
    elif i == 22:
        return "min_storage_buffer_offset_alignment"
    elif i == 23:
        return "max_color_attachments"
    elif i == 24:
        return "max_color_attachment_bytes_per_sample"
    elif i == 25:
        return "max_compute_workgroup_storage_size"
    elif i == 26:
        return "max_compute_invocations_per_workgroup"
    elif i == 27:
        return "max_compute_workgroup_size_x"
    elif i == 28:
        return "max_compute_workgroup_size_y"
    elif i == 29:
        return "max_compute_workgroup_size_z"
    elif i == 30:
        return "max_compute_workgroups_per_dimension"
    elif i == 31:
        return "max_immediate_size"
    elif i == 32:
        return "max_non_sampler_bindings"
    elif i == 33:
        return "max_multiview_view_count"
    return ""


def limit_wants_larger(i: Int) -> Bool:
    """`Ordering::Less` rows (a larger device value is better)."""
    if i == 21:
        return False
    if i == 22:
        return False
    return True


@fieldwise_init
struct Limits(Copyable, Equatable):
    var max_texture_dimension_1d: UInt32
    var max_texture_dimension_2d: UInt32
    var max_texture_dimension_3d: UInt32
    var max_texture_array_layers: UInt32
    var max_bind_groups: UInt32
    var max_bind_groups_plus_vertex_buffers: UInt32
    var max_bindings_per_bind_group: UInt32
    var max_dynamic_uniform_buffers_per_pipeline_layout: UInt32
    var max_dynamic_storage_buffers_per_pipeline_layout: UInt32
    var max_sampled_textures_per_shader_stage: UInt32
    var max_samplers_per_shader_stage: UInt32
    var max_storage_buffers_per_shader_stage: UInt32
    var max_storage_textures_per_shader_stage: UInt32
    var max_uniform_buffers_per_shader_stage: UInt32
    var max_uniform_buffer_binding_size: UInt64
    var max_storage_buffer_binding_size: UInt64
    var max_vertex_buffers: UInt32
    var max_buffer_size: UInt64
    var max_vertex_attributes: UInt32
    var max_vertex_buffer_array_stride: UInt32
    var max_inter_stage_shader_variables: UInt32
    var min_uniform_buffer_offset_alignment: UInt32
    var min_storage_buffer_offset_alignment: UInt32
    var max_color_attachments: UInt32
    var max_color_attachment_bytes_per_sample: UInt32
    var max_compute_workgroup_storage_size: UInt32
    var max_compute_invocations_per_workgroup: UInt32
    var max_compute_workgroup_size_x: UInt32
    var max_compute_workgroup_size_y: UInt32
    var max_compute_workgroup_size_z: UInt32
    var max_compute_workgroups_per_dimension: UInt32
    var max_immediate_size: UInt32
    var max_non_sampler_bindings: UInt32
    var max_multiview_view_count: UInt32

    def __eq__(self, o: Limits) -> Bool:
        for i in range(LIMIT_COUNT):
            if self.get(i) != o.get(i):
                return False
        return True

    def __ne__(self, o: Limits) -> Bool:
        return not (self == o)

    def get(self, i: Int) -> UInt64:
        if i == 0:
            return UInt64(self.max_texture_dimension_1d)
        elif i == 1:
            return UInt64(self.max_texture_dimension_2d)
        elif i == 2:
            return UInt64(self.max_texture_dimension_3d)
        elif i == 3:
            return UInt64(self.max_texture_array_layers)
        elif i == 4:
            return UInt64(self.max_bind_groups)
        elif i == 5:
            return UInt64(self.max_bind_groups_plus_vertex_buffers)
        elif i == 6:
            return UInt64(self.max_bindings_per_bind_group)
        elif i == 7:
            return UInt64(self.max_dynamic_uniform_buffers_per_pipeline_layout)
        elif i == 8:
            return UInt64(self.max_dynamic_storage_buffers_per_pipeline_layout)
        elif i == 9:
            return UInt64(self.max_sampled_textures_per_shader_stage)
        elif i == 10:
            return UInt64(self.max_samplers_per_shader_stage)
        elif i == 11:
            return UInt64(self.max_storage_buffers_per_shader_stage)
        elif i == 12:
            return UInt64(self.max_storage_textures_per_shader_stage)
        elif i == 13:
            return UInt64(self.max_uniform_buffers_per_shader_stage)
        elif i == 14:
            return UInt64(self.max_uniform_buffer_binding_size)
        elif i == 15:
            return UInt64(self.max_storage_buffer_binding_size)
        elif i == 16:
            return UInt64(self.max_vertex_buffers)
        elif i == 17:
            return UInt64(self.max_buffer_size)
        elif i == 18:
            return UInt64(self.max_vertex_attributes)
        elif i == 19:
            return UInt64(self.max_vertex_buffer_array_stride)
        elif i == 20:
            return UInt64(self.max_inter_stage_shader_variables)
        elif i == 21:
            return UInt64(self.min_uniform_buffer_offset_alignment)
        elif i == 22:
            return UInt64(self.min_storage_buffer_offset_alignment)
        elif i == 23:
            return UInt64(self.max_color_attachments)
        elif i == 24:
            return UInt64(self.max_color_attachment_bytes_per_sample)
        elif i == 25:
            return UInt64(self.max_compute_workgroup_storage_size)
        elif i == 26:
            return UInt64(self.max_compute_invocations_per_workgroup)
        elif i == 27:
            return UInt64(self.max_compute_workgroup_size_x)
        elif i == 28:
            return UInt64(self.max_compute_workgroup_size_y)
        elif i == 29:
            return UInt64(self.max_compute_workgroup_size_z)
        elif i == 30:
            return UInt64(self.max_compute_workgroups_per_dimension)
        elif i == 31:
            return UInt64(self.max_immediate_size)
        elif i == 32:
            return UInt64(self.max_non_sampler_bindings)
        elif i == 33:
            return UInt64(self.max_multiview_view_count)
        return 0

    def set_at(mut self, i: Int, v: UInt64):
        if i == 0:
            self.max_texture_dimension_1d = UInt32(v)
        elif i == 1:
            self.max_texture_dimension_2d = UInt32(v)
        elif i == 2:
            self.max_texture_dimension_3d = UInt32(v)
        elif i == 3:
            self.max_texture_array_layers = UInt32(v)
        elif i == 4:
            self.max_bind_groups = UInt32(v)
        elif i == 5:
            self.max_bind_groups_plus_vertex_buffers = UInt32(v)
        elif i == 6:
            self.max_bindings_per_bind_group = UInt32(v)
        elif i == 7:
            self.max_dynamic_uniform_buffers_per_pipeline_layout = UInt32(v)
        elif i == 8:
            self.max_dynamic_storage_buffers_per_pipeline_layout = UInt32(v)
        elif i == 9:
            self.max_sampled_textures_per_shader_stage = UInt32(v)
        elif i == 10:
            self.max_samplers_per_shader_stage = UInt32(v)
        elif i == 11:
            self.max_storage_buffers_per_shader_stage = UInt32(v)
        elif i == 12:
            self.max_storage_textures_per_shader_stage = UInt32(v)
        elif i == 13:
            self.max_uniform_buffers_per_shader_stage = UInt32(v)
        elif i == 14:
            self.max_uniform_buffer_binding_size = UInt64(v)
        elif i == 15:
            self.max_storage_buffer_binding_size = UInt64(v)
        elif i == 16:
            self.max_vertex_buffers = UInt32(v)
        elif i == 17:
            self.max_buffer_size = UInt64(v)
        elif i == 18:
            self.max_vertex_attributes = UInt32(v)
        elif i == 19:
            self.max_vertex_buffer_array_stride = UInt32(v)
        elif i == 20:
            self.max_inter_stage_shader_variables = UInt32(v)
        elif i == 21:
            self.min_uniform_buffer_offset_alignment = UInt32(v)
        elif i == 22:
            self.min_storage_buffer_offset_alignment = UInt32(v)
        elif i == 23:
            self.max_color_attachments = UInt32(v)
        elif i == 24:
            self.max_color_attachment_bytes_per_sample = UInt32(v)
        elif i == 25:
            self.max_compute_workgroup_storage_size = UInt32(v)
        elif i == 26:
            self.max_compute_invocations_per_workgroup = UInt32(v)
        elif i == 27:
            self.max_compute_workgroup_size_x = UInt32(v)
        elif i == 28:
            self.max_compute_workgroup_size_y = UInt32(v)
        elif i == 29:
            self.max_compute_workgroup_size_z = UInt32(v)
        elif i == 30:
            self.max_compute_workgroups_per_dimension = UInt32(v)
        elif i == 31:
            self.max_immediate_size = UInt32(v)
        elif i == 32:
            self.max_non_sampler_bindings = UInt32(v)
        elif i == 33:
            self.max_multiview_view_count = UInt32(v)

    def clone(self) -> Limits:
        return self.copy()

    def __init__(out self):
        self = Self.defaults()

    @staticmethod
    def defaults() -> Limits:
        return Limits(
            8192,
            8192,
            2048,
            256,
            4,
            24,
            1000,
            8,
            4,
            16,
            16,
            8,
            4,
            12,
            65536,
            134217728,
            8,
            268435456,
            16,
            2048,
            16,
            256,
            256,
            8,
            32,
            16384,
            256,
            256,
            256,
            64,
            65535,
            0,
            1000000,
            0,
        )

    @staticmethod
    def downlevel_defaults() -> Limits:
        return Limits(
            2048,
            2048,
            256,
            256,
            4,
            24,
            1000,
            8,
            4,
            16,
            16,
            4,
            4,
            12,
            16384,
            134217728,
            8,
            268435456,
            16,
            2048,
            15,
            256,
            256,
            4,
            32,
            16352,
            256,
            256,
            256,
            64,
            65535,
            0,
            1000000,
            0,
        )

    @staticmethod
    def unlimited() -> Limits:
        return Limits(
            UInt32.max,
            UInt32.max,
            UInt32.max,
            UInt32.max,
            UInt32.max,
            UInt32.max,
            UInt32.max,
            UInt32.max,
            UInt32.max,
            UInt32.max,
            UInt32.max,
            UInt32.max,
            UInt32.max,
            UInt32.max,
            UInt64.max,
            UInt64.max,
            UInt32.max,
            UInt64.max,
            UInt32.max,
            UInt32.max,
            UInt32.max,
            1,
            1,
            UInt32.max,
            UInt32.max,
            UInt32.max,
            UInt32.max,
            UInt32.max,
            UInt32.max,
            UInt32.max,
            UInt32.max,
            UInt32.max,
            UInt32.max,
            UInt32.max,
        )

    @staticmethod
    def downlevel_webgl2_defaults() -> Limits:
        var l = Limits.downlevel_defaults()
        l.max_uniform_buffers_per_shader_stage = 11
        l.max_storage_buffers_per_shader_stage = 0
        l.max_storage_textures_per_shader_stage = 0
        l.max_dynamic_storage_buffers_per_pipeline_layout = 0
        l.max_storage_buffer_binding_size = 0
        l.max_compute_workgroup_storage_size = 0
        l.max_compute_invocations_per_workgroup = 0
        l.max_compute_workgroup_size_x = 0
        l.max_compute_workgroup_size_y = 0
        l.max_compute_workgroup_size_z = 0
        l.max_compute_workgroups_per_dimension = 0
        l.max_color_attachments = 4
        return l^

    def using_resolution(self, other: Limits) -> Limits:
        var l = self.copy()
        l.max_texture_dimension_1d = other.max_texture_dimension_1d
        l.max_texture_dimension_2d = other.max_texture_dimension_2d
        l.max_texture_dimension_3d = other.max_texture_dimension_3d
        return l^

    def using_alignment(self, other: Limits) -> Limits:
        var l = self.copy()
        l.min_uniform_buffer_offset_alignment = other.min_uniform_buffer_offset_alignment
        l.min_storage_buffer_offset_alignment = other.min_storage_buffer_offset_alignment
        return l^

    def check_limits(self, allowed: Limits) -> Bool:
        return len(self.check_limits_with_fail_fn(allowed, True)) == 0

    def check_limits_with_fail_fn(self, allowed: Limits, fatal: Bool) -> List[LimitFailure]:
        var fails = List[LimitFailure]()
        for i in range(LIMIT_COUNT):
            var a = allowed.get(i)
            var s = self.get(i)
            var worse: Bool
            if limit_wants_larger(i):
                worse = a < s
            else:
                worse = a > s
            if worse:
                fails.append(LimitFailure(limit_name(i), s, a))
                if fatal:
                    return fails^
        return fails^

    def or_better_values_from(self, other: Limits) -> Limits:
        var l = self.copy()
        for i in range(LIMIT_COUNT):
            if limit_wants_larger(i):
                l.set_at(i, max(l.get(i), other.get(i)))
            else:
                l.set_at(i, min(l.get(i), other.get(i)))
        return l^

    def or_worse_values_from(self, other: Limits) -> Limits:
        var l = self.copy()
        for i in range(LIMIT_COUNT):
            if limit_wants_larger(i):
                l.set_at(i, min(l.get(i), other.get(i)))
            else:
                l.set_at(i, max(l.get(i), other.get(i)))
        return l^

    def zero_native_only(self) -> Limits:
        var l = self.copy()
        l.max_immediate_size = 0
        l.max_non_sampler_bindings = 0
        l.max_multiview_view_count = 0
        return l^

