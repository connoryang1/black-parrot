
`include "bp_common_defines.svh"
`include "bp_top_defines.svh"
`include "bp_fe_defines.svh"
`include "bp_be_defines.svh"

module bp_unicore_lite
 import bsg_wormhole_router_pkg::*;
 import bp_common_pkg::*;
 import bp_be_pkg::*;
 import bp_fe_pkg::*;
 import bp_me_pkg::*;
 import bsg_noc_pkg::*;
 #(parameter bp_params_e bp_params_p = e_bp_default_cfg
   , parameter bit cache_miss_trace_p = 1'b0
   // These dimensions count retained 64-byte payload lines, never L1 ways,
   // replay addresses or outstanding request slots. Legacy elaboration is 0.
`ifdef BP_RETAINED_BUFFER
   , parameter bit retained_buffer_p = `BP_RETAINED_BUFFER
`else
   , parameter bit retained_buffer_p = 1'b0
`endif
`ifdef BP_RETAINED_I_LINES
   , parameter int unsigned retained_i_lines_p = `BP_RETAINED_I_LINES
`else
   , parameter int unsigned retained_i_lines_p = 64
`endif
`ifdef BP_RETAINED_D_LINES
   , parameter int unsigned retained_d_lines_p = `BP_RETAINED_D_LINES
`else
   , parameter int unsigned retained_d_lines_p = 64
`endif
`ifdef BP_REPLAY_INSTALL
   // Address replay installs whole lines into the L1 I-cache instead of the
   // small advisory buffer (only without the retained store).
   , parameter bit replay_install_p = `BP_REPLAY_INSTALL
`else
   , parameter bit replay_install_p = 1'b0
`endif
`ifdef BP_ICACHE_PF_ELS
   , parameter int unsigned icache_pf_els_p = `BP_ICACHE_PF_ELS
`else
   , parameter int unsigned icache_pf_els_p = 4
`endif
`ifdef BP_IPREFIX_ENTRIES
   // Shared kernel code table entries (256 or 512; must match bp_be_csr).
   , parameter int unsigned iprefix_entries_p = `BP_IPREFIX_ENTRIES
`else
   , parameter int unsigned iprefix_entries_p = 256
`endif
`ifdef BP_DREPLAY_ENTRIES
   // Per-task D replay footprint length (lines per slot).
   , parameter int unsigned dreplay_entries_p = `BP_DREPLAY_ENTRIES
`else
   , parameter int unsigned dreplay_entries_p = 32
`endif
`ifdef BP_RETAINED_SETS
   , parameter int unsigned retained_sets_p = `BP_RETAINED_SETS
`else
   , parameter int unsigned retained_sets_p = 64
`endif
   `declare_bp_proc_params(bp_params_p)
   `declare_bp_bedrock_if_widths(paddr_width_p, lce_id_width_p, cce_id_width_p, did_width_p, lce_assoc_p)

   , localparam cfg_bus_width_lp = `bp_cfg_bus_width(vaddr_width_p, hio_width_p, core_id_width_p, cce_id_width_p, lce_id_width_p, did_width_p)
   )
  (input                                               clk_i
   , input                                             reset_i

   , input [cfg_bus_width_lp-1:0]                      cfg_bus_i

   // Outgoing BP Stream Mem Buses from I$ and D$
   , output logic [1:0][mem_fwd_header_width_lp-1:0]   mem_fwd_header_o
   , output logic [1:0][bedrock_fill_width_p-1:0]      mem_fwd_data_o
   , output logic [1:0]                                mem_fwd_v_o
   , input [1:0]                                       mem_fwd_ready_and_i

   , input [1:0][mem_rev_header_width_lp-1:0]          mem_rev_header_i
   , input [1:0][bedrock_fill_width_p-1:0]             mem_rev_data_i
   , input [1:0]                                       mem_rev_v_i
   , output logic [1:0]                                mem_rev_ready_and_o

   , input                                             debug_irq_i
   , input                                             timer_irq_i
   , input                                             software_irq_i
   , input                                             m_external_irq_i
   , input                                             s_external_irq_i
   , input                                             l2_miss_v_i = 1'b0
   , input logic [20:0]                                l2_filter_status_i = 21'b0
   );

  `declare_bp_cfg_bus_s(vaddr_width_p, hio_width_p, core_id_width_p, cce_id_width_p, lce_id_width_p, did_width_p);
  `declare_bp_fe_icache_engine_if(paddr_width_p, icache_tag_width_p, icache_sets_p, icache_assoc_p, icache_data_width_p, icache_block_width_p, icache_fill_width_p, icache_req_id_width_p);
  `declare_bp_be_dcache_engine_if(paddr_width_p, dcache_tag_width_p, dcache_sets_p, dcache_assoc_p, dcache_data_width_p, dcache_block_width_p, dcache_fill_width_p, dcache_req_id_width_p);
  `declare_bp_bedrock_if(paddr_width_p, lce_id_width_p, cce_id_width_p, did_width_p, lce_assoc_p);
  `bp_cast_i(bp_cfg_bus_s, cfg_bus);

  bp_fe_icache_req_s icache_req_lo;
  logic icache_req_v_lo, icache_req_yumi_li, icache_req_lock_li, icache_req_metadata_v_lo;
  // While either cache has ordinary misses outstanding, cap the replay reads
  // in flight so the replay burst does not queue ahead of those misses at the
  // in-order memory port. A cap of 0 disables throttling.
`ifdef BP_REPLAY_DEMAND_CAP
  localparam int replay_demand_cap_lp = `BP_REPLAY_DEMAND_CAP;
