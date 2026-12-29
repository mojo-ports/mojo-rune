from rune_core.lazy.mod import Waker
from rune_core.task.queue import Queue
from rune_core.task.reply import ReplyError, ReplyState, reply_channel


def state_text(state: ReplyState) -> String:
    if state == ReplyState.Pending:
        return "Pending"
    if state == ReplyState.Ready:
        return "Ready"
    return "Closed"


def error_text(error: ReplyError) -> String:
    if error == ReplyError.Disconnected:
        return "Disconnected"
    return "Panicked"


def main():
    var queue = Queue[Int32]()
    var first = queue.send(1)
    var second = queue.send(2)
    print("queue accepted=" + String(Int(first.accepted)) + String(Int(second.accepted)), "pending=" + String(queue.pending()))
    queue.close()
    var rejected = queue.send(3)
    print("queue rejected=" + String(rejected.returned.value()), "next=" + String(queue.take().value()), "next=" + String(queue.take().value()), "drained=" + String(Int(queue.is_drained())))

    var waker = Waker()
    var wakes = waker.copy()
    var (sender, reply) = reply_channel[Int32](Optional[Waker](waker.copy()))
    print("reply initial=" + state_text(reply.state()), "wakes=" + String(wakes.fires()))
    reply.mark_submitted()
    _ = sender.send(42)
    var delivered = reply.take()
    print("reply delivered=" + state_text(ReplyState.Ready), "wakes=" + String(wakes.fires()), "value=" + String(delivered.value().as_value().value()))
    print("reply taken=" + state_text(reply.state()), "wakes=" + String(wakes.fires()), "empty=" + String(Int(not reply.take())))

    var blocked_waker = Waker()
    var blocked_wakes = blocked_waker.copy()
    var (blocked_sender, blocked_reply) = reply_channel[Int32](Optional[Waker](blocked_waker.copy()))
    _ = blocked_sender.disconnect()
    print("reply disconnect-before-submit=" + state_text(blocked_reply.state()), "wakes=" + String(blocked_wakes.fires()))
    blocked_reply.mark_submitted()
    var blocked = blocked_reply.take()
    print("reply disconnect-submitted=" + state_text(ReplyState.Ready), "wakes=" + String(blocked_wakes.fires()), "error=" + error_text(blocked.value().as_error().value()))

    var fast_waker = Waker()
    var fast_wakes = fast_waker.copy()
    var (fast_sender, fast_reply) = reply_channel[Int32](Optional[Waker](fast_waker.copy()))
    _ = fast_sender.send(9)
    fast_reply.mark_submitted()
    print("reply fast-before-submit=" + state_text(fast_reply.state()), "wakes=" + String(fast_wakes.fires()))
