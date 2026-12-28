# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/main_queue.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Work for the main thread: a queue the event loop drains.

Upstream posts boxed closures to libdispatch's main queue (`dispatch_async_f`,
`dispatch_after_f`) through C callbacks. Mojo 1.3 has no closures, no trait objects and no
threads here, and the C callback pointer is not ported, so a job is data: a `MainJob` union
the event loop interprets. `post` and `post_after` keep upstream's order rules (a zero delay
runs as soon as the queue is drained), and `run_main_job` contains a failing job the way
`extern "C" fn run` does with `catch_unwind`: the failure is reported and the queue goes on.
"""


union MainJob(Copyable):
    """What a queued job does when the event loop runs it."""
    case Add(Int)
    case Fail(String)


def dispatch_delta_ns(delay_ns: Int128) -> Int64:
    """Converts a non-negative delay in nanoseconds into a saturating `dispatch_time` delta."""
    if delay_ns > Int128(9223372036854775807):
        return Int64(9223372036854775807)
    if delay_ns < 0:
        return 0
    return Int64(delay_ns)


def run_main_job(job: MainJob, mut tally: Int) -> Bool:
    """Runs one job; returns False (and reports) when it fails. Never propagates the failure."""
    match job:
        case MainJob.Add(n):
            tally += n
            return True
        case MainJob.Fail(message):
            print("rune: main-queue job panicked:", message)
            return False


struct MainQueue(Movable):
    """FIFO of jobs for the main thread, with optional due times in nanoseconds."""
    var jobs: List[MainJob]
    var due_ns: List[Int128]

    def __init__(out self):
        self.jobs = List[MainJob]()
        self.due_ns = List[Int128]()

    def post(mut self, var job: MainJob):
        """Run `job` on the next drain (`on_main`)."""
        self.jobs.append(job^)
        self.due_ns.append(Int128(0))

    def post_after(mut self, now_ns: Int128, delay_ns: Int128, var job: MainJob):
        """Run `job` once `delay_ns` has passed (`on_main_after`); zero delay means now."""
        if delay_ns <= 0:
            self.post(job^)
            return
        self.jobs.append(job^)
        self.due_ns.append(now_ns + delay_ns)

    def drain(mut self, now_ns: Int128, mut tally: Int) -> Int:
        """Runs every job that is due, in order, each exactly once. Returns how many ran."""
        var ran = 0
        var keep_jobs = List[MainJob]()
        var keep_due = List[Int128]()
        for i in range(len(self.jobs)):
            if self.due_ns[i] <= now_ns:
                _ = run_main_job(self.jobs[i].copy(), tally)
                ran += 1
            else:
                keep_jobs.append(self.jobs[i].copy())
                keep_due.append(self.due_ns[i])
        self.jobs = keep_jobs^
        self.due_ns = keep_due^
        return ran
