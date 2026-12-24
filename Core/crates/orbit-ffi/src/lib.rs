use orbit_core::{Sample, State};
use std::panic::catch_unwind;

#[no_mangle]
pub extern "C" fn orbit_abi_version() -> u32 {
    2
}

#[no_mangle]
pub extern "C" fn orbit_v1_direction(dx: f64, dy: f64, count: i32, previous: i32) -> i32 {
    catch_unwind(|| orbit_core::direction(dx, dy, count, previous))
        .ok()
        .flatten()
        .unwrap_or(-1)
}

#[no_mangle]
pub extern "C" fn orbit_v1_fit(
    size: f64,
    factor: f64,
    usable: f64,
    clearance: f64,
    padding: f64,
) -> f64 {
    catch_unwind(|| orbit_core::fit(size, factor, usable, clearance, padding))
        .ok()
        .flatten()
        .unwrap_or(0.)
}

#[no_mangle]
pub extern "C" fn orbit_v1_flick(ms: f64, dx: f64, dy: f64, diameter: f64) -> u32 {
    catch_unwind(|| orbit_core::flick(ms, dx, dy, diameter)).unwrap_or(false) as u32
}

#[no_mangle]
pub extern "C" fn orbit_v2_step(layout: u64, state: State, sample: Sample) -> State {
    catch_unwind(|| state.step(layout, sample))
        .ok()
        .flatten()
        .unwrap_or(State::INVALID)
}

#[test]
fn abi_contract() {
    assert_eq!(std::mem::size_of::<State>(), 56);
    assert_eq!(std::mem::size_of::<Sample>(), 64);
    assert_eq!(orbit_abi_version(), 2);
    let sample = Sample {
        ms: 0.,
        dx: 0.,
        dy: -100.,
        travel: 100.,
        diameter: 330.,
        bounded: 0,
        shifted: 0,
        dwell_ms: 250,
        turn_angle: 0,
        turn_distance: 44.,
    };
    assert_eq!(orbit_v2_step(0, State::default(), sample), State::INVALID);
    assert_eq!(
        orbit_v2_step(0x010104, State::default(), sample).open_ms,
        250.
    );
}
