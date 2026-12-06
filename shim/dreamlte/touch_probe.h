#pragma once
#include <stdint.h>

void touch_probe(void (*kv)(const char *, uint64_t), void (*out)(const char *));
#ifdef DREAM2LTE
void touch_probe_fts(void (*kv)(const char *, uint64_t), void (*out)(const char *));
void touch_bus_prepare(void (*kv)(const char *, uint64_t), void (*out)(const char *));
#endif
void battery_probe(void (*kv)(const char *, uint64_t), void (*out)(const char *));
