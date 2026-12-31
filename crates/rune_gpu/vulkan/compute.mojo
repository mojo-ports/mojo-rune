"""Vulkan compute dispatch for the port: a fixed SPIR-V module, one dispatch, read-back.

Step V4 of the staged Vulkan/WARP plan (plan-next/UNBLOCK-THREADS-GPU.md, section 6).
Scope: instance, physical device and a compute-capable queue family (as V1 to V3), a
logical device, two host-visible storage buffers, a descriptor set with two STORAGE_BUFFER
bindings, a compute pipeline for the module built by `_module_words`, one dispatch of one
workgroup of 256 invocations, a buffer barrier to host reads, and a read-back check:
out[i] == in[i] + 7 for every i.

The SPIR-V module is assembled by hand as SPIR-V 1.0 words (no offline compiler is in this
tree). It uses the Uniform storage class with BufferBlock, the SPIR-V 1.0 form of a storage
buffer. It is not an upstream builtin_spv archive entry: upstream archives hold graphics
shaders, so a fixed compute module is used for this check.

Entry points come from the library handle V1 opened (`dlsym` on POSIX, `GetProcAddress` on
Windows). Windows branch: untested on Windows (no Vulkan driver in the guest VM).
No threads, no unwinding, no graphics pipeline.
"""

from rune_gpu.vulkan.clear import _Tracker, _teardown, _memory_type
from rune_gpu.vulkan.loader import (
    VulkanLoader,
    VK_SUCCESS,
    _as_fn,
    _peek_i32,
    _peek_int,
    _poke_i32,
    _poke_i64,
    _resolve,
    _zeroed,
)

comptime VK_QUEUE_COMPUTE_BIT = 2
comptime VK_STRUCTURE_TYPE_SUBMIT_INFO: Int32 = 4
comptime VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO: Int32 = 5
comptime VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO: Int32 = 2
comptime VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO: Int32 = 3
comptime VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO: Int32 = 12
comptime VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO: Int32 = 16
comptime VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO: Int32 = 18
comptime VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO: Int32 = 30
comptime VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO: Int32 = 29
comptime VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO: Int32 = 32
comptime VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO: Int32 = 33
comptime VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO: Int32 = 34
comptime VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET: Int32 = 35
comptime VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO: Int32 = 39
comptime VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO: Int32 = 40
comptime VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO: Int32 = 42
comptime VK_STRUCTURE_TYPE_MEMORY_BARRIER: Int32 = 46
comptime VK_DESCRIPTOR_TYPE_STORAGE_BUFFER: Int32 = 7
comptime VK_SHADER_STAGE_COMPUTE_BIT: Int32 = 0x20
comptime VK_PIPELINE_BIND_POINT_COMPUTE = 1
comptime VK_BUFFER_USAGE_STORAGE_BUFFER_BIT: Int32 = 0x20
comptime VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT = 0x800
comptime VK_PIPELINE_STAGE_HOST_BIT = 0x4000
comptime VK_ACCESS_SHADER_WRITE_BIT: Int32 = 0x40
comptime VK_ACCESS_HOST_READ_BIT: Int32 = 0x2000
comptime VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT = 2
comptime VK_MEMORY_PROPERTY_HOST_COHERENT_BIT = 4
comptime VK_EXTENSION_PROPERTIES_SIZE = 260  # extensionName[256] then specVersion
comptime PORTABILITY_SUBSET = "VK_KHR_portability_subset"

comptime ELEMENTS = 256  # one workgroup, local size 256
comptime ADDEND = 7


struct ComputeDispatch(Movable):
    """Result of step V4. `ok` is True only when every call returned VK_SUCCESS and every
    output element equals its input plus ADDEND."""

    var ok: Bool
    var message: String
    var device_count: Int
    var queue_family: Int
    var elements: Int
    var mismatches: Int

    def __init__(out self):
        self.ok = False
        self.message = "not run"
        self.device_count = 0
        self.queue_family = -1
        self.elements = 0
        self.mismatches = -1


struct _Buf(Movable):
    """A storage buffer and the memory bound to it."""

    var buffer: Int
    var memory: Int

    def __init__(out self):
        self.buffer = 0
        self.memory = 0


def _poke_u8(addr: Int, value: UInt8):
    Pointer[UInt8, MutUntrackedOrigin](unsafe_from_address=addr)[] = value


def _peek_u8(addr: Int) -> UInt8:
    return Pointer[UInt8, MutUntrackedOrigin](unsafe_from_address=addr)[]


