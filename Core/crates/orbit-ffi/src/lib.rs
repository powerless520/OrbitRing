use orbit_core::{
    profile::{self, Mode},
    Sample, State,
};
use std::panic::catch_unwind;

#[no_mangle]
pub extern "C" fn orbit_abi_version() -> u32 {
    3
}

/// Bounded UTF-8 transport. No heap allocation crosses the ABI.
///
/// # Safety
/// Input must be readable for len bytes. For nonzero capacity, output must be
/// writable for capacity bytes and disjoint from input until the call returns.
#[no_mangle]
pub unsafe extern "C" fn orbit_v1_config(
    op: u32,
    input: *const u8,
    len: u32,
    output: *mut u8,
    capacity: u32,
) -> i32 {
    if input.is_null() || len == 0 || (capacity > 0 && output.is_null()) {
        return -1;
    }
    if len as usize > profile::LOCAL_LIMIT {
        return -3;
    }
    catch_unwind(|| {
        // SAFETY: caller owns the input for this synchronous call, length bounded above.
        let bytes = unsafe { std::slice::from_raw_parts(input, len as usize) };
        let result = match op {
            1 => profile::convert(bytes, Mode::ImportWindows),
            2 => profile::convert(bytes, Mode::ImportMac),
            3 => profile::convert(bytes, Mode::ExportPortable),
            4 => profile::unique_name(bytes),
            _ => return -2,
        };
        let data = match result {
            Ok(data) => data,
            Err(profile::Error::Invalid) => return -1,
            Err(profile::Error::Unsupported) => return -2,
            Err(profile::Error::TooLarge) => return -3,
        };
        if capacity > 0 {
            if data.len() > capacity as usize {
                return -4;
            }
            // SAFETY: caller provides a separate buffer and we checked the extent.
            unsafe { std::ptr::copy_nonoverlapping(data.as_ptr(), output, data.len()) };
        }
        data.len() as i32
    })
    .unwrap_or(-1)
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
fn config_buffers() {
    let input = br#"["A","a"]"#;
    let mut output = [0xAA; 6];
    let mut call = |op, cap| unsafe {
        orbit_v1_config(
            op,
            input.as_ptr(),
            input.len() as u32,
            output.as_mut_ptr(),
            cap,
        )
    };
    assert_eq!(call(4, 0), 5);
    assert_eq!(call(4, 4), -4);
    assert_eq!(call(99, 6), -2);
    assert_eq!(call(1, 6), -1);
    assert_eq!(output, [0xAA; 6]);
    assert_eq!(
        unsafe {
            orbit_v1_config(
                4,
                input.as_ptr(),
                input.len() as u32,
                output.as_mut_ptr(),
                5,
            )
        },
        5
    );
    assert_eq!(&output[..5], b"A (2)");
    assert_eq!(output[5], 0xAA);
}

#[test]
fn abi_contract() {
    assert_eq!(std::mem::size_of::<State>(), 56);
    assert_eq!(std::mem::size_of::<Sample>(), 64);
    assert_eq!(orbit_abi_version(), 3);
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