`else
  localparam int replay_demand_cap_lp = 0;
`endif
  logic icache_demand_active_lo, dcache_demand_active_lo;
  logic [7:0] icache_replay_inflight_lo, dcache_replay_inflight_lo;
  wire [8:0] replay_inflight_total = icache_replay_inflight_lo + dcache_replay_inflight_lo;
  wire replay_issue_throttle = (replay_demand_cap_lp != 0)
    & (icache_demand_active_lo | dcache_demand_active_lo)
    & (replay_inflight_total >= 9'(replay_demand_cap_lp));
  bp_fe_icache_req_metadata_s icache_req_metadata_lo;
  logic [icache_req_id_width_p-1:0] icache_req_id_li;
  logic icache_req_critical_li, icache_req_last_li;
  logic icache_req_credits_full_li, icache_req_credits_empty_li;
  logic icache_replay_v_lo, icache_replay_direct_ready_lo;
  logic [paddr_width_p-1:0] icache_replay_paddr_lo;
  logic icache_replay_lane_v_lo, icache_replay_lane_ready_li;
  logic [paddr_width_p-1:0] icache_replay_lane_paddr_lo;
  logic icache_replay_query_v_lo, icache_replay_query_hit_li;
  logic [paddr_width_p-1:0] icache_replay_query_paddr_lo;
  logic [dword_width_gp-1:0] icache_prefix_status_lo;
  logic icache_prefix_entry_v_lo, icache_prefix_count_v_lo;
  logic icache_prefix_trigger_v_lo, icache_prefix_clear_v_lo;
  logic icache_prefix_trigger_range_v_lo;
  logic [8:0] icache_prefix_entry_index_lo;
  logic [8:0] icache_prefix_trigger_start_lo;
  logic [9:0] icache_prefix_count_lo;
  logic [9:0] icache_prefix_trigger_count_lo;
  logic [paddr_width_p-1:0] icache_prefix_entry_paddr_lo;

  bp_fe_icache_tag_mem_pkt_s icache_tag_mem_pkt_li;
  logic icache_tag_mem_pkt_v_li, icache_tag_mem_pkt_yumi_lo;
  bp_fe_icache_tag_info_s icache_tag_mem_lo;
  logic [icache_assoc_p*($bits(bp_fe_icache_tag_info_s)+1)-1:0] icache_tag_row_lo;
  logic [icache_block_width_p-1:0] icache_fill_line_lo;
  bp_fe_icache_data_mem_pkt_s icache_data_mem_pkt_li;
  logic icache_data_mem_pkt_v_li, icache_data_mem_pkt_yumi_lo;
  logic [icache_block_width_p-1:0] icache_data_mem_lo;
  bp_fe_icache_stat_mem_pkt_s icache_stat_mem_pkt_li;
  logic icache_stat_mem_pkt_v_li, icache_stat_mem_pkt_yumi_lo;
  bp_fe_icache_stat_info_s icache_stat_mem_lo;

  bp_be_dcache_req_s dcache_req_lo;
  logic dcache_req_v_lo, dcache_req_yumi_li, dcache_req_lock_li, dcache_req_metadata_v_lo;
  bp_be_dcache_req_metadata_s dcache_req_metadata_lo;
  logic physical_preview_v_lo;
  logic [paddr_width_p-1:0] physical_preview_paddr_lo;
  logic dcache_replay_entry_v_lo, dcache_replay_config_v_lo;
  logic dcache_replay_trigger_v_lo;
  logic [dword_width_gp-1:0] dcache_replay_payload_lo;
  logic [dword_width_gp-1:0] dcache_replay_status_lo;
  logic dcache_replay_v_lo, dcache_replay_yumi_li;
  logic dcache_replay_accepted_li;
  logic dcache_replay_follow_trigger_lo;
  logic [paddr_width_p-1:0] dcache_replay_paddr_lo;

  // Hardware-recorded replay footprints (BP_REPLAY_HWREC). Software keeps
  // only the trigger points (CSR 0x9c3 with a per-context slot tag, CSR 0x5c0
  // for the shared kernel-code table); the recorder fills the same replay
  // tables the kernel used to program, from the core's own demand misses.
  //  - D slot s learns once, on its third trigger: the window records every
  //    D-cache demand miss line, in order, until the next D trigger or until
  //    the slot is full, then publishes the count. A software config write
  //    with count 0 re-arms learning for that slot.
  //  - The I table learns once, at the first I trigger that follows a user-
  //    mode run of at least hwrec_urun_lp cycles (a syscall after a resumed
  //    task's turn), counting from the (hwrec_i_learn_at_lp+1)th such trigger
  //    (default 15th: past the first rounds' page faults and cold paths,
  //    which made a 3rd-trigger window miss the steady wake path on
  //    board-r30-k63b). It records only
  //    non-user instruction misses and closes at the first I trigger after
  //    two D triggers, or at the first user fetch after them (one syscall ->
  //    switch -> return-to-user cycle), or when the table is full. A count-0 write re-arms it.
  localparam int hwrec_learn_at_lp = 2;
`ifdef BP_REPLAY_HWREC_ILEARN
  localparam int hwrec_i_learn_at_lp = `BP_REPLAY_HWREC_ILEARN;
`else
  localparam int hwrec_i_learn_at_lp = 14;
`endif
`ifdef BP_REPLAY_HWREC_URUN
  // 0 makes every I trigger eligible (bare-metal tests run without U mode).
  localparam int hwrec_urun_lp = `BP_REPLAY_HWREC_URUN;
`else
  localparam int hwrec_urun_lp = 8191;
`endif
  localparam int hwrec_d_idx_w_lp = $clog2(dreplay_entries_p);
  localparam int hwrec_d_cnt_w_lp = $clog2(dreplay_entries_p+1);
  localparam int hwrec_i_idx_w_lp = $clog2(iprefix_entries_p);
  localparam int hwrec_i_cnt_w_lp = $clog2(iprefix_entries_p+1);
  logic [rv64_priv_width_gp-1:0] fetch_priv_lo;
  logic hwrec_d_entry_v, hwrec_d_config_v, sw_dconfig_v;
  logic [1:0] hwrec_d_slot;
  logic [hwrec_d_idx_w_lp-1:0] hwrec_d_index;
  logic [hwrec_d_cnt_w_lp-1:0] hwrec_d_count;
  logic hwrec_i_entry_v, hwrec_i_count_v;
  logic [hwrec_i_idx_w_lp-1:0] hwrec_i_index;
  logic [hwrec_i_cnt_w_lp-1:0] hwrec_i_count;
  logic [paddr_width_p-1:0] hwrec_d_paddr, hwrec_i_paddr;
  // Per-thread user-code ranges (BP_REPLAY_HWREC_UCODE, needs BP_REPLAY_HWREC
  // and BP_IPREFIX_ENTRIES=1024). The shared kernel-code table keeps the low
  // half; user slot t (D slot 0/1, i.e. the thread whose switch-in fires that
  // slot) owns 256 entries at 512+256t. Slot t learns once, on its
  // (hwrec_learn_at_lp+1)th D trigger: the window records the user-mode
  // (priv 0) instruction misses until a D trigger of another slot (the
  // thread's next futex/pipe wakeup of its partner) or until full; a further
  // trigger of the same slot restarts it (the wakeup trigger precedes the
  // switch-in one). Each later slot-t trigger queues a replay of that range
  // behind any kernel-code replay; a kernel-code trigger preempts a running
  // user-code replay and requeues it.
`ifdef BP_REPLAY_HWREC_UCODE
  localparam bit ucode_lp = 1'b1;
`else
  localparam bit ucode_lp = 1'b0;
`endif
  localparam int kt_els_lp = ucode_lp ? iprefix_entries_p/2 : iprefix_entries_p;
  localparam int ut_els_lp = 256;
  localparam int ut_w_lp = $clog2(ut_els_lp+1);
  logic hwrec_u_entry_v;
  logic [hwrec_i_idx_w_lp-1:0] hwrec_u_index;
  logic u_go, u_go_slot, u_active_r;
  logic [ut_w_lp-1:0] u_go_cnt;
  initial assert (~ucode_lp || iprefix_entries_p == 1024)
    else $error("BP_REPLAY_HWREC_UCODE needs BP_IPREFIX_ENTRIES=1024");
  wire k_itrig = icache_prefix_trigger_v_lo | dcache_replay_follow_trigger_lo;
  wire i_busy = icache_prefix_status_lo[1];
  // BP_REPLAY_TRAPCTX: a D trigger with payload bit 3 only closes the open
  // recording window (the synthesizer's end-of-kernel-episode pulse); it
  // neither replays nor counts toward learning.
`ifdef BP_REPLAY_TRAPCTX
  wire d_xclose_v = dcache_replay_trigger_v_lo & dcache_replay_payload_lo[3];
`else
  wire d_xclose_v = 1'b0;
`endif
  wire d_trig_v = dcache_replay_trigger_v_lo & ~d_xclose_v;
`ifdef BP_REPLAY_HWREC
  localparam int line_lsb_lp = $clog2(dcache_block_width_p/8);
  localparam int iline_lsb_lp = $clog2(icache_block_width_p/8);
  wire d_trig = d_trig_v;
  wire [1:0] d_tslot = dcache_replay_payload_lo[1:0];
  wire i_trig = icache_prefix_trigger_v_lo | dcache_replay_follow_trigger_lo;
  wire d_miss_n = dcache_req_v_lo & dcache_req_yumi_li
    & ((dcache_req_lo.msg_type == e_miss_load) | (dcache_req_lo.msg_type == e_miss_store));
  wire i_miss_n = icache_req_v_lo & icache_req_yumi_li
    & (icache_req_lo.msg_type == e_miss_load) & (fetch_priv_lo != 2'b00);
  wire [paddr_width_p-line_lsb_lp-1:0] d_line_n = dcache_req_lo.addr[paddr_width_p-1:line_lsb_lp];
  // D misses are also recorded one cycle late: the cycle in between reads the
  // block-RAM learning filters below.
  logic d_miss_r;
  logic [paddr_width_p-line_lsb_lp-1:0] d_line;
  always_ff @(posedge posedge_clk) begin
    d_miss_r <= ~reset_i & d_miss_n;
    d_line <= d_line_n;
  end
  wire d_miss = d_miss_r;
  wire [paddr_width_p-iline_lsb_lp-1:0] i_line_n = icache_req_lo.addr[paddr_width_p-1:iline_lsb_lp];
  // I misses are recorded one cycle late (registered) so the presence-filter
  // lookup below starts from a flop, off the I-cache request path.
  logic i_miss_r;
  logic [paddr_width_p-iline_lsb_lp-1:0] i_line;
  always_ff @(posedge posedge_clk) begin
    i_miss_r <= ~reset_i & i_miss_n;
    i_line <= i_line_n;
  end
  wire i_miss = i_miss_r;

  logic [3:0][1:0] d_trig_cnt_r;
  logic d_rec_v_r;
  logic [1:0] d_rec_slot_r;
  logic [paddr_width_p-line_lsb_lp-1:0] d_last_r;
  // Silent multi-window D learning (board r37b: one boot's user-data slot
  // learned a bad single window, work phase 19.0k vs 3.5k). As for the I
  // table, a slot learns over 1 + hwrec_d_append_lp of its own windows with
  // its count unpublished, and records a line only on its second sighting.
  // Windows of different slots interleave (any trigger closes the open one),
  // so the record index, windows left and filter epoch are per slot.
  localparam int hwrec_d_append_lp = 3;
  logic [3:0][hwrec_d_cnt_w_lp-1:0] d_idx_r;
  logic [3:0][1:0] d_left_r;
  logic [3:0][1:0] d_ep_r;
  logic d_app_r;
  wire [hwrec_d_cnt_w_lp-1:0] d_rec_idx_r = d_idx_r[d_rec_slot_r];
  // Per-slot learning cap: a config write with bit 62 set (bit 63 clear)
  // stores its count field as the slot's recording limit (0 = the whole slot)
  // without touching the slot's table or replay count. Software gives only a
  // size (e.g. the registered footprint length), never addresses, so a turn
  // whose hot data is followed by streaming data does not fill the slot with
  // the stream.
  logic [3:0][hwrec_d_cnt_w_lp-1:0] d_cap_r;
  wire d_cap_v = dcache_replay_config_v_lo & ~dcache_replay_payload_lo[63] & dcache_replay_payload_lo[62];
  wire [10:0] d_cap_wide = {dcache_replay_payload_lo[36:32], dcache_replay_payload_lo[7:2]};
  wire [hwrec_d_cnt_w_lp-1:0] d_lim = (d_cap_r[d_rec_slot_r] == '0)
    ? hwrec_d_cnt_w_lp'(dreplay_entries_p) : d_cap_r[d_rec_slot_r];
  wire d_full = d_rec_v_r & (d_rec_idx_r == d_lim);
  wire d_close = d_rec_v_r & (d_trig | d_xclose_v | d_full);
  wire d_open = d_trig & (d_trig_cnt_r[d_tslot] == 2'(hwrec_learn_at_lp));
  // windows left for each slot after a closing window updates its own count
  wire [1:0] d_close_left = d_full ? 2'd0 : (~d_app_r ? 2'(hwrec_d_append_lp) : d_left_r[d_rec_slot_r]);
  wire [1:0] d_tleft = (d_close & (d_rec_slot_r == d_tslot)) ? d_close_left : d_left_r[d_tslot];
  wire d_open_app = d_trig & ~d_open & (d_tleft != '0);
  // Presence and first-sighting filters (as for I), indexed by a hash of the
  // line and tagged {slot, learning epoch}, so one slot's marks never count
  // as another slot's sighting. Each window considers only its first d_lim
  // candidate misses (the slot's cap, else the table size), as the
  // single-window recorder did: a window that runs on into a streaming scan
  // would otherwise mark the whole filter (sim hw12t: false second
  // sightings filled slot 0 with the other slot's stream).
  // Each slot owns a quarter of the filter (index {slot, hash}), so one slot's
  // marks never overwrite another's: with a shared 4K filter, the eviction
  // stream of one slot aliased the other slot's lines and erased their first
  // sightings (sim hw13: nothing admitted). The filters are block RAM with a
  // registered read (r38: as 16K-entry LUT-RAM they did not fit the PYNQ-Z2),
  // addressed by the raw miss so the entry is ready with the registered one.
  // Each filter is 2-way set associative with a 7-bit line tag per way.
  // The XOR-folded index maps whole pages onto each other (two pages whose
  // page bits differ only in the low fold bits permute each other's 64
  // lines), so an untagged entry let the page seen second look already
  // recorded (board r38c: ~10% of fresh learns lost one 4 KiB page), and a
  // tagged direct-mapped entry made the two pages evict each other's first
  // sightings forever (sim hwrec_dalias r38d: nothing admitted). Two ways
  // hold both pages; an entry is live only in the slot's current epoch.
  localparam int dfilt_w_lp = 13;
  localparam int dfilt_t_lp = 7;
  localparam int dfilt_e_lp = dfilt_t_lp + 2;
  wire [dfilt_w_lp-1:0] dfilt_hash_n = d_line_n[0+:dfilt_w_lp] ^ d_line_n[dfilt_w_lp+:dfilt_w_lp];
  // line bits above the fold are folded by a shift: their count depends on
  // paddr_width_p (a part-select past the top fails synthesis on the FPGA config)
  wire [dfilt_t_lp-1:0] dfilt_ltag_n = d_line_n[dfilt_w_lp+:dfilt_t_lp] ^ dfilt_t_lp'(d_line_n >> (2*dfilt_w_lp));
  wire [dfilt_w_lp+1:0] dfilt_ridx = {d_rec_slot_r, dfilt_hash_n};
  logic [dfilt_w_lp+1:0] dfilt_idx;
  logic [dfilt_t_lp-1:0] dfilt_ltag;
  always_ff @(posedge posedge_clk) begin
    dfilt_idx <= dfilt_ridx;
    dfilt_ltag <= dfilt_ltag_n;
  end
  (* ram_style = "block" *) logic [2*dfilt_e_lp-1:0] dpres_mem [0:(1<<(dfilt_w_lp+2))-1];
  (* ram_style = "block" *) logic [2*dfilt_e_lp-1:0] dseen_mem [0:(1<<(dfilt_w_lp+2))-1];
  initial for (int k = 0; k < (1<<(dfilt_w_lp+2)); k++) begin dpres_mem[k] = '0; dseen_mem[k] = '0; end
  logic [2*dfilt_e_lp-1:0] dpres_rq, dseen_rq;
  always_ff @(posedge posedge_clk) begin
    dpres_rq <= dpres_mem[dfilt_ridx];
    dseen_rq <= dseen_mem[dfilt_ridx];
  end
  // A write in the cycle of the read is not seen by the (read-first) RAM:
  // forward the set just written.
  logic dpres_wv_r, dseen_wv_r;
  logic [dfilt_w_lp+1:0] dpres_wi_r, dseen_wi_r;
  logic [2*dfilt_e_lp-1:0] dpres_wd_r, dseen_wd_r;
  wire [2*dfilt_e_lp-1:0] dpres_q = (dpres_wv_r & (dpres_wi_r == dfilt_idx)) ? dpres_wd_r : dpres_rq;
  wire [2*dfilt_e_lp-1:0] dseen_q = (dseen_wv_r & (dseen_wi_r == dfilt_idx)) ? dseen_wd_r : dseen_rq;
  // epoch 0 never matches: it marks an entry never written
  wire [1:0] dfilt_ep = d_ep_r[d_rec_slot_r];
  wire [dfilt_e_lp-1:0] dfilt_tag = {dfilt_ltag, dfilt_ep};
  // a lookup made under another slot's window (a trigger in between) misses
  wire dfilt_ok = (dfilt_idx[dfilt_w_lp+:2] == d_rec_slot_r);
  wire d_present = dfilt_ok & ((dpres_q[0+:dfilt_e_lp] == dfilt_tag) | (dpres_q[dfilt_e_lp+:dfilt_e_lp] == dfilt_tag));
  wire d_seen = dfilt_ok & ((dseen_q[0+:dfilt_e_lp] == dfilt_tag) | (dseen_q[dfilt_e_lp+:dfilt_e_lp] == dfilt_tag));
  // fill a way whose entry is from an old epoch, else evict by a tag bit
  function automatic logic [2*dfilt_e_lp-1:0] dfilt_ins(logic [2*dfilt_e_lp-1:0] q, logic [dfilt_e_lp-1:0] t, logic [1:0] ep);
    if (q[0+:2] != ep)
      return {q[dfilt_e_lp+:dfilt_e_lp], t};
    else if ((q[dfilt_e_lp+:2] != ep) | t[2])
      return {t, q[0+:dfilt_e_lp]};
    else
      return {q[dfilt_e_lp+:dfilt_e_lp], t};
  endfunction
  wire [2*dfilt_e_lp-1:0] dpres_wd_n = dfilt_ins(dpres_q, dfilt_tag, dfilt_ep);
  wire [2*dfilt_e_lp-1:0] dseen_wd_n = dfilt_ins(dseen_q, dfilt_tag, dfilt_ep);
  logic [hwrec_d_cnt_w_lp-1:0] d_budget_r;
  // A relearn clears the slot's filter region (one set per idle write
  // cycle, 8K cycles): the 2-bit epoch wraps every three learns, and a stale
  // entry from three learns back made a recycled physical page look already
  // recorded (board r38c/r38e: one page lost in a case's first replay cell;
  // sim hwrec_dwrap). The slot does not learn until its region is clear.
  logic [3:0] dscrub_pend_r;
  logic dscrub_act_r;
  logic [1:0] dscrub_slot;
  logic [dfilt_w_lp-1:0] dscrub_ptr_r;
  wire [1:0] dscrub_next = dscrub_pend_r[0] ? 2'd0 : dscrub_pend_r[1] ? 2'd1 : dscrub_pend_r[2] ? 2'd2 : 2'd3;
  wire d_cand = d_rec_v_r & ~d_close & d_miss & (d_line != d_last_r) & ~d_present
    & (d_budget_r != d_lim) & ~dscrub_pend_r[d_rec_slot_r];
  wire d_rec = d_cand & d_seen;
  wire d_mark = d_cand & ~d_seen;
  wire d_relearn = dcache_replay_config_v_lo & ~dcache_replay_payload_lo[63] & ~dcache_replay_payload_lo[62]
    & (dcache_replay_payload_lo[7:2] == '0)
    & (dcache_replay_payload_lo[36:32] == '0);

  logic [3:0] i_trig_cnt_r;
  logic [1:0] i_dseen_r;
  // Append learning: one window cannot be trusted to see the whole path
  // (board r29-r31: 304-313-line tables missing ~70 wake-path lines on some
  // boots, 386 on others). After the first window publishes, the next
  // hwrec_i_append_lp eligible windows run with the table replaying and
  // append only the lines that still miss, keeping whatever fits.
  localparam int hwrec_i_append_lp = 3;
  logic [1:0] i_app_left_r;
  logic i_app_r;
  // Presence filter over the table's lines (4096 two-bit epoch entries,
  // indexed by a hash of the line address): a miss whose line is (probably)
  // already in the table is not recorded. During an append window the table
  // is still replaying, so demand misses on lines it has not reached yet would
  // otherwise be appended again (board-r33: the table filled with duplicates).
  // A new first window advances the epoch (1, 2, 3, 1, ...; 0 = never
  // written), emptying the filter at once; a hash collision or an entry three
  // relearns old only drops an append, never adds a wrong line.
  localparam int ifilt_w_lp = 12;
  logic [1:0] ifilt_mem [0:(1<<ifilt_w_lp)-1];
  logic [1:0] ifilt_epoch_r;
  initial for (int k = 0; k < (1<<ifilt_w_lp); k++) ifilt_mem[k] = 2'b00;
  wire [ifilt_w_lp-1:0] ifilt_idx = i_line[0+:ifilt_w_lp] ^ i_line[ifilt_w_lp+:ifilt_w_lp];
  // Applied to append windows only, so a collision never drops a line of the
  // first window.
  wire i_present = (ifilt_mem[ifilt_idx] == ifilt_epoch_r);
  // Two-hit rule for appends (board r34: three append windows filled the
  // table to 512 with one-off kernel lines and slowed every round). An append
  // window records a residual miss only if an earlier append window of the
  // same epoch already missed on it; the first sighting just marks it here.
  // The steady wake path misses every time, one-off paths rarely repeat.
  logic [1:0] iseen_mem [0:(1<<ifilt_w_lp)-1];
  initial for (int k = 0; k < (1<<ifilt_w_lp); k++) iseen_mem[k] = 2'b00;
  wire i_seen = (iseen_mem[ifilt_idx] == ifilt_epoch_r);
  logic i_rec_v_r;
  logic [hwrec_i_cnt_w_lp-1:0] i_rec_idx_r;
  logic [paddr_width_p-iline_lsb_lp-1:0] i_last_r;
  logic [12:0] urun_r;
  logic long_urun_r;
  wire i_full = i_rec_v_r & (i_rec_idx_r == hwrec_i_cnt_w_lp'(kt_els_lp));
  // Close at the first user fetch after two D triggers (the woken partner
  // returning to user mode), so later kernel activity in the partner's turn
  // (timer ticks, faults) stays out; an I trigger also closes (bare metal).
  wire i_close = i_rec_v_r & (((i_trig | (fetch_priv_lo == 2'b00)) & (i_dseen_r == 2'd2)) | i_full);
  wire i_eligible = i_trig & ~i_rec_v_r & (long_urun_r | (hwrec_urun_lp == 0));
  wire i_open = i_eligible & (i_trig_cnt_r == 4'(hwrec_i_learn_at_lp));
  wire i_open_app = i_eligible & ~i_open & (i_app_left_r != '0);
  wire i_cand = i_rec_v_r & ~i_close & i_miss & (i_line != i_last_r) & ~i_present;
  // Silent multi-window learning (board r36: appends with the table already
  // replaying grew it 190 -> 206 -> 512, as replayed lines evicted useful
  // ones that then missed in every later window). All 1 + hwrec_i_append_lp
  // windows now learn with the table not replaying (it is published only
  // when the last one closes), and every window, the first included, records
  // a line only on its second sighting: the table holds the lines that miss
  // in at least two of the windows, so neither a short first window nor
  // one-off kernel paths decide its contents.
  wire i_rec = i_cand & i_seen;
  wire i_mark = i_cand & ~i_seen;
  wire i_relearn = icache_prefix_count_v_lo & ~icache_prefix_clear_v_lo
    & (icache_prefix_count_lo == '0);

  assign hwrec_d_entry_v = d_rec;
  assign hwrec_d_slot = d_rec_slot_r;
  assign hwrec_d_index = d_rec_idx_r[0+:hwrec_d_idx_w_lp];
  assign hwrec_d_paddr = {d_line, line_lsb_lp'(0)};
  // A slot's count is published once, when its last window closes or fills.
  assign hwrec_d_config_v = d_close & (d_full | (d_app_r & (d_left_r[d_rec_slot_r] == '0)));
  assign hwrec_d_count = d_rec_idx_r;
  assign hwrec_i_entry_v = i_rec;
  assign hwrec_i_index = i_rec_idx_r[0+:hwrec_i_idx_w_lp];
  assign hwrec_i_paddr = {i_line, iline_lsb_lp'(0)};
  // Published once, when the last learning window closes. A window that
  // fills the table (the learned path ran into unrelated kernel work) is
  // discarded: count 0, and the next eligible trigger relearns from scratch.
  assign hwrec_i_count_v = i_close & (i_full | (i_app_r & (i_app_left_r == '0)));
  assign hwrec_i_count = i_full ? '0 : i_rec_idx_r;

  always_ff @(posedge posedge_clk)
    if (reset_i) begin
      d_trig_cnt_r <= '0;
      d_cap_r <= '0;
      d_rec_v_r <= 1'b0;
      d_rec_slot_r <= '0;
      d_idx_r <= '0;
      d_left_r <= '0;
      d_ep_r <= '0;
      d_app_r <= 1'b0;
      d_budget_r <= '0;
      d_last_r <= '0;
      i_trig_cnt_r <= '0;
      i_dseen_r <= '0;
      i_rec_v_r <= 1'b0;
      i_rec_idx_r <= '0;
      i_last_r <= '0;
      i_app_left_r <= '0;
      i_app_r <= 1'b0;
      ifilt_epoch_r <= 2'd0;   // the first window moves it to 1
      urun_r <= '0;
      long_urun_r <= 1'b0;
    end else begin
      // D: a closing trigger may open the next window in the same cycle.
      if (d_close) begin
        d_rec_v_r <= 1'b0;
        d_left_r[d_rec_slot_r] <= d_close_left;
      end
      if (d_open) begin
        d_rec_v_r <= 1'b1;
        d_app_r <= 1'b0;
        d_rec_slot_r <= d_tslot;
        d_idx_r[d_tslot] <= '0;
        d_budget_r <= '0;
        d_left_r[d_tslot] <= '0;
        d_ep_r[d_tslot] <= (d_ep_r[d_tslot] == 2'd3) ? 2'd1 : d_ep_r[d_tslot] + 2'd1;
        d_last_r <= '1;
      end else if (d_open_app) begin
        d_rec_v_r <= 1'b1;
        d_app_r <= 1'b1;
        d_rec_slot_r <= d_tslot;
        d_left_r[d_tslot] <= d_tleft - 1'b1;
        d_budget_r <= '0;
        d_last_r <= '1;
      end else if (d_cand) begin
        d_budget_r <= d_budget_r + 1'b1;
        d_last_r <= d_line;
        if (d_rec)
          d_idx_r[d_rec_slot_r] <= d_idx_r[d_rec_slot_r] + 1'b1;
      end
      if (d_cap_v)
        d_cap_r[dcache_replay_payload_lo[1:0]] <= (d_cap_wide > 11'(dreplay_entries_p))
          ? hwrec_d_cnt_w_lp'(dreplay_entries_p) : d_cap_wide[0+:hwrec_d_cnt_w_lp];
      if (d_relearn) begin
        d_trig_cnt_r[dcache_replay_payload_lo[1:0]] <= '0;
        d_left_r[dcache_replay_payload_lo[1:0]] <= '0;
      end
      else if (d_trig & (d_trig_cnt_r[d_tslot] != 2'(hwrec_learn_at_lp+1)))
        d_trig_cnt_r[d_tslot] <= d_trig_cnt_r[d_tslot] + 1'b1;

      // I: user-run length is latched at the first non-user fetch.
      if (fetch_priv_lo == 2'b00) begin
        if (~&urun_r) urun_r <= urun_r + 1'b1;
      end else if (urun_r != '0) begin
        long_urun_r <= (urun_r >= 13'(hwrec_urun_lp));
        urun_r <= '0;
      end
      if (i_close) begin
        i_rec_v_r <= 1'b0;
        // a first window that published starts the append windows; an
        // overflowing one is discarded and relearns (below)
        if (i_full)
          i_app_left_r <= '0;
        else if (~i_app_r)
          i_app_left_r <= 2'(hwrec_i_append_lp);
      end
      if (i_open) begin
        i_rec_v_r <= 1'b1;
        i_app_r <= 1'b0;
        ifilt_epoch_r <= (ifilt_epoch_r == 2'd3) ? 2'd1 : ifilt_epoch_r + 2'd1;
        i_rec_idx_r <= '0;
        i_dseen_r <= '0;
        i_last_r <= '1;
      end else if (i_open_app) begin
        i_rec_v_r <= 1'b1;
        i_app_r <= 1'b1;
        i_app_left_r <= i_app_left_r - 1'b1;
        i_dseen_r <= '0;
        i_last_r <= '1;
      end else begin
        if (i_rec) begin
          i_rec_idx_r <= i_rec_idx_r + 1'b1;
          i_last_r <= i_line;
        end
        if (i_rec_v_r & d_trig & (i_dseen_r != 2'd2))
          i_dseen_r <= i_dseen_r + 1'b1;
      end
      if (i_relearn) begin
        i_trig_cnt_r <= '0;
        i_app_left_r <= '0;
      end
      else if (i_full)              // an overflowing window relearns
        i_trig_cnt_r <= 4'(hwrec_i_learn_at_lp);
      else if (i_eligible & (i_trig_cnt_r != 4'(hwrec_i_learn_at_lp+1)))
        i_trig_cnt_r <= i_trig_cnt_r + 1'b1;
    end
  always_ff @(posedge posedge_clk)
    if (i_rec)
      ifilt_mem[ifilt_idx] <= ifilt_epoch_r;
  always_ff @(posedge posedge_clk)
    if (i_mark)
      iseen_mem[ifilt_idx] <= ifilt_epoch_r;
  wire dpres_we = d_rec & dfilt_ok;
  wire dseen_we = d_mark & dfilt_ok;
  wire dscrub_go = dscrub_act_r & ~dpres_we & ~dseen_we;
  wire [dfilt_w_lp+1:0] dscrub_idx = {dscrub_slot, dscrub_ptr_r};
  always_ff @(posedge posedge_clk)
    if (dpres_we | dscrub_go)
      dpres_mem[dpres_we ? dfilt_idx : dscrub_idx] <= dpres_we ? dpres_wd_n : '0;
  always_ff @(posedge posedge_clk)
    if (dseen_we | dscrub_go)
      dseen_mem[dseen_we ? dfilt_idx : dscrub_idx] <= dseen_we ? dseen_wd_n : '0;
  wire [1:0] d_relearn_slot = dcache_replay_payload_lo[1:0];
  always_ff @(posedge posedge_clk)
    if (reset_i) begin
      dscrub_pend_r <= '0;
      dscrub_act_r <= 1'b0;
      dscrub_slot <= '0;
      dscrub_ptr_r <= '0;
    end else begin
      if (~dscrub_act_r & (dscrub_pend_r != '0)) begin
        dscrub_act_r <= 1'b1;
        dscrub_slot <= dscrub_next;
        dscrub_ptr_r <= '0;
      end else if (dscrub_go) begin
        dscrub_ptr_r <= dscrub_ptr_r + 1'b1;
        if (&dscrub_ptr_r) begin
          dscrub_act_r <= 1'b0;
          dscrub_pend_r[dscrub_slot] <= 1'b0;
        end
      end
      // a relearn of the slot being cleared restarts its sweep (the set
      // below wins over the clear above)
      if (d_relearn) begin
        dscrub_pend_r[d_relearn_slot] <= 1'b1;
        if (dscrub_act_r & (d_relearn_slot == dscrub_slot))
          dscrub_ptr_r <= '0;
      end
    end
  always_ff @(posedge posedge_clk) begin
    dpres_wv_r <= ~reset_i & d_rec & dfilt_ok;
    dseen_wv_r <= ~reset_i & d_mark & dfilt_ok;
    dpres_wi_r <= dfilt_idx;
    dseen_wi_r <= dfilt_idx;
    dpres_wd_r <= dpres_wd_n;
    dseen_wd_r <= dseen_wd_n;
  end

  // User-code recorder (BP_REPLAY_HWREC_UCODE); see the comment at its ports.
  wire u_miss_n = icache_req_v_lo & icache_req_yumi_li
    & (icache_req_lo.msg_type == e_miss_load) & (fetch_priv_lo == 2'b00);
  logic u_miss_r;
  always_ff @(posedge posedge_clk)
    u_miss_r <= ~reset_i & ucode_lp & u_miss_n;
  logic [1:0] u_tcnt_r [2];
  logic [ut_w_lp-1:0] u_cnt_r [2];
  logic u_rec_v_r, u_slot_r, u_pend_r, u_pslot_r, u_go_r;
  logic [ut_w_lp-1:0] u_idx_r;
  logic [paddr_width_p-iline_lsb_lp-1:0] u_last_r;
  wire u_dtrig = ucode_lp & d_trig & ~d_tslot[1];
  wire u_t = d_tslot[0];
  wire u_full = u_rec_v_r & (u_idx_r == ut_w_lp'(ut_els_lp));
  wire u_close = u_rec_v_r & ((d_trig & (d_tslot != {1'b0, u_slot_r})) | u_full);
  wire u_restart = u_rec_v_r & ~u_close & u_dtrig & (u_t == u_slot_r);
  wire u_open = u_dtrig & (u_tcnt_r[u_t] == 2'(hwrec_learn_at_lp));
  wire u_rec = u_rec_v_r & ~u_close & ~u_restart & u_miss_r & (i_line != u_last_r);
  wire u_relearn = ucode_lp & d_relearn & ~dcache_replay_payload_lo[1];
  assign hwrec_u_entry_v = u_rec;
  assign hwrec_u_index = hwrec_i_idx_w_lp'({1'b1, u_slot_r, u_idx_r[0+:ut_w_lp-1]});
  assign u_go = u_pend_r & ~i_busy & ~k_itrig;
  assign u_go_slot = u_pslot_r;
  assign u_go_cnt = u_cnt_r[u_pslot_r];
  always_ff @(posedge posedge_clk)
    if (reset_i) begin
      u_tcnt_r[0] <= '0; u_tcnt_r[1] <= '0;
      u_cnt_r[0] <= '0; u_cnt_r[1] <= '0;
      u_rec_v_r <= 1'b0; u_slot_r <= 1'b0; u_idx_r <= '0; u_last_r <= '0;
      u_pend_r <= 1'b0; u_pslot_r <= 1'b0; u_active_r <= 1'b0; u_go_r <= 1'b0;
    end else begin
      if (u_close) begin
        u_rec_v_r <= 1'b0;
        // an empty window (no user run before the closing trigger) retries
        if (u_idx_r != '0)
          u_cnt_r[u_slot_r] <= u_idx_r;
        else
          u_tcnt_r[u_slot_r] <= 2'(hwrec_learn_at_lp);
      end
      if (u_open | u_restart) begin
        u_rec_v_r <= 1'b1;
        u_slot_r <= u_t;
        u_idx_r <= '0;
        u_last_r <= '1;
      end else if (u_rec) begin
        u_idx_r <= u_idx_r + 1'b1;
        u_last_r <= i_line;
      end
      if (u_dtrig & (u_tcnt_r[u_t] != 2'(hwrec_learn_at_lp+1)))
        u_tcnt_r[u_t] <= u_tcnt_r[u_t] + 1'b1;
      if (u_relearn) begin
        u_tcnt_r[dcache_replay_payload_lo[0]] <= '0;
        u_cnt_r[dcache_replay_payload_lo[0]] <= '0;
      end
      // replay queue: one pending range; a kernel trigger preempts and requeues
      u_go_r <= u_go;
      u_active_r <= u_go | (u_active_r & (i_busy | u_go_r) & ~k_itrig);
      if (u_dtrig & (u_cnt_r[u_t] != '0)) begin
        u_pend_r <= 1'b1;
        u_pslot_r <= u_t;
      end else if (k_itrig & u_active_r)
        u_pend_r <= 1'b1;
      else if (u_go)
        u_pend_r <= 1'b0;
    end
  // A counter-clear write (bit 63) must not overwrite a learned slot.
  assign sw_dconfig_v = dcache_replay_config_v_lo & ~dcache_replay_payload_lo[63] & ~dcache_replay_payload_lo[62];
`else
  assign hwrec_u_entry_v = 1'b0;
  assign hwrec_u_index = '0;
  assign u_go = 1'b0;
  assign u_go_slot = 1'b0;
  assign u_go_cnt = '0;
  assign u_active_r = 1'b0;
  assign sw_dconfig_v = dcache_replay_config_v_lo;
  assign hwrec_d_entry_v = 1'b0;
  assign hwrec_d_slot = '0;
  assign hwrec_d_index = '0;
  assign hwrec_d_paddr = '0;
  assign hwrec_d_config_v = 1'b0;
  assign hwrec_d_count = '0;
  assign hwrec_i_entry_v = 1'b0;
  assign hwrec_i_index = '0;
  assign hwrec_i_paddr = '0;
  assign hwrec_i_count_v = 1'b0;
  assign hwrec_i_count = '0;
`endif
  logic dcache_replay_core_yumi_lo, dcache_replay_core_accepted_lo;
  logic [`BSG_WIDTH(dcache_prefetch_els_p+1)-1:0]
    dcache_prefetch_outstanding_count_lo, dcache_prefetch_complete_count_lo;
  logic [2:0] dcache_prefetch_outstanding_status_lo;
  logic dcache_prefetch_complete_status_lo;
  always_comb begin
    dcache_prefetch_outstanding_status_lo
      = (dcache_prefetch_outstanding_count_lo > 7)
        ? 3'd7 : 3'(dcache_prefetch_outstanding_count_lo);
    dcache_prefetch_complete_status_lo
      = |dcache_prefetch_complete_count_lo;
  end
  logic [paddr_width_p-1:0] dcache_preview_paddr_li;
  logic dcache_preview_v_li;
  logic physical_preview_uncached_lo, physical_preview_nonidem_lo;
  logic physical_preview_dram_lo;
  logic physical_preview_idle_lo;
  bp_pma
   #(.bp_params_p(bp_params_p))
   physical_preview_pma
    (.clk_i(posedge_clk)
     ,.reset_i(reset_i)
     ,.ptag_i(dcache_preview_paddr_li[page_offset_width_gp+:ptag_width_p])
     ,.uncached_mode_i(1'b0)
     ,.nonspec_mode_i(1'b0)
     ,.uncached_o(physical_preview_uncached_lo)
     ,.nonidem_o(physical_preview_nonidem_lo)
     ,.dram_o(physical_preview_dram_lo)
     );
  // Only cached, idempotent DRAM may be read speculatively. The request is
  // best effort and never backpressures architectural retirement.
  wire physical_preview_allowed_lo = dcache_preview_v_li
    & physical_preview_dram_lo & ~physical_preview_uncached_lo
    & ~physical_preview_nonidem_lo;
  assign dcache_preview_paddr_li = physical_preview_v_lo
                                   ? physical_preview_paddr_lo
                                   : dcache_replay_paddr_lo;
  assign dcache_preview_v_li = physical_preview_v_lo | dcache_replay_v_lo;
  wire dcache_replay_allowed_lo = dcache_replay_v_lo
    & ~physical_preview_v_lo & (dcache_replay_paddr_lo != '0)
    & physical_preview_allowed_lo;
  assign dcache_replay_accepted_li = dcache_replay_core_accepted_lo;
  assign dcache_replay_yumi_li = dcache_replay_v_lo
    & (dcache_replay_core_yumi_lo
       | (~physical_preview_v_lo
          & ((dcache_replay_paddr_lo == '0) | ~physical_preview_allowed_lo)));
  logic [dcache_req_id_width_p-1:0] dcache_req_id_li;
  logic dcache_req_critical_li, dcache_req_last_li;
  logic dcache_req_credits_full_li, dcache_req_credits_empty_li;

  bp_be_dcache_tag_mem_pkt_s dcache_tag_mem_pkt_li;
  logic dcache_tag_mem_pkt_v_li, dcache_tag_mem_pkt_yumi_lo;
  bp_be_dcache_tag_info_s dcache_tag_mem_lo;
  logic [dcache_assoc_p*($bits(bp_be_dcache_tag_info_s)+1)-1:0] dcache_tag_row_lo;
  logic [dcache_block_width_p-1:0] dcache_fill_line_lo;
  bp_be_dcache_data_mem_pkt_s dcache_data_mem_pkt_li;
  logic dcache_data_mem_pkt_v_li, dcache_data_mem_pkt_yumi_lo;
  logic [dcache_block_width_p-1:0] dcache_data_mem_lo;
  bp_be_dcache_stat_mem_pkt_s dcache_stat_mem_pkt_li;
  logic dcache_stat_mem_pkt_v_li, dcache_stat_mem_pkt_yumi_lo;
  bp_be_dcache_stat_info_s dcache_stat_mem_lo;

  wire posedge_clk = clk_i;
  wire negedge_clk = ~clk_i;


  // Global S/M CSR 0x5c2: I enable, D enable, D demand-copy, I demand-copy.
  // A command that changes a lane enable clears both stores (see below). Keep
  // the clear pulse registered for a full cycle:
  // I UCE runs at the positive edge, D UCE at the negative edge. Accepted
  // operations still drain; enable/clear never abandons transport ownership.
  logic retained_control_cmd_v;
  logic [3:0] retained_control_cmd, retained_control_r;
  logic retained_control_clear_r;
  logic [63:0] retained_status;
  logic dcache_retained_mutation_v, dcache_retained_maintenance_v;
  logic [paddr_width_p-1:0] dcache_retained_mutation_paddr;
  logic icache_retained_capture_cancel;
  logic [1:0] retained_lookup_v, retained_lookup_ready;
  logic [1:0][paddr_width_p-1:0] retained_lookup_addr;
  logic [1:0] retained_resp_v, retained_resp_ready, retained_resp_hit;
  logic [1:0][511:0] retained_resp_data;
  logic [1:0] retained_insert_v, retained_insert_ready;
  logic [1:0][paddr_width_p-1:0] retained_insert_addr;
  logic [1:0][511:0] retained_insert_data;
  logic [1:0] retained_insert_replace, retained_insert_cancel;
  logic [1:0] retained_insert_done, retained_insert_published;
  logic [1:0] retained_clear, retained_backend_busy, retained_uce_idle;
  logic [1:0] retained_maintenance, retained_epoch_wrap, retained_wrap_seen_r;

  wire [1:0] retained_control_enable_next =
    {retained_control_cmd[1] & (retained_d_lines_p != 0),
     retained_control_cmd[0] & (retained_i_lines_p != 0)};
  always_ff @(posedge clk_i) begin
    if (reset_i) begin
      retained_control_r <= '0;
      retained_control_clear_r <= 1'b0;
      retained_wrap_seen_r <= '0;
    end else begin
      // Clear only when a lane's lookup enable changes. A command that keeps
      // both enables and toggles only demand capture preserves the retained
      // payload, so software can capture one task's fills and keep them while
      // another task runs with capture off. Correctness never depends on this
      // clear: every D mutation still invalidates its retained set, and cache
      // maintenance (including fence.i) still clears the affected lanes.
      retained_control_clear_r <= retained_buffer_p & retained_control_cmd_v
        & (retained_control_enable_next != retained_control_r[1:0]);
      if (retained_buffer_p & retained_control_cmd_v) begin
        retained_control_r[0] <= retained_control_cmd[0] & (retained_i_lines_p != 0);
        retained_control_r[1] <= retained_control_cmd[1] & (retained_d_lines_p != 0);
        retained_control_r[2] <= retained_control_cmd[2] & retained_control_cmd[1]
                                & (retained_d_lines_p != 0);
        retained_control_r[3] <= retained_control_cmd[3] & retained_control_cmd[0]
                                & (retained_i_lines_p != 0);
        retained_wrap_seen_r <= retained_epoch_wrap;
      end else
        retained_wrap_seen_r <= retained_wrap_seen_r | retained_epoch_wrap;
    end
  end
  assign retained_clear[0] = retained_control_clear_r | retained_maintenance[0];
  assign retained_clear[1] = retained_control_clear_r | retained_maintenance[1]
                             | dcache_retained_maintenance_v;
  always_comb begin
    retained_status = '0;
    if (retained_buffer_p) begin
      retained_status[63] = 1'b1;
      retained_status[3:0] = retained_control_r;
      retained_status[9:8] = ~retained_uce_idle | retained_backend_busy
                            | {2{retained_control_clear_r}};
      retained_status[11:10] = retained_wrap_seen_r;
      retained_status[31:16] = 16'(retained_i_lines_p);
      retained_status[47:32] = 16'(retained_d_lines_p);
      retained_status[55:48] = 8'($clog2(retained_sets_p));
      retained_status[56] = 1'b1; // full 64-byte payload
      retained_status[57] = 1'b1; // conservative same-set mutation invalidation
    end
  end
  if (retained_buffer_p) begin : retained_store
    bp_retained_line_store
     #(.paddr_width_p(paddr_width_p), .sets_p(retained_sets_p)
       ,.i_lines_p(retained_i_lines_p), .d_lines_p(retained_d_lines_p))
     storage
      (.clk_i({negedge_clk, posedge_clk}), .reset_i({2{reset_i}})
       ,.clear_i(retained_clear)
       ,.invalidate_v_i({dcache_retained_mutation_v, 1'b0})
       ,.invalidate_addr_i({dcache_retained_mutation_paddr, {paddr_width_p{1'b0}}})
       ,.lookup_v_i(retained_lookup_v), .lookup_ready_o(retained_lookup_ready)
       ,.lookup_addr_i(retained_lookup_addr)
       ,.resp_v_o(retained_resp_v), .resp_ready_i(retained_resp_ready)
       ,.resp_hit_o(retained_resp_hit), .resp_data_o(retained_resp_data)
       ,.insert_v_i(retained_insert_v), .insert_ready_o(retained_insert_ready)
       ,.insert_addr_i(retained_insert_addr), .insert_data_i(retained_insert_data)
       ,.insert_replace_i(retained_insert_replace), .insert_cancel_i(retained_insert_cancel)
       ,.insert_done_o(retained_insert_done), .insert_published_o(retained_insert_published)
       ,.busy_o(retained_backend_busy), .epoch_wrap_o(retained_epoch_wrap));
    initial begin
      assert (icache_block_width_p == 512 && dcache_block_width_p == 512)
        else $error("retained payload requires full 64-byte I/D cache lines");
      assert (retained_i_lines_p <= 65535 && retained_d_lines_p <= 65535)
        else $error("retained geometry exceeds CSR representation");
    end
  end else begin : no_retained_store
    assign retained_lookup_ready = '0;
    assign retained_resp_v = '0;
    assign retained_resp_hit = '0;
    assign retained_resp_data = '0;
    assign retained_insert_ready = '0;
    assign retained_insert_done = '0;
    assign retained_insert_published = '0;
    assign retained_backend_busy = '0;
    assign retained_epoch_wrap = '0;
  end

  wire [did_width_p-1:0] did_li = cfg_bus_cast_i.did;
  wire [1:0][lce_id_width_p-1:0] lce_id_li = {cfg_bus_cast_i.dcache_id, cfg_bus_cast_i.icache_id};
  bp_core_minimal
   #(.bp_params_p(bp_params_p)
     ,.cache_miss_trace_p(cache_miss_trace_p)
     ,.retained_buffer_p(retained_buffer_p)
     ,.icache_replay_buffer_p(~retained_buffer_p)
     ,.icache_replay_buffer_els_p(32)
     )
   core_minimal
    (.clk_i(posedge_clk)
     ,.l2_miss_v_i(l2_miss_v_i)
     ,.l2_filter_status_i(l2_filter_status_i)
     ,.reset_i(reset_i)
     ,.retained_control_status_i(retained_status)
     ,.retained_control_cmd_v_o(retained_control_cmd_v)
     ,.retained_control_o(retained_control_cmd)
     ,.dcache_retained_mutation_v_o(dcache_retained_mutation_v)
     ,.dcache_retained_mutation_paddr_o(dcache_retained_mutation_paddr)
     ,.dcache_retained_maintenance_v_o(dcache_retained_maintenance_v)
     // The optional per-word I$ adapter is not used by this architecture.
     // Both sides restore complete L1 lines through their ordinary UCEs.
     ,.icache_retention_lookup_enable_i(1'b0)
     ,.icache_retained_lookup_v_o()
     ,.icache_retained_lookup_ready_i(1'b0)
     ,.icache_retained_lookup_paddr_o()
     ,.icache_retained_resp_v_i(1'b0)
     ,.icache_retained_resp_ready_o()
     ,.icache_retained_resp_hit_i(1'b0)
     ,.icache_retained_resp_data_i('0)
     ,.icache_retained_insert_v_o()
     ,.icache_retained_insert_ready_i(1'b0)
     ,.icache_retained_insert_paddr_o()
     ,.icache_retained_insert_data_o()
     ,.icache_retained_insert_replace_o()
     ,.icache_retained_insert_cancel_o()
     ,.icache_retained_insert_done_i(1'b0)
     ,.icache_retained_insert_published_i(1'b0)
     ,.icache_retained_clear_o()
     ,.icache_retained_drop_o()
     ,.icache_retained_capture_cancel_o(icache_retained_capture_cancel)
     ,.icache_retained_idle_o()
     ,.cfg_bus_i(cfg_bus_cast_i)
     ,.physical_preview_v_o(physical_preview_v_lo)
     ,.physical_preview_paddr_o(physical_preview_paddr_lo)
     ,.physical_preview_idle_i(physical_preview_idle_lo)
     ,.dcache_replay_status_i(dcache_replay_status_lo)
     ,.dcache_replay_entry_v_o(dcache_replay_entry_v_lo)
     ,.dcache_replay_config_v_o(dcache_replay_config_v_lo)
     ,.dcache_replay_trigger_v_o(dcache_replay_trigger_v_lo)
     ,.dcache_replay_payload_o(dcache_replay_payload_lo)
     ,.dcache_replay_v_i(dcache_replay_allowed_lo)
     ,.dcache_replay_paddr_i(dcache_replay_paddr_lo)
     ,.dcache_replay_yumi_o(dcache_replay_core_yumi_lo)
     ,.dcache_replay_accepted_o(dcache_replay_core_accepted_lo)

     ,.icache_req_o(icache_req_lo)
     ,.icache_req_v_o(icache_req_v_lo)
     ,.icache_req_yumi_i(icache_req_yumi_li)
     ,.icache_req_lock_i(icache_req_lock_li)
     ,.icache_req_metadata_o(icache_req_metadata_lo)
     ,.icache_req_metadata_v_o(icache_req_metadata_v_lo)
     ,.icache_req_id_i(icache_req_id_li)
     ,.icache_req_critical_i(icache_req_critical_li)
     ,.icache_req_last_i(icache_req_last_li)
     ,.icache_req_credits_full_i(icache_req_credits_full_li)
     ,.icache_req_credits_empty_i(icache_req_credits_empty_li)

     ,.icache_tag_mem_pkt_i(icache_tag_mem_pkt_li)
     ,.icache_tag_mem_pkt_v_i(icache_tag_mem_pkt_v_li)
     ,.icache_tag_mem_pkt_yumi_o(icache_tag_mem_pkt_yumi_lo)
     ,.icache_tag_mem_o(icache_tag_mem_lo)
     ,.icache_tag_row_o(icache_tag_row_lo)
     ,.icache_fill_line_i(icache_fill_line_lo)

     ,.icache_data_mem_pkt_i(icache_data_mem_pkt_li)
     ,.icache_data_mem_pkt_v_i(icache_data_mem_pkt_v_li)
     ,.icache_data_mem_pkt_yumi_o(icache_data_mem_pkt_yumi_lo)
     ,.icache_data_mem_o(icache_data_mem_lo)

     ,.icache_stat_mem_pkt_v_i(icache_stat_mem_pkt_v_li)
     ,.icache_stat_mem_pkt_i(icache_stat_mem_pkt_li)
     ,.icache_stat_mem_pkt_yumi_o(icache_stat_mem_pkt_yumi_lo)
     ,.icache_stat_mem_o(icache_stat_mem_lo)

     ,.dcache_req_o(dcache_req_lo)
     ,.dcache_req_v_o(dcache_req_v_lo)
     ,.dcache_req_yumi_i(dcache_req_yumi_li)
     ,.dcache_req_lock_i(dcache_req_lock_li)
     ,.dcache_req_metadata_o(dcache_req_metadata_lo)
     ,.dcache_req_metadata_v_o(dcache_req_metadata_v_lo)
     ,.dcache_req_id_i(dcache_req_id_li)
     ,.dcache_req_critical_i(dcache_req_critical_li)
     ,.dcache_req_last_i(dcache_req_last_li)
     ,.dcache_req_credits_full_i(dcache_req_credits_full_li)
     ,.dcache_req_credits_empty_i(dcache_req_credits_empty_li)

     ,.dcache_tag_mem_pkt_i(dcache_tag_mem_pkt_li)
     ,.dcache_tag_mem_pkt_v_i(dcache_tag_mem_pkt_v_li)
     ,.dcache_tag_mem_pkt_yumi_o(dcache_tag_mem_pkt_yumi_lo)
     ,.dcache_tag_mem_o(dcache_tag_mem_lo)
     ,.dcache_tag_row_o(dcache_tag_row_lo)
     ,.dcache_fill_line_i(dcache_fill_line_lo)

     ,.dcache_data_mem_pkt_i(dcache_data_mem_pkt_li)
     ,.dcache_data_mem_pkt_v_i(dcache_data_mem_pkt_v_li)
     ,.dcache_data_mem_pkt_yumi_o(dcache_data_mem_pkt_yumi_lo)
     ,.dcache_data_mem_o(dcache_data_mem_lo)

     ,.dcache_stat_mem_pkt_v_i(dcache_stat_mem_pkt_v_li)
     ,.dcache_stat_mem_pkt_i(dcache_stat_mem_pkt_li)
     ,.dcache_stat_mem_pkt_yumi_o(dcache_stat_mem_pkt_yumi_lo)
     ,.dcache_stat_mem_o(dcache_stat_mem_lo)

     ,.debug_irq_i(debug_irq_i)
     ,.timer_irq_i(timer_irq_i)
     ,.software_irq_i(software_irq_i)
     ,.m_external_irq_i(m_external_irq_i)
     ,.s_external_irq_i(s_external_irq_i)
     ,.fetch_priv_o(fetch_priv_lo)
     ,.icache_replay_query_v_i(icache_replay_query_v_lo)
     ,.icache_replay_query_paddr_i(icache_replay_query_paddr_lo)
     ,.icache_replay_query_hit_o(icache_replay_query_hit_li)
     ,.icache_replay_ready_i(icache_replay_direct_ready_lo)
     ,.icache_replay_v_o(icache_replay_v_lo)
     ,.icache_replay_paddr_o(icache_replay_paddr_lo)
     ,.icache_prefix_status_i(icache_prefix_status_lo)
     ,.icache_prefix_entry_v_o(icache_prefix_entry_v_lo)
     ,.icache_prefix_entry_index_o(icache_prefix_entry_index_lo)
     ,.icache_prefix_entry_paddr_o(icache_prefix_entry_paddr_lo)
     ,.icache_prefix_count_v_o(icache_prefix_count_v_lo)
     ,.icache_prefix_count_o(icache_prefix_count_lo)
     ,.icache_prefix_trigger_v_o(icache_prefix_trigger_v_lo)
     ,.icache_prefix_trigger_range_v_o(icache_prefix_trigger_range_v_lo)
     ,.icache_prefix_trigger_start_o(icache_prefix_trigger_start_lo)
     ,.icache_prefix_trigger_count_o(icache_prefix_trigger_count_lo)
     ,.icache_prefix_clear_v_o(icache_prefix_clear_v_lo)
     );

  bp_icache_replay_ctrl
   #(.paddr_width_p(paddr_width_p), .els_p(iprefix_entries_p))
   icache_replay_ctrl
    (.clk_i(posedge_clk)
     ,.reset_i(reset_i)
     ,.direct_v_i(icache_replay_v_lo)
     ,.direct_paddr_i(icache_replay_paddr_lo)
     ,.direct_ready_o(icache_replay_direct_ready_lo)
     ,.entry_write_v_i(icache_prefix_entry_v_lo | hwrec_i_entry_v | hwrec_u_entry_v)
     ,.entry_write_index_i(hwrec_i_entry_v ? hwrec_i_index : hwrec_u_entry_v ? hwrec_u_index
                           : $clog2(iprefix_entries_p)'(icache_prefix_entry_index_lo))
     ,.entry_write_paddr_i((hwrec_i_entry_v | hwrec_u_entry_v) ? hwrec_i_paddr : icache_prefix_entry_paddr_lo)
     ,.count_write_v_i(icache_prefix_count_v_lo | hwrec_i_count_v)
     ,.count_i(hwrec_i_count_v ? hwrec_i_count : $clog2(iprefix_entries_p+1)'(icache_prefix_count_lo))
     ,.clear_counters_i(icache_prefix_clear_v_lo)
     ,.trigger_v_i(k_itrig | u_go)
     ,.trigger_range_v_i(u_go | (icache_prefix_trigger_v_lo
                         & ~dcache_replay_follow_trigger_lo
                         & icache_prefix_trigger_range_v_lo))
     ,.trigger_start_i(u_go ? $clog2(iprefix_entries_p)'({1'b1, u_go_slot, 8'b0})
                       : $clog2(iprefix_entries_p)'(icache_prefix_trigger_start_lo))
     ,.trigger_count_i(u_go ? $clog2(iprefix_entries_p+1)'(u_go_cnt)
                       : $clog2(iprefix_entries_p+1)'(icache_prefix_trigger_count_lo))
     ,.trigger_abs_i(u_go)
     ,.trigger_preempt_i(k_itrig & u_active_r)
     ,.resident_query_v_o(icache_replay_query_v_lo)
     ,.resident_query_paddr_o(icache_replay_query_paddr_lo)
     ,.resident_i(icache_replay_query_hit_li)
     ,.replay_v_o(icache_replay_lane_v_lo)
     ,.replay_paddr_o(icache_replay_lane_paddr_lo)
     ,.replay_ready_i(icache_replay_lane_ready_li)
     ,.status_o(icache_prefix_status_lo)
     );

  bp_uce
   #(.bp_params_p(bp_params_p)
     ,.retained_buffer_p(retained_buffer_p)
     ,.assoc_p(icache_assoc_p)
     ,.sets_p(icache_sets_p)
     ,.block_width_p(icache_block_width_p)
     ,.fill_width_p(icache_fill_width_p)
     ,.data_width_p(icache_data_width_p)
     ,.tag_width_p(icache_tag_width_p)
     ,.id_width_p(icache_req_id_width_p)
     ,.writeback_p(icache_features_p[e_cfg_writeback])
     ,.prefetch_p(1'b1)
     ,.prefetch_els_p(icache_pf_els_p)
     ,.prefetch_full_line_p(1'b1)
     ,.prefetch_demand_priority_p(1'b1)
     ,.prefetch_critical_forward_p(1'b0)
`ifdef BP_REPLAY_ICACHE_NODRAIN
     ,.install_drain_p(1'b0)
`endif
     ,.prefetch_side_buffer_p(~retained_buffer_p & ~replay_install_p)
     )
   icache_uce
    (.clk_i(posedge_clk)
     ,.reset_i(reset_i)

     ,.did_i(did_li)
     ,.lce_id_i(lce_id_li[0])
     ,.retained_enable_i(retained_control_r[0])
     ,.retained_demand_capture_i(retained_control_r[3])
     ,.retained_capture_cancel_i(icache_retained_capture_cancel)
     ,.retained_clear_i(retained_clear[0])
     ,.retained_maintenance_o(retained_maintenance[0])
     ,.retained_mutation_v_i(1'b0)
     ,.retained_mutation_paddr_i('0)
     ,.retained_idle_o(retained_uce_idle[0])
     ,.retained_lookup_v_o(retained_lookup_v[0])
     ,.retained_lookup_ready_i(retained_lookup_ready[0])
     ,.retained_lookup_addr_o(retained_lookup_addr[0])
     ,.retained_resp_v_i(retained_resp_v[0])
     ,.retained_resp_ready_o(retained_resp_ready[0])
     ,.retained_resp_hit_i(retained_resp_hit[0])
     ,.retained_resp_data_i(retained_resp_data[0])
     ,.retained_insert_v_o(retained_insert_v[0])
     ,.retained_insert_ready_i(retained_insert_ready[0])
     ,.retained_insert_addr_o(retained_insert_addr[0])
     ,.retained_insert_data_o(retained_insert_data[0])
     ,.retained_insert_replace_o(retained_insert_replace[0])
     ,.retained_insert_cancel_o(retained_insert_cancel[0])
     ,.retained_insert_done_i(retained_insert_done[0])
     ,.retained_insert_published_i(retained_insert_published[0])
     ,.retained_backend_busy_i(retained_backend_busy[0])

     ,.cache_req_i(icache_req_lo)
     ,.cache_req_v_i(icache_req_v_lo)
     ,.cache_req_yumi_o(icache_req_yumi_li)
     ,.cache_req_lock_o()
     ,.cache_req_lock_state_o(icache_req_lock_li)
     ,.demand_active_o(icache_demand_active_lo)
     ,.replay_inflight_o(icache_replay_inflight_lo)
     ,.replay_issue_throttle_i(replay_issue_throttle)
     ,.cache_req_metadata_i(icache_req_metadata_lo)
     ,.cache_req_metadata_v_i(icache_req_metadata_v_lo)
     ,.preview_paddr_i('0)
     ,.preview_v_i(1'b0)
     ,.preview_cancel_i(1'b0)
     ,.preview_ready_o()
     ,.preview_idle_o()
     ,.cache_req_id_o(icache_req_id_li)
     ,.cache_req_critical_o(icache_req_critical_li)
     ,.cache_req_last_o(icache_req_last_li)
     ,.cache_req_credits_full_o(icache_req_credits_full_li)
     ,.cache_req_credits_empty_o(icache_req_credits_empty_li)

     ,.detached_prefetch_addr_i(icache_replay_lane_paddr_lo)
     ,.detached_prefetch_v_i(icache_replay_lane_v_lo)
     ,.detached_prefetch_ready_and_o(icache_replay_lane_ready_li)
     ,.prefetch_outstanding_o()
     ,.prefetch_complete_o()

     ,.tag_mem_pkt_o(icache_tag_mem_pkt_li)
     ,.tag_mem_pkt_v_o(icache_tag_mem_pkt_v_li)
     ,.tag_mem_pkt_yumi_i(icache_tag_mem_pkt_yumi_lo)
     ,.tag_mem_i(icache_tag_mem_lo)
     ,.tag_row_i(icache_tag_row_lo)
     ,.install_line_o(icache_fill_line_lo)

     ,.data_mem_pkt_o(icache_data_mem_pkt_li)
     ,.data_mem_pkt_v_o(icache_data_mem_pkt_v_li)
     ,.data_mem_pkt_yumi_i(icache_data_mem_pkt_yumi_lo)
     ,.data_mem_i(icache_data_mem_lo)

     ,.stat_mem_pkt_o(icache_stat_mem_pkt_li)
     ,.stat_mem_pkt_v_o(icache_stat_mem_pkt_v_li)
     ,.stat_mem_pkt_yumi_i(icache_stat_mem_pkt_yumi_lo)
     ,.stat_mem_i(icache_stat_mem_lo)

     ,.mem_fwd_header_o(mem_fwd_header_o[0])
     ,.mem_fwd_data_o(mem_fwd_data_o[0])
     ,.mem_fwd_v_o(mem_fwd_v_o[0])
     ,.mem_fwd_ready_and_i(mem_fwd_ready_and_i[0])

     ,.mem_rev_header_i(mem_rev_header_i[0])
     ,.mem_rev_data_i(mem_rev_data_i[0])
     ,.mem_rev_v_i(mem_rev_v_i[0])
     ,.mem_rev_ready_and_o(mem_rev_ready_and_o[0])
     );

  bp_bedrock_mem_fwd_header_s [1:1] _mem_fwd_header_o;
  logic [1:1][bedrock_fill_width_p-1:0] _mem_fwd_data_o;
  logic [1:1] _mem_fwd_v_o, _mem_fwd_ready_and_i;
  bp_bedrock_mem_rev_header_s [1:1] _mem_rev_header_i;
  logic [1:1][bedrock_fill_width_p-1:0] _mem_rev_data_i;
  logic [1:1] _mem_rev_v_i, _mem_rev_ready_and_o;

  // Wide D replay tables take index bits 52:48 above the original 44:40
  // field and count bits 36:32 above 7:2; both are zero for <=32 entries.
  localparam dreplay_index_w_lp = $clog2(dreplay_entries_p);
  localparam dreplay_count_w_lp = $clog2(dreplay_entries_p+1);
  wire [9:0] dreplay_index_wide = {dcache_replay_payload_lo[52:48], dcache_replay_payload_lo[44:40]};
  wire [10:0] dreplay_count_wide = {dcache_replay_payload_lo[36:32], dcache_replay_payload_lo[7:2]};
  bp_dcache_replay_ctrl
   #(.paddr_width_p(paddr_width_p), .entries_per_slot_p(dreplay_entries_p))
   dcache_replay_ctrl
    (.clk_i(posedge_clk)
     ,.reset_i(reset_i)
     ,.entry_write_v_i(dcache_replay_entry_v_lo | hwrec_d_entry_v)
     ,.entry_write_slot_i(hwrec_d_entry_v ? hwrec_d_slot : dcache_replay_payload_lo[46:45])
     ,.entry_write_index_i(hwrec_d_entry_v ? hwrec_d_index : dreplay_index_wide[0+:dreplay_index_w_lp])
     ,.entry_write_paddr_i(hwrec_d_entry_v ? hwrec_d_paddr : dcache_replay_payload_lo[0+:paddr_width_p])
     ,.config_write_v_i(sw_dconfig_v | hwrec_d_config_v)
     ,.config_write_slot_i(hwrec_d_config_v ? hwrec_d_slot : dcache_replay_payload_lo[1:0])
     ,.config_write_count_i(hwrec_d_config_v ? hwrec_d_count : dreplay_count_wide[0+:dreplay_count_w_lp])
     ,.config_write_delay_i(hwrec_d_config_v ? 16'd0 : dcache_replay_payload_lo[23:8])
     ,.config_write_gap_i(hwrec_d_config_v ? 8'd0 : dcache_replay_payload_lo[31:24])
     ,.trigger_v_i(d_trig_v)
     ,.trigger_slot_i(dcache_replay_payload_lo[1:0])
     ,.trigger_follow_i(dcache_replay_payload_lo[2])
     ,.replay_v_o(dcache_replay_v_lo)
     ,.replay_paddr_o(dcache_replay_paddr_lo)
     ,.replay_yumi_i(dcache_replay_yumi_li)
     ,.replay_accepted_i(dcache_replay_accepted_li)
     ,.downstream_outstanding_i(dcache_prefetch_outstanding_status_lo)
     ,.downstream_complete_i(dcache_prefetch_complete_status_lo)
     // A follow may preempt a user-code replay (UCODE). The configured-count
     // field starts at bit 4 and is clog2(entries+1) wide.
     ,.follow_ready_i(~icache_prefix_status_lo[1] | u_active_r)
     ,.follow_active_i(icache_prefix_status_lo[1])
     ,.follow_configured_i(|icache_prefix_status_lo[4+:$clog2(iprefix_entries_p+1)])
     ,.follow_trigger_o(dcache_replay_follow_trigger_lo)
     ,.clear_counters_i(dcache_replay_config_v_lo
                        & dcache_replay_payload_lo[dword_width_gp-1])
     ,.status_o(dcache_replay_status_lo)
     );

  bp_uce
   #(.bp_params_p(bp_params_p)
     ,.retained_buffer_p(retained_buffer_p)
     ,.assoc_p(dcache_assoc_p)
     ,.sets_p(dcache_sets_p)
     ,.block_width_p(dcache_block_width_p)
     ,.fill_width_p(dcache_fill_width_p)
     ,.data_width_p(dcache_data_width_p)
     ,.tag_width_p(dcache_tag_width_p)
     ,.id_width_p(dcache_req_id_width_p)
     ,.writeback_p(dcache_features_p[e_cfg_writeback])
     ,.prefetch_els_p(dcache_prefetch_els_p)
     ,.prefetch_full_line_p(retained_buffer_p ? 1'b1 : dcache_prefetch_full_line_p)
     ,.prefetch_critical_forward_p(~retained_buffer_p)
     ,.prefetch_ignore_credits_p(1'b1)
     )
   dcache_uce
    (.clk_i(negedge_clk)
     ,.reset_i(reset_i)

     ,.did_i(did_li)
     ,.lce_id_i(lce_id_li[1])
     ,.retained_enable_i(retained_control_r[1])
     ,.retained_demand_capture_i(retained_control_r[2])
     ,.retained_capture_cancel_i(1'b0)
     ,.retained_clear_i(retained_clear[1])
     ,.retained_maintenance_o(retained_maintenance[1])
     ,.retained_mutation_v_i(dcache_retained_mutation_v)
     ,.retained_mutation_paddr_i(dcache_retained_mutation_paddr)
     ,.retained_idle_o(retained_uce_idle[1])
     ,.retained_lookup_v_o(retained_lookup_v[1])
     ,.retained_lookup_ready_i(retained_lookup_ready[1])
     ,.retained_lookup_addr_o(retained_lookup_addr[1])
     ,.retained_resp_v_i(retained_resp_v[1])
     ,.retained_resp_ready_o(retained_resp_ready[1])
     ,.retained_resp_hit_i(retained_resp_hit[1])
     ,.retained_resp_data_i(retained_resp_data[1])
     ,.retained_insert_v_o(retained_insert_v[1])
     ,.retained_insert_ready_i(retained_insert_ready[1])
     ,.retained_insert_addr_o(retained_insert_addr[1])
     ,.retained_insert_data_o(retained_insert_data[1])
     ,.retained_insert_replace_o(retained_insert_replace[1])
     ,.retained_insert_cancel_o(retained_insert_cancel[1])
     ,.retained_insert_done_i(retained_insert_done[1])
     ,.retained_insert_published_i(retained_insert_published[1])
     ,.retained_backend_busy_i(retained_backend_busy[1])

     ,.cache_req_i(dcache_req_lo)
     ,.cache_req_v_i(dcache_req_v_lo)
     ,.cache_req_yumi_o(dcache_req_yumi_li)
     ,.cache_req_lock_o(dcache_req_lock_li)
     ,.demand_active_o(dcache_demand_active_lo)
     ,.replay_inflight_o(dcache_replay_inflight_lo)
     ,.replay_issue_throttle_i(replay_issue_throttle)
     ,.cache_req_metadata_i(dcache_req_metadata_lo)
     ,.cache_req_metadata_v_i(dcache_req_metadata_v_lo)
     ,.preview_paddr_i(physical_preview_paddr_lo)
     ,.preview_v_i(physical_preview_v_lo & physical_preview_allowed_lo
                   & (physical_preview_paddr_lo != '0))
     ,.preview_cancel_i(physical_preview_v_lo & (physical_preview_paddr_lo == '0))
     ,.preview_ready_o()
     ,.preview_idle_o(physical_preview_idle_lo)
     ,.cache_req_id_o(dcache_req_id_li)
     ,.cache_req_critical_o(dcache_req_critical_li)
     ,.cache_req_last_o(dcache_req_last_li)
     ,.cache_req_credits_full_o(dcache_req_credits_full_li)
     ,.cache_req_credits_empty_o(dcache_req_credits_empty_li)

     ,.detached_prefetch_addr_i('0)
     ,.detached_prefetch_v_i(1'b0)
     ,.detached_prefetch_ready_and_o()
     ,.prefetch_outstanding_o(dcache_prefetch_outstanding_count_lo)
     ,.prefetch_complete_o(dcache_prefetch_complete_count_lo)

     ,.tag_mem_pkt_o(dcache_tag_mem_pkt_li)
     ,.tag_mem_pkt_v_o(dcache_tag_mem_pkt_v_li)
     ,.tag_mem_pkt_yumi_i(dcache_tag_mem_pkt_yumi_lo)
     ,.tag_mem_i(dcache_tag_mem_lo)
     ,.tag_row_i(dcache_tag_row_lo)
     ,.install_line_o(dcache_fill_line_lo)

     ,.data_mem_pkt_o(dcache_data_mem_pkt_li)
     ,.data_mem_pkt_v_o(dcache_data_mem_pkt_v_li)
     ,.data_mem_pkt_yumi_i(dcache_data_mem_pkt_yumi_lo)
     ,.data_mem_i(dcache_data_mem_lo)

     ,.stat_mem_pkt_o(dcache_stat_mem_pkt_li)
     ,.stat_mem_pkt_v_o(dcache_stat_mem_pkt_v_li)
     ,.stat_mem_pkt_yumi_i(dcache_stat_mem_pkt_yumi_lo)
     ,.stat_mem_i(dcache_stat_mem_lo)

     ,.mem_fwd_header_o(_mem_fwd_header_o[1])
     ,.mem_fwd_data_o(_mem_fwd_data_o[1])
     ,.mem_fwd_v_o(_mem_fwd_v_o[1])
     ,.mem_fwd_ready_and_i(_mem_fwd_ready_and_i[1])

     ,.mem_rev_header_i(_mem_rev_header_i[1])
     ,.mem_rev_data_i(_mem_rev_data_i[1])
     ,.mem_rev_v_i(_mem_rev_v_i[1])
     ,.mem_rev_ready_and_o(_mem_rev_ready_and_o[1])
     );

  bsg_fifo_1r1w_edge
   #(.width_p($bits(bp_bedrock_mem_fwd_header_s)+bedrock_fill_width_p))
   mem_fwd
    (.clk_i(negedge_clk)
     ,.reset_i(reset_i)

     ,.data_i({_mem_fwd_header_o[1], _mem_fwd_data_o[1]})
     ,.v_i(_mem_fwd_v_o[1])
     ,.ready_and_o(_mem_fwd_ready_and_i[1])

     ,.data_o({mem_fwd_header_o[1], mem_fwd_data_o[1]})
     ,.v_o(mem_fwd_v_o[1])
     ,.ready_and_i(mem_fwd_ready_and_i[1])
     );

  bsg_fifo_1r1w_edge
   #(.width_p($bits(bp_bedrock_mem_rev_header_s)+bedrock_fill_width_p))
   mem_rev
    (.clk_i(posedge_clk)
     ,.reset_i(reset_i)

     ,.data_i({mem_rev_header_i[1], mem_rev_data_i[1]})
     ,.v_i(mem_rev_v_i[1])
     ,.ready_and_o(mem_rev_ready_and_o[1])

     ,.data_o({_mem_rev_header_i[1], _mem_rev_data_i[1]})
     ,.v_o(_mem_rev_v_i[1])
     ,.ready_and_i(_mem_rev_ready_and_o[1])
     );

endmodule
