"""Vulkan clear-colour render and read-back for the port.

Step V3 of the staged Vulkan/WARP plan (plan-next/UNBLOCK-THREADS-GPU.md, section 6).
Scope: create an instance and a logical device (as V1 and V2), create an RGBA8 image,
render it with a render pass whose colour attachment is cleared to a known colour (no
draw calls), copy the image into a host-visible buffer, map the buffer and compare every
byte with the clear colour. Every handle is destroyed in reverse order, also on failure.

Entry points come from the library handle V1 opened (`dlsym` on POSIX, `GetProcAddress`
on Windows). Windows branch: untested on Windows (no Vulkan driver in the guest VM).
No threads, no unwinding, no shaders, no GPU kernels.
"""

from rune_gpu.vulkan.device import _peek_u8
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

comptime VK_STRUCTURE_TYPE_SUBMIT_INFO: Int32 = 4
comptime VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO: Int32 = 5
comptime VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO: Int32 = 2
comptime VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO: Int32 = 3
comptime VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO: Int32 = 12
comptime VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO: Int32 = 14
comptime VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO: Int32 = 15
comptime VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO: Int32 = 37
comptime VK_STRUCTURE_TYPE_RENDER_PASS_CREATE_INFO: Int32 = 38
comptime VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO: Int32 = 39
comptime VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO: Int32 = 40
comptime VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO: Int32 = 42
comptime VK_STRUCTURE_TYPE_RENDER_PASS_BEGIN_INFO: Int32 = 43
comptime VK_FORMAT_R8G8B8A8_UNORM: Int32 = 37
comptime VK_IMAGE_TYPE_2D: Int32 = 1
comptime VK_IMAGE_VIEW_TYPE_2D: Int32 = 1
comptime VK_IMAGE_ASPECT_COLOR_BIT: Int32 = 1
comptime VK_IMAGE_USAGE_TRANSFER_SRC_BIT: Int32 = 1
comptime VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT: Int32 = 16
comptime VK_IMAGE_LAYOUT_UNDEFINED: Int32 = 0
comptime VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL: Int32 = 2
comptime VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL: Int32 = 6
comptime VK_ATTACHMENT_LOAD_OP_CLEAR: Int32 = 1
comptime VK_ATTACHMENT_STORE_OP_STORE: Int32 = 0
comptime VK_SUBPASS_EXTERNAL: Int32 = -1  # ~0U as a 32-bit enum
comptime VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT: Int32 = 0x400
comptime VK_PIPELINE_STAGE_TRANSFER_BIT: Int32 = 0x1000
comptime VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT: Int32 = 0x100
comptime VK_ACCESS_TRANSFER_READ_BIT: Int32 = 0x800
comptime VK_QUEUE_GRAPHICS_BIT = 1
comptime VK_BUFFER_USAGE_TRANSFER_DST_BIT: Int32 = 2
comptime VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT = 1
comptime VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT = 2
comptime VK_MEMORY_PROPERTY_HOST_COHERENT_BIT = 4
comptime VK_PHYSICAL_DEVICE_MEMORY_PROPERTIES_SIZE = 520  # count at 0, 32 types of 8 bytes at 4
comptime VK_EXTENSION_PROPERTIES_SIZE = 260  # extensionName[256] then specVersion
comptime PORTABILITY_SUBSET = "VK_KHR_portability_subset"

# Clear colour as RGBA bytes. Each byte b maps to b/255 in the float clear value, so the
# UNORM conversion gives back exactly b.
comptime CLEAR_R = 0x11
comptime CLEAR_G = 0x88
comptime CLEAR_B = 0xEE
comptime CLEAR_A = 0xFF


struct ClearReadback(Movable):
    """Result of step V3. `ok` is True only when every call returned VK_SUCCESS and every
    byte read back equals the clear colour."""

    var ok: Bool
    var message: String
    var device_count: Int
    var queue_family: Int
    var width: Int
    var height: Int
    var mismatches: Int

    def __init__(out self):
        self.ok = False
        self.message = "not run"
        self.device_count = 0
        self.queue_family = -1
        self.width = 0
        self.height = 0
        self.mismatches = -1


