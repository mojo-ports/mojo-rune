# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-present/src/timing/worker.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Present worker: offloads one job at a time, runs inline after a panic.

Deviations (no threads, channels, closures or unwinding):
- The worker thread is simulated deterministically. A job is `(id, panics)`; `run` stores it (state Busy) and the
  simulated thread executes it implicitly inside `wait()` / `drop_worker()`, appending
  `(id, on_caller=False)` to `log`. An inline job appends `(id, True)` at once.
- A panic (`resume_unwind`) is returned: `run`, `wait`, `drop_worker` return `Optional[Int]` holding the id
  of the job that panicked into that call.
- OS SEAM: the real thread (std::thread / pthread with a QoS class) and `spawn_with_init(on_start)` are left out;
  `spawn()` always succeeds. Wire a real thread by driving `take_job`/`finish_job` from it.
- `Effects<Effect::Recv>` is reduced to `step`'s Bool return (true = Recv).
"""

comptime W_IDLE: Int = 0
comptime W_BUSY: Int = 1
comptime W_INLINE: Int = 2

comptime EV_WAIT: Int = 0
comptime EV_SENT: Int = 1
comptime EV_PANICKED: Int = 2
comptime EV_CLOSE: Int = 3


def step(mut state: Int, event: Int) -> Bool:
    """`step`; returns whether the `Recv` effect is emitted."""
    var recv = False
    if state == W_BUSY and event == EV_WAIT:
        recv = True
        state = W_IDLE
    elif state == W_IDLE and event == EV_SENT:
        state = W_BUSY
    elif event == EV_PANICKED or event == EV_CLOSE:
        state = W_INLINE
    return recv


struct PresentWorker(Copyable):
    var state: Int
    var job_id: Int
    var job_panics: Bool
    var log_id: List[Int]
    var log_on_caller: List[Bool]
    var closed: Bool

    def __init__(out self):
        self.state = W_IDLE
        self.job_id = 0
        self.job_panics = False
        self.log_id = List[Int]()
        self.log_on_caller = List[Bool]()
        self.closed = False

    @staticmethod
    def spawn() -> PresentWorker:
        return PresentWorker()

    def is_busy(self) -> Bool:
        return self.state == W_BUSY

    def is_inline(self) -> Bool:
        return self.state == W_INLINE

    def _run_job(mut self, id: Int, panics: Bool, on_caller: Bool) -> Optional[Int]:
        self.log_id.append(id)
        self.log_on_caller.append(on_caller)
        if panics:
            return Optional[Int](id)
        return Optional[Int]()

    def run(mut self, id: Int, panics: Bool = False) -> Optional[Int]:
        var p = self.wait()
        if p:
            return p
        if self.state != W_IDLE:
            return self._run_job(id, panics, True)
        self.job_id = id
        self.job_panics = panics
        _ = step(self.state, EV_SENT)
        return Optional[Int]()

    def wait(mut self) -> Optional[Int]:
        var recv = step(self.state, EV_WAIT)
        if recv:
            var r = self._run_job(self.job_id, self.job_panics, False)
            if r:
                _ = step(self.state, EV_PANICKED)
                return r
        return Optional[Int]()

    def drop_worker(mut self) -> Optional[Int]:
        var p = Optional[Int]()
        if self.state == W_BUSY:
            p = self.wait()
        _ = step(self.state, EV_CLOSE)
        self.closed = True
        return p
