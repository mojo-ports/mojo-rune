# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shell/src/popup/wayland/wire/keymap.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Wayland wire keymap translation for popups (part 120.19). Marker stub only.

Status: markers only. The 788-line keymap.rs body is not ported because its imports are
unported. Each marker below names the providing part and its state at 2026-12-28.

Markers (upstream import -> providing part):
- crate::input::key_table::mods_from_keys -> 89.22 (rune-el, Codex dir, open)
- crate::shortcuts::us_char -> 89.22 (rune-el shortcuts/keys, Codex dir, open)
- crate::window::consumed_from -> rune-el runtime_pods (Codex dir, open)
- crate::input::xkb_mods::{ResolvedModMasks, resolve_keymap_masks} -> 116.28 (rune-host, open)
- crate::platform::layer_shell::{modifier_keysym, named_keysym, xkb} -> 128.8 (rune-host Linux, open)
- crate::platform::layer_shell_machine::compose_cache -> 128.4 (open)
- crate::platform::layer_shell_machine::keyboard, keymap_cache -> 128.5 (open)
- crate::{Key, KeyEvent, KeyModifierState, Modifier, Mods, PhysicalKeyCode} -> rune_core keys (ported)
"""
