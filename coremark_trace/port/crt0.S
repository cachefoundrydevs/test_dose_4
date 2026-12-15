/* ============================================================================
 * crt0.S  -  start-up code for CoreMark on the SoC (machine mode, hart 0 only)
 * ============================================================================
 * IN SIMPLE WORDS
 *   The CPU starts at 0x10000 (the ROM). This code clears the registers, sets the stack and the global pointer, copies
 *   the initialised data (.data) from the ROM to the SRAM, clears .bss, sets a trap handler, and calls main(). When
 *   main() returns (or a trap happens) it writes 3 to the marker word, so the simulation-only hit monitor prints its
 *   report and stops the simulation, and then it waits for ever.
 * ============================================================================ */
    .section .text.init, "ax"
    .globl _start
_start:
    li   x1, 0
    li   x5, 0
    li   x6, 0
    li   x7, 0
    li   x8, 0
    li   x9, 0
    li   x10, 0
    li   x11, 0
    li   x12, 0
    li   x13, 0
    li   x14, 0
    li   x15, 0
    /* only hart 0 runs */
    csrr t0, mhartid
    bnez t0, park
    /* trap handler */
    la   t0, trap_entry
    csrw mtvec, t0
    /* global pointer and stack */
    .option push
    .option norelax
    la   gp, __global_pointer$
    .option pop
    la   sp, __stack_top
    /* copy .data from its load address in the ROM to the SRAM */
    la   t0, __data_load
    la   t1, __data_start
    la   t2, __data_end
1:  bgeu t1, t2, 2f
    ld   t3, 0(t0)
    sd   t3, 0(t1)
    addi t0, t0, 8
    addi t1, t1, 8
    j    1b
2:  /* clear .bss */
    la   t1, __bss_start
    la   t2, __bss_end
3:  bgeu t1, t2, 4f
    sd   zero, 0(t1)
    addi t1, t1, 8
    j    3b
4:  call main
end_marker:
    li   t0, MARK_ADDR_ASM
    li   t1, 3
    sd   t1, 0(t0)
    /* ISA simulator (Spike) exit: HTIF tohost = 1 (exit code 0). On the hardware this is one more SRAM store. */
    la   t0, tohost
    li   t1, 1
    sd   t1, 0(t0)
park:
    j    park

    .align 4
trap_entry:
    /* any trap (illegal instruction, misaligned access ...): print '!' (no LSR poll) and end the run */
    li   t0, UART_BASE_ASM
    li   t1, 0x21
    sw   t1, 0(t0)
    j    end_marker

    /* HTIF words for the ISA simulator; NOLOAD in the SRAM (link.ld), so the ROM image does not grow */
    .section .tohost, "aw", @nobits
    .align 6
    .globl tohost
tohost:   .dword 0
    .align 6
    .globl fromhost
fromhost: .dword 0
