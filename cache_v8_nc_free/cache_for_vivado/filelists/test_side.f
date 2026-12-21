# cache_for_vivado: the test side, paths relative to cache_for_vivado/. Nothing here is copied from the cache folders:
#   ${NCF} = the NC-free cache folder (default ".." = cache_v8_NC_unsupport/)
#   ${V8}  = cache_v8 (default "../../cache_v8"): its dummy L2 and AXI merge are used unchanged (the NC-free folder has none)
# scripts/make_filelist.sh replaces both variables (environment NCF=... / V8=... change them) and checks every file exists.
-i tb/common
# ---- dummy L2 of cache_v8 (one l2_doc_bank per L2 bank port, packet -> AXI bridge), same order as ${V8}/wrapper/files.f ----
${V8}/dummy_l2/l2_doc_axi_bridge.v
${V8}/dummy_l2/l2_doc_resp_latency.v
${V8}/dummy_l2/l2_doc_perf_counters.v
${V8}/dummy_l2/l2_doc_line_memory.v
${V8}/dummy_l2/l2_doc_perf_print.v
${V8}/dummy_l2/l2_doc_uart_print.v
${V8}/dummy_l2/l2_doc_bank.v
# ---- AXI merge of the four bank bridges and the read-id re-tag (cache_v8/wrapper, unchanged) ----
${V8}/wrapper/l2_axi_id_retag.v
${V8}/wrapper/l2_bank_axi_merge.v
# ---- NC-free wrappers: single-port adapter, and the cache on ONE L2 port (L2 port arbiter) ----
${NCF}/wrapper/l1d_top_single_port.v
${NCF}/L2_port_arbiter/l2_port_arbiter.v
${NCF}/L2_port_arbiter/l1d_top_single_l2.v
# ---- test models and the L2 hub (tb/common) ----
tb/common/axi_mem_model.v
tb/common/snoop_gen.v
tb/common/tb_l2_doc_adapter.v
tb/common/tb_l2_doc_hub.v
# ---- test tops (NC-free copies of cache_v7_freeze/cache_for_vivado/test_tops) ----
test_tops/l1d_top_axi_ports.v
test_tops/l1d_top_axi.v
test_tops/l1d_top_soc.v
test_tops/l1d_top_single_port_axi.v
