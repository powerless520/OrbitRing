#ifndef ORBIT_CORE_H
#define ORBIT_CORE_H
#include <stdint.h>

// C ABI v1. Negative indices and negative deadlines mean "none".
// All offsets are logical points/DIPs from the hub, positive Y down.
typedef struct {
    double open_at_ms;
    int32_t root;
    int32_t branch;
    int32_t leaf;
    int32_t rearm;
} OrbitState;

double orbit_hub_ratio(void);
double orbit_dwell_ms(void);
double orbit_flick_start_ms(void);
double orbit_flick_end_ms(void);
uint32_t orbit_abi_version(void);
double orbit_bearing(int32_t index, int32_t count, int32_t child, int32_t children);
int32_t orbit_direction(double dx, double dy, int32_t count, int32_t previous);
int32_t orbit_flick(double elapsed_ms, double dx, double dy, double diameter, int32_t room);
double orbit_fit(double diameter, double factor, double shortest_side, double clearance,
                 double reserved, double padding);
// Each four-bit field of groups stores its sector's child count (zero for direct actions).
// bounds: bit 0 = cannot overshoot, bit 1 = hub shifted from trigger point.
OrbitState orbit_track(OrbitState state, uint32_t groups, int32_t count, double dx, double dy,
                       double diameter, double travel, double now_ms, uint32_t bounds);
// In-place equivalent for the managed client. State is borrowed for this call only.
void orbit_update(OrbitState *state, uint32_t groups, int32_t count, double dx, double dy,
                  double diameter, double travel, double now_ms, uint32_t bounds);
#endif