def _poke_u32(addr: Int, value: UInt32):
    Pointer[UInt32, MutUntrackedOrigin](unsafe_from_address=addr)[] = value


def _peek_u32(addr: Int) -> UInt32:
    return Pointer[UInt32, MutUntrackedOrigin](unsafe_from_address=addr)[]


def _w(mut w: List[UInt32], v: Int):
    """Append one 32-bit word."""
    w.append(UInt32(v))


def _module_words() -> List[UInt32]:
    """SPIR-V 1.0 compute module: out[i] = in[i] + 7 with i = LocalInvocationIndex.

    Result ids: 1 void, 2 void(), 3 uint, 4 uint[], 5 struct { uint[] }, 6 pointer to
    Uniform struct, 7 pointer to Uniform uint, 8 pointer to Input uint, 9 in buffer,
    10 out buffer, 11 LocalInvocationIndex, 12 const 0, 13 const 7, 14 main, 15 label,
    16 to 20 temporaries. Bound is 21.
    """
    var w = List[UInt32]()
    # Header: magic, version 1.0, generator 0, bound 21, schema 0.
    _w(w, 0x07230203)
    _w(w, 0x00010000)
    _w(w, 0)
    _w(w, 21)
    _w(w, 0)
    _w(w, (2 << 16) | 17)  # OpCapability Shader
    _w(w, 1)
    _w(w, (3 << 16) | 14)  # OpMemoryModel Logical GLSL450
    _w(w, 0)
    _w(w, 1)
    _w(w, (6 << 16) | 15)  # OpEntryPoint GLCompute %14 "main" %11
    _w(w, 5)
    _w(w, 14)
    _w(w, 0x6E69616D)  # "main"
    _w(w, 0)
    _w(w, 11)
    _w(w, (6 << 16) | 16)  # OpExecutionMode %14 LocalSize 256 1 1
    _w(w, 14)
    _w(w, 17)
    _w(w, ELEMENTS)
    _w(w, 1)
    _w(w, 1)
    _w(w, (4 << 16) | 71)  # OpDecorate %4 ArrayStride 4
    _w(w, 4)
    _w(w, 6)
    _w(w, 4)
    _w(w, (5 << 16) | 72)  # OpMemberDecorate %5 0 Offset 0
    _w(w, 5)
    _w(w, 0)
    _w(w, 35)
    _w(w, 0)
    _w(w, (3 << 16) | 71)  # OpDecorate %5 BufferBlock
    _w(w, 5)
    _w(w, 3)
    _w(w, (4 << 16) | 71)  # OpDecorate %9 DescriptorSet 0
    _w(w, 9)
    _w(w, 34)
    _w(w, 0)
    _w(w, (4 << 16) | 71)  # OpDecorate %9 Binding 0
    _w(w, 9)
    _w(w, 33)
    _w(w, 0)
    _w(w, (4 << 16) | 71)  # OpDecorate %10 DescriptorSet 0
    _w(w, 10)
    _w(w, 34)
    _w(w, 0)
    _w(w, (4 << 16) | 71)  # OpDecorate %10 Binding 1
    _w(w, 10)
    _w(w, 33)
    _w(w, 1)
    _w(w, (4 << 16) | 71)  # OpDecorate %11 BuiltIn LocalInvocationIndex
    _w(w, 11)
    _w(w, 11)
    _w(w, 29)
    _w(w, (2 << 16) | 19)  # %1 = OpTypeVoid
    _w(w, 1)
    _w(w, (3 << 16) | 33)  # %2 = OpTypeFunction %1
    _w(w, 2)
    _w(w, 1)
    _w(w, (4 << 16) | 21)  # %3 = OpTypeInt 32 0
    _w(w, 3)
    _w(w, 32)
    _w(w, 0)
    _w(w, (3 << 16) | 29)  # %4 = OpTypeRuntimeArray %3
    _w(w, 4)
    _w(w, 3)
    _w(w, (3 << 16) | 30)  # %5 = OpTypeStruct %4
    _w(w, 5)
    _w(w, 4)
    _w(w, (4 << 16) | 32)  # %6 = OpTypePointer Uniform %5
    _w(w, 6)
    _w(w, 2)
    _w(w, 5)
    _w(w, (4 << 16) | 32)  # %7 = OpTypePointer Uniform %3
    _w(w, 7)
    _w(w, 2)
    _w(w, 3)
    _w(w, (4 << 16) | 32)  # %8 = OpTypePointer Input %3
    _w(w, 8)
    _w(w, 1)
    _w(w, 3)
    _w(w, (4 << 16) | 59)  # %9 = OpVariable %6 Uniform
    _w(w, 6)
    _w(w, 9)
    _w(w, 2)
    _w(w, (4 << 16) | 59)  # %10 = OpVariable %6 Uniform
    _w(w, 6)
    _w(w, 10)
    _w(w, 2)
    _w(w, (4 << 16) | 59)  # %11 = OpVariable %8 Input
    _w(w, 8)
    _w(w, 11)
    _w(w, 1)
    _w(w, (4 << 16) | 43)  # %12 = OpConstant %3 0
    _w(w, 3)
    _w(w, 12)
    _w(w, 0)
    _w(w, (4 << 16) | 43)  # %13 = OpConstant %3 7
    _w(w, 3)
    _w(w, 13)
    _w(w, ADDEND)
    _w(w, (5 << 16) | 54)  # %14 = OpFunction %1 None %2
    _w(w, 1)
    _w(w, 14)
    _w(w, 0)
    _w(w, 2)
    _w(w, (2 << 16) | 248)  # %15 = OpLabel
    _w(w, 15)
    _w(w, (4 << 16) | 61)  # %16 = OpLoad %3 %11
    _w(w, 3)
    _w(w, 16)
    _w(w, 11)
    _w(w, (6 << 16) | 65)  # %17 = OpAccessChain %7 %9 %12 %16
    _w(w, 7)
    _w(w, 17)
    _w(w, 9)
    _w(w, 12)
    _w(w, 16)
    _w(w, (4 << 16) | 61)  # %18 = OpLoad %3 %17
    _w(w, 3)
    _w(w, 18)
    _w(w, 17)
    _w(w, (5 << 16) | 128)  # %19 = OpIAdd %3 %18 %13
    _w(w, 3)
    _w(w, 19)
    _w(w, 18)
    _w(w, 13)
    _w(w, (6 << 16) | 65)  # %20 = OpAccessChain %7 %10 %12 %16
    _w(w, 7)
    _w(w, 20)
    _w(w, 10)
    _w(w, 12)
    _w(w, 16)
    _w(w, (3 << 16) | 62)  # OpStore %20 %19
    _w(w, 20)
    _w(w, 19)
    _w(w, (1 << 16) | 253)  # OpReturn
    _w(w, (1 << 16) | 56)  # OpFunctionEnd
    return w^


