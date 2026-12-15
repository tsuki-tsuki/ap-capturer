#ifndef AP_CAPTURE_H
#define AP_CAPTURE_H
#include <stddef.h>
#include <stdint.h>
// All calls for a context must be serialized. Callbacks are synchronous and must
// not reenter the context. Callback data is borrowed only until it returns.
// 0 = success; -1 = invalid input/relay failure. Dispose the flow after failure.
typedef struct ApEngine ApEngine;
typedef int32_t (*ApSend)(void *user, uint8_t c2s, const uint8_t *data, size_t length);
typedef struct { uint8_t *data; size_t length; } ApBuffer;
ApEngine *ap_engine_new(void);
void ap_engine_free(ApEngine *engine);
int32_t ap_engine_push(ApEngine *, uint8_t c2s, const uint8_t *, size_t, ApSend, void *);
int32_t ap_engine_tick(ApEngine *, ApSend, void *);
// Returns an empty buffer until inventory changes. Free nonempty results exactly
// once using ap_buffer_free, never using the platform allocator.
ApBuffer ap_engine_snapshot(ApEngine *);
// JSON string with upstream's count/working-building summary, no Kibo records.
ApBuffer ap_engine_summary(ApEngine *);
void ap_buffer_free(ApBuffer);
#endif
