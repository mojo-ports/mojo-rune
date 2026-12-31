"""Step V3 check: Vulkan clear-colour render to a 16 x 8 RGBA8 image, read back, every byte compared.

Run: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port crates/rune_gpu/tests/test_vulkan_clear.mojo
If no Vulkan loader can be opened, the test prints a skip message and exits 0.
A loader that opens but reports no device or fails a call, or any pixel that differs from the
clear colour, is a failure.
On macOS the loader is libvulkan.1.dylib or libMoltenVK.dylib (set RUNE_VULKAN_LIB to override).
Windows branch: untested on Windows (no Vulkan driver in the guest VM).
"""

from rune_gpu.vulkan.clear import clear_and_read_back
from rune_gpu.vulkan.loader import VulkanLoader


def main() raises:
    var loader = VulkanLoader()
    if not loader.ok():
        print("V3 SKIPPED: no Vulkan loader found (tried libvulkan.1.dylib, libMoltenVK.dylib; set RUNE_VULKAN_LIB to a path). Not a failure.")
        return

    var r = clear_and_read_back(loader, 16, 8)
    print("devices=", r.device_count, " queue_family=", r.queue_family, " size=", r.width, "x", r.height, " mismatched_bytes=", r.mismatches)
    if not r.ok:
        raise Error("V3 failed: " + r.message)
    print("V3 PASS: 16 x 8 RGBA8 clear read back on a real Vulkan device, every byte equals the clear colour")
