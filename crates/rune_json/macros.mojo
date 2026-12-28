# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-json/src/macros.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Construction helpers in place of the declarative `json!` macro.

Deviation: Mojo has no declarative macros, so `json!` literals are built with `Value`
constructors (`Value.null()`, `Value.boolean`, `Value.int`, `Value.string`, `Value.array`,
`Value.object`) and these helpers. Upstream's `__private` functions map to them one to one.
"""

from rune_json.value import Value


def json_array(var items: List[Value]) -> Value:
    """`json!([ ... ])`."""
    return Value.array(items^)


def json_object(var keys: List[String], var items: List[Value]) -> Value:
    """`json!({ "k": v, ... })`: keys and values in insertion order."""
    return Value.object(keys^, items^)
