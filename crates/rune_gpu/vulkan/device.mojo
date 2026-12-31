"""Vulkan device, queue and buffer round trip for the port.

Step V2 of the staged Vulkan/WARP plan (plan-next/UNBLOCK-THREADS-GPU.md, section 6).
Scope: create an instance (as V1), pick the first physical device, create a logical
device with one queue, create a host-visible buffer, write it through a map, read it
back through a second map, and destroy everything.

Entry points are resolved from the same library handle that V1 opened (`dlsym` on
POSIX, `GetProcAddress` on Windows). Windows branch: untested on Windows (no Vulkan
driver in the guest VM). No threads, no GPU kernels, no shaders.
"""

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

comptime VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO: Int32 = 2
comptime VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO: Int32 = 3
comptime VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO: Int32 = 5
comptime VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO: Int32 = 12
comptime VK_BUFFER_USAGE_TRANSFER_SRC_BIT: Int32 = 1
comptime VK_BUFFER_USAGE_TRANSFER_DST_BIT: Int32 = 2
comptime VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT = 2
comptime VK_MEMORY_PROPERTY_HOST_COHERENT_BIT = 4
comptime VK_QUEUE_QUEUE_FLAGS_MASK = 7  # graphics | compute | transfer
comptime VK_PHYSICAL_DEVICE_MEMORY_PROPERTIES_SIZE = 520  # count at 0, 32 types of 8 bytes at 4
comptime VK_EXTENSION_PROPERTIES_SIZE = 260  # extensionName[256] then specVersion
comptime VK_PHYSICAL_DEVICE_PROPERTIES_SIZE = 824
comptime PORTABILITY_SUBSET = "VK_KHR_portability_subset"


struct VulkanRoundTrip(Movable):
    """Result of step V2. `ok` is True only when every call returned VK_SUCCESS and the
    read-back bytes equal the written bytes."""

    var ok: Bool
    var message: String
    var device_count: Int
    var queue_family: Int
    var memory_type: Int
    var buffer_size: Int
    var mismatches: Int

    def __init__(out self):
        self.ok = False
        self.message = "not run"
        self.device_count = 0
        self.queue_family = -1
        self.memory_type = -1
        self.buffer_size = 0
        self.mismatches = -1


struct _Handles(Movable):
    """Handles created so far, destroyed in reverse order by `_teardown`."""

    var instance: Int
    var device: Int
    var buffer: Int
    var memory: Int

    def __init__(out self):
        self.instance = 0
        self.device = 0
        self.buffer = 0
        self.memory = 0


def _sym(loader: VulkanLoader, name: String) -> Int:
    return _resolve(loader.handle, name)


def _peek_u8(addr: Int) -> UInt8:
    return Pointer[UInt8, MutUntrackedOrigin](unsafe_from_address=addr)[]


def _poke_u8(addr: Int, value: UInt8):
    Pointer[UInt8, MutUntrackedOrigin](unsafe_from_address=addr)[] = value


def _cstr_eq(addr: Int, text: String) -> Bool:
    """True when the NUL-terminated C string at `addr` equals `text`."""
    var b = text.as_bytes()
    for i in range(len(b)):
        if _peek_u8(addr + i) != b[i]:
            return False
    return _peek_u8(addr + len(b)) == 0


def _c_string(text: String) -> Int:
    """Heap copy of `text` with a trailing NUL (never freed: a probe)."""
    var b = text.as_bytes()
    var p = _zeroed(len(b) + 1)
    for i in range(len(b)):
        _poke_u8(p + i, b[i])
    return p


def _missing_entry_point(loader: VulkanLoader) -> String:
    """Name of the first entry point that does not resolve, or "" when all do."""
    var names = List[String]()
    names.append("vkEnumeratePhysicalDevices")
    names.append("vkEnumerateDeviceExtensionProperties")
    names.append("vkGetPhysicalDeviceQueueFamilyProperties")
    names.append("vkGetPhysicalDeviceMemoryProperties")
    names.append("vkCreateDevice")
    names.append("vkGetDeviceQueue")
    names.append("vkCreateBuffer")
    names.append("vkGetBufferMemoryRequirements")
    names.append("vkAllocateMemory")
    names.append("vkBindBufferMemory")
    names.append("vkMapMemory")
    names.append("vkUnmapMemory")
    names.append("vkDestroyBuffer")
    names.append("vkFreeMemory")
    names.append("vkDestroyDevice")
    names.append("vkDestroyInstance")
    for name in names:
        if _sym(loader, name) == 0:
            return name
    return ""