def _ok(mut r: ComputeDispatch, what: String, res: Int32) -> Bool:
    if res == VK_SUCCESS:
        return True
    r.message = what + " returned " + String(res)
    return False


def _missing_entry_point(loader: VulkanLoader) -> String:
    """Name of the first entry point that does not resolve, or "" when all do."""
    var names = List[String]()
    names.append("vkEnumeratePhysicalDevices")
    names.append("vkGetPhysicalDeviceQueueFamilyProperties")
    names.append("vkEnumerateDeviceExtensionProperties")
    names.append("vkGetPhysicalDeviceMemoryProperties")
    names.append("vkCreateDevice")
    names.append("vkGetDeviceQueue")
    names.append("vkDeviceWaitIdle")
    names.append("vkCreateShaderModule")
    names.append("vkCreateDescriptorSetLayout")
    names.append("vkCreatePipelineLayout")
    names.append("vkCreateDescriptorPool")
    names.append("vkAllocateDescriptorSets")
    names.append("vkUpdateDescriptorSets")
    names.append("vkCreateComputePipelines")
    names.append("vkCreateCommandPool")
    names.append("vkAllocateCommandBuffers")
    names.append("vkBeginCommandBuffer")
    names.append("vkEndCommandBuffer")
    names.append("vkCmdBindPipeline")
    names.append("vkCmdBindDescriptorSets")
    names.append("vkCmdDispatch")
    names.append("vkCmdPipelineBarrier")
    names.append("vkQueueSubmit")
    names.append("vkQueueWaitIdle")
    names.append("vkCreateBuffer")
    names.append("vkGetBufferMemoryRequirements")
    names.append("vkAllocateMemory")
    names.append("vkBindBufferMemory")
    names.append("vkMapMemory")
    names.append("vkUnmapMemory")
    names.append("vkDestroyDevice")
    names.append("vkDestroyInstance")
    names.append("vkDestroyShaderModule")
    names.append("vkDestroyDescriptorSetLayout")
    names.append("vkDestroyPipelineLayout")
    names.append("vkDestroyDescriptorPool")
    names.append("vkDestroyPipeline")
    names.append("vkDestroyCommandPool")
    names.append("vkDestroyBuffer")
    names.append("vkFreeMemory")
    for name in names:
        if _resolve(loader.handle, name) == 0:
            return name
    return ""


