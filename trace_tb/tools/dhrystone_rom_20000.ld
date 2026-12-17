/*======================================================================*/
/* dhrystone_rom_20000.ld - riscv-tests benchmarks/common/test.ld (commit 61d7d486) moved to the SoC map: */
/*   ROM  0x0001_0000 : .text.init, .tohost, .text, .rodata (segment "text")                              */
/*   SRAM 0x0002_0000 : .data, .sdata, .sbss, .bss, .tdata, .tbss (segment "data")                       */
/* The stack is placed by crt.S at _end + 128 KB (STKSHIFT 17), about 0x4_2900 for Dhrystone, so the     */
/* SRAM window must reach 0x5_FFFF: Spike -m0x10000:0x10000,0x20000:0x40000.                               */
/* Differences from test.ld: the start address, a second load segment "data" placed at 0x20000, and     */
/* .rodata named in the text segment (test.ld leaves it as an orphan section after .text).              */
/* Used by build_dhrystone.sh with LINK_SCRIPT=<this file>.                                                */
/*======================================================================*/

OUTPUT_ARCH( "riscv" )
ENTRY(_start)

PHDRS
{
	text PT_LOAD FLAGS(SHF_ALLOC | SHF_EXECINSTR);
	data PT_LOAD;
}

SECTIONS
{

  /* text: test code section (ROM) */
  . = 0x10000;
  .text.init : { *(.text.init) } : text

  . = ALIGN(0x1000);
  .tohost : { *(.tohost) } : text

  . = ALIGN(0x1000);
  .text : { *(.text) } : text
  .rodata : { *(.rodata) *(.rodata.*) } : text

  /* data segment (SRAM) */
  . = 0x20000;
  .data : { *(.data) } : data

  .sdata : {
    __global_pointer$ = . + 0x800;
    *(.srodata.cst16) *(.srodata.cst8) *(.srodata.cst4) *(.srodata.cst2) *(.srodata*)
    *(.sdata .sdata.* .gnu.linkonce.s.*)
  } : data

  /* bss segment */
  .sbss : {
    *(.sbss .sbss.* .gnu.linkonce.sb.*)
    *(.scommon)
  } : data
  .bss : { *(.bss) } : data

  /* thread-local data segment */
  .tdata :
  {
    _tdata_begin = .;
    *(.tdata)
    _tdata_end = .;
  } : data
  .tbss :
  {
    *(.tbss)
    _tbss_end = .;
  } : data

  /* End of uninitalized data segement */
  _end = .;
}
