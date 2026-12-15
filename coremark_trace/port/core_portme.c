/* ============================================================================
 * core_portme.c  -  CoreMark port for the SoC (RV64IM, bare metal): timer, markers for the hit monitor, UART output
 * ============================================================================
 * IN SIMPLE WORDS
 *   start_time() / stop_time() read the cycle counter (mcycle) and ALSO write a marker word that the simulation-only hit
 *   monitor (tb/l1d_hit_monitor.v) watches at the D-cache pins: 1 = start of the timed CoreMark run, 2 = stop,
 *   3 = the program has finished (written by portable_fini and by the trap handler in crt0.S). The monitor then prints
 *   its hit / miss report and stops the simulation.
 *   Characters go to the UART (16550 layout, 4-byte register spacing: THR +0x00, LCR +0x0C, LSR +0x14). In simulation
 *   (SIM_CONSOLE = 1, the default) the LSR is NOT polled: a real UART needs ~21 700 cycles per character at 115200 baud
 *   and 25 MHz, which would make the simulation far too long. The character is written to THR and the simulation-only
 *   testbench records it from the cache pins. Build with
 *   SIM_CONSOLE=0 for the board (polls LSR bit 5, THR empty).
 * ============================================================================ */
#include "coremark.h"
#include "core_portme.h"

#ifndef UART_BASE
#define UART_BASE   0x10001000UL     /* the SoC UART (non-cacheable); check against the SoC address map          */
#endif
#ifndef MARK_ADDR
#define MARK_ADDR   0x0003FFC0UL     /* marker word, must equal MARK_ADDR of tb/l1d_hit_monitor.v                */
#endif
#ifndef SIM_CONSOLE
#define SIM_CONSOLE 1
#endif
#ifndef EE_TICKS_PER_SEC
#define EE_TICKS_PER_SEC 25000000UL  /* the simulation clock of the the SoC xsim flow (40 ns period)              */
#endif

#define UART_THR (*(volatile ee_u32 *)(UART_BASE + 0x00))
#define UART_LSR (*(volatile ee_u32 *)(UART_BASE + 0x14))
#define MARK     (*(volatile unsigned long *)(MARK_ADDR))

#if VALIDATION_RUN
volatile ee_s32 seed1_volatile = 0x3415;
volatile ee_s32 seed2_volatile = 0x3415;
volatile ee_s32 seed3_volatile = 0x66;
#endif
#if PERFORMANCE_RUN
volatile ee_s32 seed1_volatile = 0x0;
volatile ee_s32 seed2_volatile = 0x0;
volatile ee_s32 seed3_volatile = 0x66;
#endif
#if PROFILE_RUN
volatile ee_s32 seed1_volatile = 0x8;
volatile ee_s32 seed2_volatile = 0x8;
volatile ee_s32 seed3_volatile = 0x8;
#endif
volatile ee_s32 seed4_volatile = ITERATIONS;
volatile ee_s32 seed5_volatile = 0;

ee_u32 default_num_contexts = 1;

/* ---- UART ---- */
void soc_uart_putc(char c)
{
#if !SIM_CONSOLE
    while ((UART_LSR & 0x20) == 0) { }   /* wait for THR empty */
#endif
    UART_THR = (ee_u32)(unsigned char)c;
}

/* ---- timer ---- */
static CORETIMETYPE start_time_val, stop_time_val;

static inline unsigned long read_mcycle(void)
{
    unsigned long v;
    __asm__ volatile("csrr %0, mcycle" : "=r"(v));
    return v;
}

void start_time(void)
{
    MARK = 1;                                     /* hit monitor: timed window starts */
    start_time_val = (CORETIMETYPE)read_mcycle();
}

void stop_time(void)
{
    stop_time_val = (CORETIMETYPE)read_mcycle();
    MARK = 2;                                     /* hit monitor: timed window stops  */
}

CORE_TICKS get_time(void)
{
    return (CORE_TICKS)(stop_time_val - start_time_val);
}

secs_ret time_in_secs(CORE_TICKS ticks)
{
    return (secs_ret)(ticks / EE_TICKS_PER_SEC);
}

void portable_init(core_portable *p, int *argc, char *argv[])
{
    (void)argc; (void)argv;
    if (sizeof(ee_ptr_int) != sizeof(ee_u8 *))
        ee_printf("ERROR! Please define ee_ptr_int to a type that holds a pointer!\n");
    if (sizeof(ee_u32) != 4)
        ee_printf("ERROR! Please define ee_u32 to a 32b unsigned type!\n");
    p->portable_id = 1;
}

void portable_fini(core_portable *p)
{
    p->portable_id = 0;
    ee_printf("CoreMark cycles in the timed run: %u (ITERATIONS = %d)\n", (unsigned)get_time(), (int)ITERATIONS);
    MARK = 3;                                     /* hit monitor: end of program, print the report */
}

/* ---- the few libc functions gcc may call (no libc is linked) ---- */
void *memset(void *d, int c, unsigned long n)
{
    unsigned char *p = (unsigned char *)d;
    while (n--) *p++ = (unsigned char)c;
    return d;
}

void *memcpy(void *d, const void *s, unsigned long n)
{
    unsigned char *p = (unsigned char *)d;
    const unsigned char *q = (const unsigned char *)s;
    while (n--) *p++ = *q++;
    return d;
}
