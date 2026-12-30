"""Step V1 check: Vulkan loader opens, `vkCreateInstance` returns VK_SUCCESS, one or more devices.

Run: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port crates/rune_gpu/tests/test_vulkan_instance.mojo
On macOS, MoltenVK must be findable by dlopen (e.g. DYLD_LIBRARY_PATH). On Linux, the
container needs an ICD (Mesa lavapipe). A missing loader or driver is reported, not hidden.
"""

from rune_gpu.vulkan.loader import VulkanLoader, probe_instance


def main() raises:
    var loader = VulkanLoader()
    if not loader.ok():
        print("V1: Vulkan loader not found")
        raise Error("V1 failed: no Vulkan loader")

    var probe = probe_instance(loader)
    print("create=", probe.create_result, " enumerate=", probe.enumerate_result, " devices=", probe.device_count)
    if probe.create_result != 0:
        raise Error("V1 failed: vkCreateInstance returned " + String(probe.create_result))
    if probe.enumerate_result != 0 or probe.device_count < 1:
        raise Error("V1 failed: no physical device")
    print("V1 PASS")
