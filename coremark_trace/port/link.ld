/* ============================================================================
 * link.ld  -  memory map of the the SoC SoC as seen by the the cache dummy L2 (dummy_l2/l2_doc_line_memory.v)
 * ============================================================================
 * ROM  0x0001_0000, 32 KB  : code, read-only data, and the load image of .data (rom_32KB_axi; the L2 model ROM)
 * SRAM 0x0002_0000, 128 KB : .data, .bss, stack (the L2 model RAM: RAM_BASE / RAM_BYTES)
 * The top 128 bytes of the SRAM are kept free: the marker word of the hit monitor is at 0x3_FFC0.
 * ============================================================================ */
OUTPUT_ARCH("riscv")
ENTRY(_start)

MEMORY
{
    ROM  (rx)  : ORIGIN = 0x00010000, LENGTH = 32K
    SRAM (rwx) : ORIGIN = 0x00020000, LENGTH = 128K - 128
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
    __stack_top = ORIGIN(SRAM) + LENGTH(SRAM) - 64;   /* 0x3_FF40, 16-byte aligned, below the marker */
    /DISCARD/ : { *(.comment) *(.note .note.*) *(.eh_frame) *(.riscv.attributes) }
}
