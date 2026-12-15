/* ============================================================================
 * core_portme.h  -  CoreMark port for the SoC (RV64IM, bare metal, machine mode) with the the cache D-cache
 * ============================================================================
 * IN SIMPLE WORDS
 *   CoreMark needs to know the sizes of its integer types, how to read a timer and how to print. This file says:
 *   64-bit RISC-V (pointers are 64 bits), no floating point, no operating system, no libc, the cycle counter (mcycle)
 *   is the timer, and printing goes to the UART through ee_printf (barebones/ee_printf.c, patched by the build script).
 *   The number of iterations is FIXED at build time (ITERATIONS, default 1 here) so the simulation has a known end.
 *   Based on CoreMark barebones/core_portme.h (EEMBC, Apache-2.0 licence; see the CoreMark LICENSE.md).
 * ============================================================================ */
#ifndef CORE_PORTME_H
#define CORE_PORTME_H

/* ---- what the platform has ---- */
#define HAS_FLOAT      0          /* no F/D extension: times are printed as integers                              */
#define HAS_TIME_H     0
#define USE_CLOCK      0
#define HAS_STDIO      0          /* no libc                                                                        */
#define HAS_PRINTF     0          /* ee_printf from barebones/ee_printf.c                                           */
#define MAIN_HAS_NOARGC 1         /* main() without argc / argv                                                     */
#define MAIN_HAS_NORETURN 0

#ifndef COMPILER_VERSION
#ifdef __GNUC__
#define COMPILER_VERSION "GCC"__VERSION__
#else
#define COMPILER_VERSION "unknown"
#endif
#endif
#ifndef COMPILER_FLAGS
#define COMPILER_FLAGS FLAGS_STR  /* set by the build script                                                       */
#endif
#ifndef MEM_LOCATION
#define MEM_LOCATION "STATIC"
#endif

/* ---- integer types (RV64: long and pointers are 64 bits) ---- */
typedef signed short   ee_s16;
typedef unsigned short ee_u16;
typedef signed int     ee_s32;
typedef double         ee_f32;    /* not used with HAS_FLOAT 0                                                    */
typedef unsigned char  ee_u8;
typedef unsigned int   ee_u32;
typedef unsigned long  ee_ptr_int; /* must hold a pointer: 64 bits on RV64                                        */
typedef unsigned long  ee_size_t;
#define NULL ((void *)0)
#define align_mem(x) (void *)(4 + (((ee_ptr_int)(x)-1) & ~3))

/* ---- timer: the mcycle CSR ---- */
#define CORETIMETYPE ee_u32
typedef ee_u32 CORE_TICKS;

/* ---- how CoreMark gets its seeds and memory ---- */
#define SEED_METHOD SEED_VOLATILE  /* seeds 0, 0, 0x66: the "performance run" whose CRCs CoreMark validates      */
#define MEM_METHOD  MEM_STATIC     /* the 2000-byte data block is a static array (in .bss, SRAM)                  */
#define MULTITHREAD 1
#define USE_PTHREAD 0
#define USE_FORK    0
#define USE_SOCKET  0

#ifndef ITERATIONS
#define ITERATIONS 1               /* fixed iteration count (0 would mean: calibrate to 10 s, too long to simulate) */
#endif

typedef struct CORE_PORTABLE_S {
    ee_u8 portable_id;
} core_portable;

extern ee_u32 default_num_contexts;

void portable_init(core_portable *p, int *argc, char *argv[]);
void portable_fini(core_portable *p);

#if !defined(PROFILE_RUN) && !defined(PERFORMANCE_RUN) && !defined(VALIDATION_RUN)
#if (TOTAL_DATA_SIZE == 1200)
#define PROFILE_RUN 1
#elif (TOTAL_DATA_SIZE == 2000)
#define PERFORMANCE_RUN 1
#else
#define VALIDATION_RUN 1
#endif
#endif

int ee_printf(const char *fmt, ...);

#endif /* CORE_PORTME_H */