def _host_buffer(
    loader: VulkanLoader,
    physical: Int,
    device: Int,
    size: Int,
    mut t: _Tracker,
    mut b: _Buf,
    mut r: ComputeDispatch,
) -> Bool:
    """A `size`-byte storage buffer in host-visible, host-coherent memory."""
    var binfo = _zeroed(56)  # VkBufferCreateInfo
    _poke_i32(binfo, VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO)
    _poke_i64(binfo + 24, size)
    _poke_i32(binfo + 32, VK_BUFFER_USAGE_STORAGE_BUFFER_BIT)
    var buf_slot = _zeroed(8)
    var create_buffer = _as_fn[def(Int, Int, Int, Int) thin abi("C") -> Int32](_resolve(loader.handle, "vkCreateBuffer"))
    if not _ok(r, "vkCreateBuffer", create_buffer(device, binfo, 0, buf_slot)):
        return False
    b.buffer = _peek_int(buf_slot)
    t.add("vkDestroyBuffer", b.buffer)

    var reqs = _zeroed(24)  # VkMemoryRequirements: size, alignment, memoryTypeBits
    var get_reqs = _as_fn[def(Int, Int, Int) thin abi("C")](_resolve(loader.handle, "vkGetBufferMemoryRequirements"))
    get_reqs(device, b.buffer, reqs)
    var need = _peek_int(reqs)
    var bits = Int(_peek_i32(reqs + 16))
    var wanted = VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT
    var mem_type = _memory_type(loader, physical, bits, wanted)
    if mem_type < 0:
        r.message = "no host-visible, host-coherent memory type for a storage buffer"
        return False

    var ainfo = _zeroed(32)  # VkMemoryAllocateInfo
    _poke_i32(ainfo, VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO)
    _poke_i64(ainfo + 16, need)
    _poke_i32(ainfo + 24, Int32(mem_type))
    var mem_slot = _zeroed(8)
    var allocate = _as_fn[def(Int, Int, Int, Int) thin abi("C") -> Int32](_resolve(loader.handle, "vkAllocateMemory"))
    if not _ok(r, "vkAllocateMemory (storage buffer)", allocate(device, ainfo, 0, mem_slot)):
        return False
    b.memory = _peek_int(mem_slot)
    t.add("vkFreeMemory", b.memory)

    var bind = _as_fn[def(Int, Int, Int, Int) thin abi("C") -> Int32](_resolve(loader.handle, "vkBindBufferMemory"))
    return _ok(r, "vkBindBufferMemory", bind(device, b.buffer, b.memory, 0))


