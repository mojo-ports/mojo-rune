# Golden driver for the public Selector API; matches golden/selector/main.rs.
from std.collections import Optional
from rune_core.selector.inner import SelectorRuntime
from rune_core.selector.mod import Selector
from rune_core.tracked.mod import Tracked
from rune_port_rt.dyn_fn import DynFn1Mut1Raises, DynFn2Raises


@fieldwise_init
struct OpaqueValue(Copyable):
    var value: Int


def opaque_equal(a: OpaqueValue, b: OpaqueValue) -> Bool:
    return a.value == b.value


def tf(value: Bool) -> String:
    return "true" if value else "false"


def main() raises:
    var runtime = SelectorRuntime()
    var source = Tracked[Int](4, runtime.tracked)
    var source_ptr = Pointer(to=source)

    def read_source(unit: NoneType, mut ctx: SelectorRuntime) raises {var source_ptr} -> Int:
        return source_ptr[].get(ctx.tracked)

    var computed = Selector[Int].computed(
        runtime, DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](read_source)
    )
    var first = computed.read(runtime)
    print("computed first=" + String(first.get()) + " rev=" + String(computed.revision()) + " evals=" + String(computed.evaluations()))
    var cached = computed.read(runtime)
    print("computed cache=" + String(cached.get()) + " rev=" + String(computed.revision()) + " evals=" + String(computed.evaluations()))
    source.touch(runtime.tracked)
    var cutoff = computed.read(runtime)
    print("computed cutoff=" + String(cutoff.get()) + " rev=" + String(computed.revision()) + " evals=" + String(computed.evaluations()) + " cutoffs=" + String(computed.cutoffs()))
    computed.clear(runtime)
    print("computed clear rev=" + String(computed.revision()) + " dirty=" + tf(computed.is_dirty(runtime)))

    var ad_hoc = Selector[Int].new(runtime)
    def nine(unit: NoneType, mut ctx: SelectorRuntime) -> Int:
        return 9

    var a = ad_hoc.get_or_compute_eq(
        runtime, "same-key", DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](nine)
    )
    print("adhoc first=" + String(a.get()) + " rev=" + String(ad_hoc.revision()) + " evals=" + String(ad_hoc.evaluations()))
    var b = ad_hoc.get_or_compute_eq(
        runtime, "same-key", DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](nine)
    )
    print("adhoc cached=" + String(b.get()) + " rev=" + String(ad_hoc.revision()) + " evals=" + String(ad_hoc.evaluations()))
    var c = ad_hoc.get_or_compute_eq(
        runtime, "different-key", DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](nine)
    )
    print("adhoc switch=" + String(c.get()) + " rev=" + String(ad_hoc.revision()) + " evals=" + String(ad_hoc.evaluations()) + " same_arc=" + tf(a.ptr_eq(c)))

    var custom = Selector[OpaqueValue].new(runtime)
    def three(unit: NoneType, mut ctx: SelectorRuntime) -> OpaqueValue:
        return OpaqueValue(3)

    var first_custom = custom.get_with_eq(
        runtime,
        DynFn1Mut1Raises[NoneType, SelectorRuntime, OpaqueValue](three),
        DynFn2Raises[OpaqueValue, OpaqueValue, Bool](opaque_equal),
    )
    print("custom first=" + String(first_custom.get().value) + " rev=" + String(custom.revision()))
    custom.invalidate(runtime)
    var second_custom = custom.get_with_eq(
        runtime,
        DynFn1Mut1Raises[NoneType, SelectorRuntime, OpaqueValue](three),
        DynFn2Raises[OpaqueValue, OpaqueValue, Bool](opaque_equal),
    )
    print("custom cutoff=" + String(second_custom.get().value) + " rev=" + String(custom.revision()) + " evals=" + String(custom.evaluations()) + " cutoffs=" + String(custom.cutoffs()))

    var named = Selector[Int].computed_named(
        runtime,
        "twelve",
        DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](nine),
    )
    var _ = named.read(runtime)
    var invalidator = named.invalidator()
    var _ = invalidator.invalidate(runtime)
    print("invalidate alive=" + tf(invalidator.is_alive(runtime)) + " dirty=" + tf(named.is_dirty(runtime)))
    named.release(runtime)
    print("release alive=" + tf(invalidator.is_alive(runtime)) + " invalidate=" + tf(invalidator.invalidate(runtime)))

    var child_source = Tracked[Int](5, runtime.tracked)
    var child_source_ptr = Pointer(to=child_source)
    def child_value(unit: NoneType, mut ctx: SelectorRuntime) raises {var child_source_ptr} -> Int:
        return child_source_ptr[].get(ctx.tracked)

    var child = Selector[Int].computed(
        runtime, DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](child_value)
    )
    var child_ptr = Pointer(to=child)
    def parent_value(unit: NoneType, mut ctx: SelectorRuntime) raises {var child_ptr} -> Int:
        var _ = child_ptr[].revalidate(ctx)
        return 99

    var parent = Selector[Int].computed(
        runtime, DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](parent_value)
    )
    var p = parent.read(runtime)
    print("revalidate parent=" + String(p.get()) + " deps=" + String(parent.dep_count()) + " changed=" + tf(parent.revalidate(runtime)) + " child_rev=" + String(child.revision()))
    var _ = child_source.set(7, runtime.tracked)
    var value = child.read(runtime)
    print("child direct=" + String(value.get()) + " rev=" + String(child.revision()) + " parent_evals=" + String(parent.evaluations()))

    var nested_source = Tracked[Int](5, runtime.tracked)
    var nested_source_ptr = Pointer(to=nested_source)
    def nested_child_compute(unit: NoneType, mut ctx: SelectorRuntime) raises {var nested_source_ptr} -> Int:
        return nested_source_ptr[].get(ctx.tracked)

    var nested_child = Selector[Int].computed(
        runtime, DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](nested_child_compute)
    )
    var nested_child_ptr = Pointer(to=nested_child)
    def nested_parent_compute(
        unit: NoneType, mut ctx: SelectorRuntime
    ) raises {var nested_child_ptr} -> Int:
        var nested_value = nested_child_ptr[].read(ctx)
        return nested_value.get()

    var nested_parent = Selector[Int].computed(
        runtime, DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](nested_parent_compute)
    )
    var nested_first = nested_parent.read(runtime)
    print("nested initial=" + String(nested_first.get()) + " parent_deps=" + String(nested_parent.dep_count()) + " parent_evals=" + String(nested_parent.evaluations()))
    nested_source.touch(runtime.tracked)
    var nested_equal_changed = nested_parent.revalidate(runtime)
    print("nested equal parent_dirty=" + tf(nested_equal_changed) + " child_rev=" + String(nested_child.revision()) + " child_cutoffs=" + String(nested_child.cutoffs()) + " parent_evals=" + String(nested_parent.evaluations()))
    var _ = nested_source.set(7, runtime.tracked)
    var nested_changed = nested_parent.revalidate(runtime)
    var nested_second = nested_parent.read(runtime)
    print("nested changed parent_dirty=" + tf(nested_changed) + " parent=" + String(nested_second.get()) + " child_rev=" + String(nested_child.revision()) + " parent_evals=" + String(nested_parent.evaluations()))