struct _Tracker(Movable):
    """Handles created so far, destroyed in reverse order by `_teardown`.

    Entries are (entry point name, handle). `vkDestroyInstance` and `vkDestroyDevice` take
    (handle, pAllocator); every other destroy or free takes (device, handle, pAllocator).
    """

    var device: Int
    var names: List[String]
    var handles: List[Int]

    def __init__(out self):
        self.device = 0
        self.names = List[String]()
        self.handles = List[Int]()

    def add(mut self, name: String, handle: Int):
        self.names.append(name)
        self.handles.append(handle)


def _poke_f32(addr: Int, value: Float32):
    Pointer[Float32, MutUntrackedOrigin](unsafe_from_address=addr)[] = value


def _poke_u8(addr: Int, value: UInt8):
    Pointer[UInt8, MutUntrackedOrigin](unsafe_from_address=addr)[] = value


def _expected(lane: Int) -> Int:
    """Clear colour byte for lane 0 (R) to 3 (A)."""
    if lane == 0:
        return CLEAR_R
    if lane == 1:
        return CLEAR_G
    if lane == 2:
        return CLEAR_B
    return CLEAR_A


def _check(mut r: ClearReadback, what: String, res: Int32) -> Bool:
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
    names.append("vkQueueSubmit")
    names.append("vkQueueWaitIdle")
    names.append("vkCreateImage")
    names.append("vkGetImageMemoryRequirements")
    names.append("vkBindImageMemory")
    names.append("vkCreateImageView")
    names.append("vkCreateRenderPass")
    names.append("vkCreateFramebuffer")
    names.append("vkCreateCommandPool")
    names.append("vkAllocateCommandBuffers")
    names.append("vkBeginCommandBuffer")
    names.append("vkEndCommandBuffer")
    names.append("vkCmdBeginRenderPass")
    names.append("vkCmdEndRenderPass")
    names.append("vkCmdCopyImageToBuffer")
    names.append("vkCreateBuffer")
    names.append("vkGetBufferMemoryRequirements")
    names.append("vkBindBufferMemory")
    names.append("vkAllocateMemory")
    names.append("vkMapMemory")
    names.append("vkUnmapMemory")
    names.append("vkDestroyDevice")
    names.append("vkDestroyInstance")
    names.append("vkDestroyImage")
    names.append("vkDestroyImageView")
    names.append("vkDestroyRenderPass")
    names.append("vkDestroyFramebuffer")
    names.append("vkDestroyCommandPool")
    names.append("vkDestroyBuffer")
    names.append("vkFreeMemory")
    for name in names:
        if _resolve(loader.handle, name) == 0:
            return name
    return ""


def _teardown(loader: VulkanLoader, t: _Tracker):
    """Wait for the device, then destroy the tracked handles in reverse order."""
    if t.device != 0:
        var wait_idle = _as_fn[def(Int) thin abi("C") -> Int32](_resolve(loader.handle, "vkDeviceWaitIdle"))
        _ = wait_idle(t.device)
    var i = len(t.handles) - 1
    while i >= 0:
        var h = t.handles[i]
        var name = t.names[i]
        if h != 0:
            if name == "vkDestroyInstance":
                var destroy_instance = _as_fn[def(Int, Int) thin abi("C")](_resolve(loader.handle, name))
                destroy_instance(h, 0)
            elif name == "vkDestroyDevice":
                var destroy_device = _as_fn[def(Int, Int) thin abi("C")](_resolve(loader.handle, name))
                destroy_device(h, 0)
            else:
                var destroy = _as_fn[def(Int, Int, Int) thin abi("C")](_resolve(loader.handle, name))
                destroy(t.device, h, 0)
        i -= 1


