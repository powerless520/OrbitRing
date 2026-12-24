// Build-time ABI probe only. No runtime dependency in either application.
#[repr(C)]
pub struct Sample {
    pub elapsed_ms: u64,
    pub dx: f64,
    pub dy: f64,
    pub sector: i32,
}

#[no_mangle]
pub extern "C" fn orbit_probe_version() -> u32 {
    1
}

#[no_mangle]
pub extern "C" fn orbit_probe_sample(input: Sample) -> Sample {
    Sample {
        elapsed_ms: input.elapsed_ms.wrapping_add(1),
        dx: input.dy,
        dy: input.dx,
        sector: input.sector.wrapping_add(1),
    }
}
