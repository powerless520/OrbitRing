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
// UTF-8 bytes, no terminator. Input and output are borrowed, non-overlapping.
// 1 Windows import, 2 Mac import, 3 portable export, 4 unique name.
// Returns length (capacity 0 queries it), or -1 invalid, -2 unsupported,
// -3 too large, -4 insufficient space. Failures never write partial data.
int32_t orbit_v1_config(uint32_t op, const uint8_t *input, uint32_t len,
                        uint8_t *output, uint32_t capacity);
int32_t orbit_v1_direction(double dx, double dy, int32_t count, int32_t previous);
double orbit_v1_fit(double size, double factor, double usable, double clearance, double padding);
uint32_t orbit_v1_flick(double ms, double dx, double dy, double diameter);
OrbitState orbit_v2_step(uint64_t layout, OrbitState state, OrbitInput input);
