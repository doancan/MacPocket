/*
MacPocket port of CoreMark for macOS on Apple silicon.

Porting file: CoreMark's run rules allow changing core_portme.c and core_portme.h only. Based on the
upstream posix port (Copyright 2018 EEMBC, Apache License 2.0, original author Shay Gal-on).

Differences from the posix port:
- The benchmark runs inside the app, so `main` is renamed and called by macpocket_coremark.c.
- Output is captured into a buffer instead of being printed (HAS_PRINTF 0, ee_printf below).
- MULTITHREAD is compiled at its maximum and the context count is chosen at run time through
  default_num_contexts, as the comment on that variable in the upstream port suggests.
- Timing uses the monotonic clock.
*/
#ifndef CORE_PORTME_H
#define CORE_PORTME_H

#include <stddef.h>
#include <stdint.h>
#include <time.h>
#include <pthread.h>

#define main macpocket_coremark_main

#define HAS_FLOAT 1
#define HAS_TIME_H 1
#define USE_CLOCK 0
#define HAS_STDIO 1
#define HAS_PRINTF 0

typedef uint64_t CORE_TICKS;

#define COMPILER_VERSION __VERSION__
/* Must match the cSettings of the CCoreMark target in Package.swift. */
#define COMPILER_FLAGS "-O3"
#define MEM_LOCATION "Heap"

typedef signed short ee_s16;
typedef unsigned short ee_u16;
typedef signed int ee_s32;
typedef double ee_f32;
typedef unsigned char ee_u8;
typedef unsigned int ee_u32;
typedef uintptr_t ee_ptr_int;
typedef size_t ee_size_t;

#define align_mem(x) (void *)(4 + (((ee_ptr_int)(x)-1) & ~3))

#define SEED_METHOD SEED_ARG
#define MEM_METHOD MEM_MALLOC

/* The most contexts one run can use; macpocket_coremark_run clamps to it. */
#define MULTITHREAD 64
#define USE_PTHREAD 1
#define USE_FORK 0
#define USE_SOCKET 0
#define PARALLEL_METHOD "PThreads"

#define MAIN_HAS_NOARGC 0
#define MAIN_HAS_NORETURN 0

extern ee_u32 default_num_contexts;

typedef struct CORE_PORTABLE_S
{
    pthread_t thread;
    ee_u8 portable_id;
} core_portable;

void portable_init(core_portable *p, int *argc, char *argv[]);
void portable_fini(core_portable *p);

int ee_printf(const char *fmt, ...) __attribute__((format(printf, 1, 2)));

#endif /* CORE_PORTME_H */
