//! One value per run. The host owns timers and native actions, and acknowledges
//! the exact step it started. No callback can resume a finished workflow.
#[repr(C)]
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Workflow {
    pub count: u32,
    pub index: u32,
    pub phase: u32,
    pub waited_ms: u32,
}

const READY: u32 = 0;
const OPENING: u32 = 1;
const WAITING: u32 = 2;
const COMPLETE: u32 = 3;
const FAILED: u32 = 4;
const CANCELLED: u32 = 5;
const INVALID: u32 = 6;

pub const MAX_STEPS: u32 = 32;
pub const MAX_DELAY_MS: u32 = 30_000;
pub const MAX_TOTAL_MS: u32 = 120_000;

impl Workflow {
    pub fn advance(mut self, event: u32, index: u32, delay: u32) -> Self {
        if (COMPLETE..=INVALID).contains(&self.phase) {
            return self;
        }
        if self.phase > INVALID
            || !(1..=MAX_STEPS).contains(&self.count)
            || index != self.index
            || index >= self.count
            || self.waited_ms > MAX_TOTAL_MS
            || (event != 0 && delay != 0)
        {
            self.phase = INVALID;
            return self;
        }
        self.phase = match (self.phase, event) {
            // A single-step trial may consist of a wait. Full commands are
            // checked separately and can never end with a wait.
            (READY, 0) if delay == 0 => OPENING,
            (READY, 0)
                if delay <= MAX_DELAY_MS
                    && self.waited_ms + delay <= MAX_TOTAL_MS
                    && (self.count == 1 || index + 1 < self.count) =>
            {
                self.waited_ms += delay;
                WAITING
            }
            (OPENING | WAITING, 1) => {
                self.index += 1;
                if self.index == self.count {
                    COMPLETE
                } else {
                    READY
                }
            }
            (OPENING | WAITING, 2) => FAILED,
            (_, 3) => CANCELLED,
            _ => INVALID,
        };
        self
    }
}
