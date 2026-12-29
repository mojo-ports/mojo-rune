# DEFERRED (part 133.2): headless_tests.rs (14 tests) drives the El/Runtime framework and the controls, listbox, tabs, popover and menu parts, none ported yet.
from std.testing import TestSuite


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
