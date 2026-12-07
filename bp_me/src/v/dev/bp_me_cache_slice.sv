/**
 *
 * Name:
 *   bp_me_cache_slice.sv
 *
 * Description:
 *
 */

`include "bp_common_defines.svh"
`include "bp_me_defines.svh"
`include "bsg_cache.svh"
`include "bsg_noc_links.svh"

module bp_me_cache_slice
 import bp_common_pkg::*;
 import bp_me_pkg::*;
 import bsg_noc_pkg::*;
 import bsg_cache_pkg::*;
 #(parameter bp_params_e bp_params_p = e_bp_default_cfg
   `declare_bp_proc_params(bp_params_p)

   `declare_bp_bedrock_if_widths(paddr_width_p, lce_id_width_p, cce_id_width_p, did_width_p, lce_assoc_p)

   // Track lines that may be dirty in this slice, for replay prefetches that
   // read DRAM directly (see bp_me_l2_dirty_filter).
   , parameter dirty_filter_p = 0
   , parameter dirty_query_els_p = 1
   , localparam dma_pkt_width_lp = `bsg_cache_dma_pkt_width(daddr_width_p, l2_block_size_in_words_p)
   )
  (input                                                 clk_i
   , input                                               reset_i

   , input [mem_fwd_header_width_lp-1:0]                 mem_fwd_header_i
   , input [bedrock_fill_width_p-1:0]                    mem_fwd_data_i
   , input                                               mem_fwd_v_i
   , output logic                                        mem_fwd_ready_and_o

   , output logic [mem_rev_header_width_lp-1:0]          mem_rev_header_o
   , output logic [bedrock_fill_width_p-1:0]             mem_rev_data_o
   , output logic                                        mem_rev_v_o
   , input                                               mem_rev_ready_and_i

   // DRAM interface
   , output logic [l2_banks_p-1:0][dma_pkt_width_lp-1:0] dma_pkt_o
   , output logic [l2_banks_p-1:0]                       dma_pkt_v_o
   , input [l2_banks_p-1:0]                              dma_pkt_ready_and_i

   , input [l2_banks_p-1:0][l2_fill_width_p-1:0]         dma_data_i
   , input [l2_banks_p-1:0]                              dma_data_v_i
   , output logic [l2_banks_p-1:0]                       dma_data_ready_and_o

   , output logic [l2_banks_p-1:0][l2_fill_width_p-1:0]  dma_data_o
   , output logic [l2_banks_p-1:0]                       dma_data_v_o
   , input [l2_banks_p-1:0]                              dma_data_ready_and_i

   , input [dirty_query_els_p-1:0][paddr_width_p-1:0]    dirty_query_paddr_i
   , output logic [dirty_query_els_p-1:0]                dirty_query_o
   , output logic [7:0]                                  dirty_status_o
   );

  `declare_bp_cfg_bus_s(vaddr_width_p, hio_width_p, core_id_width_p, cce_id_width_p, lce_id_width_p, did_width_p);
  `declare_bp_bedrock_if(paddr_width_p, lce_id_width_p, cce_id_width_p, did_width_p, lce_assoc_p);

  `declare_bsg_cache_pkt_s(daddr_width_p, l2_data_width_p);
  bsg_cache_pkt_s [l2_banks_p-1:0] cache_pkt_li;
  logic [l2_banks_p-1:0] cache_pkt_v_li, cache_pkt_yumi_lo;
  logic [l2_banks_p-1:0][l2_data_width_p-1:0] cache_data_lo;
  logic [l2_banks_p-1:0] cache_data_v_lo, cache_data_yumi_li;

  // TODO: Buffering can be reduced by only saving headers per stream
  bp_bedrock_mem_fwd_header_s mem_fwd_header_li;
  logic [bedrock_fill_width_p-1:0] mem_fwd_data_li;
  logic mem_fwd_v_li, mem_fwd_ready_and_lo;
  // The dirty filter may hold new input (BP_L2_FILTER_BACKPRESSURE).
  logic dirty_busy_lo, fifo_ready_lo;
  assign mem_fwd_ready_and_o = fifo_ready_lo & ~dirty_busy_lo;
  bsg_fifo_1r1w_small
   #(.width_p($bits(bp_bedrock_mem_fwd_header_s)+bedrock_fill_width_p)
     // Buffer 1 full cache line to prevent writeback deadlock
     ,.els_p(`BSG_MAX(2, bedrock_block_width_p/bedrock_fill_width_p))
     )
   fifo
    (.clk_i(clk_i)
     ,.reset_i(reset_i)

     ,.data_i({mem_fwd_data_i, mem_fwd_header_i})
     ,.v_i(mem_fwd_v_i & ~dirty_busy_lo)
     ,.ready_param_o(fifo_ready_lo)

     ,.data_o({mem_fwd_data_li, mem_fwd_header_li})
     ,.v_o(mem_fwd_v_li)
     ,.yumi_i(mem_fwd_ready_and_lo & mem_fwd_v_li)
     );

  bp_me_cache_controller
   #(.bp_params_p(bp_params_p))
   cache_controller
    (.clk_i(clk_i)
     ,.reset_i(reset_i)

     ,.mem_fwd_header_i(mem_fwd_header_li)
     ,.mem_fwd_data_i(mem_fwd_data_li)
     ,.mem_fwd_v_i(mem_fwd_v_li)
     ,.mem_fwd_ready_and_o(mem_fwd_ready_and_lo)

     ,.mem_rev_header_o(mem_rev_header_o)
     ,.mem_rev_data_o(mem_rev_data_o)
     ,.mem_rev_v_o(mem_rev_v_o)
     ,.mem_rev_ready_and_i(mem_rev_ready_and_i)

     ,.cache_pkt_o(cache_pkt_li)
     ,.cache_pkt_v_o(cache_pkt_v_li)
     ,.cache_pkt_yumi_i(cache_pkt_yumi_lo)

     ,.cache_data_i(cache_data_lo)
     ,.cache_data_v_i(cache_data_v_lo)
     ,.cache_data_yumi_o(cache_data_yumi_li)
     );

  `declare_bsg_cache_dma_pkt_s(daddr_width_p, l2_block_size_in_words_p);
  bsg_cache_dma_pkt_s [l2_banks_p-1:0] dma_pkt_lo, dma_pkt_cast_o;
  for (genvar i = 0; i < l2_banks_p; i++)
    begin : bank
      bsg_cache
       #(.addr_width_p(daddr_width_p)
         ,.data_width_p(l2_data_width_p)
         ,.dma_data_width_p(l2_fill_width_p)
         ,.block_size_in_words_p(l2_block_size_in_words_p)
         ,.sets_p(l2_sets_p)
         ,.ways_p(l2_assoc_p)
         ,.amo_support_p(((l2_features_p[e_cfg_amo_swap]) << e_cache_amo_swap)
                         | ((l2_features_p[e_cfg_amo_fetch_logic]) << e_cache_amo_xor)
                         | ((l2_features_p[e_cfg_amo_fetch_logic]) << e_cache_amo_and)
                         | ((l2_features_p[e_cfg_amo_fetch_logic]) << e_cache_amo_or)
                         | ((l2_features_p[e_cfg_amo_fetch_arithmetic]) << e_cache_amo_add)
                         | ((l2_features_p[e_cfg_amo_fetch_arithmetic]) << e_cache_amo_min)
                         | ((l2_features_p[e_cfg_amo_fetch_arithmetic]) << e_cache_amo_max)
                         | ((l2_features_p[e_cfg_amo_fetch_arithmetic]) << e_cache_amo_minu)
                         | ((l2_features_p[e_cfg_amo_fetch_arithmetic]) << e_cache_amo_maxu)
                         )
        ,.word_tracking_p(l2_features_p[e_cfg_word_tracking])
        )
       cache
        (.clk_i(clk_i)
         ,.reset_i(reset_i)

         ,.cache_pkt_i(cache_pkt_li[i])
         ,.v_i(cache_pkt_v_li[i])
         ,.yumi_o(cache_pkt_yumi_lo[i])

         ,.data_o(cache_data_lo[i])
         ,.v_o(cache_data_v_lo[i])
         ,.yumi_i(cache_data_yumi_li[i])

         ,.dma_pkt_o(dma_pkt_lo[i])
         ,.dma_pkt_v_o(dma_pkt_v_o[i])
         ,.dma_pkt_yumi_i(dma_pkt_ready_and_i[i] & dma_pkt_v_o[i])

         ,.dma_data_i(dma_data_i[i])
         ,.dma_data_v_i(dma_data_v_i[i])
         ,.dma_data_ready_and_o(dma_data_ready_and_o[i])

         ,.dma_data_o(dma_data_o[i])
         ,.dma_data_v_o(dma_data_v_o[i])
         ,.dma_data_yumi_i(dma_data_ready_and_i[i] & dma_data_v_o[i])

         ,.v_we_o()
         );

      bp_me_dram_hash_decode
        #(.bp_params_p(bp_params_p))
        dma_addr_hash_decode
         (.daddr_i(dma_pkt_lo[i].addr)
          ,.daddr_o(dma_pkt_cast_o[i].addr)
          );
      assign dma_pkt_cast_o[i].write_not_read = dma_pkt_lo[i].write_not_read;
      assign dma_pkt_cast_o[i].mask = dma_pkt_lo[i].mask;
      assign dma_pkt_o[i] = dma_pkt_cast_o[i];
    end

  if (dirty_filter_p)
    begin : dirty
      logic [l2_banks_p-1:0][daddr_width_p-1:0] dma_addr_li;
      logic [l2_banks_p-1:0] dma_write_li;
      for (genvar i = 0; i < l2_banks_p; i++)
        begin : dma
          assign dma_addr_li[i] = dma_pkt_lo[i].addr;
          assign dma_write_li[i] = dma_pkt_lo[i].write_not_read;
        end
      bp_me_l2_dirty_filter
       #(.bp_params_p(bp_params_p), .num_query_p(dirty_query_els_p))
       filter
        (.clk_i(clk_i)
         ,.reset_i(reset_i)
         ,.fwd_header_i(mem_fwd_header_i)
         ,.fwd_v_i(mem_fwd_v_i)
         ,.fwd_accept_i(mem_fwd_v_i & mem_fwd_ready_and_o)
         ,.rev_header_i(mem_rev_header_o)
         ,.rev_accept_i(mem_rev_v_o & mem_rev_ready_and_i)
         ,.dma_addr_i(dma_addr_li)
         ,.dma_write_i(dma_write_li)
         ,.dma_accept_i(dma_pkt_v_o & dma_pkt_ready_and_i)
         ,.query_paddr_i(dirty_query_paddr_i)
         ,.query_dirty_o(dirty_query_o)
         ,.status_o(dirty_status_o)
         ,.busy_o(dirty_busy_lo)
         );
