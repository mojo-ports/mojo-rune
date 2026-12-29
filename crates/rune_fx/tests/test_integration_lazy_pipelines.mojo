# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-fx/tests/integration/lazy_pipelines.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# MARKERS (need a rune_gpu device and FxRenderer pipeline construction; not run here):
#   pipelines_are_built_for_what_frames_draw   (rune_gpu device)
#   supported_accepts_real_adapter_and_matches_new   (rune_gpu adapter)
#   with_pipeline_cache_accepts_none_and_gpu_cache   (rune_gpu device, pipeline cache)

from std.testing import TestSuite


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
