/* CoreMark port layer for the takibi-hardware MCU (ours, written for this
   repository against the interface coremark.h documents; issue #75).
   CoreMark itself is fetched unmodified by fetch.sh. */
#ifndef CORE_PORTME_H
#define CORE_PORTME_H

#include <stddef.h>
#include <stdint.h>

typedef int16_t ee_s16;
typedef uint16_t ee_u16;
typedef int32_t ee_s32;
typedef uint32_t ee_u32;
typedef uint8_t ee_u8;
typedef float ee_f32;
typedef uintptr_t ee_ptr_int;
typedef size_t ee_size_t;

#define align_mem(x) ((void *)(((ee_ptr_int)(x) + 3u) & ~(ee_ptr_int)3u))

/* Ticks are mcycle's low word: at 40 MHz it wraps after 107 s. */
typedef ee_u32 CORE_TICKS;

/* Software floating point (libgcc), used only for the report after the
   timed part. */
#define HAS_FLOAT 1
#define HAS_STDIO 0
#define HAS_PRINTF 0

#define SEED_METHOD SEED_VOLATILE
#define MEM_METHOD MEM_STATIC
#define MULTITHREAD 1
#define MAIN_HAS_NOARGC 1
#define MAIN_HAS_NORETURN 0

#define COMPILER_VERSION "GCC" __VERSION__
#define COMPILER_FLAGS BUILD_FLAGS /* sw/build.sh: the flags it really used */
#define MEM_LOCATION "Static; code, data and stack in on-chip block RAM, memory:core clock 1:1"

/* build.sh defines exactly one of these. */
#if defined(PERFORMANCE_RUN) + defined(VALIDATION_RUN) != 1
#error "define PERFORMANCE_RUN or VALIDATION_RUN"
#endif

typedef struct { ee_u8 portable_id; } core_portable;
extern ee_u32 default_num_contexts;
void portable_init(core_portable *p, int *argc, char *argv[]);
void portable_fini(core_portable *p);
int ee_printf(const char *fmt, ...);

#endif
