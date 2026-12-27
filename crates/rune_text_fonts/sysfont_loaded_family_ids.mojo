# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/loaded_files.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

def extend_cached_family_ids(cached: List[UInt32], added: List[UInt32]) -> List[UInt32]:
    if not added:
        return cached.copy()
    var ids = List[UInt32](capacity=len(cached) + len(added))
    for id in cached:
        ids.append(id)
    for id in added:
        ids.append(id)
    sort(ids)
    var unique = List[UInt32](capacity=len(ids))
    for id in ids:
        if not unique or unique[len(unique) - 1] != id:
            unique.append(id)
    return unique^
