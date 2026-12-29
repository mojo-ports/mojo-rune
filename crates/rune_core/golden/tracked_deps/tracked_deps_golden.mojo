from rune_core.tracked.deps import (
    DepStore,
    DepsCheck,
    RecordedDep,
    all_deps_hold,
    check_deps_inline,
    dedup_deps,
)


def emit_check(label: String, check: DepsCheck):
    match check:
        case DepsCheck.Hold():
            print(label, "hold")
        case DepsCheck.Missed(id, rev):
            print(label, "missed", id, rev)
        case DepsCheck.NeedsPull():
            print(label, "needs_pull")


def lower(value: Bool) -> String:
    return "true" if value else "false"


def main():
    var store = DepStore()
    store.register(9, 2)
    store.register(4, 7)
    store.register(12, 1)
    var dedup = List[RecordedDep]()
    dedup.append(RecordedDep(9, 2))
    dedup.append(RecordedDep(4, 7))
    dedup.append(RecordedDep(9, 5))
    dedup.append(RecordedDep(4, 3))
    dedup.append(RecordedDep(12, 1))
    dedup_deps(dedup)
    print("dedup", len(dedup))
    for dep in dedup:
        print(dep.id(), dep.rev())

    var deps = List[RecordedDep]()
    deps.append(RecordedDep(9, 2))
    deps.append(RecordedDep(4, 7))
    var epoch = (UInt64(3), UInt64(11))
    emit_check("clean", check_deps_inline(deps, store, epoch))
    print(
        "verified",
        lower(deps[0].is_verified_at(store, epoch)),
        lower(deps[1].is_verified_at(store, epoch)),
        lower(all_deps_hold(deps, store)),
    )

    store.set_revision(9, 3)
    emit_check("changed", check_deps_inline(deps, store, epoch))

    store.register(22, 1)
    store.mark_needs_pull(22)
    var needs_pull = List[RecordedDep]()
    needs_pull.append(RecordedDep(22, 1))
    emit_check("pull", check_deps_inline(needs_pull, store, epoch))

    var dropped = RecordedDep(30, 8)
    store.register(30, 8)
    store.release(30)
    print("dropped", lower(dropped.holds(store)))
    var dropped_list = List[RecordedDep]()
    dropped_list.append(dropped)
    emit_check("dropped_inline", check_deps_inline(dropped_list, store, epoch))

    store.register(101, 4)
    store.register(102, 9)
    var inputs = List[Tuple[UInt64, UInt64]]()
    inputs.append((UInt64(101), UInt64(4)))
    store.set_dependencies(102, inputs)
    var computed_deps = List[RecordedDep]()
    computed_deps.append(RecordedDep(102, 9))
    emit_check("recursive", check_deps_inline(computed_deps, store, epoch))
    print(
        "recursive_verified",
        lower(store.is_verified_at(101, epoch)),
        lower(store.is_verified_at(102, epoch)),
    )
    store.set_revision(101, 5)
    emit_check(
        "recursive_changed",
        check_deps_inline(computed_deps, store, (UInt64(4), UInt64(11))),
    )