def _memory_type(loader: VulkanLoader, physical: Int, type_bits: Int, wanted: Int) -> Int:
    """First memory type allowed by `type_bits` whose flags contain `wanted`; -1 when none."""
    var props = _zeroed(VK_PHYSICAL_DEVICE_MEMORY_PROPERTIES_SIZE)
    var get_props = _as_fn[def(Int, Int) thin abi("C")](_resolve(loader.handle, "vkGetPhysicalDeviceMemoryProperties"))
    get_props(physical, props)
    var type_count = Int(_peek_i32(props))
    for i in range(type_count):
        var flags = Int(_peek_i32(props + 4 + 8 * i))
        if ((type_bits >> i) & 1) == 1 and (flags & wanted) == wanted:
            return i
    return -1


def _run(loader: VulkanLoader, width: Int, height: Int, mut r: ClearReadback, mut t: _Tracker) -> Bool:
    """Body of step V3. Returns False and sets `r.message` on the first failure."""
    r.width = width
    r.height = height

    # Instance, as in V1 (VkInstanceCreateInfo: sType 1, everything else zero).
    var info = _zeroed(64)
    _poke_i32(info, Int32(1))
    var inst_slot = _zeroed(8)
    var create_instance = _as_fn[def(Int, Int, Int) thin abi("C") -> Int32](loader.create_instance)
    var res = create_instance(info, 0, inst_slot)
    if not _check(r, "vkCreateInstance", res):
        return False
    var instance = _peek_int(inst_slot)
    t.add("vkDestroyInstance", instance)

    # Physical devices: take the first one.
    var count_ptr = _zeroed(4)
    var enum_devices = _as_fn[def(Int, Int, Int) thin abi("C") -> Int32](_resolve(loader.handle, "vkEnumeratePhysicalDevices"))
    res = enum_devices(instance, count_ptr, 0)
    if not _check(r, "vkEnumeratePhysicalDevices (count)", res):
        return False
    r.device_count = Int(_peek_i32(count_ptr))
    if r.device_count < 1:
        r.message = "no physical device"
        return False
    var pd_list = _zeroed(8 * r.device_count)
    res = enum_devices(instance, count_ptr, pd_list)
    if not _check(r, "vkEnumeratePhysicalDevices (list)", res):
        return False
    var physical = _peek_int(pd_list)

    # Queue family with graphics (the render pass needs it).
    var get_qf = _as_fn[def(Int, Int, Int) thin abi("C")](_resolve(loader.handle, "vkGetPhysicalDeviceQueueFamilyProperties"))
    get_qf(physical, count_ptr, 0)
    var qf_count = Int(_peek_i32(count_ptr))
    var qf_props = _zeroed(24 * qf_count)  # VkQueueFamilyProperties is 24 bytes
    get_qf(physical, count_ptr, qf_props)
    for i in range(qf_count):
        if (Int(_peek_i32(qf_props + 24 * i)) & VK_QUEUE_GRAPHICS_BIT) != 0:
            r.queue_family = i
            break
    if r.queue_family < 0:
        r.message = "no queue family with graphics"
        return False

    # Portability subset: MoltenVK needs it enabled when the device advertises it.
    var ext_count_ptr = _zeroed(4)
    var enum_ext = _as_fn[def(Int, Int, Int, Int) thin abi("C") -> Int32](
        _resolve(loader.handle, "vkEnumerateDeviceExtensionProperties")
    )
    res = enum_ext(physical, 0, ext_count_ptr, 0)
    if not _check(r, "vkEnumerateDeviceExtensionProperties (count)", res):
        return False
    var ext_count = Int(_peek_i32(ext_count_ptr))
    var ext_props = _zeroed(VK_EXTENSION_PROPERTIES_SIZE * ext_count + 1)
    res = enum_ext(physical, 0, ext_count_ptr, ext_props)
    if not _check(r, "vkEnumerateDeviceExtensionProperties (list)", res):
        return False
    var want_portability = False
    var want = PORTABILITY_SUBSET.as_bytes()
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
    res = create_device(physical, dinfo, 0, dev_slot)
    if not _check(r, "vkCreateDevice", res):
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

    # Colour image: RGBA8, 2D, one mip and layer, optimal tiling, rendered then copied out.
    var iinfo = _zeroed(88)  # VkImageCreateInfo
    _poke_i32(iinfo, VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO)
    _poke_i32(iinfo + 20, VK_IMAGE_TYPE_2D)
    _poke_i32(iinfo + 24, VK_FORMAT_R8G8B8A8_UNORM)
    _poke_i32(iinfo + 28, Int32(width))
    _poke_i32(iinfo + 32, Int32(height))
    _poke_i32(iinfo + 36, Int32(1))
    _poke_i32(iinfo + 40, Int32(1))
    _poke_i32(iinfo + 44, Int32(1))
    _poke_i32(iinfo + 48, Int32(1))
    _poke_i32(iinfo + 56, VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | VK_IMAGE_USAGE_TRANSFER_SRC_BIT)
    _poke_i32(iinfo + 80, VK_IMAGE_LAYOUT_UNDEFINED)
    var img_slot = _zeroed(8)
    var create_image = _as_fn[def(Int, Int, Int, Int) thin abi("C") -> Int32](_resolve(loader.handle, "vkCreateImage"))
    res = create_image(device, iinfo, 0, img_slot)
    if not _check(r, "vkCreateImage", res):
        return False
    var image = _peek_int(img_slot)
    t.add("vkDestroyImage", image)

    var ireqs = _zeroed(24)  # VkMemoryRequirements: size, alignment, memoryTypeBits
    var get_ireqs = _as_fn[def(Int, Int, Int) thin abi("C")](_resolve(loader.handle, "vkGetImageMemoryRequirements"))
    get_ireqs(device, image, ireqs)
    var image_size = _peek_int(ireqs)
    var image_bits = Int(_peek_i32(ireqs + 16))
    var image_type = _memory_type(loader, physical, image_bits, VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT)
    if image_type < 0:
        image_type = _memory_type(loader, physical, image_bits, 0)
    if image_type < 0:
        r.message = "no memory type for the image"
        return False
    var image_ainfo = _zeroed(32)  # VkMemoryAllocateInfo
    _poke_i32(image_ainfo, VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO)
    _poke_i64(image_ainfo + 16, image_size)
    _poke_i32(image_ainfo + 24, Int32(image_type))
    var image_mem_slot = _zeroed(8)
    var allocate = _as_fn[def(Int, Int, Int, Int) thin abi("C") -> Int32](_resolve(loader.handle, "vkAllocateMemory"))
    res = allocate(device, image_ainfo, 0, image_mem_slot)
    if not _check(r, "vkAllocateMemory (image)", res):
        return False
    var image_mem = _peek_int(image_mem_slot)
    t.add("vkFreeMemory", image_mem)
    var bind_image = _as_fn[def(Int, Int, Int, Int) thin abi("C") -> Int32](_resolve(loader.handle, "vkBindImageMemory"))
    res = bind_image(device, image, image_mem, 0)
    if not _check(r, "vkBindImageMemory", res):
        return False

    # Colour view of the whole image.
    var vinfo = _zeroed(80)  # VkImageViewCreateInfo; components stay identity (0)
    _poke_i32(vinfo, VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO)
    _poke_i64(vinfo + 24, image)
    _poke_i32(vinfo + 32, VK_IMAGE_VIEW_TYPE_2D)
    _poke_i32(vinfo + 36, VK_FORMAT_R8G8B8A8_UNORM)
    _poke_i32(vinfo + 56, VK_IMAGE_ASPECT_COLOR_BIT)
    _poke_i32(vinfo + 64, Int32(1))
    _poke_i32(vinfo + 72, Int32(1))
    var view_slot = _zeroed(8)
    var create_view = _as_fn[def(Int, Int, Int, Int) thin abi("C") -> Int32](_resolve(loader.handle, "vkCreateImageView"))
    res = create_view(device, vinfo, 0, view_slot)
    if not _check(r, "vkCreateImageView", res):
        return False
    var view = _peek_int(view_slot)
    t.add("vkDestroyImageView", view)

    # Render pass: one colour attachment, cleared on load, ending in TRANSFER_SRC_OPTIMAL.
    # A dependency makes the colour writes visible to the copy.
    var att = _zeroed(36)  # VkAttachmentDescription
    _poke_i32(att + 4, VK_FORMAT_R8G8B8A8_UNORM)
    _poke_i32(att + 8, Int32(1))
    _poke_i32(att + 12, VK_ATTACHMENT_LOAD_OP_CLEAR)
    _poke_i32(att + 16, VK_ATTACHMENT_STORE_OP_STORE)
    _poke_i32(att + 28, VK_IMAGE_LAYOUT_UNDEFINED)
    _poke_i32(att + 32, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL)
    var aref = _zeroed(8)  # VkAttachmentReference
    _poke_i32(aref + 4, VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL)
    var subpass = _zeroed(72)  # VkSubpassDescription
    _poke_i32(subpass + 4, Int32(0))  # VK_PIPELINE_BIND_POINT_GRAPHICS
    _poke_i32(subpass + 24, Int32(1))
    _poke_i64(subpass + 32, aref)
    var dep = _zeroed(28)  # VkSubpassDependency
    _poke_i32(dep, Int32(0))
    _poke_i32(dep + 4, VK_SUBPASS_EXTERNAL)
    _poke_i32(dep + 8, VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT)
    _poke_i32(dep + 12, VK_PIPELINE_STAGE_TRANSFER_BIT)
    _poke_i32(dep + 16, VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT)
    _poke_i32(dep + 20, VK_ACCESS_TRANSFER_READ_BIT)
    var rpinfo = _zeroed(64)  # VkRenderPassCreateInfo
    _poke_i32(rpinfo, VK_STRUCTURE_TYPE_RENDER_PASS_CREATE_INFO)
    _poke_i32(rpinfo + 20, Int32(1))
    _poke_i64(rpinfo + 24, att)
    _poke_i32(rpinfo + 32, Int32(1))
    _poke_i64(rpinfo + 40, subpass)
    _poke_i32(rpinfo + 48, Int32(1))
    _poke_i64(rpinfo + 56, dep)
    var rp_slot = _zeroed(8)
    var create_rp = _as_fn[def(Int, Int, Int, Int) thin abi("C") -> Int32](_resolve(loader.handle, "vkCreateRenderPass"))
    res = create_rp(device, rpinfo, 0, rp_slot)
    if not _check(r, "vkCreateRenderPass", res):
        return False
    var render_pass = _peek_int(rp_slot)
    t.add("vkDestroyRenderPass", render_pass)

    # Framebuffer over the view.
    var fb_views = _zeroed(8)
    _poke_i64(fb_views, view)
    var fbinfo = _zeroed(64)  # VkFramebufferCreateInfo
    _poke_i32(fbinfo, VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO)
    _poke_i64(fbinfo + 24, render_pass)
    _poke_i32(fbinfo + 32, Int32(1))
    _poke_i64(fbinfo + 40, fb_views)
    _poke_i32(fbinfo + 48, Int32(width))
    _poke_i32(fbinfo + 52, Int32(height))
    _poke_i32(fbinfo + 56, Int32(1))
    var fb_slot = _zeroed(8)
    var create_fb = _as_fn[def(Int, Int, Int, Int) thin abi("C") -> Int32](_resolve(loader.handle, "vkCreateFramebuffer"))
    res = create_fb(device, fbinfo, 0, fb_slot)
    if not _check(r, "vkCreateFramebuffer", res):
        return False
    var framebuffer = _peek_int(fb_slot)
    t.add("vkDestroyFramebuffer", framebuffer)

    # Host-visible, host-coherent buffer for the copied pixels (RGBA8, tightly packed).
    var pixel_bytes = width * height * 4
    var binfo = _zeroed(56)  # VkBufferCreateInfo
    _poke_i32(binfo, VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO)
    _poke_i64(binfo + 24, pixel_bytes)
    _poke_i32(binfo + 32, VK_BUFFER_USAGE_TRANSFER_DST_BIT)
    var buf_slot = _zeroed(8)
    var create_buffer = _as_fn[def(Int, Int, Int, Int) thin abi("C") -> Int32](_resolve(loader.handle, "vkCreateBuffer"))
    res = create_buffer(device, binfo, 0, buf_slot)
    if not _check(r, "vkCreateBuffer", res):
        return False
    var buffer = _peek_int(buf_slot)
    t.add("vkDestroyBuffer", buffer)

    var breqs = _zeroed(24)
    var get_breqs = _as_fn[def(Int, Int, Int) thin abi("C")](_resolve(loader.handle, "vkGetBufferMemoryRequirements"))
    get_breqs(device, buffer, breqs)
    var buf_size = _peek_int(breqs)
    var buf_bits = Int(_peek_i32(breqs + 16))
    var wanted = VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT
    var buf_type = _memory_type(loader, physical, buf_bits, wanted)
    if buf_type < 0:
        r.message = "no host-visible, host-coherent memory type for the buffer"
        return False
    var buf_ainfo = _zeroed(32)
    _poke_i32(buf_ainfo, VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO)
    _poke_i64(buf_ainfo + 16, buf_size)
    _poke_i32(buf_ainfo + 24, Int32(buf_type))
    var buf_mem_slot = _zeroed(8)
    res = allocate(device, buf_ainfo, 0, buf_mem_slot)
    if not _check(r, "vkAllocateMemory (buffer)", res):
        return False
    var buf_mem = _peek_int(buf_mem_slot)
    t.add("vkFreeMemory", buf_mem)
    var bind_buffer = _as_fn[def(Int, Int, Int, Int) thin abi("C") -> Int32](_resolve(loader.handle, "vkBindBufferMemory"))
    res = bind_buffer(device, buffer, buf_mem, 0)
    if not _check(r, "vkBindBufferMemory", res):
        return False

    # Command pool and one primary command buffer on the graphics family.
    var poolinfo = _zeroed(24)  # VkCommandPoolCreateInfo
    _poke_i32(poolinfo, VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO)
    _poke_i32(poolinfo + 20, Int32(r.queue_family))
    var pool_slot = _zeroed(8)
    var create_pool = _as_fn[def(Int, Int, Int, Int) thin abi("C") -> Int32](_resolve(loader.handle, "vkCreateCommandPool"))
    res = create_pool(device, poolinfo, 0, pool_slot)
    if not _check(r, "vkCreateCommandPool", res):
        return False
    var pool = _peek_int(pool_slot)
    t.add("vkDestroyCommandPool", pool)

    var cballoc = _zeroed(32)  # VkCommandBufferAllocateInfo
    _poke_i32(cballoc, VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO)
    _poke_i64(cballoc + 16, pool)
    _poke_i32(cballoc + 28, Int32(1))
    var cb_slot = _zeroed(8)
    var alloc_cb = _as_fn[def(Int, Int, Int) thin abi("C") -> Int32](_resolve(loader.handle, "vkAllocateCommandBuffers"))
    res = alloc_cb(device, cballoc, cb_slot)
    if not _check(r, "vkAllocateCommandBuffers", res):
        return False
    var cmd = _peek_int(cb_slot)

    # Record: begin render pass (clear), end it, copy image to buffer.
    var begin_info = _zeroed(32)  # VkCommandBufferBeginInfo
    _poke_i32(begin_info, VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO)
    _poke_i32(begin_info + 16, Int32(1))  # ONE_TIME_SUBMIT
    var begin_cb = _as_fn[def(Int, Int) thin abi("C") -> Int32](_resolve(loader.handle, "vkBeginCommandBuffer"))
    res = begin_cb(cmd, begin_info)
    if not _check(r, "vkBeginCommandBuffer", res):
        return False

    var clear_vals = _zeroed(16)  # VkClearValue: float32[4]
    for lane in range(4):
        _poke_f32(clear_vals + 4 * lane, Float32(_expected(lane)) / 255.0)
    var rp_begin = _zeroed(64)  # VkRenderPassBeginInfo
    _poke_i32(rp_begin, VK_STRUCTURE_TYPE_RENDER_PASS_BEGIN_INFO)
    _poke_i64(rp_begin + 16, render_pass)
    _poke_i64(rp_begin + 24, framebuffer)
    _poke_i32(rp_begin + 40, Int32(width))  # renderArea.extent; offset stays (0, 0)
    _poke_i32(rp_begin + 44, Int32(height))
    _poke_i32(rp_begin + 48, Int32(1))
    _poke_i64(rp_begin + 56, clear_vals)
    var begin_rp = _as_fn[def(Int, Int, Int) thin abi("C")](_resolve(loader.handle, "vkCmdBeginRenderPass"))
    begin_rp(cmd, rp_begin, 0)  # contents: INLINE
    var end_rp = _as_fn[def(Int) thin abi("C")](_resolve(loader.handle, "vkCmdEndRenderPass"))
    end_rp(cmd)

    var region = _zeroed(56)  # VkBufferImageCopy, tightly packed
    _poke_i32(region + 16, VK_IMAGE_ASPECT_COLOR_BIT)
    _poke_i32(region + 28, Int32(1))
    _poke_i32(region + 44, Int32(width))
    _poke_i32(region + 48, Int32(height))
    _poke_i32(region + 52, Int32(1))
    var copy_img = _as_fn[def(Int, Int, Int, Int, Int, Int) thin abi("C")](_resolve(loader.handle, "vkCmdCopyImageToBuffer"))
    copy_img(cmd, image, Int(VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL), buffer, 1, region)

    var end_cb = _as_fn[def(Int) thin abi("C") -> Int32](_resolve(loader.handle, "vkEndCommandBuffer"))
    res = end_cb(cmd)
    if not _check(r, "vkEndCommandBuffer", res):
        return False

    # Submit and wait for the queue to go idle.
    var sinfo = _zeroed(72)  # VkSubmitInfo
    _poke_i32(sinfo, VK_STRUCTURE_TYPE_SUBMIT_INFO)
    _poke_i32(sinfo + 40, Int32(1))
    _poke_i64(sinfo + 48, cb_slot)
    var submit = _as_fn[def(Int, Int, Int, Int) thin abi("C") -> Int32](_resolve(loader.handle, "vkQueueSubmit"))
    res = submit(queue, 1, sinfo, 0)
    if not _check(r, "vkQueueSubmit", res):
        return False
    var queue_wait = _as_fn[def(Int) thin abi("C") -> Int32](_resolve(loader.handle, "vkQueueWaitIdle"))
    res = queue_wait(queue)
    if not _check(r, "vkQueueWaitIdle", res):
        return False

    # Map the buffer and compare every byte with the clear colour.
    var map_fn = _as_fn[def(Int, Int, Int, Int, Int, Int) thin abi("C") -> Int32](_resolve(loader.handle, "vkMapMemory"))
    var unmap_fn = _as_fn[def(Int, Int) thin abi("C")](_resolve(loader.handle, "vkUnmapMemory"))
    var ptr_slot = _zeroed(8)
    res = map_fn(device, buf_mem, 0, pixel_bytes, 0, ptr_slot)
    if not _check(r, "vkMapMemory (read)", res):
        return False
    var readback = _peek_int(ptr_slot)
    var mismatches = 0
    for i in range(pixel_bytes):
        if Int(_peek_u8(readback + i)) != _expected(i % 4):
            mismatches += 1
    unmap_fn(device, buf_mem)
    r.mismatches = mismatches
    if mismatches != 0:
        r.message = "read-back differs from the clear colour in " + String(mismatches) + " bytes"
        return False
    return True


def clear_and_read_back(loader: VulkanLoader, width: Int, height: Int) -> ClearReadback:
    """Step V3: clear a `width` x `height` RGBA8 image, read it back, compare. Never leaks handles on failure."""
    var r = ClearReadback()
    if not loader.ok():
        r.message = "no Vulkan loader"
        return r^
    var missing = _missing_entry_point(loader)
    if missing != "":
        r.message = "missing entry point " + missing
        return r^
    var t = _Tracker()
    r.ok = _run(loader, width, height, r, t)
    _teardown(loader, t)
    return r^
