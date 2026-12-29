# Port runtime helper (no upstream file).
#
# Worked template: a handler that takes a `mut` argument (Rust: FnMut(&mut Ctx)).
#
# Mojo 1.3 cannot store a function type with a `mut` argument in a struct field
# (see fn.mojo for what is blocked), so the handler set is closed: one enum case
# per handler, and a `match` in one place runs it. Copy this shape into the crate
# that owns the handlers. Use this only when the handler set is known up front.

from std.testing import assert_equal


struct Ctx(Movable):
    var total: Int

    def __init__(out self):
        self.total = 0


enum Handler(Copyable, ImplicitlyCopyable):
    case AddOne
    case Double


def run(h: Handler, mut ctx: Ctx):
    match h:
        case Handler.AddOne:
            ctx.total += 1
        case Handler.Double:
            ctx.total *= 2


def main() raises:
    var ctx = Ctx()
    run(Handler.AddOne, ctx)
    run(Handler.Double, ctx)
    run(Handler.AddOne, ctx)
    assert_equal(ctx.total, 3)
    print("fn_template ok:", ctx.total)
