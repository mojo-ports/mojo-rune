# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-knobs/src/lens.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Type-erased `Knobs` lens. Nothing is ported yet: every part of lens.rs needs the rune facade
(step 129.68) or a Rust feature Mojo 1.3 lacks, so the module holds only these markers.

The upstream file has 110 source lines and no tests, so there is no golden output to match.

- `KnobsLens` (Rc<dyn KnobsLensOps> over a typed `fn(&mut S) -> &mut Knobs`): needs trait objects
  and `Rc`, which Mojo 1.3 lacks; a redesign is needed (for example a concrete accessor struct
  per app, or an index into a state table).
- `KnobsLens::press`, `hover`, `key`, `drag`, `pointer`: take `impl Fn` closures and build
  `TxHandler`, `BoolHandler`, `KeyHandler`, `DragHandler`, `PointerHandler`. They need closures
  (not in Mojo 1.3) and rune::Tx, rune::KeyEvent, rune::PointerEvent (step 129.68).
- `KnobsLens::edit`: returns `EditLens` for `rune::TextEdit` (step 129.68).
- `StateAccess`, `assert_state`, `get_mut`: need rune::StateAccess (step 129.68).
- `pin_edit`: a Rust lifetime helper for `edit`; it goes with `edit`.

Consumers that wait on this module: view.mojo (layer, overlay, inline, head, floating_panel),
side.mojo, side_list.mojo, menu/view.mojo and rows.mojo (steps 150.5 and 150.6)."""
