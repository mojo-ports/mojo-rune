# Ported from Rune (https://github.com/anomalyco/rune), crates/rune/src/states.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Facade for rune_el states (step 129.68). The Rust file is the glob re-export `pub use rune_el::states::*;`.
# Mojo 1.3 has no `pub use`, so the public names are imported here explicitly:
# StateAccess, StateRef. States, StatesRef and the downcast helpers are doc(hidden) and not ported.
"""State access types re-exported for `rune.states`. Importing this module starts nothing."""

from rune_el.states import StateAccess, StateRef
