// =====================================================================================================================
// sysmap_same_binary.h - C910 system memory map for the same-binary run (replaces gen_rtl/mmu/rtl/sysmap.h in the
//                        generated file list; the original file is not changed)
// =====================================================================================================================
// In simple words: with paging off (machine mode) the C910 takes the memory attributes of every physical address from
// this table (ct_mmu_dutlb_read.v:678, ct_mmu_iutlb.v:2203). Region k covers [BASE_ADDR(k-1), BASE_ADDR(k)) in 4 KB
// pages (PA[39:12], 28 bits). Flag bits {SO, C, B, SH, SEC} (ct_mmu_jtlb.v:1362: flg[4] = strong order, flg[3] =
// cacheable): 5'b01111 = cacheable, 5'b10000 = strong order (no cache).
// The original table makes 0x8000_0000 strong order (region 2 = 0x0200_0000 .. 0xd000_0000, flag 10000), so the ELF's
// loads / stores would never use the L1 D-cache. Change: region 2 is split into three, and 0x8000_0000 .. 0x81ff_ffff
// (the 32 MB RAM window the interconnect overlay decodes to the SRAM) is cacheable. To stay at 8 regions the original
// regions 5..7 (above 0xffff_ffff: 0x0f_ffff_f000 .. 0x40_0000_0000 C, 0x40.. 0x50_0000_0000 SO, 0x50.. 0xff.. C) are
// merged into one cacheable region; nothing in this testbench lives above 4 GB.
//
// | region | upper bound (page) | range                       | flag  | was                     |
// |--------|--------------------|-----------------------------|-------|-------------------------|
// | 0      | 28'h01000          | 0x0000_0000 .. 0x00ff_ffff   | 01111 | same (boot stub here)   |
// | 1      | 28'h02000          | 0x0100_0000 .. 0x01ff_ffff   | 10000 | same                    |
// | 2      | 28'h80000          | 0x0200_0000 .. 0x7fff_ffff   | 10000 | part of region 2        |
// | 3      | 28'h82000          | 0x8000_0000 .. 0x81ff_ffff   | 01111 | NEW: program RAM window |
// | 4      | 28'hd0000          | 0x8200_0000 .. 0xcfff_ffff   | 10000 | rest of region 2        |
// | 5      | 28'heffff          | 0xd000_0000 .. 0xeffe_efff   | 01101 | old region 3            |
// | 6      | 28'hfffff          | .. 0xffff_efff               | 01111 | old region 4            |
// | 7      | 28'hfffffff        | .. top                       | 01111 | old regions 5..7 merged |
// Both `FPGA and ASIC branches of the original are identical; this file has no `ifdef.
// NOTE: gen_rtl/cpu/rtl/cpu_cfig.h (line 1 of C910_asic_rtl.fl) defines the same SYSMAP_* macros with the original
// values. This file replaces sysmap.h at line 2, so it is read AFTER cpu_cfig.h and its `defines win (Verilator prints
// REDEFMACRO warnings, harmless with -Wno-fatal). overlay.pl filelist stops if that order is ever different.
// Inputs: none (macros only). Output: the 16 SYSMAP_* macros used by gen_rtl/mmu/rtl/ct_mmu_sysmap.v.
// Example: PA 0x8000_1234 -> page 0x80001 -> region 3 (0x80000 <= page < 0x82000) -> flag 01111 = cacheable.
// =====================================================================================================================
`define SYSMAP_BASE_ADDR0  28'h01000
`define SYSMAP_FLG0        5'b01111

`define SYSMAP_BASE_ADDR1  28'h02000
`define SYSMAP_FLG1        5'b10000

`define SYSMAP_BASE_ADDR2  28'h80000
`define SYSMAP_FLG2        5'b10000

`define SYSMAP_BASE_ADDR3  28'h82000
`define SYSMAP_FLG3        5'b01111

`define SYSMAP_BASE_ADDR4  28'hd0000
`define SYSMAP_FLG4        5'b10000

`define SYSMAP_BASE_ADDR5  28'heffff
`define SYSMAP_FLG5        5'b01101

`define SYSMAP_BASE_ADDR6  28'hfffff
`define SYSMAP_FLG6        5'b01111

`define SYSMAP_BASE_ADDR7  28'hfffffff
`define SYSMAP_FLG7        5'b01111
