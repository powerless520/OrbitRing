#pragma once
#include <stdint.h>

typedef struct {
    double last_ms, open_ms;
    int32_t root, branch, leaf;
    uint32_t returned;
    double anchor_x, anchor_y;
    uint64_t turned;
} OrbitState;

typedef struct {
    double ms, dx, dy, travel, diameter;
    uint32_t bounded, shifted, dwell_ms, turn_angle;
    double turn_distance;
} OrbitInput;

typedef struct {
    uint32_t count, index, phase, waited_ms;
} OrbitWorkflow;

// phase: 0 ready, 1 opening, 2 waiting, 3 complete, 4 failed, 5 cancelled, 6 invalid.
// event: 0 begin (delay_ms > 0 for wait), 1 success, 2 failure, 3 cancel.
OrbitWorkflow orbit_v1_workflow(OrbitWorkflow state, uint32_t event, uint32_t index, uint32_t delay_ms);
uint32_t orbit_abi_version(void);
// UTF-8 bytes, no terminator. Input and output are borrowed, non-overlapping.
// 1 Windows import, 2 Mac import, 3 portable export, 4 unique name.
// 5 read plugin file, 6 encode manifest, 7 plan command. Plugin errors
// -10 metadata, -11 command, -12 step, -13 duration, -14 unavailable.
// Optional operation 11: [[terms...],[title,spelling,initials,aliases],...] => ranked indexes (max 60).
// Optional v4 extension: 8 read scene v1, 9 encode scene v1, 10 unique scene name.
// -20 name, -21 text, -22 step count, -23 wait budget or trailing wait,
// -31..-62 invalid step 1..32. Probe 10 with ["A","a"] before enabling 8..10.
// Optional operation 12: preflight [-2 disabled, -1 missing, 0 ready, positive wait ms].
// Returns one-based ordered steps OR negative issue numbers only. Probe [0,-1] => [-2].
// Workflow limits: 32 steps, 30000 ms each, 120000 total.
// Local automation (JSON tuples in, ASCII decimal out):
// 20 [condition,ok,output,pattern] -> run; 21 [successes,failures] -> allow delivery;
// 22 [failure policy,retries left] -> effective policy; 23 [mode,prefill,count] -> parallel end.
// Probe before using the library for any real settings. Older v4 libraries lack these operations.
// Returns length (capacity 0 queries it), or -1 invalid, -2 unsupported,
// -3 too large, -4 insufficient space. Failures never write partial data.
int32_t orbit_v1_config(uint32_t op, const uint8_t *input, uint32_t len,
                        uint8_t *output, uint32_t capacity);
int32_t orbit_v1_direction(double dx, double dy, int32_t count, int32_t previous);
double orbit_v1_fit(double size, double factor, double usable, double clearance, double padding);
uint32_t orbit_v1_flick(double ms, double dx, double dy, double diameter);
OrbitState orbit_v2_step(uint64_t layout, OrbitState state, OrbitInput input);
// Optional v4 extension. Borrow non-overlapping, aligned state and input for one call.
void orbit_v2_update(uint64_t layout, OrbitState *state, const OrbitInput *input);
