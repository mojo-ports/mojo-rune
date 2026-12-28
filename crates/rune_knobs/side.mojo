# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-knobs/src/side.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Side panel helpers that need no UI element tree.

Only `INSET` and `section_key` are ported. The `side`, `side_closed`, `side_inner`, `panel`,
`filter`, `about` and `took` builders need `rune::El` (step 129.68), `KnobsLens` (step 150.3),
`Knobs` (step 150.5) and the `Tx` handler type, so they are deferred."""

comptime INSET: Float32 = 12.0


def section_key(i: Int) -> String:
    """The stable key of section `i` in the side panel."""
    return String("knobs-sec-") + String(i)


# Deferred: node_key needs Group (lib.mojo, step 150.5) and the Node enum (tree.mojo is ported,
# but Group is not). The side builders are deferred as listed in the module docstring.
