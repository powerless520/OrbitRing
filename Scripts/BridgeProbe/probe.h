#pragma once
#include <stdint.h>

typedef struct {
    uint64_t elapsed_ms;
    double dx;
    double dy;
    int32_t sector;
} OrbitSample;

uint32_t orbit_probe_version(void);
OrbitSample orbit_probe_sample(OrbitSample input);
