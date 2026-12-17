/* ============================================================================
 * link_80000000.ld  -  the same CoreMark port (../port), linked into ONE RAM window from 0x8000_0000
 * ============================================================================
 * RAM 0x8000_0000, 256 KB : code, read-only data, .data, .bss, .tohost, stack (no separate ROM; the layout of
 *                            the usual RISC-V benchmarks, e.g. CVA6's CoreMark)
 * The top 128 bytes of the RAM are kept free: the marker word of the hit monitor is at 0x8003_FFC0.
 * UART stays at 0x1000_1000 (non-cacheable, set in build_80000000.sh).
 * .data is linked where it is loaded (LMA = VMA), so crt0.S's copy of .data from its load address copies the
 * words onto themselves (2 loads + 2 stores of the 16 bytes of .data); crt0.S itself is unchanged.
 * Before 2026-12-17 (afternoon) this script used ROM 0x8000_0000 32 KB + SRAM 0x8002_0000 128 KB, like ../port/link.ld.
 * ============================================================================ */
OUTPUT_ARCH("riscv")
ENTRY(_start)

MEMORY
{
    RAM (rwx) : ORIGIN = 0x80000000, LENGTH = 256K - 128
}

SECTIONS
{
    .text : {
        *(.text.init)
        *(.text .text.*)
    } > RAM
    .rodata : ALIGN(8) {
        *(.rodata .rodata.* .srodata .srodata.*)
    } > RAM
    .data : ALIGN(8) {
        __data_start = .;
        __global_pointer$ = . + 0x800;
        *(.data .data.* .sdata .sdata.*)
        . = ALIGN(8);
        __data_end = .;
    } > RAM
    __data_load = LOADADDR(.data);                    /* = __data_start: the crt0 copy is a copy onto itself */
    .bss (NOLOAD) : ALIGN(8) {
        __bss_start = .;
        *(.sbss .sbss.* .bss .bss.* COMMON)
        . = ALIGN(8);
        __bss_end = .;
    } > RAM
    .tohost (NOLOAD) : ALIGN(64) {
        *(.tohost)
    } > RAM
    __stack_top = ORIGIN(RAM) + LENGTH(RAM) - 64;     /* 0x8003_FF40, 16-byte aligned, below the marker */
    /DISCARD/ : { *(.comment) *(.note .note.*) *(.eh_frame) *(.riscv.attributes) }
}
