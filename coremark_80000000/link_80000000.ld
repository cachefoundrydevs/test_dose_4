/* ============================================================================
 * link_80000000.ld  -  the same CoreMark port (../port), linked in the 0x8000_0000 range
 * ============================================================================
 * ROM  0x8000_0000, 32 KB  : code, read-only data, and the load image of .data
 * SRAM 0x8002_0000, 128 KB : .data, .bss, stack
 * The top 128 bytes of the SRAM are kept free: the marker word of the hit monitor is at 0x8003_FFC0.
 * UART stays at 0x1000_1000 (non-cacheable, set in build_80000000.sh).
 * Only the two ORIGIN values and the comments differ from ../port/link.ld.
 * ============================================================================ */
OUTPUT_ARCH("riscv")
ENTRY(_start)

MEMORY
{
    ROM  (rx)  : ORIGIN = 0x80000000, LENGTH = 32K
    SRAM (rwx) : ORIGIN = 0x80020000, LENGTH = 128K - 128
}

SECTIONS
{
    .text : {
        *(.text.init)
        *(.text .text.*)
    } > ROM
    .rodata : ALIGN(8) {
        *(.rodata .rodata.* .srodata .srodata.*)
    } > ROM
    .data : ALIGN(8) {
        __data_start = .;
        __global_pointer$ = . + 0x800;
        *(.data .data.* .sdata .sdata.*)
        . = ALIGN(8);
        __data_end = .;
    } > SRAM AT > ROM
    __data_load = LOADADDR(.data);
    .bss (NOLOAD) : ALIGN(8) {
        __bss_start = .;
        *(.sbss .sbss.* .bss .bss.* COMMON)
        . = ALIGN(8);
        __bss_end = .;
    } > SRAM
    .tohost (NOLOAD) : ALIGN(64) {
        *(.tohost)
    } > SRAM
    __stack_top = ORIGIN(SRAM) + LENGTH(SRAM) - 64;   /* 0x8003_FF40, 16-byte aligned, below the marker */
    /DISCARD/ : { *(.comment) *(.note .note.*) *(.eh_frame) *(.riscv.attributes) }
}
