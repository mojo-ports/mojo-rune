from rune_core.task.pool import KeepPolicy
from rune_core.task.pool import State
from rune_core.task.pool import WorkerAction
from rune_core.task.pool import WORKER_EXIT
from rune_core.task.pool import WORKER_TIDY
from rune_core.task.pool import worker_exit_due
from rune_core.task.pool import next_worker_action
from rune_core.task.pool import remove_job
from rune_core.task.pool_timer import TimerState
from rune_core.task.pool_timer import TimerThread
from rune_core.task.pool_timer import TimerAction
from rune_core.task.pool_timer import TIMER_STOPPED
from rune_core.task.pool_timer import TIMER_SPAWNING
from rune_core.task.pool_timer import TIMER_SPAWN_EXITED
from rune_core.task.pool_timer import TIMER_DISPATCH
from rune_core.task.pool_timer import TIMER_WAIT
from rune_core.task.pool_timer import TIMER_STOP
from rune_core.task.pool_timer import next_timer_action
from rune_core.task.pool_timer import alloc_gen
from rune_core.task.pool_timer import push_delayed
from rune_core.task.pool_timer import pop_earliest


comptime YEAR_NS: UInt64 = 1_000_000_000_000


def next_u64(mut s: UInt64) -> UInt64:
    s ^= s << 13
    s ^= s >> 7
    s ^= s << 17
    return s


def opt_text(o: Optional[UInt64]) -> String:
    if o:
        return String(o.value())
    return "none"


def action_text(a: WorkerAction) -> String:
    if a.kind == WORKER_EXIT:
        return "exit"
    if a.kind == WORKER_TIDY:
        return "tidy"
    if a.has_wait:
        return "wait:" + String(a.wait_ns)
    return "wait:none"


def keep_text(p: KeepPolicy) -> String:
    if p.explicit:
        return "explicit:" + String(p.keep)
    return "default:" + String(p.keep)


def thread_text(t: TimerThread) -> String:
    if t.kind == TIMER_STOPPED:
        return "stopped"
    if t.kind == TIMER_SPAWNING:
        return "spawning:" + String(t.id)
    if t.kind == TIMER_SPAWN_EXITED:
        return "spawn_exited:" + String(t.id)
    return "running:" + String(t.id)


def timer_action_text(a: TimerAction) -> String:
    if a.kind == TIMER_DISPATCH:
        return "dispatch"
    if a.kind == TIMER_WAIT:
        return "wait:" + String(a.wait_ns)
    return "stop"


def flag(b: Bool) -> String:
    if b:
        return "1"
    return "0"


def main():
    var rng: UInt64 = 0x9E3779B97F4A7C15
    for i in range(1000):
        var r = next_u64(rng)
        var threads = Int(r % 6)
        var keep = Int((r >> 8) % 4)
        var explicit = ((r >> 16) & 1) == 1
        var kp = KeepPolicy(explicit, keep)
        var last = next_u64(rng) % YEAR_NS
        var linger = next_u64(rng) % 20_000_000_000
        r = next_u64(rng)
        var idle_exit = Optional[UInt64]()
        if (r & 1) == 1:
            idle_exit = Optional[UInt64]((r >> 1) % 120_000_000_000)
        var exit_due = worker_exit_due(threads, kp, last, linger, idle_exit)
        r = next_u64(rng)
        var tidy_due = Optional[UInt64]()
        if (r & 1) == 1:
            tidy_due = Optional[UInt64]((r >> 1) % YEAR_NS)
        var now = next_u64(rng) % (YEAR_NS + YEAR_NS // 5)
        var action = next_worker_action(exit_due, tidy_due, now)
        print(
            "w " + String(i)
            + " threads=" + String(threads)
            + " keep=" + keep_text(kp)
            + " exit_due=" + opt_text(exit_due)
            + " tidy_due=" + opt_text(tidy_due)
            + " now=" + String(now)
            + " action=" + action_text(action)
        )

        var st = State(kp)
        st.threads = Int(next_u64(rng) % 4)
        st.spawning = Int(next_u64(rng) % 3)
        st.idle = Int(next_u64(rng) % 3)
        st.spawn_waiters = Int(next_u64(rng) % 2)
        var n_jobs = next_u64(rng) % 4
        for _ in range(Int(n_jobs)):
            r = next_u64(rng)
            _ = st.enqueue(Int32(r % 100))
        var target = next_u64(rng) % (st.next_job_id + 2)
        var removed = remove_job(st.jobs, target)
        var jobs_text = String("")
        for j in range(len(st.jobs)):
            if j > 0:
                jobs_text += ","
            jobs_text += String(st.jobs[j].id) + ":" + String(Int(st.jobs[j].payload))
        var removed_text = String("none")
        if removed:
            removed_text = String(Int(removed.value()))
        print(
            "s " + String(i)
            + " threads=" + String(st.threads)
            + " spawning=" + String(st.spawning)
            + " idle=" + String(st.idle)
            + " waiters=" + String(st.spawn_waiters)
            + " jobs=[" + jobs_text + "]"
            + " removed=" + removed_text
        )
        var notify_release = st.release_spawning()
        var keep_req = Int(next_u64(rng) % 4)
        var notify_keep = st.set_keep(keep_req)
        print(
            "k " + String(i)
            + " spawning=" + String(st.spawning)
            + " set_keep=" + String(keep_req)
            + " notify_release=" + flag(notify_release)
            + " notify_keep=" + flag(notify_keep)
            + " keep=" + String(st.keep_count())
        )

        var tm = TimerState()
        tm.next_gen = next_u64(rng) % 1000
        r = next_u64(rng)
        var tid = (r >> 2) % 7
        var kind = Int(r % 4)
        if kind == 0:
            tm.thread = TimerThread(TIMER_STOPPED, tid)
        elif kind == 1:
            tm.thread = TimerThread(TIMER_SPAWNING, tid)
        elif kind == 2:
            tm.thread = TimerThread(TIMER_SPAWN_EXITED, tid)
        else:
            tm.thread = TimerThread(3, tid)
        var n_timers = next_u64(rng) % 4
        for _ in range(Int(n_timers)):
            var due = next_u64(rng) % YEAR_NS
            var payload = Int32(next_u64(rng) % 100)
            push_delayed(tm, due, payload)
        r = next_u64(rng)
        var next_due = Optional[UInt64]()
        if (r & 1) == 1:
            next_due = Optional[UInt64]((r >> 1) % YEAR_NS)
        r = next_u64(rng)
        var linger_due = Optional[UInt64]()
        if (r & 1) == 1:
            linger_due = Optional[UInt64]((r >> 1) % YEAR_NS)
        var t_action = next_timer_action(next_due, now, linger_due)
        var gen = alloc_gen(tm)
        var popped_text = String("none")
        var popped = pop_earliest(tm)
        if popped:
            var job = popped.value()
            popped_text = String(job.due) + ":" + String(job.seq) + ":" + String(Int(job.payload))
        print(
            "t " + String(i)
            + " next_due=" + opt_text(next_due)
            + " linger_due=" + opt_text(linger_due)
            + " action=" + timer_action_text(t_action)
            + " gen=" + String(gen)
            + " popped=" + popped_text
            + " pending=" + String(len(tm.pending))
            + " next_seq=" + String(tm.next_seq)
            + " next_gen=" + String(tm.next_gen)
            + " thread=" + thread_text(tm.thread)
        )
