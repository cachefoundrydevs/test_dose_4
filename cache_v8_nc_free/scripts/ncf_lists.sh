#!/usr/bin/env bash
# ncf_lists.sh - compile lists of the cache without non-cacheable support (NEW) and of the reference cache (REF), as file
# paths relative to the repository root. Source it, then call a function; each prints one path per line.
#   new_rtl / ref_rtl                 l1d_top and its children (include dir: new_inc / ref_inc)
#   new_single_port / ref_single_port + the single-port wrapper l1d_top_single_port
#   new_single_l2 / ref_single_l2     + the L2 port arbiter and l1d_top_single_l2
#   l2_side                           test-side L2: dummy L2 banks, AXI id retag and merge (the same files for both builds)
# REF (since 2026-12-17) = the published comment-free cache_v8 (rtl, wrapper, dummy_l2): the cache the NC-free copy is
# in step with (failed-prefetch drop and victim-slot fix included). Before, REF was cache_v7_freeze with
# ref_overlay/l1d_mshr_entry.v swapped in (no victim-slot fix). ref_overlay/L2_port_arbiter is still the reference arbiter.
# files_sim.f has CRLF line endings: the CRs are stripped here (Verilator takes "file.v\r" literally; Icarus does not).
NCF_DIR=cache_v8_nc_free
REF_DIR=cache_v7_freeze      # bench helper files only (cache_for_vivado/tb/common: memory model, snoop generator, L2 hub)
CACHE_REF=cache_v8           # the reference CACHE since 2026-12-17: cache_v8 = cache_v7_freeze + failed-prefetch drop +
                             # victim-slot fix, the cache the NC-free copy is now in step with (rtl, wrapper, dummy_l2)
new_inc() { echo "$NCF_DIR/rtl/include"; }
ref_inc() { echo "$CACHE_REF/rtl/include"; }
list_from_f() {   # $1 = .f file, $2 = prefix for its relative paths
    tr -d "\r" < "$1" | grep -v -e '^//' -e '^-i' -e '^[[:space:]]*$' | sed "s#^#$2/#"
}
new_rtl()         { list_from_f "$NCF_DIR/rtl/files.f" "$NCF_DIR"; }
new_single_port() { new_rtl; echo "$NCF_DIR/wrapper/l1d_top_single_port.v"; }
new_single_l2()   { new_rtl; echo "$NCF_DIR/L2_port_arbiter/l2_port_arbiter.v"; echo "$NCF_DIR/L2_port_arbiter/l1d_top_single_l2.v"; }
ref_rtl() {
    tr -d "\r" < "$CACHE_REF/wrapper/files.f" | sed -e 's#//.*##' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' | grep -E '^rtl/.+\.v$' | sed "s#^#$CACHE_REF/#"
}
ref_single_port() { ref_rtl; echo "$CACHE_REF/wrapper/l1d_top_single_port.v"; }
ref_single_l2()   { ref_rtl; echo "$NCF_DIR/ref_overlay/L2_port_arbiter/l2_port_arbiter.v"; echo "$NCF_DIR/ref_overlay/L2_port_arbiter/l1d_top_single_l2.v"; }
l2_side() {
    tr -d "\r" < "$CACHE_REF/wrapper/files.f" | sed -e 's#//.*##' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' | grep -E '^dummy_l2/.+\.v$' | sed "s#^#$CACHE_REF/#"
    echo "$CACHE_REF/wrapper/l2_axi_id_retag.v"
    echo "$CACHE_REF/wrapper/l2_bank_axi_merge.v"
}
# test-side files of the equivalence bench (besides l2_side): memory model, snoop generator, L2 hub and adapter
equiv_tb_common() {
    echo "$REF_DIR/cache_for_vivado/tb/common/axi_mem_model.v"
    echo "$REF_DIR/cache_for_vivado/tb/common/snoop_gen.v"
    echo "$REF_DIR/cache_for_vivado/tb/common/tb_l2_doc_adapter.v"
    echo "$REF_DIR/cache_for_vivado/tb/common/tb_l2_doc_hub.v"
    echo "$NCF_DIR/tb/nc_free_ports_harness.v"
    echo "$NCF_DIR/tb/tb_nc_free_equiv.v"
}
equiv_tb_inc() { echo "$REF_DIR/cache_for_vivado/tb/common"; echo "$NCF_DIR/tb"; }
# test-side files of the CoreMark replay (besides l2_side)
coremark_tb() {
    echo "$REF_DIR/cache_for_vivado/tb/common/axi_mem_model.v"
    echo "$NCF_DIR/tb/nc_free_mmio_model.v"
    echo "$NCF_DIR/tb/nc_free_soc.v"
    echo "$NCF_DIR/tb/l1d_hit_monitor_nc_free.v"
    echo "$NCF_DIR/tb/tb_coremark_trace_nc_free.v"
}