def _run(loader: VulkanLoader, mut r: ComputeDispatch, mut t: _Tracker) -> Bool:
    """Body of step V4. Returns False and sets `r.message` on the first failure."""
    r.elements = ELEMENTS
    var bytes = 4 * ELEMENTS

    # Instance, as in V1 (VkInstanceCreateInfo: sType 1, everything else zero).
    var info = _zeroed(64)
    _poke_i32(info, Int32(1))
    var inst_slot = _zeroed(8)
    var create_instance = _as_fn[def(Int, Int, Int) thin abi("C") -> Int32](loader.create_instance)
    if not _ok(r, "vkCreateInstance", create_instance(info, 0, inst_slot)):
        return False
    var instance = _peek_int(inst_slot)
    t.add("vkDestroyInstance", instance)

    # Physical devices: take the first one.
    var count_ptr = _zeroed(4)
    var enum_devices = _as_fn[def(Int, Int, Int) thin abi("C") -> Int32](_resolve(loader.handle, "vkEnumeratePhysicalDevices"))
    if not _ok(r, "vkEnumeratePhysicalDevices (count)", enum_devices(instance, count_ptr, 0)):
        return False
    r.device_count = Int(_peek_i32(count_ptr))
    if r.device_count < 1:
        r.message = "no physical device"
        return False
    var pd_list = _zeroed(8 * r.device_count)
    if not _ok(r, "vkEnumeratePhysicalDevices (list)", enum_devices(instance, count_ptr, pd_list)):
        return False
    var physical = _peek_int(pd_list)

    # Queue family with compute (the pipeline and dispatch need it).
    var get_qf = _as_fn[def(Int, Int, Int) thin abi("C")](_resolve(loader.handle, "vkGetPhysicalDeviceQueueFamilyProperties"))
    get_qf(physical, count_ptr, 0)
    var qf_count = Int(_peek_i32(count_ptr))
    var qf_props = _zeroed(24 * qf_count)  # VkQueueFamilyProperties is 24 bytes
    get_qf(physical, count_ptr, qf_props)
    for i in range(qf_count):
        if (Int(_peek_i32(qf_props + 24 * i)) & VK_QUEUE_COMPUTE_BIT) != 0:
            r.queue_family = i
            break
    if r.queue_family < 0:
        r.message = "no queue family with compute"
        return False

    # Portability subset: MoltenVK needs it enabled when the device advertises it.
    var ext_count_ptr = _zeroed(4)
    var enum_ext = _as_fn[def(Int, Int, Int, Int) thin abi("C") -> Int32](_resolve(loader.handle, "vkEnumerateDeviceExtensionProperties"))
    if not _ok(r, "vkEnumerateDeviceExtensionProperties (count)", enum_ext(physical, 0, ext_count_ptr, 0)):
        return False
    var ext_count = Int(_peek_i32(ext_count_ptr))
    var ext_props = _zeroed(VK_EXTENSION_PROPERTIES_SIZE * ext_count + 1)
    if not _ok(r, "vkEnumerateDeviceExtensionProperties (list)", enum_ext(physical, 0, ext_count_ptr, ext_props)):
        return False
    var want = PORTABILITY_SUBSET.as_bytes()
    var want_portability = False
    for i in range(ext_count):
        var base = ext_props + VK_EXTENSION_PROPERTIES_SIZE * i
        var same = True
        for k in range(len(want)):
            if _peek_u8(base + k) != want[k]:
                same = False
                break
        if same and _peek_u8(base + len(want)) == 0:
            want_portability = True

    # Logical device with one queue at priority 1.0 (float bits 0x3F800000).
    var priority = _zeroed(4)
    _poke_i32(priority, Int32(0x3F800000))
    var qinfo = _zeroed(40)  # VkDeviceQueueCreateInfo
    _poke_i32(qinfo, VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO)
    _poke_i32(qinfo + 20, Int32(r.queue_family))
    _poke_i32(qinfo + 24, Int32(1))
    _poke_i64(qinfo + 32, priority)
    var dinfo = _zeroed(72)  # VkDeviceCreateInfo
    _poke_i32(dinfo, VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO)
    _poke_i32(dinfo + 20, Int32(1))
    _poke_i64(dinfo + 24, qinfo)
    if want_portability:
        var names = _zeroed(8)
        var name_bytes = _zeroed(len(want) + 1)
        for k in range(len(want)):
            _poke_u8(name_bytes + k, want[k])
        _poke_i64(names, name_bytes)
        _poke_i32(dinfo + 48, Int32(1))
        _poke_i64(dinfo + 56, names)
    var dev_slot = _zeroed(8)
    var create_device = _as_fn[def(Int, Int, Int, Int) thin abi("C") -> Int32](_resolve(loader.handle, "vkCreateDevice"))
    if not _ok(r, "vkCreateDevice", create_device(physical, dinfo, 0, dev_slot)):
        return False
    var device = _peek_int(dev_slot)
    t.device = device
    t.add("vkDestroyDevice", device)

    var queue_slot = _zeroed(8)
    var get_queue = _as_fn[def(Int, Int, Int, Int) thin abi("C")](_resolve(loader.handle, "vkGetDeviceQueue"))
    get_queue(device, r.queue_family, 0, queue_slot)
    var queue = _peek_int(queue_slot)
    if queue == 0:
        r.message = "vkGetDeviceQueue returned a null queue"
        return False

    # Shader module from the hand-assembled words.
    var words = _module_words()
    var code_bytes = 4 * len(words)
    var code = _zeroed(code_bytes)
    for i in range(len(words)):
        _poke_u32(code + 4 * i, words[i])
    var minfo = _zeroed(40)  # VkShaderModuleCreateInfo
    _poke_i32(minfo, VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO)
    _poke_i64(minfo + 24, code_bytes)
    _poke_i64(minfo + 32, code)
    var module_slot = _zeroed(8)
    var create_module = _as_fn[def(Int, Int, Int, Int) thin abi("C") -> Int32](_resolve(loader.handle, "vkCreateShaderModule"))
    if not _ok(r, "vkCreateShaderModule", create_module(device, minfo, 0, module_slot)):
        return False
    var module = _peek_int(module_slot)
    t.add("vkDestroyShaderModule", module)

    # Descriptor set layout: binding 0 (input) and binding 1 (output), storage buffers.
    var bindings = _zeroed(48)  # two VkDescriptorSetLayoutBinding of 24 bytes
    for k in range(2):
        var b = bindings + 24 * k
        _poke_i32(b, Int32(k))
        _poke_i32(b + 4, VK_DESCRIPTOR_TYPE_STORAGE_BUFFER)
        _poke_i32(b + 8, Int32(1))
        _poke_i32(b + 12, VK_SHADER_STAGE_COMPUTE_BIT)
    var dslinfo = _zeroed(32)  # VkDescriptorSetLayoutCreateInfo
    _poke_i32(dslinfo, VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO)
    _poke_i32(dslinfo + 20, Int32(2))
    _poke_i64(dslinfo + 24, bindings)
    var dsl_slot = _zeroed(8)
    var create_dsl = _as_fn[def(Int, Int, Int, Int) thin abi("C") -> Int32](_resolve(loader.handle, "vkCreateDescriptorSetLayout"))
    if not _ok(r, "vkCreateDescriptorSetLayout", create_dsl(device, dslinfo, 0, dsl_slot)):
        return False
    var set_layout = _peek_int(dsl_slot)
    t.add("vkDestroyDescriptorSetLayout", set_layout)
    var set_layout_slot = _zeroed(8)
    _poke_i64(set_layout_slot, set_layout)

    # Pipeline layout over that one set layout.
    var plinfo = _zeroed(48)  # VkPipelineLayoutCreateInfo
    _poke_i32(plinfo, VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO)
    _poke_i32(plinfo + 20, Int32(1))
    _poke_i64(plinfo + 24, set_layout_slot)
    var pl_slot = _zeroed(8)
    var create_pl = _as_fn[def(Int, Int, Int, Int) thin abi("C") -> Int32](_resolve(loader.handle, "vkCreatePipelineLayout"))
    if not _ok(r, "vkCreatePipelineLayout", create_pl(device, plinfo, 0, pl_slot)):
        return False
    var pipeline_layout = _peek_int(pl_slot)
    t.add("vkDestroyPipelineLayout", pipeline_layout)

    # Descriptor pool with room for one set of two storage buffers, then the set.
    var pool_sizes = _zeroed(8)  # VkDescriptorPoolSize { type, descriptorCount }
    _poke_i32(pool_sizes, VK_DESCRIPTOR_TYPE_STORAGE_BUFFER)
    _poke_i32(pool_sizes + 4, Int32(2))
    var dpinfo = _zeroed(40)  # VkDescriptorPoolCreateInfo
    _poke_i32(dpinfo, VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO)
    _poke_i32(dpinfo + 20, Int32(1))
    _poke_i32(dpinfo + 24, Int32(1))
    _poke_i64(dpinfo + 32, pool_sizes)
    var dp_slot = _zeroed(8)
    var create_dp = _as_fn[def(Int, Int, Int, Int) thin abi("C") -> Int32](_resolve(loader.handle, "vkCreateDescriptorPool"))
    if not _ok(r, "vkCreateDescriptorPool", create_dp(device, dpinfo, 0, dp_slot)):
        return False
    var pool = _peek_int(dp_slot)
    t.add("vkDestroyDescriptorPool", pool)

    var dsalloc = _zeroed(40)  # VkDescriptorSetAllocateInfo
    _poke_i32(dsalloc, VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO)
    _poke_i64(dsalloc + 16, pool)
    _poke_i32(dsalloc + 24, Int32(1))
    _poke_i64(dsalloc + 32, set_layout_slot)
    var set_slot = _zeroed(8)
    var alloc_sets = _as_fn[def(Int, Int, Int) thin abi("C") -> Int32](_resolve(loader.handle, "vkAllocateDescriptorSets"))
    if not _ok(r, "vkAllocateDescriptorSets", alloc_sets(device, dsalloc, set_slot)):
        return False
    var dset = _peek_int(set_slot)

    # Input and output buffers, each ELEMENTS u32 values.
    var in_buf = _Buf()
    var out_buf = _Buf()
    if not _host_buffer(loader, physical, device, bytes, t, in_buf, r):
        return False
    if not _host_buffer(loader, physical, device, bytes, t, out_buf, r):
        return False

    # Write binding 0 (input) and binding 1 (output) into the set.
    var infos = _zeroed(48)  # two VkDescriptorBufferInfo { buffer, offset, range }
    _poke_i64(infos, in_buf.buffer)
    _poke_i64(infos + 8, 0)
    _poke_i64(infos + 16, bytes)
    _poke_i64(infos + 24, out_buf.buffer)
    _poke_i64(infos + 32, 0)
    _poke_i64(infos + 40, bytes)
    var writes = _zeroed(128)  # two VkWriteDescriptorSet of 64 bytes
    for k in range(2):
        var wr = writes + 64 * k
        _poke_i32(wr, VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET)
        _poke_i64(wr + 16, dset)
        _poke_i32(wr + 24, Int32(k))
        _poke_i32(wr + 32, Int32(1))
        _poke_i32(wr + 36, VK_DESCRIPTOR_TYPE_STORAGE_BUFFER)
        _poke_i64(wr + 48, infos + 24 * k)
    var update_sets = _as_fn[def(Int, Int, Int, Int, Int) thin abi("C")](_resolve(loader.handle, "vkUpdateDescriptorSets"))
    update_sets(device, 2, writes, 0, 0)

    # Compute pipeline for the module's "main" entry point.
    var name = _zeroed(5)
    _poke_u8(name, UInt8(0x6D))
    _poke_u8(name + 1, UInt8(0x61))
    _poke_u8(name + 2, UInt8(0x69))
    _poke_u8(name + 3, UInt8(0x6E))
    var cinfo = _zeroed(96)  # VkComputePipelineCreateInfo
    _poke_i32(cinfo, VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO)
    _poke_i32(cinfo + 24, VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO)
    _poke_i32(cinfo + 44, VK_SHADER_STAGE_COMPUTE_BIT)
    _poke_i64(cinfo + 48, module)
    _poke_i64(cinfo + 56, name)
    _poke_i64(cinfo + 72, pipeline_layout)
    var pipe_slot = _zeroed(8)
    var create_pipes = _as_fn[def(Int, Int, Int, Int, Int, Int) thin abi("C") -> Int32](_resolve(loader.handle, "vkCreateComputePipelines"))
    if not _ok(r, "vkCreateComputePipelines", create_pipes(device, 0, 1, cinfo, 0, pipe_slot)):
        return False
    var pipeline = _peek_int(pipe_slot)
    t.add("vkDestroyPipeline", pipeline)

    # Command pool and one primary command buffer on the compute family.
    var poolinfo = _zeroed(24)  # VkCommandPoolCreateInfo
    _poke_i32(poolinfo, VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO)
    _poke_i32(poolinfo + 20, Int32(r.queue_family))
    var cpool_slot = _zeroed(8)
    var create_cpool = _as_fn[def(Int, Int, Int, Int) thin abi("C") -> Int32](_resolve(loader.handle, "vkCreateCommandPool"))
    if not _ok(r, "vkCreateCommandPool", create_cpool(device, poolinfo, 0, cpool_slot)):
        return False
    var cpool = _peek_int(cpool_slot)
    t.add("vkDestroyCommandPool", cpool)

    var cballoc = _zeroed(32)  # VkCommandBufferAllocateInfo
    _poke_i32(cballoc, VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO)
    _poke_i64(cballoc + 16, cpool)
    _poke_i32(cballoc + 28, Int32(1))
    var cb_slot = _zeroed(8)
    var alloc_cb = _as_fn[def(Int, Int, Int) thin abi("C") -> Int32](_resolve(loader.handle, "vkAllocateCommandBuffers"))
    if not _ok(r, "vkAllocateCommandBuffers", alloc_cb(device, cballoc, cb_slot)):
        return False
    var cmd = _peek_int(cb_slot)

    # Fill the input with 0, 1, 2, ... before the dispatch.
    var map_fn = _as_fn[def(Int, Int, Int, Int, Int, Int) thin abi("C") -> Int32](_resolve(loader.handle, "vkMapMemory"))
    var unmap_fn = _as_fn[def(Int, Int) thin abi("C")](_resolve(loader.handle, "vkUnmapMemory"))
    var ptr_slot = _zeroed(8)
    if not _ok(r, "vkMapMemory (input)", map_fn(device, in_buf.memory, 0, bytes, 0, ptr_slot)):
        return False
    var in_base = _peek_int(ptr_slot)
    for i in range(ELEMENTS):
        _poke_u32(in_base + 4 * i, UInt32(i))
    unmap_fn(device, in_buf.memory)

    # Record: bind pipeline and set, dispatch, barrier shader writes to host reads.
    var begin_info = _zeroed(32)  # VkCommandBufferBeginInfo
    _poke_i32(begin_info, VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO)
    _poke_i32(begin_info + 16, Int32(1))  # ONE_TIME_SUBMIT
    var begin_cb = _as_fn[def(Int, Int) thin abi("C") -> Int32](_resolve(loader.handle, "vkBeginCommandBuffer"))
    if not _ok(r, "vkBeginCommandBuffer", begin_cb(cmd, begin_info)):
        return False
    var bind_pipe = _as_fn[def(Int, Int, Int) thin abi("C")](_resolve(loader.handle, "vkCmdBindPipeline"))
    bind_pipe(cmd, VK_PIPELINE_BIND_POINT_COMPUTE, pipeline)
    var bind_sets = _as_fn[def(Int, Int, Int, Int, Int, Int, Int, Int) thin abi("C")](_resolve(loader.handle, "vkCmdBindDescriptorSets"))
    var set_handles = _zeroed(8)
    _poke_i64(set_handles, dset)
    bind_sets(cmd, VK_PIPELINE_BIND_POINT_COMPUTE, pipeline_layout, 0, 1, set_handles, 0, 0)
    var dispatch = _as_fn[def(Int, Int, Int, Int) thin abi("C")](_resolve(loader.handle, "vkCmdDispatch"))
    dispatch(cmd, 1, 1, 1)
    var barrier = _zeroed(24)  # VkMemoryBarrier
    _poke_i32(barrier, VK_STRUCTURE_TYPE_MEMORY_BARRIER)
    _poke_i32(barrier + 16, VK_ACCESS_SHADER_WRITE_BIT)
    _poke_i32(barrier + 20, VK_ACCESS_HOST_READ_BIT)
    var pipe_barrier = _as_fn[def(Int, Int, Int, Int, Int, Int, Int, Int, Int, Int) thin abi("C")](_resolve(loader.handle, "vkCmdPipelineBarrier"))
    pipe_barrier(cmd, VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_PIPELINE_STAGE_HOST_BIT, 0, 1, barrier, 0, 0, 0, 0)
    var end_cb = _as_fn[def(Int) thin abi("C") -> Int32](_resolve(loader.handle, "vkEndCommandBuffer"))
    if not _ok(r, "vkEndCommandBuffer", end_cb(cmd)):
        return False

    # Submit, wait for the queue to go idle.
    var sinfo = _zeroed(72)  # VkSubmitInfo
    _poke_i32(sinfo, VK_STRUCTURE_TYPE_SUBMIT_INFO)
    _poke_i32(sinfo + 40, Int32(1))
    _poke_i64(sinfo + 48, cb_slot)
    var submit = _as_fn[def(Int, Int, Int, Int) thin abi("C") -> Int32](_resolve(loader.handle, "vkQueueSubmit"))
    if not _ok(r, "vkQueueSubmit", submit(queue, 1, sinfo, 0)):
        return False
    var queue_wait = _as_fn[def(Int) thin abi("C") -> Int32](_resolve(loader.handle, "vkQueueWaitIdle"))
    if not _ok(r, "vkQueueWaitIdle", queue_wait(queue)):
        return False

    # Map the output and compare every element with input + ADDEND.
    if not _ok(r, "vkMapMemory (output)", map_fn(device, out_buf.memory, 0, bytes, 0, ptr_slot)):
        return False
    var out_base = _peek_int(ptr_slot)
    var mismatches = 0
    for i in range(ELEMENTS):
        if _peek_u32(out_base + 4 * i) != UInt32(i + ADDEND):
            mismatches += 1
    unmap_fn(device, out_buf.memory)
    r.mismatches = mismatches
    if mismatches != 0:
        r.message = "output differs from input + " + String(ADDEND) + " in " + String(mismatches) + " elements"
        return False
    return True


def compute_add_seven(loader: VulkanLoader) -> ComputeDispatch:
    """Step V4: one compute dispatch of the fixed module, then read-back. Never leaks handles on failure."""
    var r = ComputeDispatch()
    if not loader.ok():
        r.message = "no Vulkan loader"
        return r^
    var missing = _missing_entry_point(loader)
    if missing != "":
        r.message = "missing entry point " + missing
        return r^
    var t = _Tracker()
    r.ok = _run(loader, r, t)
    _teardown(loader, t)
    return r^
