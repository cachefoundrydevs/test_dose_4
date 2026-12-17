#!/usr/bin/env bash
# ======================================================================================================================
# ncf_tb_lists.sh - compile lists of the NC-free trace test bed. SOURCE it, then call a function; each prints one path
# per line (absolute, or relative to where the roots point).
# ======================================================================================================================
# ROOTS (environment; defaults = this private repository layout, so nothing has to be set here):
#   NCF_DIR      the cache without NC support                  default <this folder>/..            (cache_v8_NC_unsupport)
#   V8_DIR       cache_v8: reference cache, dummy L2, AXI merge default <this folder>/../../cache_v8
#   TB_DIR       trace_tb: AXI memory model, hit monitor       default <this folder>/../../cache_v8_simulation_test/trace_tb
#   REF_ARBITER  l2_port_arbiter WITH NC pins (reference)      default $V8_DIR/L2_port_arbiter/l2_port_arbiter.v
#   HERE         this test bed (tb/, common/, config_*/)       default <this folder>
# FUNCTIONS
#   ncf_files <config> <which>   every file of one build, in compile order
#                                config: 4bank | single_l2      which: new (NC-free cache) | ref (cache_v8, with NC)
#   ncf_include <which>          the include folder of the cache
#   ncf_defines <config> <which> the defines (without -D / -d): NCF_SINGLE_L2 for single_l2, NCF_REF for ref
# EXAMPLE
#   . scripts/ncf_tb_lists.sh; ncf_files single_l2 new | wc -l
# ======================================================================================================================
NCF_TB_HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HERE="${HERE:-$NCF_TB_HERE}"
NCF_DIR="${NCF_DIR:-$(cd "$NCF_TB_HERE/.." && pwd)}"
V8_DIR="${V8_DIR:-$(cd "$NCF_TB_HERE/../../cache_v8" && pwd)}"
TB_DIR="${TB_DIR:-$(cd "$NCF_TB_HERE/../../cache_v8_simulation_test/trace_tb" && pwd)}"
REF_ARBITER="${REF_ARBITER:-$V8_DIR/L2_port_arbiter/l2_port_arbiter.v}"

# lines of a files.f that name Verilog files under the given folders, prefixed with the root (CR, comments dropped)
ncf_from_list() {   # $1 = files.f, $2 = root, $3 = folder regex (e.g. 'rtl|wrapper')
    tr -d '\r' < "$1" | sed -e 's#//.*##' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' |
        grep -E "^($3)/[^ ]+\.v$" | sed "s#^#$2/#"
}

ncf_include() {     # $1 = new | ref
    if [ "$1" = ref ]; then echo "$V8_DIR/rtl/include"; else echo "$NCF_DIR/rtl/include"; fi
}

ncf_defines() {     # $1 = config, $2 = which
    [ "$1" = single_l2 ] && echo NCF_SINGLE_L2
    [ "$2" = ref ] && echo NCF_REF
    return 0
}

ncf_files() {       # $1 = 4bank | single_l2, $2 = new | ref
    local config=$1 which=$2
    case "$config" in 4bank|single_l2) ;; *) echo "ncf_files: config must be 4bank or single_l2" >&2; return 1;; esac
    case "$which" in new|ref) ;; *) echo "ncf_files: which must be new or ref" >&2; return 1;; esac
    # 1. the cache and its single-port wrapper (wrapper/files.f lists rtl/... then wrapper/l1d_top_single_port.v)
    if [ "$which" = new ]; then
        ncf_from_list "$NCF_DIR/wrapper/files.f" "$NCF_DIR" 'rtl|wrapper'
    else
        ncf_from_list "$V8_DIR/wrapper/files.f" "$V8_DIR" 'rtl'
        echo "$V8_DIR/wrapper/l1d_top_single_port.v"
    fi
    # 2. the L2 port arbiter (single-L2 setup only)
    if [ "$config" = single_l2 ]; then
        if [ "$which" = new ]; then echo "$NCF_DIR/L2_port_arbiter/l2_port_arbiter.v"; else echo "$REF_ARBITER"; fi
    fi
    # 3. the dummy L2 bank(s) and the AXI merge (cache_v8, the same for both caches)
    ncf_from_list "$V8_DIR/wrapper/files.f" "$V8_DIR" 'dummy_l2'
    echo "$V8_DIR/wrapper/l2_axi_id_retag.v"
    echo "$V8_DIR/wrapper/l2_bank_axi_merge.v"
    # 4. the test top of the setup and the NC bypass
    echo "$HERE/common/ncf_nc_axi_bypass.v"
    if [ "$config" = single_l2 ]; then echo "$HERE/config_single_l2/ncf_soc_single_l2.v"; else echo "$HERE/config_4bank/ncf_soc_4bank.v"; fi
    # 5. the testbench: AXI memory model and hit monitor of trace_tb, the NC-free copy of tb_trace_axi
    echo "$TB_DIR/tb/axi_mem_slave_file.v"
    echo "$TB_DIR/tb/l1d_hit_monitor.v"
    echo "$HERE/tb/tb_trace_axi_ncf.v"
}