`ifndef SYNTHESIS
      // Simulation cross-check: the queued filter must report dirty whenever
      // the original per-cycle model does (it may report more).
      logic [dirty_query_els_p-1:0] ref_dirty_lo;
      bp_me_l2_dirty_filter_ref
       #(.bp_params_p(bp_params_p), .num_query_p(dirty_query_els_p))
       filter_ref
        (.clk_i(clk_i)
         ,.reset_i(reset_i)
         ,.fwd_header_i(mem_fwd_header_i)
         ,.fwd_accept_i(mem_fwd_v_i & mem_fwd_ready_and_o)
         ,.rev_header_i(mem_rev_header_o)
         ,.rev_accept_i(mem_rev_v_o & mem_rev_ready_and_i)
         ,.dma_addr_i(dma_addr_li)
         ,.dma_write_i(dma_write_li)
         ,.dma_accept_i(dma_pkt_v_o & dma_pkt_ready_and_i)
         ,.query_paddr_i(dirty_query_paddr_i)
         ,.query_dirty_o(ref_dirty_lo)
         );
      // ref_cnt counts reference-dirty query cycles; progress lines at powers
      // of two give in-run evidence that the check is not vacuous (final
      // blocks may not run if the testbench aborts first).
      int unsigned unsafe_cnt, extra_cnt, ref_cnt;
      always_ff @(posedge clk_i)
        if (reset_i)
          begin unsafe_cnt <= 0; extra_cnt <= 0; ref_cnt <= 0; end
        else
          begin
            unsafe_cnt <= unsafe_cnt + $countones(ref_dirty_lo & ~dirty_query_o);
            extra_cnt <= extra_cnt + $countones(~ref_dirty_lo & dirty_query_o);
            ref_cnt <= ref_cnt + $countones(ref_dirty_lo);
            if (ref_cnt != (ref_cnt + $countones(ref_dirty_lo))
                && $countones(ref_cnt + $countones(ref_dirty_lo)) == 1
                && (ref_cnt + $countones(ref_dirty_lo)) >= 1024)
              $display("L2DIRTY PROGRESS ref_dirty=%0d unsafe=%0d extra=%0d t=%0t",
                       ref_cnt + $countones(ref_dirty_lo), unsafe_cnt, extra_cnt, $time);
            if ((ref_dirty_lo & ~dirty_query_o) != '0)
              $display("L2DIRTY UNSAFE: reference dirty, filter clean t=%0t", $time);
          end
      final $display("L2DIRTY CHECK unsafe=%0d extra_dirty_query_cycles=%0d", unsafe_cnt, extra_cnt);
`endif
    end
  else
    begin : no_dirty
      // Without tracking, report every line as possibly dirty.
      assign dirty_query_o = '1;
      assign dirty_status_o = '0;
      assign dirty_busy_lo = 1'b0;
    end

endmodule