def _teardown(loader: VulkanLoader, h: _Handles):
    """Destroy the handles that were created, in reverse order."""
    if h.buffer != 0:
        var destroy_buffer = _as_fn[def(Int, Int, Int) thin abi("C")](_sym(loader, "vkDestroyBuffer"))
        destroy_buffer(h.device, h.buffer, 0)
    if h.memory != 0:
        var free_memory = _as_fn[def(Int, Int, Int) thin abi("C")](_sym(loader, "vkFreeMemory"))
        free_memory(h.device, h.memory, 0)
    if h.device != 0:
        var destroy_device = _as_fn[def(Int, Int) thin abi("C")](_sym(loader, "vkDestroyDevice"))
        destroy_device(h.device, 0)
    if h.instance != 0:
        var destroy_instance = _as_fn[def(Int, Int) thin abi("C")](_sym(loader, "vkDestroyInstance"))
        destroy_instance(h.instance, 0)


def _run(loader: VulkanLoader, size: Int, mut r: VulkanRoundTrip, mut h: _Handles) -> Bool:
    """Body of step V2. Returns False and sets `r.message` on the first failure."""
    # Instance, as in V1 (VkInstanceCreateInfo: sType 1, everything else zero).
    var info = _zeroed(64)
    _poke_i32(info, Int32(1))
    var inst_slot = _zeroed(8)
    var create_instance = _as_fn[def(Int, Int, Int) thin abi("C") -> Int32](loader.create_instance)
    var res = create_instance(info, 0, inst_slot)
    if res != VK_SUCCESS:
        r.message = "vkCreateInstance returned " + String(res)
        return False
    h.instance = _peek_int(inst_slot)

    # Physical devices: take the first one.
    var count_ptr = _zeroed(4)
    var enum_devices = _as_fn[def(Int, Int, Int) thin abi("C") -> Int32](_sym(loader, "vkEnumeratePhysicalDevices"))
    res = enum_devices(h.instance, count_ptr, 0)
    if res != VK_SUCCESS:
        r.message = "vkEnumeratePhysicalDevices (count) returned " + String(res)
        return False
    r.device_count = Int(_peek_i32(count_ptr))
    if r.device_count < 1:
        r.message = "no physical device"
        return False
    var pd_list = _zeroed(8 * r.device_count)
    res = enum_devices(h.instance, count_ptr, pd_list)
    if res != VK_SUCCESS:
        r.message = "vkEnumeratePhysicalDevices (list) returned " + String(res)
        return False
    var physical = _peek_int(pd_list)

    # Queue family: the first family with any of graphics, compute or transfer.
    var get_qf = _as_fn[def(Int, Int, Int) thin abi("C")](_sym(loader, "vkGetPhysicalDeviceQueueFamilyProperties"))
    get_qf(physical, count_ptr, 0)
    var qf_count = Int(_peek_i32(count_ptr))
    var qf_props = _zeroed(24 * qf_count)  # VkQueueFamilyProperties is 24 bytes
    get_qf(physical, count_ptr, qf_props)
    for i in range(qf_count):
        if Int(_peek_i32(qf_props + 24 * i)) & VK_QUEUE_QUEUE_FLAGS_MASK != 0:
            r.queue_family = i
            break
    if r.queue_family < 0:
        r.message = "no queue family with graphics, compute or transfer"
        return False

    # Portability subset: MoltenVK needs it enabled when the device advertises it.
    var ext_count_ptr = _zeroed(4)
    var enum_ext = _as_fn[def(Int, Int, Int, Int) thin abi("C") -> Int32](
        _sym(loader, "vkEnumerateDeviceExtensionProperties")
    )
    res = enum_ext(physical, 0, ext_count_ptr, 0)
    if res != VK_SUCCESS:
        r.message = "vkEnumerateDeviceExtensionProperties (count) returned " + String(res)
        return False
    var ext_count = Int(_peek_i32(ext_count_ptr))
    var ext_props = _zeroed(VK_EXTENSION_PROPERTIES_SIZE * ext_count + 1)
    res = enum_ext(physical, 0, ext_count_ptr, ext_props)
    if res != VK_SUCCESS:
        r.message = "vkEnumerateDeviceExtensionProperties (list) returned " + String(res)
        return False
    var want_portability = False
    for i in range(ext_count):
        if _cstr_eq(ext_props + VK_EXTENSION_PROPERTIES_SIZE * i, PORTABILITY_SUBSET):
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
        _poke_i64(names, _c_string(PORTABILITY_SUBSET))
        _poke_i32(dinfo + 48, Int32(1))
        _poke_i64(dinfo + 56, names)
    var dev_slot = _zeroed(8)
    var create_device = _as_fn[def(Int, Int, Int, Int) thin abi("C") -> Int32](_sym(loader, "vkCreateDevice"))
    res = create_device(physical, dinfo, 0, dev_slot)
    if res != VK_SUCCESS:
        r.message = "vkCreateDevice returned " + String(res)
        return False
    h.device = _peek_int(dev_slot)

    # Queue handle (not used for work in V2; checked to be non-null).
    var queue_slot = _zeroed(8)
    var get_queue = _as_fn[def(Int, Int, Int, Int) thin abi("C")](_sym(loader, "vkGetDeviceQueue"))
    get_queue(h.device, r.queue_family, 0, queue_slot)
    if _peek_int(queue_slot) == 0:
        r.message = "vkGetDeviceQueue returned a null queue"
        return False

    # Buffer: 1 KiB, transfer src and dst.
    r.buffer_size = size
    var binfo = _zeroed(56)  # VkBufferCreateInfo
    _poke_i32(binfo, VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO)
    _poke_i64(binfo + 24, size)
    _poke_i32(binfo + 32, VK_BUFFER_USAGE_TRANSFER_SRC_BIT | VK_BUFFER_USAGE_TRANSFER_DST_BIT)
    var buf_slot = _zeroed(8)
    var create_buffer = _as_fn[def(Int, Int, Int, Int) thin abi("C") -> Int32](_sym(loader, "vkCreateBuffer"))
    res = create_buffer(h.device, binfo, 0, buf_slot)
    if res != VK_SUCCESS:
        r.message = "vkCreateBuffer returned " + String(res)
        return False
    h.buffer = _peek_int(buf_slot)

    var reqs = _zeroed(24)  # VkMemoryRequirements: size, alignment, memoryTypeBits
    var get_reqs = _as_fn[def(Int, Int, Int) thin abi("C")](_sym(loader, "vkGetBufferMemoryRequirements"))
    get_reqs(h.device, h.buffer, reqs)
    var alloc_size = _peek_int(reqs)
    var type_bits = Int(_peek_i32(reqs + 16))

    # Host-visible and host-coherent memory type allowed by the buffer.
    var mem_props = _zeroed(VK_PHYSICAL_DEVICE_MEMORY_PROPERTIES_SIZE)
    var get_mem_props = _as_fn[def(Int, Int) thin abi("C")](_sym(loader, "vkGetPhysicalDeviceMemoryProperties"))
    get_mem_props(physical, mem_props)
    var type_count = Int(_peek_i32(mem_props))
    var wanted = VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT
    for i in range(type_count):
        var flags = Int(_peek_i32(mem_props + 4 + 8 * i))
        if (type_bits >> i) & 1 == 1 and (flags & wanted) == wanted:
            r.memory_type = i
            break
    if r.memory_type < 0:
        r.message = "no host-visible, host-coherent memory type for the buffer"
        return False

    var ainfo = _zeroed(32)  # VkMemoryAllocateInfo
    _poke_i32(ainfo, VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO)
    _poke_i64(ainfo + 16, alloc_size)
    _poke_i32(ainfo + 24, Int32(r.memory_type))
    var mem_slot = _zeroed(8)
    var allocate = _as_fn[def(Int, Int, Int, Int) thin abi("C") -> Int32](_sym(loader, "vkAllocateMemory"))
    res = allocate(h.device, ainfo, 0, mem_slot)
    if res != VK_SUCCESS:
        r.message = "vkAllocateMemory returned " + String(res)
        return False
    h.memory = _peek_int(mem_slot)

    var bind = _as_fn[def(Int, Int, Int, Int) thin abi("C") -> Int32](_sym(loader, "vkBindBufferMemory"))
    res = bind(h.device, h.buffer, h.memory, 0)
    if res != VK_SUCCESS:
        r.message = "vkBindBufferMemory returned " + String(res)
        return False

    # Write a pattern through one map, unmap, map again and read it back.
    var map_fn = _as_fn[def(Int, Int, Int, Int, Int, Int) thin abi("C") -> Int32](_sym(loader, "vkMapMemory"))
    var unmap_fn = _as_fn[def(Int, Int) thin abi("C")](_sym(loader, "vkUnmapMemory"))
    var ptr_slot = _zeroed(8)
    res = map_fn(h.device, h.memory, 0, size, 0, ptr_slot)
    if res != VK_SUCCESS:
        r.message = "vkMapMemory (write) returned " + String(res)
        return False
    var written = _peek_int(ptr_slot)
    for i in range(size):
        _poke_u8(written + i, UInt8((i * 7 + 3) & 0xFF))
    unmap_fn(h.device, h.memory)

    res = map_fn(h.device, h.memory, 0, size, 0, ptr_slot)
    if res != VK_SUCCESS:
        r.message = "vkMapMemory (read) returned " + String(res)
        return False
    var readback = _peek_int(ptr_slot)
    var mismatches = 0
    for i in range(size):
        if _peek_u8(readback + i) != UInt8((i * 7 + 3) & 0xFF):
            mismatches += 1
    unmap_fn(h.device, h.memory)
    r.mismatches = mismatches
    if mismatches != 0:
        r.message = "read-back differs in " + String(mismatches) + " bytes"
        return False
    return True


def buffer_round_trip(loader: VulkanLoader, size: Int) -> VulkanRoundTrip:
    """Step V2: device, queue and a `size`-byte buffer round trip. Never leaks handles on failure."""
    var r = VulkanRoundTrip()
    if not loader.ok():
        r.message = "no Vulkan loader"
        return r^
    var missing = _missing_entry_point(loader)
    if missing != "":
        r.message = "missing entry point " + missing
        return r^
    var h = _Handles()
    r.ok = _run(loader, size, r, h)
    _teardown(loader, h)
    return r^
