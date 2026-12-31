"""Step V2 check: Vulkan device, queue and a 1 KiB buffer round trip (write, unmap, map, read back).

Run: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port crates/rune_gpu/tests/test_vulkan_device.mojo
If no Vulkan loader can be opened, the test prints a skip message and exits 0.
A loader that opens but reports no device or fails a call is a failure.
On macOS the loader is libvulkan.1.dylib or libMoltenVK.dylib (set RUNE_VULKAN_LIB to override).
Windows branch: untested on Windows (no Vulkan driver in the guest VM).
"""

from rune_gpu.vulkan.device import buffer_round_trip
from rune_gpu.vulkan.loader import VulkanLoader


def main() raises:
    var loader = VulkanLoader()
    if not loader.ok():
        print("V2 SKIPPED: no Vulkan loader found (tried libvulkan.1.dylib, libMoltenVK.dylib; set RUNE_VULKAN_LIB to a path). Not a failure.")
        return

    var r = buffer_round_trip(loader, 1024)
    print("devices=", r.device_count, " queue_family=", r.queue_family, " memory_type=", r.memory_type, " buffer_bytes=", r.buffer_size, " mismatches=", r.mismatches)
    if not r.ok:
        raise Error("V2 failed: " + r.message)
    print("V2 PASS: 1 KiB buffer round trip on a real Vulkan device")
