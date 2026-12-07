/**
 *  bp_core_minimal.v
 *
 */

`include "bp_common_defines.svh"
`include "bp_fe_defines.svh"
`include "bp_be_defines.svh"
`include "bp_top_defines.svh"

module bp_core_minimal
 import bp_common_pkg::*;
 import bp_fe_pkg::*;
 import bp_be_pkg::*;
 #(parameter bp_params_e bp_params_p = e_bp_default_cfg
   , parameter bit retained_buffer_p = 1'b0
   , parameter bit icache_replay_buffer_bram_p = 1'b0
   , parameter bit icache_replay_buffer_p = 1'b0
   , parameter icache_replay_buffer_els_p = 16
   `declare_bp_proc_params(bp_params_p)
   `declare_bp_fe_icache_engine_if_widths(paddr_width_p, icache_tag_width_p, icache_sets_p, icache_assoc_p, icache_data_width_p, icache_block_width_p, icache_fill_width_p, icache_req_id_width_p)
   `declare_bp_be_dcache_engine_if_widths(paddr_width_p, dcache_tag_width_p, dcache_sets_p, dcache_assoc_p, dcache_data_width_p, dcache_block_width_p, dcache_fill_width_p, dcache_req_id_width_p)
   , parameter bit cache_miss_trace_p = 1'b0
   , localparam cfg_bus_width_lp = `bp_cfg_bus_width(vaddr_width_p, hio_width_p, core_id_width_p, cce_id_width_p, lce_id_width_p, did_width_p)
   )
  (input                                             clk_i
   , input                                           reset_i

   , input logic  icache_retention_lookup_enable_i
   , output logic  icache_retained_lookup_v_o
   , input logic  icache_retained_lookup_ready_i
   , output logic [paddr_width_p-1:0] icache_retained_lookup_paddr_o
   , input logic  icache_retained_resp_v_i
   , output logic  icache_retained_resp_ready_o
   , input logic  icache_retained_resp_hit_i
   , input logic [511:0] icache_retained_resp_data_i
   , output logic  icache_retained_insert_v_o
   , input logic  icache_retained_insert_ready_i
   , output logic [paddr_width_p-1:0] icache_retained_insert_paddr_o
   , output logic [511:0] icache_retained_insert_data_o
   , output logic  icache_retained_insert_replace_o
   , output logic  icache_retained_insert_cancel_o
   , input logic  icache_retained_insert_done_i
   , input logic  icache_retained_insert_published_i
   , output logic  icache_retained_clear_o
   , output logic  icache_retained_drop_o
   , output logic icache_retained_capture_cancel_o
   , output logic  icache_retained_idle_o

   , input [63:0] retained_control_status_i
   , output logic retained_control_cmd_v_o
   , output logic [3:0] retained_control_o

   , output logic dcache_retained_mutation_v_o
   , output logic [paddr_width_p-1:0] dcache_retained_mutation_paddr_o
   , output logic dcache_retained_maintenance_v_o

   , input [cfg_bus_width_lp-1:0]                    cfg_bus_i

   , output logic [icache_req_width_lp-1:0]          icache_req_o
   , output logic                                    icache_req_v_o
   , input                                           icache_req_yumi_i
   , input                                           icache_req_lock_i
   , output logic [icache_req_metadata_width_lp-1:0] icache_req_metadata_o
   , output logic                                    icache_req_metadata_v_o
   , input [icache_req_id_width_p-1:0]               icache_req_id_i
   , input                                           icache_req_critical_i
   , input                                           icache_req_last_i
   , input                                           icache_req_credits_full_i
   , input                                           icache_req_credits_empty_i

   , input [icache_tag_mem_pkt_width_lp-1:0]         icache_tag_mem_pkt_i
   , input                                           icache_tag_mem_pkt_v_i
   , output logic                                    icache_tag_mem_pkt_yumi_o
   , output logic [icache_tag_info_width_lp-1:0]     icache_tag_mem_o
   , output logic [icache_assoc_p*(icache_tag_info_width_lp+1)-1:0] icache_tag_row_o
   , input [icache_block_width_p-1:0]                 icache_fill_line_i

   , input [icache_data_mem_pkt_width_lp-1:0]        icache_data_mem_pkt_i
   , input                                           icache_data_mem_pkt_v_i
   , output logic                                    icache_data_mem_pkt_yumi_o
   , output logic [icache_block_width_p-1:0]         icache_data_mem_o

   , input [icache_stat_mem_pkt_width_lp-1:0]        icache_stat_mem_pkt_i
   , input                                           icache_stat_mem_pkt_v_i
   , output logic                                    icache_stat_mem_pkt_yumi_o
   , output logic [icache_stat_info_width_lp-1:0]    icache_stat_mem_o

   // D$ Engine Interface is clocked on the negedge of the clock. Must be attached to
   //   a negative-edge cache engine and synchronized before getting to the memory system
   , output logic [dcache_req_width_lp-1:0]          dcache_req_o
   , output logic                                    dcache_req_v_o
   , input                                           dcache_req_yumi_i
   , input                                           dcache_req_lock_i
   , output logic [dcache_req_metadata_width_lp-1:0] dcache_req_metadata_o
   , output logic                                    dcache_req_metadata_v_o
   , input [dcache_req_id_width_p-1:0]               dcache_req_id_i
   , input                                           dcache_req_critical_i
   , input                                           dcache_req_last_i
   , input                                           dcache_req_credits_full_i
   , input                                           dcache_req_credits_empty_i

   // Retirement-qualified physical preview, registered for the negedge UCE.
   , input                                           physical_preview_idle_i
   , output logic                                    physical_preview_v_o
   , output logic [paddr_width_p-1:0]                physical_preview_paddr_o
   , input [dword_width_gp-1:0]                      dcache_replay_status_i
   , output logic                                    dcache_replay_entry_v_o
   , output logic                                    dcache_replay_config_v_o
   , output logic                                    dcache_replay_trigger_v_o
   , output logic [dword_width_gp-1:0]               dcache_replay_payload_o
   , input                                           dcache_replay_v_i
   , input [paddr_width_p-1:0]                       dcache_replay_paddr_i
   , output logic                                    dcache_replay_yumi_o
   , output logic                                    dcache_replay_accepted_o

   , input [dcache_tag_mem_pkt_width_lp-1:0]         dcache_tag_mem_pkt_i
   , input                                           dcache_tag_mem_pkt_v_i
   , output logic                                    dcache_tag_mem_pkt_yumi_o
   , output logic [dcache_tag_info_width_lp-1:0]     dcache_tag_mem_o
   , output logic [dcache_assoc_p*(dcache_tag_info_width_lp+1)-1:0] dcache_tag_row_o
   , input [dcache_block_width_p-1:0]                 dcache_fill_line_i

   , input [dcache_data_mem_pkt_width_lp-1:0]        dcache_data_mem_pkt_i
   , input                                           dcache_data_mem_pkt_v_i
   , output logic                                    dcache_data_mem_pkt_yumi_o
   , output logic [dcache_block_width_p-1:0]         dcache_data_mem_o

   , input [dcache_stat_mem_pkt_width_lp-1:0]        dcache_stat_mem_pkt_i
   , input                                           dcache_stat_mem_pkt_v_i
   , output logic                                    dcache_stat_mem_pkt_yumi_o
   , output logic [dcache_stat_info_width_lp-1:0]    dcache_stat_mem_o

   , input                                           debug_irq_i
   , input                                           timer_irq_i
   , input                                           software_irq_i
   , input                                           m_external_irq_i
   , input                                           s_external_irq_i

   , output logic [rv64_priv_width_gp-1:0]           fetch_priv_o
   , input                                           icache_replay_query_v_i
   , input [paddr_width_p-1:0]                       icache_replay_query_paddr_i
   , output logic                                    icache_replay_query_hit_o

   , input                                           icache_replay_ready_i
   , output logic                                    icache_replay_v_o
   , output logic [paddr_width_p-1:0]                icache_replay_paddr_o
   , input [dword_width_gp-1:0]                      icache_prefix_status_i
   , output logic                                    icache_prefix_entry_v_o
   , output logic [8:0]                              icache_prefix_entry_index_o
   , output logic [paddr_width_p-1:0]                icache_prefix_entry_paddr_o
   , output logic                                    icache_prefix_count_v_o
   , output logic [9:0]                              icache_prefix_count_o
   , output logic                                    icache_prefix_trigger_v_o
   , output logic                                    icache_prefix_trigger_range_v_o
   , output logic [8:0]                              icache_prefix_trigger_start_o
   , output logic [9:0]                              icache_prefix_trigger_count_o
   , output logic                                    icache_prefix_clear_v_o
   // One pulse per L2 demand fill (L2 DMA read accepted); counted for CSR 0x805.
   , input                                           l2_miss_v_i = 1'b0
   // L2 dirty-filter status (bp_unicore), shown in CSR 0x805 [20:0] when the
   // miss trace is absent.
   , input logic [20:0]                              l2_filter_status_i = 21'b0
   );

  `declare_bp_core_if(vaddr_width_p, paddr_width_p, asid_width_p, branch_metadata_fwd_width_p);
  `declare_bp_fe_icache_engine_if(paddr_width_p, icache_tag_width_p, icache_sets_p, icache_assoc_p, icache_data_width_p, icache_block_width_p, icache_fill_width_p, icache_req_id_width_p);
  `declare_bp_be_dcache_engine_if(paddr_width_p, dcache_tag_width_p, dcache_sets_p, dcache_assoc_p, dcache_data_width_p, dcache_block_width_p, dcache_fill_width_p, dcache_req_id_width_p);
  `declare_bp_cfg_bus_s(vaddr_width_p, hio_width_p, core_id_width_p, cce_id_width_p, lce_id_width_p, did_width_p);

  `bp_cast_i(bp_cfg_bus_s, cfg_bus);

  bp_fe_queue_s fe_queue_li, fe_queue_lo;
  logic fe_queue_v_li, fe_queue_ready_and_lo;
  bp_fe_cmd_s fe_cmd_lo;
  logic fe_cmd_v_lo, fe_cmd_yumi_li, fe_ctxtsw_ready_lo;
  logic fe_ctxtsw_v_lo, fe_ctxtsw_yumi_li, fe_ctxtsw_cancel_lo;
  logic [vaddr_width_p-1:0] fe_ctxtsw_npc_lo;
  logic [thread_id_width_p-1:0] fe_ctxtsw_thread_id_lo;
  logic [rv64_priv_width_gp-1:0] fe_ctxtsw_priv_lo;
  logic fe_ctxtsw_translation_en_lo;
  logic [asid_width_p-1:0] fe_ctxtsw_asid_lo;

  logic [dword_width_gp-1:0] miss_trace_status_li, miss_trace_data_li;
  logic miss_trace_ctrl_v_lo, miss_trace_arm_lo, miss_trace_clear_lo;
  logic miss_trace_read_v_lo, miss_trace_read_source_lo;
  logic [7:0] miss_trace_read_index_lo;
  logic physical_preview_v_lo;
  logic [paddr_width_p-1:0] physical_preview_paddr_lo;

  always_ff @(posedge clk_i) begin
    if (reset_i) begin
      physical_preview_v_o <= 1'b0;
      physical_preview_paddr_o <= '0;
    end else begin
      physical_preview_v_o <= physical_preview_v_lo;
      physical_preview_paddr_o <= physical_preview_paddr_lo;
    end
  end

  // This temporary measurement block records accepted physical demand misses,
  // after translation and before the I/D memory engines. Separate memories
  // preserve simultaneous I- and D-side events and map to one RAMB18 each.
  // Free-running 14-bit miss counters, always present (independent of the
  // trace): accepted L1 I-cache miss loads, L1 D-cache misses (load/store),
  // and L2 demand fills. Read in CSR 0x805 bits [34:21], [48:35], [62:49];
  // software takes differences modulo 2^14 around a measured window.
  logic [13:0] imiss_cnt_r, dmiss_cnt_r, l2miss_cnt_r;
  begin : miss_counters
    bp_fe_icache_req_s icache_req_cnt_cast;
    bp_be_dcache_req_s dcache_req_cnt_cast;
    assign icache_req_cnt_cast = icache_req_o;
    assign dcache_req_cnt_cast = dcache_req_o;
    always_ff @(posedge clk_i)
      if (reset_i)
        begin imiss_cnt_r <= '0; dmiss_cnt_r <= '0; l2miss_cnt_r <= '0; end
      else
        begin
          if (icache_req_v_o & icache_req_yumi_i & (icache_req_cnt_cast.msg_type == e_miss_load))
            imiss_cnt_r <= imiss_cnt_r + 1'b1;
          if (dcache_req_v_o & dcache_req_yumi_i
              & (dcache_req_cnt_cast.msg_type inside {e_miss_load, e_miss_store}))
            dmiss_cnt_r <= dmiss_cnt_r + 1'b1;
          if (l2_miss_v_i)
            l2miss_cnt_r <= l2miss_cnt_r + 1'b1;
        end
  end
  wire [dword_width_gp-1:0] miss_count_bits_li =
    {1'b0, l2miss_cnt_r, dmiss_cnt_r, imiss_cnt_r, (cache_miss_trace_p ? 21'b0 : l2_filter_status_i)};

  if (cache_miss_trace_p) begin : gen_cache_miss_trace
    bp_fe_icache_req_s icache_req_cast;
    bp_be_dcache_req_s dcache_req_cast;
    assign icache_req_cast = icache_req_o;
    assign dcache_req_cast = dcache_req_o;

    logic armed_r, icache_overflow_r, dcache_overflow_r;
    logic [8:0] icache_count_r, dcache_count_r;
    logic [31:0] cycle_r;
    (* ram_style = "block" *) logic [63:0] icache_trace_mem [0:255];
    (* ram_style = "block" *) logic [63:0] dcache_trace_mem [0:255];
    logic [63:0] icache_trace_data_r, dcache_trace_data_r;
    logic miss_trace_read_source_r;

    wire icache_miss_accept = armed_r & icache_req_v_o & icache_req_yumi_i
                              & (icache_req_cast.msg_type == e_miss_load);
    wire dcache_miss_accept = armed_r & dcache_req_v_o & dcache_req_yumi_i
                              & (dcache_req_cast.msg_type == e_miss_load);

    assign miss_trace_status_li = miss_count_bits_li |
      {{(dword_width_gp-21){1'b0}}, armed_r, dcache_overflow_r, icache_overflow_r
       ,dcache_count_r, icache_count_r};
    assign miss_trace_data_li = miss_trace_read_source_r
                                ? dcache_trace_data_r
                                : icache_trace_data_r;

    always_ff @(posedge clk_i)
      if (reset_i) begin
        armed_r <= 1'b0;
        icache_overflow_r <= 1'b0;
        dcache_overflow_r <= 1'b0;
        icache_count_r <= '0;
        dcache_count_r <= '0;
        cycle_r <= '0;
        miss_trace_read_source_r <= 1'b0;
      end else begin
        cycle_r <= cycle_r + 1'b1;

        if (miss_trace_ctrl_v_lo)
          armed_r <= miss_trace_arm_lo;

        if (miss_trace_clear_lo) begin
          icache_overflow_r <= 1'b0;
          dcache_overflow_r <= 1'b0;
          icache_count_r <= '0;
          dcache_count_r <= '0;
        end else begin
          if (icache_miss_accept) begin
            if (icache_count_r < 9'd256) begin
              icache_trace_mem[icache_count_r[7:0]]
                <= {cycle_r, icache_req_cast.msg_type, icache_req_cast.addr[33:6]};
              icache_count_r <= icache_count_r + 1'b1;
            end else
              icache_overflow_r <= 1'b1;
          end

          if (dcache_miss_accept) begin
            if (dcache_count_r < 9'd256) begin
              dcache_trace_mem[dcache_count_r[7:0]]
                <= {cycle_r, dcache_req_cast.msg_type, dcache_req_cast.addr[33:6]};
              dcache_count_r <= dcache_count_r + 1'b1;
            end else
              dcache_overflow_r <= 1'b1;
          end
        end

        if (miss_trace_read_v_lo) begin
          // Keep the two registered read ports structurally independent so
          // Vivado can infer one simple dual-port block RAM per history.
          icache_trace_data_r <= icache_trace_mem[miss_trace_read_index_lo];
          dcache_trace_data_r <= dcache_trace_mem[miss_trace_read_index_lo];
          miss_trace_read_source_r <= miss_trace_read_source_lo;
        end
      end
  end else begin : gen_no_cache_miss_trace
    assign miss_trace_status_li = miss_count_bits_li;
    assign miss_trace_data_li = '0;
  end

  logic icache_retention_cmd_v;
  logic [1:0] icache_retention_mode;
  logic [63:0] icache_retention_status;

  bp_fe_top
   #(.bp_params_p(bp_params_p)
     ,.icache_replay_buffer_bram_p(icache_replay_buffer_bram_p)
     ,.icache_replay_buffer_p(icache_replay_buffer_p)
     ,.icache_replay_buffer_els_p(icache_replay_buffer_els_p)
     )
   fe
    (.clk_i(clk_i)
     ,.reset_i(reset_i)
     ,.retention_lookup_enable_i(icache_retention_lookup_enable_i)
     ,.retained_lookup_v_o(icache_retained_lookup_v_o)
     ,.retained_lookup_ready_i(icache_retained_lookup_ready_i)
     ,.retained_lookup_paddr_o(icache_retained_lookup_paddr_o)
     ,.retained_resp_v_i(icache_retained_resp_v_i)
     ,.retained_resp_ready_o(icache_retained_resp_ready_o)
     ,.retained_resp_hit_i(icache_retained_resp_hit_i)
     ,.retained_resp_data_i(icache_retained_resp_data_i)
     ,.retained_insert_v_o(icache_retained_insert_v_o)
     ,.retained_insert_ready_i(icache_retained_insert_ready_i)
     ,.retained_insert_paddr_o(icache_retained_insert_paddr_o)
     ,.retained_insert_data_o(icache_retained_insert_data_o)
     ,.retained_insert_replace_o(icache_retained_insert_replace_o)
     ,.retained_insert_cancel_o(icache_retained_insert_cancel_o)
     ,.retained_insert_done_i(icache_retained_insert_done_i)
     ,.retained_insert_published_i(icache_retained_insert_published_i)
     ,.retained_clear_o(icache_retained_clear_o)
     ,.retained_drop_o(icache_retained_drop_o)
     ,.retained_capture_cancel_o(icache_retained_capture_cancel_o)
     ,.retained_idle_o(icache_retained_idle_o)

     ,.cfg_bus_i(cfg_bus_cast_i)

     ,.fe_queue_o(fe_queue_li)
     ,.fe_queue_v_o(fe_queue_v_li)
     ,.fe_queue_ready_and_i(fe_queue_ready_and_lo)

     ,.fe_cmd_i(fe_cmd_lo)
     ,.fe_cmd_v_i(fe_cmd_v_lo)
     ,.fe_cmd_yumi_o(fe_cmd_yumi_li)
     ,.ctxtsw_ready_o(fe_ctxtsw_ready_lo)
     ,.ctxtsw_v_i(fe_ctxtsw_v_lo)
     ,.ctxtsw_yumi_o(fe_ctxtsw_yumi_li)
     ,.ctxtsw_cancel_i(fe_ctxtsw_cancel_lo)
     ,.ctxtsw_npc_i(fe_ctxtsw_npc_lo)
     ,.ctxtsw_thread_id_i(fe_ctxtsw_thread_id_lo)
     ,.ctxtsw_priv_i(fe_ctxtsw_priv_lo)
     ,.ctxtsw_translation_en_i(fe_ctxtsw_translation_en_lo)
     ,.ctxtsw_asid_i(fe_ctxtsw_asid_lo)

     ,.retention_cmd_v_i(icache_retention_cmd_v)
     ,.retention_mode_i(icache_retention_mode)
     ,.retention_status_o(icache_retention_status)
     ,.fetch_priv_o(fetch_priv_o)
     ,.replay_query_v_i(icache_replay_query_v_i)
     ,.replay_query_paddr_i(icache_replay_query_paddr_i)
     ,.replay_query_hit_o(icache_replay_query_hit_o)

     ,.cache_req_o(icache_req_o)
     ,.cache_req_v_o(icache_req_v_o)
     ,.cache_req_yumi_i(icache_req_yumi_i)
     ,.cache_req_lock_i(icache_req_lock_i)
     ,.cache_req_metadata_o(icache_req_metadata_o)
     ,.cache_req_metadata_v_o(icache_req_metadata_v_o)
     ,.cache_req_id_i(icache_req_id_i)
     ,.cache_req_critical_i(icache_req_critical_i)
     ,.cache_req_last_i(icache_req_last_i)
     ,.cache_req_credits_full_i(icache_req_credits_full_i)
     ,.cache_req_credits_empty_i(icache_req_credits_empty_i)

     ,.tag_mem_pkt_i(icache_tag_mem_pkt_i)
     ,.tag_mem_pkt_v_i(icache_tag_mem_pkt_v_i)
     ,.tag_mem_pkt_yumi_o(icache_tag_mem_pkt_yumi_o)
     ,.tag_mem_o(icache_tag_mem_o)
     ,.tag_row_o(icache_tag_row_o)
     ,.fill_line_i(icache_fill_line_i)

     ,.data_mem_pkt_i(icache_data_mem_pkt_i)
     ,.data_mem_pkt_v_i(icache_data_mem_pkt_v_i)
     ,.data_mem_pkt_yumi_o(icache_data_mem_pkt_yumi_o)
     ,.data_mem_o(icache_data_mem_o)

     ,.stat_mem_pkt_v_i(icache_stat_mem_pkt_v_i)
     ,.stat_mem_pkt_i(icache_stat_mem_pkt_i)
     ,.stat_mem_pkt_yumi_o(icache_stat_mem_pkt_yumi_o)
     ,.stat_mem_o(icache_stat_mem_o)
     );

  bp_be_top
   #(.bp_params_p(bp_params_p)
     ,.retained_buffer_p(retained_buffer_p))
   be
    (.clk_i(clk_i)
     ,.reset_i(reset_i)
     ,.retained_control_status_i(retained_control_status_i)
     ,.retained_control_cmd_v_o(retained_control_cmd_v_o)
     ,.retained_control_o(retained_control_o)
     ,.retained_mutation_v_o(dcache_retained_mutation_v_o)
     ,.retained_mutation_paddr_o(dcache_retained_mutation_paddr_o)
     ,.retained_maintenance_v_o(dcache_retained_maintenance_v_o)

     ,.cfg_bus_i(cfg_bus_cast_i)

     ,.fe_queue_i(fe_queue_li)
     ,.fe_queue_v_i(fe_queue_v_li)
     ,.fe_queue_ready_and_o(fe_queue_ready_and_lo)

     ,.fe_cmd_o(fe_cmd_lo)
     ,.fe_cmd_v_o(fe_cmd_v_lo)
     ,.fe_cmd_yumi_i(fe_cmd_yumi_li)
     ,.fe_ctxtsw_ready_i(fe_ctxtsw_ready_lo)
     ,.fe_ctxtsw_v_o(fe_ctxtsw_v_lo)
     ,.fe_ctxtsw_yumi_i(fe_ctxtsw_yumi_li)
     ,.fe_ctxtsw_cancel_o(fe_ctxtsw_cancel_lo)
     ,.fe_ctxtsw_npc_o(fe_ctxtsw_npc_lo)
     ,.fe_ctxtsw_thread_id_o(fe_ctxtsw_thread_id_lo)
     ,.fe_ctxtsw_priv_o(fe_ctxtsw_priv_lo)
     ,.fe_ctxtsw_translation_en_o(fe_ctxtsw_translation_en_lo)
     ,.fe_ctxtsw_asid_o(fe_ctxtsw_asid_lo)

     ,.cache_req_o(dcache_req_o)
     ,.cache_req_v_o(dcache_req_v_o)
     ,.cache_req_yumi_i(dcache_req_yumi_i)
     ,.cache_req_lock_i(dcache_req_lock_i)
     ,.cache_req_metadata_o(dcache_req_metadata_o)
     ,.cache_req_metadata_v_o(dcache_req_metadata_v_o)
     ,.cache_req_id_i(dcache_req_id_i)
     ,.cache_req_critical_i(dcache_req_critical_i)
     ,.cache_req_last_i(dcache_req_last_i)
     ,.cache_req_credits_full_i(dcache_req_credits_full_i)
     ,.cache_req_credits_empty_i(dcache_req_credits_empty_i)

     ,.data_mem_pkt_i(dcache_data_mem_pkt_i)
     ,.data_mem_pkt_v_i(dcache_data_mem_pkt_v_i)
     ,.data_mem_pkt_yumi_o(dcache_data_mem_pkt_yumi_o)
     ,.data_mem_o(dcache_data_mem_o)

     ,.tag_mem_pkt_i(dcache_tag_mem_pkt_i)
     ,.tag_mem_pkt_v_i(dcache_tag_mem_pkt_v_i)
     ,.tag_mem_pkt_yumi_o(dcache_tag_mem_pkt_yumi_o)
     ,.tag_mem_o(dcache_tag_mem_o)
     ,.tag_row_o(dcache_tag_row_o)
     ,.fill_line_i(dcache_fill_line_i)

     ,.stat_mem_pkt_v_i(dcache_stat_mem_pkt_v_i)
     ,.stat_mem_pkt_i(dcache_stat_mem_pkt_i)
     ,.stat_mem_pkt_yumi_o(dcache_stat_mem_pkt_yumi_o)
     ,.stat_mem_o(dcache_stat_mem_o)

     ,.debug_irq_i(debug_irq_i)
     ,.timer_irq_i(timer_irq_i)
     ,.software_irq_i(software_irq_i)
     ,.m_external_irq_i(m_external_irq_i)
     ,.s_external_irq_i(s_external_irq_i)
     ,.miss_trace_status_i(miss_trace_status_li)
     ,.miss_trace_data_i(miss_trace_data_li)
     ,.miss_trace_ctrl_v_o(miss_trace_ctrl_v_lo)
     ,.miss_trace_arm_o(miss_trace_arm_lo)
     ,.miss_trace_clear_o(miss_trace_clear_lo)
     ,.miss_trace_read_v_o(miss_trace_read_v_lo)
     ,.miss_trace_read_source_o(miss_trace_read_source_lo)
     ,.miss_trace_read_index_o(miss_trace_read_index_lo)
     ,.icache_replay_ready_i(icache_replay_ready_i)
     ,.icache_replay_v_o(icache_replay_v_o)
     ,.icache_replay_paddr_o(icache_replay_paddr_o)
     ,.icache_retention_status_i(icache_retention_status)
     ,.icache_retention_cmd_v_o(icache_retention_cmd_v)
     ,.icache_retention_mode_o(icache_retention_mode)
     ,.icache_prefix_status_i(icache_prefix_status_i)
     ,.icache_prefix_entry_v_o(icache_prefix_entry_v_o)
     ,.icache_prefix_entry_index_o(icache_prefix_entry_index_o)
     ,.icache_prefix_entry_paddr_o(icache_prefix_entry_paddr_o)
     ,.icache_prefix_count_v_o(icache_prefix_count_v_o)
     ,.icache_prefix_count_o(icache_prefix_count_o)
     ,.icache_prefix_trigger_v_o(icache_prefix_trigger_v_o)
     ,.icache_prefix_trigger_range_v_o(icache_prefix_trigger_range_v_o)
     ,.icache_prefix_trigger_start_o(icache_prefix_trigger_start_o)
     ,.icache_prefix_trigger_count_o(icache_prefix_trigger_count_o)
     ,.icache_prefix_clear_v_o(icache_prefix_clear_v_o)
     ,.physical_preview_idle_i(physical_preview_idle_i)
     ,.physical_preview_v_o(physical_preview_v_lo)
     ,.physical_preview_paddr_o(physical_preview_paddr_lo)
     ,.dcache_replay_status_i(dcache_replay_status_i)
     ,.dcache_replay_entry_v_o(dcache_replay_entry_v_o)
     ,.dcache_replay_config_v_o(dcache_replay_config_v_o)
     ,.dcache_replay_trigger_v_o(dcache_replay_trigger_v_o)
     ,.dcache_replay_payload_o(dcache_replay_payload_o)
     ,.dcache_replay_v_i(dcache_replay_v_i)
     ,.dcache_replay_paddr_i(dcache_replay_paddr_i)
     ,.dcache_replay_yumi_o(dcache_replay_yumi_o)
     ,.dcache_replay_accepted_o(dcache_replay_accepted_o)
     );

endmodule
