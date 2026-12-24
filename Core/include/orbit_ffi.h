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

uint32_t orbit_abi_version(void);
int32_t orbit_v1_direction(double dx, double dy, int32_t count, int32_t previous);
double orbit_v1_fit(double size, double factor, double usable, double clearance, double padding);
uint32_t orbit_v1_flick(double ms, double dx, double dy, double diameter);
OrbitState orbit_v2_step(uint64_t layout, OrbitState state, OrbitInput input);
