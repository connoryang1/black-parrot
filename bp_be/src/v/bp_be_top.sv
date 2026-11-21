/**
 *
 *  Name:
 *    bp_be_top.v
 *
 */

`include "bp_common_defines.svh"
`include "bp_be_defines.svh"

module bp_be_top
 import bp_common_pkg::*;
 import bp_be_pkg::*;
 #(parameter bp_params_e bp_params_p = e_bp_default_cfg
   `declare_bp_proc_params(bp_params_p)
   `declare_bp_core_if_widths(vaddr_width_p, paddr_width_p, asid_width_p, branch_metadata_fwd_width_p)
   `declare_bp_be_if_widths(vaddr_width_p, paddr_width_p, asid_width_p, branch_metadata_fwd_width_p, fetch_ptr_p, issue_ptr_p)
   `declare_bp_be_dcache_engine_if_widths(paddr_width_p, dcache_tag_width_p, dcache_sets_p, dcache_assoc_p, dword_width_gp, dcache_block_width_p, dcache_fill_width_p, dcache_req_id_width_p)

   // Default parameters
   , localparam cfg_bus_width_lp = `bp_cfg_bus_width(vaddr_width_p, hio_width_p, core_id_width_p, cce_id_width_p, lce_id_width_p, did_width_p)
   , localparam csr_context_csrs_lp = 26
   , localparam csr_context_width_lp = csr_context_csrs_lp*dword_width_gp + rv64_priv_width_gp
  )
  (input                                             clk_i
   , input                                           reset_i

   // Processor configuration
   , input [cfg_bus_width_lp-1:0]                    cfg_bus_i

   // FE queue interface
   , input [fe_queue_width_lp-1:0]                   fe_queue_i
   , input                                           fe_queue_v_i
   , output logic                                    fe_queue_ready_and_o

   // FE cmd interface
   , output logic [fe_cmd_width_lp-1:0]              fe_cmd_o
   , output logic                                    fe_cmd_v_o
   , input                                           fe_cmd_yumi_i
   , input                                           fe_ctxtsw_ready_i
   , output logic                                    fe_ctxtsw_v_o
   , input                                           fe_ctxtsw_yumi_i
   , output logic                                    fe_ctxtsw_cancel_o
   , output logic [vaddr_width_p-1:0]                fe_ctxtsw_npc_o
   , output logic [thread_id_width_p-1:0]            fe_ctxtsw_thread_id_o
   , output logic [rv64_priv_width_gp-1:0]           fe_ctxtsw_priv_o
   , output logic                                    fe_ctxtsw_translation_en_o
   , output logic [asid_width_p-1:0]                 fe_ctxtsw_asid_o

   // D$-LCE Interface
   // signals to LCE
   , output logic [dcache_req_width_lp-1:0]          cache_req_o
   , output logic                                    cache_req_v_o
   , input                                           cache_req_yumi_i
   , input                                           cache_req_lock_i
   , output logic [dcache_req_metadata_width_lp-1:0] cache_req_metadata_o
   , output logic                                    cache_req_metadata_v_o
   , input [dcache_req_id_width_p-1:0]               cache_req_id_i
   , input                                           cache_req_critical_i
   , input                                           cache_req_last_i
   , input                                           cache_req_credits_full_i
   , input                                           cache_req_credits_empty_i

   // tag_mem
   , input                                           tag_mem_pkt_v_i
   , input [dcache_tag_mem_pkt_width_lp-1:0]         tag_mem_pkt_i
   , output logic [dcache_tag_info_width_lp-1:0]     tag_mem_o
   , output logic                                    tag_mem_pkt_yumi_o

   // data_mem
   , input                                           data_mem_pkt_v_i
   , input [dcache_data_mem_pkt_width_lp-1:0]        data_mem_pkt_i
   , output logic [dcache_block_width_p-1:0]         data_mem_o
   , output logic                                    data_mem_pkt_yumi_o

   // stat_mem
   , input                                           stat_mem_pkt_v_i
   , input [dcache_stat_mem_pkt_width_lp-1:0]        stat_mem_pkt_i
   , output logic [dcache_stat_info_width_lp-1:0]    stat_mem_o
   , output logic                                    stat_mem_pkt_yumi_o

   , input                                           debug_irq_i
   , input                                           timer_irq_i
   , input                                           software_irq_i
   , input                                           m_external_irq_i
   , input                                           s_external_irq_i

   , input [dword_width_gp-1:0]                     miss_trace_status_i
   , input [dword_width_gp-1:0]                     miss_trace_data_i
   , output logic                                    miss_trace_ctrl_v_o
   , output logic                                    miss_trace_arm_o
   , output logic                                    miss_trace_clear_o
   , output logic                                    miss_trace_read_v_o
   , output logic                                    miss_trace_read_source_o
   , output logic [7:0]                              miss_trace_read_index_o
   , input                                           icache_replay_ready_i
   , output logic                                    icache_replay_v_o
   , output logic [paddr_width_p-1:0]                icache_replay_paddr_o
   , input [dword_width_gp-1:0]                      icache_prefix_status_i
   , output logic                                    icache_prefix_entry_v_o
   , output logic [7:0]                              icache_prefix_entry_index_o
   , output logic [paddr_width_p-1:0]                icache_prefix_entry_paddr_o
   , output logic                                    icache_prefix_count_v_o
   , output logic [8:0]                              icache_prefix_count_o
   , output logic                                    icache_prefix_trigger_v_o
   , output logic                                    icache_prefix_clear_v_o
   );

  // Declare parameterized structures
  `declare_bp_common_if(vaddr_width_p, hio_width_p, core_id_width_p, cce_id_width_p, lce_id_width_p, did_width_p);
  `declare_bp_core_if(vaddr_width_p, paddr_width_p, asid_width_p, branch_metadata_fwd_width_p);
  `declare_bp_be_if(vaddr_width_p, paddr_width_p, asid_width_p, branch_metadata_fwd_width_p, fetch_ptr_p, issue_ptr_p);
  `bp_cast_i(bp_cfg_bus_s, cfg_bus);

  // Top-level interface connections
  bp_be_dispatch_pkt_s dispatch_pkt;
  bp_be_branch_pkt_s   br_pkt;

  logic ordered_v, hazard_v, ispec_v;
  logic irq_pending_lo, irq_waiting_lo;

  bp_be_commit_pkt_s commit_pkt;
  bp_be_wb_pkt_s iwb_pkt, fwb_pkt;
  bp_be_decode_info_s decode_info_lo;
  bp_be_trans_info_s trans_info_lo;

  // Multi-threaded context storage signals
  logic [vaddr_width_p-1:0] context_npc_lo;
  logic [1:0] context_priv_mode_lo;
  logic context_translation_en_lo;
  logic [asid_width_p-1:0] context_asid_lo;
  logic [vaddr_width_p-1:0] ctxtsw_target_npc_lo;
  logic [1:0] ctxtsw_target_priv_mode_lo;
  logic ctxtsw_target_translation_en_lo;
  logic [asid_width_p-1:0] ctxtsw_target_asid_lo;
  logic ctx_npc_write_rebind_lo;
  logic ctx_npc_write_rpc_entry_lo;
  logic pending_ctxtsw_v_r;
  logic pending_ctxtsw_sent_r;
  logic ctxtsw_launch_pending_r;
  enum logic [2:0] {
    e_ctxtsw_idle
    ,e_ctxtsw_prepared
    ,e_ctxtsw_launched
    ,e_ctxtsw_finalized
    ,e_ctxtsw_canceled
  } spec_ctxtsw_state_r;
  enum logic [3:0] {
    e_context_cache_idle
    ,e_context_cache_wait_ctxtsw_commit
    ,e_context_cache_wait_drain
    ,e_context_cache_save_restore_regs
    ,e_context_cache_save_restore_regs_tail
    ,e_context_cache_save_restore_fp_regs
    ,e_context_cache_save_restore_fp_regs_tail
    ,e_context_cache_save_npc
    ,e_context_cache_restore_npc
    ,e_context_cache_install_slot
    ,e_context_cache_launch_fe
    ,e_context_cache_done
  } context_cache_state_r;
  logic [thread_id_width_p-1:0] pending_ctxtsw_prev_physical_thread_id_r;
  logic [context_id_width_p-1:0] pending_ctxtsw_virtual_context_id_r;
  logic [thread_id_width_p-1:0] pending_ctxtsw_physical_thread_id_r;
  logic [vaddr_width_p-1:0] pending_ctxtsw_resume_npc_r;
  logic [vaddr_width_p-1:0] pending_ctxtsw_npc_r;
  logic [1:0] pending_ctxtsw_priv_mode_r;
  logic pending_ctxtsw_translation_en_r;
  logic [asid_width_p-1:0] pending_ctxtsw_asid_r;
  logic ctxtsw_launch_lo;
  logic [num_contexts_p-1:0] virtual_context_resident_v_r;
  logic [num_contexts_p-1:0][thread_id_width_p-1:0] virtual_context_slot_r;
  logic [num_threads_p-1:0][context_id_width_p-1:0] physical_thread_context_id_r;
  logic [context_id_width_p-1:0] current_virtual_context_id_r;
  logic [thread_id_width_p-1:0] current_physical_thread_id_lo;
  logic fast_ctxtsw_v_lo;
  logic [thread_id_width_p-1:0] fast_ctxtsw_old_physical_thread_id_lo;
  logic [context_id_width_p-1:0] fast_ctxtsw_virtual_context_id_lo;
  logic [thread_id_width_p-1:0] fast_ctxtsw_physical_thread_id_lo;
  logic [vaddr_width_p-1:0] fast_ctxtsw_resume_npc_lo;
  logic fast_rpc_call_v_lo, fast_rpc_return_v_lo;
  logic [5:0][dpath_width_gp-1:0] fast_rpc_args_lo;
  logic [vaddr_width_p-1:0] fast_ctxtsw_target_npc_lo;
  logic [1:0] fast_ctxtsw_target_priv_mode_lo;
  logic fast_ctxtsw_target_translation_en_lo;
  logic [asid_width_p-1:0] fast_ctxtsw_target_asid_lo;
  logic context_cache_miss_pending_r;
  logic rpc_active_r;
  logic [vaddr_width_p-1:0] rpc_return_npc_r;
  logic rpc_server_resume_valid_r;
  logic rpc_fault_recovery_enable_li;
  logic rpc_fault_unwind_li;
  logic rpc_prepare_v_lo;
  logic [1:0] rpc_prepare_component_lo;
  logic [context_id_width_p-1:0] rpc_prepare_server_context_lo;
  logic [dword_width_gp-1:0] rpc_prepare_server_satp_lo;
  logic [dword_width_gp-1:0] rpc_prepare_server_entry_lo;
  logic rpc_descriptor_valid_lo;
  logic [dword_width_gp-1:0] rpc_descriptor_token_lo;
  logic [dword_width_gp-1:0] rpc_descriptor_caller_satp_lo;
  logic [dword_width_gp-1:0] rpc_descriptor_server_satp_lo;
  logic [dword_width_gp-1:0] rpc_descriptor_server_entry_lo;
  logic [dword_width_gp-1:0] rpc_descriptor_server_sp_lo;
  logic [dword_width_gp-1:0] rpc_descriptor_server_gp_lo;
  logic [dword_width_gp-1:0] rpc_descriptor_server_tp_lo;
  logic [dword_width_gp-1:0] rpc_descriptor_caller_badge_lo;
  logic [dword_width_gp-1:0] rpc_descriptor_config_lo;
  logic pending_rpc_call_v_r, pending_rpc_return_v_r;
  logic pending_rpc_resume_v_r;
  logic [5:0][dpath_width_gp-1:0] pending_rpc_args_r;
  logic [context_id_width_p-1:0] context_cache_target_virtual_context_id_r;
  logic [context_id_width_p-1:0] context_cache_victim_virtual_context_id_r;
  logic [thread_id_width_p-1:0] context_cache_victim_physical_thread_id_r;
  logic [vaddr_width_p-1:0] context_cache_resume_npc_r;
  logic [15:0] context_cache_state_cycles_r;
  logic [dword_width_gp-1:0] context_cache_miss_count_r;
  logic context_cache_int_restore_phase_r;
  logic context_cache_fp_restore_phase_r;
  logic [num_threads_p-1:0][vaddr_width_p-1:0] context_npc_r;
  logic [num_threads_p-1:0][1:0] context_priv_mode_r;
  logic [num_threads_p-1:0] context_translation_en_r;
  logic [num_threads_p-1:0][asid_width_p-1:0] context_asid_r;
  logic [num_contexts_p-1:0][vaddr_width_p-1:0] virtual_context_npc_r;
  logic [num_contexts_p-1:0][1:0] virtual_context_priv_mode_r;
  logic [num_contexts_p-1:0] virtual_context_translation_en_r;
  logic [num_contexts_p-1:0][asid_width_p-1:0] virtual_context_asid_r;
  logic [num_contexts_p-1:0] virtual_context_csr_valid_r;
  logic [num_contexts_p-1:0][csr_context_width_lp-1:0] virtual_context_csr_state_r;
  logic [num_threads_p-1:0][(2**reg_addr_width_gp)-1:0] physical_thread_fp_dirty_r;
  logic [num_contexts_p-1:0][(2**reg_addr_width_gp)-1:0] virtual_context_fp_dirty_r;
  logic [num_threads_p-1:0][(2**reg_addr_width_gp)-1:0] physical_thread_int_dirty_r;
  logic [num_contexts_p-1:0][(2**reg_addr_width_gp)-1:0] virtual_context_int_dirty_r;
  logic [(2**reg_addr_width_gp)-1:0] context_cache_int_save_mask_r, context_cache_int_restore_mask_r;
  logic [(2**reg_addr_width_gp)-1:0] context_cache_fp_save_mask_r, context_cache_fp_restore_mask_r;
  logic [thread_id_width_p-1:0] retire_thread_id_lo;

  logic [wb_pkt_width_lp-1:0] late_wb_pkt;
  logic late_wb_v_lo, late_wb_force_lo, late_wb_yumi_li;

  bp_be_issue_pkt_s issue_pkt;
  logic [vaddr_width_p-1:0] expected_npc_lo;
  logic npc_mismatch_lo, poison_isd_lo, clear_iss_lo, suppress_iss_lo, resume_lo;

  logic cmd_full_n_lo, cmd_full_r_lo, cmd_empty_n_lo, cmd_empty_r_lo;
  logic mem_ordered_lo, mem_busy_lo, idiv_busy_lo, fdiv_busy_lo;
  logic ctxtsw_target_resident_v_li;
  logic [thread_id_width_p-1:0] ctxtsw_target_physical_thread_id_li;
  logic fast_ctxtsw_resident_v_li;
  logic context_cache_miss_v_li;
  logic [context_id_width_p-1:0] context_cache_miss_virtual_context_id_li;
  logic [vaddr_width_p-1:0] context_cache_miss_resume_npc_li;
  logic context_cache_commit_v_li;
  logic context_cache_launch_v_li;
  logic context_cache_active_li;
  logic context_cache_scheduler_drain_ready_lo;
  logic context_cache_calculator_drain_ready_lo;
  logic register_seed_ready_lo;
  logic context_cache_drain_safe_li;
  logic context_cache_dcache_v_li;
  logic context_cache_dcache_w_li;
  logic [reg_addr_width_gp-1:0] context_cache_dcache_id_li;
  logic [paddr_width_p-1:0] context_cache_dcache_paddr_li;
  logic [dword_width_gp-1:0] context_cache_dcache_data_li;
  logic context_cache_dcache_yumi_lo;
  logic context_cache_dcache_ready_lo;
  logic context_cache_dcache_resp_v_lo;
  logic [reg_addr_width_gp-1:0] context_cache_dcache_resp_id_lo;
  logic [dword_width_gp-1:0] context_cache_dcache_resp_data_lo;
  logic context_cache_int_l1_req_v_r;
  logic context_cache_int_l1_req_w_r;
  logic context_cache_int_l1_wait_resp_r;
  logic context_cache_int_l1_restore_w_v_r;
  logic [1:0] context_cache_int_l1_restore_shadow_v_li;
  logic context_cache_int_l1_phase_active_li;
  logic context_cache_int_l1_restore_from_l1_li;
  logic [reg_addr_width_gp-1:0] context_cache_int_l1_reg_r;
  logic [reg_addr_width_gp-1:0] context_cache_int_l1_resp_id_r;
  logic [dword_width_gp-1:0] context_cache_int_l1_data_r;
  logic [paddr_width_p-1:0] context_cache_int_l1_paddr_r;
  logic [num_contexts_p-1:0][(2**reg_addr_width_gp)-1:0] context_cache_int_l1_valid_r;
  logic [1:0] context_cache_scan_r_v_li;
  logic [1:0] context_cache_scan_w_v_li;
  logic [thread_id_width_p-1:0] context_cache_scan_physical_thread_id_li;
  logic [1:0][reg_addr_width_gp-1:0] context_cache_scan_r_addr_li;
  logic [1:0][reg_addr_width_gp-1:0] context_cache_scan_w_addr_li;
  logic [1:0][dpath_width_gp-1:0] context_cache_scan_w_data_li;
  logic [1:0][dpath_width_gp-1:0] context_cache_scan_r_data_lo;
  logic [1:0] context_cache_fp_scan_r_v_li;
  logic [1:0] context_cache_fp_scan_w_v_li;
  logic [thread_id_width_p-1:0] context_cache_fp_scan_physical_thread_id_li;
  logic [1:0][reg_addr_width_gp-1:0] context_cache_fp_scan_r_addr_li;
  logic [1:0][reg_addr_width_gp-1:0] context_cache_fp_scan_w_addr_li;
  logic [1:0][dpath_width_gp-1:0] context_cache_fp_scan_w_data_li;
  logic [1:0][dpath_width_gp-1:0] context_cache_fp_scan_r_data_lo;
  logic [1:0] context_cache_scan_save_v_r;
  logic [1:0] context_cache_fp_scan_save_v_r;
  logic [1:0][reg_addr_width_gp-1:0] context_cache_scan_save_idx_r;
  logic [1:0][reg_addr_width_gp-1:0] context_cache_fp_scan_save_idx_r;
  logic [num_contexts_p-1:0][(2**reg_addr_width_gp)-1:0][dpath_width_gp-1:0] context_cache_int_shadow_r;
  logic [num_contexts_p-1:0][(2**reg_addr_width_gp)-1:0][dpath_width_gp-1:0] context_cache_fp_shadow_r;
  localparam int reg_count_lp = 2**reg_addr_width_gp;
  localparam int context_mem_regs_per_line_lp = 16;
  localparam int context_mem_line_count_lp = reg_count_lp / context_mem_regs_per_line_lp;
  localparam int context_mem_line_index_width_lp = $clog2(context_mem_line_count_lp);
  // GPR-only context-cache experiment. Nonresident FP execution is outside
  // this phase's contract and must remain disabled until separately tested.
  localparam bit context_cache_fp_enable_lp = 1'b0;
  logic [1:0] context_mem_int_w_v_li;
  logic [1:0][context_id_width_p-1:0] context_mem_int_w_context_id_li;
  logic [1:0][reg_addr_width_gp-1:0] context_mem_int_w_reg_addr_li;
  logic [1:0][dpath_width_gp-1:0] context_mem_int_w_data_li;
  logic context_mem_int_r_v_li;
  logic [context_id_width_p-1:0] context_mem_int_r_context_id_li;
  logic [context_mem_line_index_width_lp-1:0] context_mem_int_r_line_index_li;
  logic context_mem_int_r_v_lo;
  logic [context_id_width_p-1:0] context_mem_int_r_context_id_lo;
  logic [context_mem_line_index_width_lp-1:0] context_mem_int_r_line_index_lo;
  logic [context_mem_regs_per_line_lp*dpath_width_gp-1:0] context_mem_int_r_data_lo;
  logic context_cache_bulk_swap_v_li;
  logic [(2**reg_addr_width_gp)-1:0] context_cache_bulk_swap_w_mask_li;
  logic [(2**reg_addr_width_gp)-1:0][dpath_width_gp-1:0] context_cache_bulk_swap_w_data_li;
  logic [(2**reg_addr_width_gp)-1:0][dpath_width_gp-1:0] context_cache_bulk_swap_r_data_lo;
  logic context_cache_line_w_v_li;
  logic [context_mem_line_index_width_lp-1:0] context_cache_line_index_li;
  logic [context_mem_regs_per_line_lp-1:0][dpath_width_gp-1:0] context_cache_line_data_li;
  logic context_mem_int_restore_issue_done_r;
  logic [context_mem_line_index_width_lp-1:0] context_mem_int_restore_issue_line_r;
  logic [context_mem_line_index_width_lp-1:0] context_mem_int_restore_install_line_r;
  logic [context_mem_line_count_lp-1:0] context_mem_int_restore_line_v_r;
  logic [context_mem_line_count_lp-1:0][context_mem_regs_per_line_lp*dpath_width_gp-1:0]
    context_mem_int_restore_line_data_r;
  logic ctx_npc_write_resident_v_li;
  logic [thread_id_width_p-1:0] ctx_npc_write_physical_thread_id_li;
  logic ctx_rpush_resident_v_li;
  logic [thread_id_width_p-1:0] ctx_rpush_physical_thread_id_li;
  logic scheduler_rpush_v_li;
  logic scheduler_rpush_fp_v_li;
  logic [(2**reg_addr_width_gp)-1:0] context_cache_victim_fp_dirty_li, context_cache_target_fp_dirty_li;
  logic context_cache_fp_copy_v_li;
  logic [1:0] context_cache_int_save_pick_v_li, context_cache_int_restore_pick_v_li;
  logic [1:0][reg_addr_width_gp-1:0] context_cache_int_save_pick_addr_li, context_cache_int_restore_pick_addr_li;
  logic [1:0] context_cache_fp_save_pick_v_li, context_cache_fp_restore_pick_v_li;
  logic [1:0][reg_addr_width_gp-1:0] context_cache_fp_save_pick_addr_li, context_cache_fp_restore_pick_addr_li;
  logic [(2**reg_addr_width_gp)-1:0] context_cache_int_save_mask_n_li, context_cache_int_restore_mask_n_li;
  logic [(2**reg_addr_width_gp)-1:0] context_cache_fp_save_mask_n_li, context_cache_fp_restore_mask_n_li;
  logic context_cache_int_save_done_n_li, context_cache_int_restore_done_n_li;
  logic context_cache_fp_save_done_n_li, context_cache_fp_restore_done_n_li;
  logic [csr_context_width_lp-1:0] csr_context_save_data_lo;
  wire [thread_id_width_p-1:0] csr_context_save_physical_thread_id_li =
    context_cache_commit_v_li
    ? context_cache_victim_physical_thread_id_r
    : pending_ctxtsw_sent_r ? pending_ctxtsw_prev_physical_thread_id_r : current_physical_thread_id_lo;
  // First NPC seeding clones the caller's CSR image. A resident target never
  // takes the context-cache install path, so initialize its inactive physical
  // bank at that same committed seed. Existing contexts keep their own CSRs
  // when reseeded; a self-seed must not restore over its retiring instruction.
  wire csr_context_cache_restore_v_li = context_cache_launch_v_li;
  wire csr_context_resident_init_v_li = ctx_npc_write_resident_v_li
    && (ctx_npc_write_virtual_context_id_lo < num_contexts_p)
    && (ctx_npc_write_physical_thread_id_li < num_threads_p)
    && (ctx_npc_write_rebind_lo
        || !virtual_context_csr_valid_r[ctx_npc_write_virtual_context_id_lo])
    && (ctx_npc_write_physical_thread_id_li != csr_context_save_physical_thread_id_li);
  wire csr_context_restore_v_li = csr_context_cache_restore_v_li | csr_context_resident_init_v_li;
  // A committed NPC write to an initialized inactive resident bank changes
  // its next trap PC without cloning the caller's architectural CSR image.
  // Pending switches can separate active, retiring, and save-bank ownership;
  // exclude all three so a self-seed cannot replace live retirement state.
  wire rpc_target_apc_write_v_li = commit_pkt.ctxtsw
    && pending_rpc_call_v_r
    && (pending_ctxtsw_physical_thread_id_r < num_threads_p);
  wire csr_context_apc_write_v_li = rpc_target_apc_write_v_li
    || (ctx_npc_write_resident_v_li
    && (ctx_npc_write_virtual_context_id_lo < num_contexts_p)
    && (ctx_npc_write_physical_thread_id_li < num_threads_p)
    && virtual_context_csr_valid_r[ctx_npc_write_virtual_context_id_lo]
    && !ctx_npc_write_rebind_lo
    && (ctx_npc_write_physical_thread_id_li != current_physical_thread_id_lo)
    && (ctx_npc_write_physical_thread_id_li != retire_thread_id_lo)
    && (ctx_npc_write_physical_thread_id_li != csr_context_save_physical_thread_id_li)
    && !csr_context_restore_v_li);
  wire [thread_id_width_p-1:0] csr_context_restore_physical_thread_id_li =
    csr_context_cache_restore_v_li ? context_cache_victim_physical_thread_id_r
    : rpc_target_apc_write_v_li ? pending_ctxtsw_physical_thread_id_r
    : ctx_npc_write_physical_thread_id_li;
  wire csr_context_restore_reset_li =
    csr_context_cache_restore_v_li
    & ~virtual_context_csr_valid_r[context_cache_target_virtual_context_id_r];
  wire [csr_context_width_lp-1:0] csr_context_restore_data_li =
    csr_context_cache_restore_v_li
    ? virtual_context_csr_state_r[context_cache_target_virtual_context_id_r]
    : csr_context_save_data_lo;
  wire [vaddr_width_p-1:0] csr_context_restore_npc_li =
    csr_context_cache_restore_v_li
    ? virtual_context_npc_r[context_cache_target_virtual_context_id_r]
    : rpc_target_apc_write_v_li ? pending_ctxtsw_npc_r : ctx_npc_write_npc_lo;
  localparam [paddr_width_p-1:0] context_cache_image_base_lp = paddr_width_p'(64'h0000000087f00000);
  localparam int context_cache_image_stride_bytes_lp = 512;
  localparam int context_cache_image_gpr_base_word_lp = 8;
  function automatic [paddr_width_p-1:0] context_cache_gpr_paddr
   (input [context_id_width_p-1:0] virtual_context_id_i
    , input [reg_addr_width_gp-1:0] reg_addr_i
    );
    context_cache_gpr_paddr = context_cache_image_base_lp
                              + (paddr_width_p'(virtual_context_id_i)
                                 * paddr_width_p'(context_cache_image_stride_bytes_lp))
                              + (paddr_width_p'(context_cache_image_gpr_base_word_lp
                                                + int'(reg_addr_i))
                                 * paddr_width_p'(dword_width_gp/8));
  endfunction

  // Keep the private context image coherent with the physical register cache.
  // This makes eviction free: a miss only installs the incoming image. Port 0
  // mirrors ordinary integer writeback and port 1 mirrors CSR remote writes.
  assign context_mem_int_w_v_li[0] = iwb_pkt.ird_w_v
                                     & (iwb_pkt.rd_addr != '0)
                                     & (iwb_pkt.thread_id < num_threads_p)
                                     & (physical_thread_context_id_r[iwb_pkt.thread_id] < num_contexts_p);
  assign context_mem_int_w_context_id_li[0] = physical_thread_context_id_r[iwb_pkt.thread_id];
  assign context_mem_int_w_reg_addr_li[0] = iwb_pkt.rd_addr;
  assign context_mem_int_w_data_li[0] = iwb_pkt.rd_data;

  assign context_mem_int_w_v_li[1] = ctx_rpush_v_lo
                                     & (ctx_rpush_virtual_context_id_lo < num_contexts_p)
                                     & (ctx_rpush_reg_lo != '0);
  assign context_mem_int_w_context_id_li[1] = ctx_rpush_virtual_context_id_lo;
  assign context_mem_int_w_reg_addr_li[1] = ctx_rpush_reg_lo;
  assign context_mem_int_w_data_li[1] = ctx_rpush_data_lo;
  // Fetch the nonresident image while the switching instruction commits and
  // the victim drains.  Responses remain speculative in private line buffers;
  // the physical register bank is not modified until drain safety is proven.
  assign context_mem_int_r_v_li = ((context_cache_state_r == e_context_cache_wait_ctxtsw_commit)
                                   || (context_cache_state_r == e_context_cache_wait_drain))
                                  & ~context_mem_int_restore_issue_done_r;
  assign context_mem_int_r_context_id_li = context_cache_target_virtual_context_id_r;
  assign context_mem_int_r_line_index_li = context_mem_int_restore_issue_line_r;

  bp_be_context_mem
   #(.context_count_p(num_contexts_p)
     ,.context_id_width_p(context_id_width_p)
     ,.reg_count_p(reg_count_lp)
     ,.reg_addr_width_p(reg_addr_width_gp)
     ,.data_width_p(dpath_width_gp)
     ,.regs_per_line_p(context_mem_regs_per_line_lp)
     ,.line_count_p(context_mem_line_count_lp)
     ,.line_index_width_p(context_mem_line_index_width_lp)
     )
   int_context_mem
    (.clk_i(clk_i)
     ,.reset_i(reset_i)
     ,.w_v_i(context_mem_int_w_v_li)
     ,.w_context_id_i(context_mem_int_w_context_id_li)
     ,.w_reg_addr_i(context_mem_int_w_reg_addr_li)
     ,.w_data_i(context_mem_int_w_data_li)
     ,.r_v_i(context_mem_int_r_v_li)
     ,.r_context_id_i(context_mem_int_r_context_id_li)
     ,.r_line_index_i(context_mem_int_r_line_index_li)
     ,.r_v_o(context_mem_int_r_v_lo)
     ,.r_context_id_o(context_mem_int_r_context_id_lo)
     ,.r_line_index_o(context_mem_int_r_line_index_lo)
     ,.r_data_o(context_mem_int_r_data_lo)
     );
  assign context_cache_bulk_swap_v_li = 1'b0;
  assign context_cache_bulk_swap_w_mask_li = '0;
  assign context_cache_bulk_swap_w_data_li = '0;
  wire context_cache_restore_required = (|physical_thread_int_dirty_r[context_cache_victim_physical_thread_id_r])
                                        || (|virtual_context_int_dirty_r[context_cache_target_virtual_context_id_r]);
  assign context_cache_line_w_v_li = ((context_cache_state_r == e_context_cache_save_restore_regs)
                                      || ((context_cache_state_r == e_context_cache_wait_drain)
                                          && context_cache_drain_safe_li
                                          && context_cache_restore_required))
                                     & context_mem_int_restore_line_v_r[context_mem_int_restore_install_line_r];
  assign context_cache_line_index_li = context_mem_int_restore_install_line_r;
  assign context_cache_line_data_li =
    context_mem_int_restore_line_data_r[context_mem_int_restore_install_line_r];
  wire ctxtsw_token_create_v_li = fast_ctxtsw_v_lo
                                  & fast_ctxtsw_resident_v_li
                                  & ~cfg_bus_cast_i.freeze
                                  & ~commit_pkt.resume;
  wire ctxtsw_token_finalize_v_li = commit_pkt.ctxtsw;
  wire ctxtsw_token_cancel_v_li = cfg_bus_cast_i.freeze | commit_pkt.resume | (commit_pkt.npc_w_v & ~commit_pkt.ctxtsw);
  wire ctxtsw_token_clear_v_li = ctxtsw_token_cancel_v_li | ctxtsw_token_finalize_v_li;
  wire ctxtsw_capture_v_li = ctxtsw_token_create_v_li;
  wire fast_ctxtsw_launch_v_li = ctxtsw_token_create_v_li
                                  & fe_ctxtsw_ready_i
                                  & ~pending_ctxtsw_v_r;
  assign context_cache_commit_v_li = commit_pkt.ctxtsw & context_cache_miss_pending_r;
  // The FE captures this payload into its pending redirect register.  It cannot
  // fetch the target until the following cycle, so capture may share the edge
  // that installs the final integer line and the matching CSR/slot metadata.
  // FP restores retain their existing tail, and issue stays blocked through done.
  wire context_cache_final_int_launch_li =
    (context_cache_state_r == e_context_cache_save_restore_regs)
    & context_mem_int_restore_line_v_r[context_mem_int_restore_install_line_r]
    & (context_mem_int_restore_install_line_r
       == context_mem_line_index_width_lp'(context_mem_line_count_lp-1))
    & ~(|context_cache_fp_save_mask_r | |context_cache_fp_restore_mask_r);
  assign context_cache_launch_v_li = (context_cache_state_r == e_context_cache_launch_fe)
                                    | context_cache_final_int_launch_li;
  assign context_cache_active_li = context_cache_state_r != e_context_cache_idle;
  assign context_cache_dcache_v_li = context_cache_int_l1_req_v_r;
  assign context_cache_dcache_w_li = context_cache_int_l1_req_w_r;
  assign context_cache_dcache_id_li = context_cache_int_l1_reg_r;
  assign context_cache_dcache_paddr_li = context_cache_int_l1_paddr_r;
  assign context_cache_dcache_data_li = context_cache_int_l1_data_r;
  assign context_cache_int_l1_phase_active_li = 1'b0;
  assign context_cache_drain_safe_li = context_cache_calculator_drain_ready_lo
                                       & ~dispatch_pkt.v
                                       & ~late_wb_v_lo
                                       & ~(iwb_pkt.ird_w_v | fwb_pkt.frd_w_v)
                                       & ~mem_busy_lo
                                       & mem_ordered_lo
                                       & ~idiv_busy_lo
                                       & ~fdiv_busy_lo;
  always_comb begin
    int save_cnt;
    int restore_cnt;

    context_cache_int_save_pick_v_li = '0;
    context_cache_int_save_pick_addr_li = '0;
    context_cache_int_restore_pick_v_li = '0;
    context_cache_int_restore_pick_addr_li = '0;
    save_cnt = 0;
    restore_cnt = 0;
    for (int i = 0; i < reg_count_lp; i++) begin
      if (context_cache_int_save_mask_r[i] && (save_cnt < 2)) begin
        context_cache_int_save_pick_v_li[save_cnt] = 1'b1;
        context_cache_int_save_pick_addr_li[save_cnt] = reg_addr_width_gp'(i);
        save_cnt++;
      end
      if (context_cache_int_restore_mask_r[i] && (restore_cnt < 2)) begin
        context_cache_int_restore_pick_v_li[restore_cnt] = 1'b1;
        context_cache_int_restore_pick_addr_li[restore_cnt] = reg_addr_width_gp'(i);
        restore_cnt++;
      end
    end
  end

  always_comb begin
    int save_cnt;
    int restore_cnt;

    context_cache_fp_save_pick_v_li = '0;
    context_cache_fp_save_pick_addr_li = '0;
    context_cache_fp_restore_pick_v_li = '0;
    context_cache_fp_restore_pick_addr_li = '0;
    save_cnt = 0;
    restore_cnt = 0;
    for (int i = 0; i < reg_count_lp; i++) begin
      if (context_cache_fp_save_mask_r[i] && (save_cnt < 2)) begin
        context_cache_fp_save_pick_v_li[save_cnt] = 1'b1;
        context_cache_fp_save_pick_addr_li[save_cnt] = reg_addr_width_gp'(i);
        save_cnt++;
      end
      if (context_cache_fp_restore_mask_r[i] && (restore_cnt < 2)) begin
        context_cache_fp_restore_pick_v_li[restore_cnt] = 1'b1;
        context_cache_fp_restore_pick_addr_li[restore_cnt] = reg_addr_width_gp'(i);
        restore_cnt++;
      end
    end
  end

  always_comb begin
    context_cache_int_save_mask_n_li = context_cache_int_save_mask_r;
    context_cache_int_restore_mask_n_li = context_cache_int_restore_mask_r;
    for (int i = 0; i < 2; i++)
      if (context_cache_scan_r_v_li[i])
        context_cache_int_save_mask_n_li[context_cache_int_save_pick_addr_li[i]] = 1'b0;
    for (int i = 0; i < 2; i++)
      if (context_cache_int_l1_restore_shadow_v_li[i])
        context_cache_int_restore_mask_n_li[context_cache_int_restore_pick_addr_li[i]] = 1'b0;
  end

  always_comb begin
    context_cache_fp_save_mask_n_li = context_cache_fp_save_mask_r;
    context_cache_fp_restore_mask_n_li = context_cache_fp_restore_mask_r;
    for (int i = 0; i < 2; i++) begin
      if (context_cache_fp_scan_r_v_li[i])
        context_cache_fp_save_mask_n_li[context_cache_fp_save_pick_addr_li[i]] = 1'b0;
      if (context_cache_fp_scan_w_v_li[i])
        context_cache_fp_restore_mask_n_li[context_cache_fp_restore_pick_addr_li[i]] = 1'b0;
    end
  end

  assign context_cache_int_save_done_n_li = ~(|context_cache_int_save_mask_n_li);
  assign context_cache_int_restore_done_n_li = ~(|context_cache_int_restore_mask_n_li);
  assign context_cache_fp_save_done_n_li = ~(|context_cache_fp_save_mask_n_li);
  assign context_cache_fp_restore_done_n_li = ~(|context_cache_fp_restore_mask_n_li);

  assign context_cache_scan_r_v_li = '0;
  assign context_cache_int_l1_restore_from_l1_li = 1'b0;
  assign context_cache_int_l1_restore_shadow_v_li = '0;
  assign context_cache_scan_w_v_li = context_cache_int_l1_restore_shadow_v_li;
  assign context_cache_scan_physical_thread_id_li = context_cache_victim_physical_thread_id_r;
  assign context_cache_scan_r_addr_li = context_cache_int_save_pick_addr_li;
  for (genvar i = 0; i < 2; i++) begin : gen_context_cache_int_restore
    assign context_cache_scan_w_addr_li[i] = context_cache_int_restore_pick_addr_li[i];
    assign context_cache_scan_w_data_li[i] =
      virtual_context_int_dirty_r[context_cache_target_virtual_context_id_r][context_cache_scan_w_addr_li[i]]
      ? context_mem_int_restore_line_data_r[context_cache_scan_w_addr_li[i] / context_mem_regs_per_line_lp]
                                           [dpath_width_gp*(context_cache_scan_w_addr_li[i] % context_mem_regs_per_line_lp) +: dpath_width_gp]
      : '0;
  end
  assign context_cache_fp_scan_r_v_li = context_cache_fp_save_pick_v_li
                                        & {2{context_cache_state_r == e_context_cache_save_restore_fp_regs}}
                                        & {2{~context_cache_fp_restore_phase_r}};
  assign context_cache_fp_scan_w_v_li = context_cache_fp_restore_pick_v_li
                                        & {2{context_cache_state_r == e_context_cache_save_restore_fp_regs}}
                                        & {2{context_cache_fp_restore_phase_r}};
  assign context_cache_fp_scan_physical_thread_id_li = context_cache_victim_physical_thread_id_r;
  assign context_cache_fp_scan_r_addr_li = context_cache_fp_save_pick_addr_li;
  assign context_cache_fp_scan_w_addr_li = context_cache_fp_restore_pick_addr_li;
  assign context_cache_fp_scan_w_data_li[0] =
    virtual_context_fp_dirty_r[context_cache_target_virtual_context_id_r][context_cache_fp_scan_w_addr_li[0]]
    ? context_cache_fp_shadow_r[context_cache_target_virtual_context_id_r][context_cache_fp_scan_w_addr_li[0]]
    : '0;
  assign context_cache_fp_scan_w_data_li[1] =
    virtual_context_fp_dirty_r[context_cache_target_virtual_context_id_r][context_cache_fp_scan_w_addr_li[1]]
    ? context_cache_fp_shadow_r[context_cache_target_virtual_context_id_r][context_cache_fp_scan_w_addr_li[1]]
    : '0;
  assign retire_thread_id_lo = pending_ctxtsw_sent_r ? pending_ctxtsw_prev_physical_thread_id_r : current_physical_thread_id_lo;
  wire [thread_id_width_p-1:0] scheduler_current_physical_thread_id_li =
    (commit_pkt.ctxtsw & pending_ctxtsw_sent_r) ? pending_ctxtsw_physical_thread_id_r : current_physical_thread_id_lo;

  always_comb begin
    ctx_npc_write_resident_v_li = 1'b0;
    ctx_npc_write_physical_thread_id_li = '0;
    if (ctx_npc_write_v_lo && (ctx_npc_write_virtual_context_id_lo < num_contexts_p)) begin
      ctx_npc_write_resident_v_li = virtual_context_resident_v_r[ctx_npc_write_virtual_context_id_lo];
      ctx_npc_write_physical_thread_id_li = virtual_context_slot_r[ctx_npc_write_virtual_context_id_lo];
    end
  end

  always_comb begin
    ctx_rpush_resident_v_li = 1'b0;
    ctx_rpush_physical_thread_id_li = '0;
    if ((ctx_rpush_v_lo | ctx_rpush_fp_v_lo) && (ctx_rpush_virtual_context_id_lo < num_contexts_p)) begin
      ctx_rpush_resident_v_li = virtual_context_resident_v_r[ctx_rpush_virtual_context_id_lo];
      ctx_rpush_physical_thread_id_li = virtual_context_slot_r[ctx_rpush_virtual_context_id_lo];
    end
  end

  assign scheduler_rpush_v_li = ctx_rpush_v_lo & ctx_rpush_resident_v_li;
  assign scheduler_rpush_fp_v_li = ctx_rpush_fp_v_lo & ctx_rpush_resident_v_li;

  wire [context_id_width_p-1:0] rpc_caller_context_li =
    context_id_width_p'(rpc_descriptor_config_lo[31:16]);
  wire [context_id_width_p-1:0] rpc_server_context_li =
    context_id_width_p'(rpc_descriptor_config_lo[47:32]);
  wire [7:0] rpc_request_words_li = rpc_descriptor_config_lo[7:0];
  wire [7:0] rpc_reply_words_li = rpc_descriptor_config_lo[15:8];
  wire rpc_fault_completion_li = rpc_descriptor_config_lo[48];
  wire rpc_thread_resume_li = rpc_descriptor_config_lo[49];
  wire rpc_resume_call_li = rpc_thread_resume_li & rpc_server_resume_valid_r;
  wire [vaddr_width_p-1:0] rpc_entry_li =
    rpc_descriptor_server_entry_lo[0 +: vaddr_width_p];
  logic rpc_prepare_target_resident_v_li;
  logic [thread_id_width_p-1:0] rpc_prepare_target_physical_thread_id_li;
  always_comb begin
    rpc_prepare_target_resident_v_li = 1'b0;
    rpc_prepare_target_physical_thread_id_li = '0;
    if (rpc_prepare_server_context_lo < num_contexts_p) begin
      rpc_prepare_target_resident_v_li =
        virtual_context_resident_v_r[rpc_prepare_server_context_lo];
      rpc_prepare_target_physical_thread_id_li =
        virtual_context_slot_r[rpc_prepare_server_context_lo];
    end
  end
  // Preparation is a privileged mutation of an inactive resident bank. A
  // context-cache transfer or pending switch owns the same metadata/write
  // paths, and an older scalar writeback can still own the single physical
  // register-file write port when the control CSR reaches the system pipe.
  // Report BUSY rather than losing either architectural write; firmware may
  // retry once the pipeline drains.
  // Context-line writes require a non-idle cache state, already excluded
  // below. Their valid signal also depends on current dispatch/drain safety;
  // feeding it into PREPARE readiness creates a redundant combinational loop
  // through the CSR next-state and scheduler dependency paths.
  wire rpc_prepare_ready_li = rpc_prepare_target_resident_v_li
    & (rpc_prepare_target_physical_thread_id_li < num_threads_p)
    & (rpc_prepare_target_physical_thread_id_li != current_physical_thread_id_lo)
    & ~context_cache_active_li
    & ~pending_ctxtsw_v_r
    & ~iwb_pkt.ird_w_v
    & ~scheduler_rpush_v_li;
  wire rpc_prepare_gpr_v_li = rpc_prepare_v_lo
    & (rpc_prepare_component_lo < 2);
  wire rpc_prepare_csr_v_li = rpc_prepare_v_lo
    & (rpc_prepare_component_lo == 2);
  logic [dword_width_gp-1:0] rpc_current_satp_li;
  always_comb begin
    rpc_current_satp_li = '0;
    rpc_current_satp_li[63:60] = trans_info_lo.translation_en ? 4'd8 : 4'd0;
    rpc_current_satp_li[44 +: asid_width_p] = trans_info_lo.asid;
    rpc_current_satp_li[0 +: $bits(trans_info_lo.base_ppn)] = trans_info_lo.base_ppn;
  end
  // satp is WARL: software may retain a wider architectural ASID than this
  // core implements. Compare the descriptor against the same effective SATP
  // representation that the MMU uses, while retaining the root PPN as part of
  // the address-space identity.
  logic [dword_width_gp-1:0] rpc_descriptor_caller_satp_effective_li;
  always_comb begin
    rpc_descriptor_caller_satp_effective_li = '0;
    rpc_descriptor_caller_satp_effective_li[63:60] =
      rpc_descriptor_caller_satp_lo[63:60];
    rpc_descriptor_caller_satp_effective_li[44 +: asid_width_p] =
      rpc_descriptor_caller_satp_lo[44 +: asid_width_p];
    rpc_descriptor_caller_satp_effective_li[0 +: $bits(trans_info_lo.base_ppn)] =
      rpc_descriptor_caller_satp_lo[0 +: $bits(trans_info_lo.base_ppn)];
  end

  // The atomic call checks the complete published descriptor, caller address
  // space and logical context before a switch token can be created.
  wire rpc_call_ready_li = rpc_descriptor_valid_lo
                           & ~rpc_active_r
                           & (rpc_current_satp_li == rpc_descriptor_caller_satp_effective_li)
                           & (current_virtual_context_id_r == rpc_caller_context_li)
                           & virtual_context_resident_v_r[rpc_server_context_li];
  wire [4:0] rpc_call_ready_debug_li = {
    rpc_descriptor_valid_lo,
    ~rpc_active_r,
    (rpc_current_satp_li == rpc_descriptor_caller_satp_effective_li),
    (current_virtual_context_id_r == rpc_caller_context_li),
    virtual_context_resident_v_r[rpc_server_context_li]
  };
  wire rpc_return_ready_li = rpc_active_r
                             & (current_virtual_context_id_r == rpc_server_context_li)
                             & virtual_context_resident_v_r[rpc_caller_context_li];
  wire [thread_id_width_p-1:0] rpc_caller_physical_thread_id_li =
    virtual_context_slot_r[rpc_caller_context_li];
  assign rpc_fault_recovery_enable_li = rpc_fault_completion_li
    & rpc_active_r
    & (current_virtual_context_id_r == rpc_server_context_li)
    & virtual_context_resident_v_r[rpc_caller_context_li];
  assign rpc_fault_unwind_li = commit_pkt.ctxtsw
    & rpc_fault_recovery_enable_li
    & ~pending_rpc_call_v_r
    & ~pending_rpc_return_v_r;
  wire [thread_id_width_p-1:0] committed_ctxtsw_target_physical_thread_id_li =
    rpc_fault_unwind_li ? rpc_caller_physical_thread_id_li
                        : pending_ctxtsw_physical_thread_id_r;
  wire [context_id_width_p-1:0] committed_ctxtsw_target_virtual_context_id_li =
    rpc_fault_unwind_li ? rpc_caller_context_li
                        : pending_ctxtsw_virtual_context_id_r;
  wire [thread_id_width_p-1:0] committed_ctxtsw_prev_physical_thread_id_li =
    rpc_fault_unwind_li ? current_physical_thread_id_lo
                        : pending_ctxtsw_prev_physical_thread_id_r;
  wire [vaddr_width_p-1:0] committed_ctxtsw_resume_npc_li =
    rpc_fault_unwind_li ? commit_pkt.pc : pending_ctxtsw_resume_npc_r;
  wire [vaddr_width_p-1:0] committed_ctxtsw_target_npc_li =
    rpc_fault_unwind_li ? rpc_return_npc_r : pending_ctxtsw_npc_r;
  wire [1:0] committed_ctxtsw_target_priv_li =
    rpc_fault_unwind_li ? context_priv_mode_r[rpc_caller_physical_thread_id_li]
                        : pending_ctxtsw_priv_mode_r;
  wire committed_ctxtsw_target_translation_en_li =
    rpc_fault_unwind_li
    ? context_translation_en_r[rpc_caller_physical_thread_id_li]
    : pending_ctxtsw_translation_en_r;
  wire [asid_width_p-1:0] committed_ctxtsw_target_asid_li =
    rpc_fault_unwind_li ? context_asid_r[rpc_caller_physical_thread_id_li]
                        : pending_ctxtsw_asid_r;
  wire rpc_install_v_li = commit_pkt.ctxtsw
                          & (pending_rpc_call_v_r | pending_rpc_return_v_r
                             | rpc_fault_unwind_li);
  wire [thread_id_width_p-1:0] rpc_install_thread_id_li =
    committed_ctxtsw_target_physical_thread_id_li;
  wire rpc_pending_reply_meta_valid_li =
    (pending_rpc_args_r[5][dpath_width_gp-1:16] == '0)
    & (pending_rpc_args_r[5][7:0] <= rpc_reply_words_li);
  logic [15:0] rpc_install_w_mask_li;
  logic [15:0][dpath_width_gp-1:0] rpc_install_w_data_li;
  always_comb begin
    rpc_install_w_mask_li = '0;
    rpc_install_w_data_li = '0;
    if (rpc_fault_unwind_li) begin
      rpc_install_w_mask_li[10 +: 6] = '1;
      rpc_install_w_data_li[14] = dpath_width_gp'(3);
      rpc_install_w_data_li[15] = dpath_width_gp'(1);
    end else if (pending_rpc_call_v_r) begin
      for (int i = 0; i < 4; i++) begin
        rpc_install_w_mask_li[10+i] = 1'b1;
        rpc_install_w_data_li[10+i] = (i < pending_rpc_args_r[5][7:0])
                                      ? pending_rpc_args_r[i] : '0;
      end
      // A suspended passive hardware thread owns its stack and live GPRs.
      // Only first entry installs the descriptor's C-runtime bootstrap state;
      // later calls are the receive half of its preceding protected reply.
      if (!pending_rpc_resume_v_r) begin
        rpc_install_w_mask_li[2] = 1'b1;
        rpc_install_w_data_li[2] = rpc_descriptor_server_sp_lo;
        rpc_install_w_mask_li[3] = 1'b1;
        rpc_install_w_data_li[3] = rpc_descriptor_server_gp_lo;
        rpc_install_w_mask_li[4] = 1'b1;
        rpc_install_w_data_li[4] = rpc_descriptor_server_tp_lo;
        rpc_install_w_mask_li[9] = 1'b1;
        rpc_install_w_data_li[9] = rpc_descriptor_caller_badge_lo;
      end
      rpc_install_w_mask_li[15] = 1'b1;
      rpc_install_w_data_li[15] = pending_rpc_args_r[5];
    end else if (pending_rpc_return_v_r) begin
      rpc_install_w_mask_li[10 +: 6] = '1;
      for (int i = 0; i < 4; i++)
        rpc_install_w_data_li[10+i] = (rpc_pending_reply_meta_valid_li
                                       && (i < pending_rpc_args_r[5][7:0]))
                                      ? pending_rpc_args_r[i] : '0;
      rpc_install_w_data_li[14] = rpc_pending_reply_meta_valid_li
                                   ? '0 : dpath_width_gp'(3);
      rpc_install_w_data_li[15] = rpc_pending_reply_meta_valid_li
                                   ? pending_rpc_args_r[5] : '0;
    end
  end
  wire rpc_regfile_install_v_li = rpc_prepare_gpr_v_li | rpc_install_v_li;
  wire [thread_id_width_p-1:0] rpc_regfile_install_thread_id_li =
    rpc_prepare_gpr_v_li
    ? rpc_prepare_target_physical_thread_id_li : rpc_install_thread_id_li;
  wire [0:0] rpc_regfile_install_line_index_li =
    rpc_prepare_gpr_v_li ? rpc_prepare_component_lo[0] : 1'b0;
  wire [15:0] rpc_regfile_install_w_mask_li =
    rpc_prepare_gpr_v_li ? '1 : rpc_install_w_mask_li;
  wire [15:0][dpath_width_gp-1:0] rpc_regfile_install_w_data_li =
    rpc_prepare_gpr_v_li ? '0 : rpc_install_w_data_li;

  assign fe_ctxtsw_v_o = context_cache_launch_v_li | fast_ctxtsw_launch_v_li | ctxtsw_launch_lo;
  // A younger speculative context switch may already be buffered in the FE
  // when an older trap, redirect, or resume retires.  Cancel that payload in
  // the same cycle so it cannot override the architectural redirect.
  assign fe_ctxtsw_cancel_o = ctxtsw_token_cancel_v_li;
  assign fe_ctxtsw_npc_o = context_cache_launch_v_li
                            ? virtual_context_npc_r[context_cache_target_virtual_context_id_r]
                            : fast_ctxtsw_launch_v_li ? fast_ctxtsw_target_npc_lo : pending_ctxtsw_npc_r;
  assign fe_ctxtsw_thread_id_o = context_cache_launch_v_li
                                  ? context_cache_victim_physical_thread_id_r
                                  : fast_ctxtsw_launch_v_li ? fast_ctxtsw_physical_thread_id_lo : pending_ctxtsw_physical_thread_id_r;
  assign fe_ctxtsw_priv_o = context_cache_launch_v_li
                             ? virtual_context_priv_mode_r[context_cache_target_virtual_context_id_r]
                             : fast_ctxtsw_launch_v_li ? fast_ctxtsw_target_priv_mode_lo : pending_ctxtsw_priv_mode_r;
  assign fe_ctxtsw_translation_en_o = context_cache_launch_v_li
                                      ? virtual_context_translation_en_r[context_cache_target_virtual_context_id_r]
                                      : fast_ctxtsw_launch_v_li
                                      ? fast_ctxtsw_target_translation_en_lo
                                      : pending_ctxtsw_translation_en_r;
  assign fe_ctxtsw_asid_o = context_cache_launch_v_li
                             ? virtual_context_asid_r[context_cache_target_virtual_context_id_r]
                             : fast_ctxtsw_launch_v_li ? fast_ctxtsw_target_asid_lo : pending_ctxtsw_asid_r;

  always_ff @(posedge clk_i) begin
    if (reset_i) begin
      for (int i = 0; i < num_contexts_p; i++) begin
        virtual_context_resident_v_r[i] <= (i < num_threads_p);
        virtual_context_slot_r[i] <= thread_id_width_p'(i);
      end
      for (int i = 0; i < num_threads_p; i++)
        physical_thread_context_id_r[i] <= context_id_width_p'(i);
    end else if (context_cache_launch_v_li) begin
      virtual_context_resident_v_r[context_cache_victim_virtual_context_id_r] <= 1'b0;
      virtual_context_resident_v_r[context_cache_target_virtual_context_id_r] <= 1'b1;
      virtual_context_slot_r[context_cache_target_virtual_context_id_r] <= context_cache_victim_physical_thread_id_r;
      physical_thread_context_id_r[context_cache_victim_physical_thread_id_r] <= context_cache_target_virtual_context_id_r;
    end
  end

  // Bootstrap: write a target NPC for a virtual context (CSR 0x801)
  logic ctx_npc_write_v_lo;
  logic [context_id_width_p-1:0] ctx_npc_write_virtual_context_id_lo;
  logic [vaddr_width_p-1:0] ctx_npc_write_npc_lo;

  // CSR 0x802 remote register write into a virtual context
  logic ctx_rpush_v_lo;
  logic ctx_rpush_fp_v_lo;
  logic [context_id_width_p-1:0] ctx_rpush_virtual_context_id_lo;
  logic [reg_addr_width_gp-1:0] ctx_rpush_reg_lo;
  logic [dpath_width_gp-1:0] ctx_rpush_data_lo;

  // Active hardware thread ID selected by CTXT CSR writes.
  always_ff @(posedge clk_i) begin
    if (reset_i) begin
      current_physical_thread_id_lo <= '0;
      current_virtual_context_id_r <= '0;
    end
    else if (context_cache_launch_v_li) begin
      current_physical_thread_id_lo <= context_cache_victim_physical_thread_id_r;
      current_virtual_context_id_r <= context_cache_target_virtual_context_id_r;
    end
    else if (commit_pkt.npc_w_v & ~commit_pkt.ctxtsw & pending_ctxtsw_v_r)
      current_physical_thread_id_lo <= pending_ctxtsw_prev_physical_thread_id_r;
    else if (commit_pkt.ctxtsw & (pending_ctxtsw_v_r | rpc_fault_unwind_li)) begin
      current_physical_thread_id_lo <= committed_ctxtsw_target_physical_thread_id_li;
      current_virtual_context_id_r <= committed_ctxtsw_target_virtual_context_id_li;
    end
  end

  // Stage a prepared ctxtsw target bundle when ctxtsw is first classified in the BE.
  // This is not yet consumed by the FE restart path, but it gives the first-class
  // ctxtsw flow an explicit latched handoff state to build on.
  always_ff @(posedge clk_i) begin
    if (reset_i) begin
      pending_ctxtsw_v_r <= 1'b0;
      pending_ctxtsw_sent_r <= 1'b0;
      ctxtsw_launch_pending_r <= 1'b0;
      spec_ctxtsw_state_r <= e_ctxtsw_idle;
      pending_ctxtsw_prev_physical_thread_id_r <= '0;
      pending_ctxtsw_virtual_context_id_r <= '0;
      pending_ctxtsw_physical_thread_id_r <= '0;
      pending_ctxtsw_resume_npc_r <= '0;
      pending_ctxtsw_npc_r <= '0;
      pending_ctxtsw_priv_mode_r <= 2'b11;
      pending_ctxtsw_translation_en_r <= 1'b0;
      pending_ctxtsw_asid_r <= '0;
      pending_rpc_call_v_r <= 1'b0;
      pending_rpc_return_v_r <= 1'b0;
      pending_rpc_resume_v_r <= 1'b0;
      pending_rpc_args_r <= '0;
    end else begin
      if (ctxtsw_token_clear_v_li) begin
        pending_ctxtsw_v_r <= 1'b0;
        pending_ctxtsw_sent_r <= 1'b0;
        ctxtsw_launch_pending_r <= 1'b0;
        spec_ctxtsw_state_r <= ctxtsw_token_finalize_v_li ? e_ctxtsw_finalized : e_ctxtsw_canceled;
        pending_rpc_call_v_r <= 1'b0;
        pending_rpc_return_v_r <= 1'b0;
        pending_rpc_resume_v_r <= 1'b0;
      end

      if (ctxtsw_capture_v_li) begin
        pending_ctxtsw_v_r <= 1'b1;
        pending_ctxtsw_sent_r <= 1'b0;
        ctxtsw_launch_pending_r <= 1'b1;
        spec_ctxtsw_state_r <= e_ctxtsw_prepared;
        pending_ctxtsw_prev_physical_thread_id_r <= current_physical_thread_id_lo;
        pending_ctxtsw_virtual_context_id_r <= fast_ctxtsw_virtual_context_id_lo;
        pending_ctxtsw_physical_thread_id_r <= fast_ctxtsw_physical_thread_id_lo;
        pending_ctxtsw_resume_npc_r <= fast_ctxtsw_resume_npc_lo;
        pending_ctxtsw_npc_r <= fast_ctxtsw_target_npc_lo;
        pending_ctxtsw_priv_mode_r <= fast_ctxtsw_target_priv_mode_lo;
        pending_ctxtsw_translation_en_r <= fast_ctxtsw_target_translation_en_lo;
        pending_ctxtsw_asid_r <= fast_ctxtsw_target_asid_lo;
        pending_rpc_call_v_r <= fast_rpc_call_v_lo;
        pending_rpc_return_v_r <= fast_rpc_return_v_lo;
        pending_rpc_resume_v_r <= fast_rpc_call_v_lo & rpc_resume_call_li;
        pending_rpc_args_r <= fast_rpc_args_lo;
      end

      if (ctxtsw_launch_lo)
        spec_ctxtsw_state_r <= e_ctxtsw_launched;

      if (fe_ctxtsw_yumi_i && !context_cache_launch_v_li) begin
        pending_ctxtsw_sent_r <= 1'b1;
        ctxtsw_launch_pending_r <= 1'b0;
        spec_ctxtsw_state_r <= e_ctxtsw_launched;
      end
    end
  end

  // The return continuation and descriptor entry never reside in either
  // untrusted context. They become architectural only with the matching
  // context-switch commit, and preturn consumes the continuation exactly once.
  always_ff @(posedge clk_i) begin
    if (reset_i) begin
      rpc_active_r <= 1'b0;
      rpc_return_npc_r <= '0;
    end else if (commit_pkt.ctxtsw & pending_rpc_call_v_r) begin
      rpc_active_r <= 1'b1;
      rpc_return_npc_r <= pending_ctxtsw_resume_npc_r;
    end else if (rpc_fault_unwind_li
                 || (commit_pkt.ctxtsw & pending_rpc_return_v_r)) begin
      rpc_active_r <= 1'b0;
    end
  end

  // The saved physical/virtual NPC already records PC+instruction-size when
  // preturn commits. Publish eligibility only with that completed reply, and
  // consume it on the next accepted call. Staging a proposed descriptor must
  // not change a still-live generation; revoke invalidates it before reuse.
  always_ff @(posedge clk_i) begin
    if (reset_i || !rpc_descriptor_valid_lo || rpc_prepare_v_lo
        || rpc_fault_unwind_li) begin
      rpc_server_resume_valid_r <= 1'b0;
    end else if (commit_pkt.ctxtsw & pending_rpc_call_v_r) begin
      rpc_server_resume_valid_r <= 1'b0;
    end else if (commit_pkt.ctxtsw & pending_rpc_return_v_r) begin
      rpc_server_resume_valid_r <= rpc_thread_resume_li
                                   & rpc_pending_reply_meta_valid_li;
    end
  end

  // Per-thread context storage for resume state.
  always_ff @(posedge clk_i) begin
    if (reset_i) begin
      for (int i = 0; i < num_threads_p; i++) begin
        context_npc_r[i] <= '0;
        context_priv_mode_r[i] <= 2'b11;
        context_translation_en_r[i] <= 1'b0;
        context_asid_r[i] <= '0;
      end
      for (int i = 0; i < num_contexts_p; i++) begin
        virtual_context_npc_r[i] <= '0;
        virtual_context_priv_mode_r[i] <= 2'b11;
        virtual_context_translation_en_r[i] <= 1'b0;
        virtual_context_asid_r[i] <= '0;
        virtual_context_csr_valid_r[i] <= 1'b0;
        virtual_context_csr_state_r[i] <= '0;
      end
    end else begin
      if (rpc_prepare_csr_v_li) begin
        context_npc_r[rpc_prepare_target_physical_thread_id_li]
          <= rpc_prepare_server_entry_lo[0 +: vaddr_width_p];
        context_priv_mode_r[rpc_prepare_target_physical_thread_id_li]
          <= `PRIV_MODE_U;
        context_translation_en_r[rpc_prepare_target_physical_thread_id_li]
          <= 1'b1;
        context_asid_r[rpc_prepare_target_physical_thread_id_li]
          <= rpc_prepare_server_satp_lo[44 +: asid_width_p];

        virtual_context_npc_r[rpc_prepare_server_context_lo]
          <= rpc_prepare_server_entry_lo[0 +: vaddr_width_p];
        virtual_context_priv_mode_r[rpc_prepare_server_context_lo]
          <= `PRIV_MODE_U;
        virtual_context_translation_en_r[rpc_prepare_server_context_lo]
          <= 1'b1;
        virtual_context_asid_r[rpc_prepare_server_context_lo]
          <= rpc_prepare_server_satp_lo[44 +: asid_width_p];
        virtual_context_csr_valid_r[rpc_prepare_server_context_lo] <= 1'b1;
      end

      if (commit_pkt.ctxtsw) begin
        logic [thread_id_width_p-1:0] save_physical_thread_id_li;
        logic [context_id_width_p-1:0] save_virtual_context_id_li;
        logic [vaddr_width_p-1:0] save_resume_npc_li;
        save_physical_thread_id_li = context_cache_commit_v_li
                            ? context_cache_victim_physical_thread_id_r
                            : committed_ctxtsw_prev_physical_thread_id_li;
        save_virtual_context_id_li = context_cache_commit_v_li
                             ? context_cache_victim_virtual_context_id_r
                             : current_virtual_context_id_r;
        save_resume_npc_li = context_cache_commit_v_li
                             ? context_cache_resume_npc_r
                             : committed_ctxtsw_resume_npc_li;

        if (save_physical_thread_id_li < num_threads_p) begin
          context_npc_r[save_physical_thread_id_li] <= save_resume_npc_li;
          context_priv_mode_r[save_physical_thread_id_li] <= commit_pkt.priv_n;
          context_translation_en_r[save_physical_thread_id_li] <= commit_pkt.translation_en_n;
          context_asid_r[save_physical_thread_id_li] <= trans_info_lo.asid;
        end

        if (save_virtual_context_id_li < num_contexts_p) begin
          virtual_context_npc_r[save_virtual_context_id_li] <= save_resume_npc_li;
          virtual_context_priv_mode_r[save_virtual_context_id_li] <= commit_pkt.priv_n;
          virtual_context_translation_en_r[save_virtual_context_id_li] <= commit_pkt.translation_en_n;
          virtual_context_asid_r[save_virtual_context_id_li] <= trans_info_lo.asid;
          virtual_context_csr_state_r[save_virtual_context_id_li] <= csr_context_save_data_lo;
          virtual_context_csr_valid_r[save_virtual_context_id_li] <= 1'b1;
        end

        // Keep APC, saved NPC, and frontend redirect on the same captured
        // target: the fixed entry, or the opt-in passive thread continuation.
        // An immediate I-cache miss must replay that exact committed target.
        if (pending_rpc_call_v_r) begin
          if (pending_ctxtsw_physical_thread_id_r < num_threads_p)
            context_npc_r[pending_ctxtsw_physical_thread_id_r] <= pending_ctxtsw_npc_r;
          virtual_context_npc_r[rpc_server_context_li] <= pending_ctxtsw_npc_r;
        end
      end

      if (ctx_npc_write_v_lo && (ctx_npc_write_virtual_context_id_lo < num_contexts_p)) begin
        virtual_context_npc_r[ctx_npc_write_virtual_context_id_lo] <= ctx_npc_write_npc_lo;
        // Descriptor installation names an already initialized protection
        // domain.  Keep that domain's privilege and translation image rather
        // than replacing it with the M-mode installer's execution state.
        if (!ctx_npc_write_rpc_entry_lo) begin
          virtual_context_priv_mode_r[ctx_npc_write_virtual_context_id_lo] <= commit_pkt.priv_n;
          virtual_context_translation_en_r[ctx_npc_write_virtual_context_id_lo] <= commit_pkt.translation_en_n;
          virtual_context_asid_r[ctx_npc_write_virtual_context_id_lo] <= trans_info_lo.asid;
        end

        if (ctx_npc_write_rebind_lo
            || !virtual_context_csr_valid_r[ctx_npc_write_virtual_context_id_lo]) begin
          // A bootstrap target has no prior CSR image.  Clone the seeding
          // context's architectural CSR state so a first launch
          // preserves the caller's privilege mode and SATP translation root.
          // Never overwrite CSR state when only reseeding an existing NPC.
          virtual_context_csr_state_r[ctx_npc_write_virtual_context_id_lo]
            <= csr_context_save_data_lo;
          virtual_context_csr_valid_r[ctx_npc_write_virtual_context_id_lo] <= 1'b1;
        end

        if (ctx_npc_write_resident_v_li && (ctx_npc_write_physical_thread_id_li < num_threads_p)) begin
          context_npc_r[ctx_npc_write_physical_thread_id_li] <= ctx_npc_write_npc_lo;
          if (!ctx_npc_write_rpc_entry_lo) begin
            context_priv_mode_r[ctx_npc_write_physical_thread_id_li] <= commit_pkt.priv_n;
            context_translation_en_r[ctx_npc_write_physical_thread_id_li] <= commit_pkt.translation_en_n;
            context_asid_r[ctx_npc_write_physical_thread_id_li] <= trans_info_lo.asid;
          end
        end
      end

      if (context_cache_launch_v_li) begin
        context_npc_r[context_cache_victim_physical_thread_id_r]
          <= virtual_context_npc_r[context_cache_target_virtual_context_id_r];
        context_priv_mode_r[context_cache_victim_physical_thread_id_r]
          <= virtual_context_priv_mode_r[context_cache_target_virtual_context_id_r];
        context_translation_en_r[context_cache_victim_physical_thread_id_r]
          <= virtual_context_translation_en_r[context_cache_target_virtual_context_id_r];
        context_asid_r[context_cache_victim_physical_thread_id_r]
          <= virtual_context_asid_r[context_cache_target_virtual_context_id_r];
      end
    end
  end

  wire [thread_id_width_p-1:0] context_read_physical_thread_id_li =
    commit_pkt.ctxtsw
    ? (context_cache_commit_v_li ? current_physical_thread_id_lo
                                 : committed_ctxtsw_target_physical_thread_id_li)
    : current_physical_thread_id_lo;
  wire [thread_id_width_p-1:0] context_write_physical_thread_id_li =
    ctx_npc_write_resident_v_li ? ctx_npc_write_physical_thread_id_li
    : commit_pkt.ctxtsw ? committed_ctxtsw_prev_physical_thread_id_li
    : current_physical_thread_id_lo;
  wire context_fwd_v = (commit_pkt.ctxtsw | ctx_npc_write_resident_v_li)
                       && (context_write_physical_thread_id_li == context_read_physical_thread_id_li)
                       && (context_write_physical_thread_id_li < num_threads_p)
                       && (context_read_physical_thread_id_li < num_threads_p);
  wire [context_id_width_p-1:0] ctxtsw_target_virtual_context_id_li = dispatch_pkt.ctxtsw_target_tid;
  wire [thread_id_width_p-1:0] fast_ctxtsw_target_physical_thread_id_li = fast_ctxtsw_physical_thread_id_lo;
  wire ctxtsw_target_fwd_v =
    ctx_npc_write_v_lo
    && (ctx_npc_write_virtual_context_id_lo == ctxtsw_target_virtual_context_id_li)
    && (ctx_npc_write_virtual_context_id_lo < num_contexts_p)
    && ctxtsw_target_resident_v_li
    && (ctxtsw_target_physical_thread_id_li < num_threads_p);
  wire fast_ctxtsw_target_fwd_v =
    ctx_npc_write_v_lo
    && (ctx_npc_write_virtual_context_id_lo == fast_ctxtsw_virtual_context_id_lo)
    && (ctx_npc_write_virtual_context_id_lo < num_contexts_p)
    && fast_ctxtsw_resident_v_li
    && (fast_ctxtsw_target_physical_thread_id_li < num_threads_p);

  always_comb begin
    ctxtsw_target_resident_v_li = 1'b0;
    ctxtsw_target_physical_thread_id_li = '0;
    if (ctxtsw_target_virtual_context_id_li < num_contexts_p) begin
      ctxtsw_target_resident_v_li = virtual_context_resident_v_r[ctxtsw_target_virtual_context_id_li];
      ctxtsw_target_physical_thread_id_li = virtual_context_slot_r[ctxtsw_target_virtual_context_id_li];
    end
  end

  always_comb begin
    fast_ctxtsw_resident_v_li = 1'b0;
    fast_ctxtsw_physical_thread_id_lo = '0;
    if (fast_ctxtsw_virtual_context_id_lo < num_contexts_p) begin
      fast_ctxtsw_resident_v_li = virtual_context_resident_v_r[fast_ctxtsw_virtual_context_id_lo];
      fast_ctxtsw_physical_thread_id_lo = virtual_context_slot_r[fast_ctxtsw_virtual_context_id_lo];
    end
  end

  assign context_cache_victim_fp_dirty_li = physical_thread_fp_dirty_r[context_cache_victim_physical_thread_id_r];
  assign context_cache_target_fp_dirty_li = virtual_context_fp_dirty_r[context_cache_target_virtual_context_id_r];
  assign context_cache_fp_copy_v_li = context_cache_fp_enable_lp
                                      & ((|context_cache_victim_fp_dirty_li)
                                         | (|context_cache_target_fp_dirty_li));

  always_comb begin
    context_cache_miss_v_li = 1'b0;
    context_cache_miss_virtual_context_id_li = '0;
    context_cache_miss_resume_npc_li = '0;

    if (!context_cache_active_li && fast_ctxtsw_v_lo && !fast_ctxtsw_resident_v_li) begin
      context_cache_miss_v_li = 1'b1;
      context_cache_miss_virtual_context_id_li = fast_ctxtsw_virtual_context_id_lo;
      context_cache_miss_resume_npc_li = fast_ctxtsw_resume_npc_lo;
    end else if (!context_cache_active_li && dispatch_pkt.ctxtsw_v && !ctxtsw_target_resident_v_li) begin
      context_cache_miss_v_li = 1'b1;
      context_cache_miss_virtual_context_id_li = ctxtsw_target_virtual_context_id_li;
      context_cache_miss_resume_npc_li = dispatch_pkt.pc + (dispatch_pkt.size << 1'b1);
    end
  end

  // Nonresident handoff: prefetch the private integer image, wait for switch
  // commitment and backend drain, install the target, then complete FE redirect.
  always_ff @(posedge clk_i) begin
    if (reset_i) begin
      context_cache_state_r <= e_context_cache_idle;
      context_cache_miss_pending_r <= 1'b0;
      context_cache_target_virtual_context_id_r <= '0;
      context_cache_victim_virtual_context_id_r <= '0;
      context_cache_victim_physical_thread_id_r <= '0;
      context_cache_resume_npc_r <= '0;
      context_cache_state_cycles_r <= '0;
      context_cache_miss_count_r <= '0;
      context_cache_int_restore_phase_r <= 1'b0;
      context_cache_fp_restore_phase_r <= 1'b0;
      context_cache_scan_save_v_r <= '0;
      context_cache_fp_scan_save_v_r <= '0;
      context_cache_scan_save_idx_r <= '0;
      context_cache_fp_scan_save_idx_r <= '0;
      context_cache_int_save_mask_r <= '0;
      context_cache_int_restore_mask_r <= '0;
      context_cache_fp_save_mask_r <= '0;
      context_cache_fp_restore_mask_r <= '0;
      context_cache_int_l1_req_v_r <= 1'b0;
      context_cache_int_l1_req_w_r <= 1'b0;
      context_cache_int_l1_wait_resp_r <= 1'b0;
      context_cache_int_l1_restore_w_v_r <= 1'b0;
      context_cache_int_l1_reg_r <= '0;
      context_cache_int_l1_resp_id_r <= '0;
      context_cache_int_l1_data_r <= '0;
      context_cache_int_l1_paddr_r <= '0;
      context_mem_int_restore_issue_done_r <= 1'b0;
      context_mem_int_restore_issue_line_r <= '0;
      context_mem_int_restore_install_line_r <= '0;
      context_mem_int_restore_line_v_r <= '0;
      context_mem_int_restore_line_data_r <= '0;
      physical_thread_fp_dirty_r <= '0;
      virtual_context_fp_dirty_r <= '0;
      physical_thread_int_dirty_r <= '0;
      virtual_context_int_dirty_r <= '0;
      context_cache_int_l1_valid_r <= '0;
      for (int i = 0; i < num_contexts_p; i++)
        for (int j = 0; j < 2**reg_addr_width_gp; j++) begin
          context_cache_int_shadow_r[i][j] <= '0;
          context_cache_fp_shadow_r[i][j] <= '0;
        end
    end else begin
      context_cache_state_cycles_r <= (context_cache_state_r == e_context_cache_idle)
                                      ? '0
                                      : context_cache_state_cycles_r + 16'd1;
      context_cache_int_l1_restore_w_v_r <= 1'b0;
      context_cache_scan_save_v_r <= context_cache_scan_r_v_li;
      context_cache_fp_scan_save_v_r <= context_cache_fp_scan_r_v_li;
      context_cache_scan_save_idx_r[0] <= context_cache_scan_r_addr_li[0];
      context_cache_scan_save_idx_r[1] <= context_cache_scan_r_addr_li[1];
      context_cache_fp_scan_save_idx_r[0] <= context_cache_fp_scan_r_addr_li[0];
      context_cache_fp_scan_save_idx_r[1] <= context_cache_fp_scan_r_addr_li[1];
      if (context_cache_scan_save_v_r[0])
        context_cache_int_shadow_r[context_cache_victim_virtual_context_id_r][context_cache_scan_save_idx_r[0]]
          <= context_cache_scan_r_data_lo[0];
      if (context_cache_scan_save_v_r[1])
        context_cache_int_shadow_r[context_cache_victim_virtual_context_id_r][context_cache_scan_save_idx_r[1]]
          <= context_cache_scan_r_data_lo[1];
      if (context_cache_fp_scan_save_v_r[0])
        context_cache_fp_shadow_r[context_cache_victim_virtual_context_id_r][context_cache_fp_scan_save_idx_r[0]]
          <= context_cache_fp_scan_r_data_lo[0];
      if (context_cache_fp_scan_save_v_r[1])
        context_cache_fp_shadow_r[context_cache_victim_virtual_context_id_r][context_cache_fp_scan_save_idx_r[1]]
          <= context_cache_fp_scan_r_data_lo[1];
      if (context_mem_int_r_v_lo) begin
        context_mem_int_restore_line_v_r[context_mem_int_r_line_index_lo] <= 1'b1;
        context_mem_int_restore_line_data_r[context_mem_int_r_line_index_lo] <= context_mem_int_r_data_lo;
      end
      if (context_mem_int_r_v_li) begin
        if (context_mem_int_r_line_index_li == context_mem_line_index_width_lp'(context_mem_line_count_lp-1))
          context_mem_int_restore_issue_done_r <= 1'b1;
        else
          context_mem_int_restore_issue_line_r <= context_mem_int_restore_issue_line_r + 1'b1;
      end

      if (ctx_rpush_v_lo && !ctx_rpush_resident_v_li && (ctx_rpush_virtual_context_id_lo < num_contexts_p)) begin
        context_cache_int_shadow_r[ctx_rpush_virtual_context_id_lo][ctx_rpush_reg_lo] <= ctx_rpush_data_lo;
        if (ctx_rpush_reg_lo != '0)
          virtual_context_int_dirty_r[ctx_rpush_virtual_context_id_lo][ctx_rpush_reg_lo] <= 1'b1;
      end
      if (ctx_rpush_v_lo && ctx_rpush_resident_v_li && (ctx_rpush_virtual_context_id_lo < num_contexts_p)) begin
        if (ctx_rpush_reg_lo != '0) begin
          virtual_context_int_dirty_r[ctx_rpush_virtual_context_id_lo][ctx_rpush_reg_lo] <= 1'b1;
          physical_thread_int_dirty_r[ctx_rpush_physical_thread_id_li][ctx_rpush_reg_lo] <= 1'b1;
        end
      end
      if (ctx_rpush_fp_v_lo && !ctx_rpush_resident_v_li && (ctx_rpush_virtual_context_id_lo < num_contexts_p)) begin
        context_cache_fp_shadow_r[ctx_rpush_virtual_context_id_lo][ctx_rpush_reg_lo] <= ctx_rpush_data_lo;
        virtual_context_fp_dirty_r[ctx_rpush_virtual_context_id_lo][ctx_rpush_reg_lo] <= 1'b1;
      end
      if (ctx_rpush_fp_v_lo && ctx_rpush_resident_v_li && (ctx_rpush_virtual_context_id_lo < num_contexts_p)) begin
        virtual_context_fp_dirty_r[ctx_rpush_virtual_context_id_lo][ctx_rpush_reg_lo] <= 1'b1;
        physical_thread_fp_dirty_r[ctx_rpush_physical_thread_id_li][ctx_rpush_reg_lo] <= 1'b1;
      end
      if (fwb_pkt.frd_w_v && (fwb_pkt.thread_id < num_threads_p)) begin
        physical_thread_fp_dirty_r[fwb_pkt.thread_id][fwb_pkt.rd_addr] <= 1'b1;
        if (physical_thread_context_id_r[fwb_pkt.thread_id] < num_contexts_p)
          virtual_context_fp_dirty_r[physical_thread_context_id_r[fwb_pkt.thread_id]][fwb_pkt.rd_addr] <= 1'b1;
      end
      if (iwb_pkt.ird_w_v && (iwb_pkt.thread_id < num_threads_p) && (iwb_pkt.rd_addr != '0)) begin
        physical_thread_int_dirty_r[iwb_pkt.thread_id][iwb_pkt.rd_addr] <= 1'b1;
        if (physical_thread_context_id_r[iwb_pkt.thread_id] < num_contexts_p)
          virtual_context_int_dirty_r[physical_thread_context_id_r[iwb_pkt.thread_id]][iwb_pkt.rd_addr] <= 1'b1;
      end
      if (rpc_install_v_li) begin
        for (int i = 1; i < 16; i++) begin
          if (rpc_install_w_mask_li[i]) begin
            physical_thread_int_dirty_r[rpc_install_thread_id_li][i] <= 1'b1;
            virtual_context_int_dirty_r[committed_ctxtsw_target_virtual_context_id_li][i] <= 1'b1;
          end
        end
      end
      if (rpc_prepare_gpr_v_li) begin
        for (int i = 0; i < 16; i++) begin
          if ((rpc_prepare_component_lo != 0) || (i != 0)) begin
            physical_thread_int_dirty_r[rpc_prepare_target_physical_thread_id_li]
              [16*rpc_prepare_component_lo[0]+i] <= 1'b1;
            virtual_context_int_dirty_r[rpc_prepare_server_context_lo]
              [16*rpc_prepare_component_lo[0]+i] <= 1'b1;
          end
        end
      end
      if (context_cache_launch_v_li) begin
        physical_thread_fp_dirty_r[context_cache_victim_physical_thread_id_r]
          <= virtual_context_fp_dirty_r[context_cache_target_virtual_context_id_r];
        physical_thread_int_dirty_r[context_cache_victim_physical_thread_id_r]
          <= virtual_context_int_dirty_r[context_cache_target_virtual_context_id_r];
      end

      unique case (context_cache_state_r)
        e_context_cache_idle: begin
          context_cache_int_restore_phase_r <= 1'b0;
          context_cache_fp_restore_phase_r <= 1'b0;
          context_cache_int_save_mask_r <= '0;
          context_cache_int_restore_mask_r <= '0;
          context_cache_fp_save_mask_r <= '0;
          context_cache_fp_restore_mask_r <= '0;
          if (context_cache_miss_v_li) begin
            context_cache_state_r <= e_context_cache_wait_ctxtsw_commit;
            context_cache_miss_pending_r <= 1'b1;
            context_cache_target_virtual_context_id_r <= context_cache_miss_virtual_context_id_li;
            context_cache_victim_virtual_context_id_r <= current_virtual_context_id_r;
            context_cache_victim_physical_thread_id_r <= current_physical_thread_id_lo;
            context_cache_resume_npc_r <= context_cache_miss_resume_npc_li;
            context_cache_miss_count_r <= context_cache_miss_count_r + dword_width_gp'(1);
            context_mem_int_restore_issue_done_r <= 1'b0;
            context_mem_int_restore_issue_line_r <= '0;
            context_mem_int_restore_install_line_r <= '0;
            context_mem_int_restore_line_v_r <= '0;
          end
        end

        e_context_cache_wait_ctxtsw_commit: begin
          if (commit_pkt.ctxtsw)
            context_cache_state_r <= e_context_cache_wait_drain;
          else if (commit_pkt.npc_w_v) begin
            // A redirect from an older instruction squashes the speculative
            // context switch before any architectural state is installed.
            context_cache_state_r <= e_context_cache_idle;
            context_cache_miss_pending_r <= 1'b0;
          end
        end

        e_context_cache_wait_drain: begin
          context_cache_int_restore_phase_r <= 1'b0;
          context_cache_fp_restore_phase_r <= 1'b0;
          context_cache_int_save_mask_r <= physical_thread_int_dirty_r[context_cache_victim_physical_thread_id_r];
          context_cache_int_restore_mask_r <= physical_thread_int_dirty_r[context_cache_victim_physical_thread_id_r]
                                              | virtual_context_int_dirty_r[context_cache_target_virtual_context_id_r];
          context_cache_fp_save_mask_r <= context_cache_fp_copy_v_li
                                         ? physical_thread_fp_dirty_r[context_cache_victim_physical_thread_id_r]
                                         : '0;
          context_cache_fp_restore_mask_r <= context_cache_fp_copy_v_li
                                            ? (physical_thread_fp_dirty_r[context_cache_victim_physical_thread_id_r]
                                               | virtual_context_fp_dirty_r[context_cache_target_virtual_context_id_r])
                                            : '0;
          if (context_cache_line_w_v_li)
            context_mem_int_restore_install_line_r <= context_mem_int_restore_install_line_r + 1'b1;
          context_cache_state_r <= context_cache_drain_safe_li
                                   ? ((!context_cache_fp_copy_v_li)
                                      && !((|physical_thread_int_dirty_r[context_cache_victim_physical_thread_id_r])
                                           || (|virtual_context_int_dirty_r[context_cache_target_virtual_context_id_r])
                                           || (context_cache_fp_copy_v_li
                                               & ((|physical_thread_fp_dirty_r[context_cache_victim_physical_thread_id_r])
                                                  | (|virtual_context_fp_dirty_r[context_cache_target_virtual_context_id_r]))))
                                      ? e_context_cache_launch_fe
                                      : e_context_cache_save_restore_regs)
                                   : context_cache_state_r;
        end

        e_context_cache_save_restore_regs: begin
          // Install the two prefetched lines only after the victim is drained.
          // The final line is written on the same edge that advances the FSM,
          // together with FE payload capture when no FP restore remains.
          if (context_cache_line_w_v_li) begin
            if (context_mem_int_restore_install_line_r
                == context_mem_line_index_width_lp'(context_mem_line_count_lp-1))
              context_cache_state_r <= (|context_cache_fp_save_mask_r | |context_cache_fp_restore_mask_r)
                                       ? e_context_cache_save_restore_fp_regs
                                       : (fe_ctxtsw_yumi_i ? e_context_cache_done
                                                          : e_context_cache_launch_fe);
            else
              context_mem_int_restore_install_line_r
                <= context_mem_int_restore_install_line_r + 1'b1;
          end
        end

        e_context_cache_save_restore_fp_regs: begin
          if (!context_cache_fp_restore_phase_r) begin
            context_cache_fp_save_mask_r <= context_cache_fp_save_mask_n_li;
            if (context_cache_fp_save_done_n_li)
              context_cache_fp_restore_phase_r <= 1'b1;
            context_cache_state_r <= context_cache_fp_save_done_n_li
                                     ? (context_cache_fp_restore_done_n_li
                                        ? e_context_cache_save_restore_fp_regs_tail
                                        : context_cache_state_r)
                                     : context_cache_state_r;
          end else begin
            context_cache_fp_restore_mask_r <= context_cache_fp_restore_mask_n_li;
            context_cache_state_r <= context_cache_fp_restore_done_n_li
                                     ? e_context_cache_save_restore_fp_regs_tail
                                     : context_cache_state_r;
          end
        end

        e_context_cache_save_restore_regs_tail:
          context_cache_state_r <= e_context_cache_launch_fe;

        e_context_cache_save_restore_fp_regs_tail:
          context_cache_state_r <= e_context_cache_save_restore_regs_tail;

        e_context_cache_save_npc: begin
          context_cache_state_r <= e_context_cache_launch_fe;
        end

        e_context_cache_restore_npc:
          context_cache_state_r <= e_context_cache_launch_fe;

        e_context_cache_install_slot:
          context_cache_state_r <= e_context_cache_launch_fe;

        e_context_cache_launch_fe:
          context_cache_state_r <= fe_ctxtsw_yumi_i
                                   ? e_context_cache_done
                                   : context_cache_state_r;

        e_context_cache_done: begin
          // ctxtsw_yumi only acknowledges FE payload capture.  Keep issue
          // suppressed until FE has consumed the pending redirect and can
          // accept another request; otherwise source-context instructions may
          // execute before the target-context redirect takes effect.
          if (fe_ctxtsw_ready_i) begin
            context_cache_state_r <= e_context_cache_idle;
            context_cache_miss_pending_r <= 1'b0;
          end
        end

        default:
          context_cache_state_r <= e_context_cache_idle;
      endcase
    end
  end

`ifndef SYNTHESIS
  always_ff @(posedge clk_i) begin
    if (!reset_i) begin
      if (context_cache_miss_v_li
          && context_cache_active_li
          && (context_cache_miss_virtual_context_id_li != context_cache_target_virtual_context_id_r))
        $fatal(1, "Nested nonresident context switch target %0d is not supported", context_cache_miss_virtual_context_id_li);

      // The frontend must not refill the backend issue queue with sequential
      // source-context instructions while a nonresident switch is in flight.
      if (context_cache_active_li && fe_queue_ready_and_o)
        $fatal(1, "Frontend queue reopened during a nonresident context switch");
    end
  end
`endif

  always_comb begin
    if (context_cache_commit_v_li) begin
      context_npc_lo = virtual_context_npc_r[context_cache_target_virtual_context_id_r];
      context_priv_mode_lo = virtual_context_priv_mode_r[context_cache_target_virtual_context_id_r];
      context_translation_en_lo = virtual_context_translation_en_r[context_cache_target_virtual_context_id_r];
      context_asid_lo = virtual_context_asid_r[context_cache_target_virtual_context_id_r];
    end else if (rpc_fault_unwind_li) begin
      context_npc_lo = rpc_return_npc_r;
      context_priv_mode_lo = context_priv_mode_r[rpc_caller_physical_thread_id_li];
      context_translation_en_lo = context_translation_en_r[rpc_caller_physical_thread_id_li];
      context_asid_lo = context_asid_r[rpc_caller_physical_thread_id_li];
    end else if (commit_pkt.ctxtsw & pending_rpc_call_v_r) begin
      context_npc_lo = pending_ctxtsw_npc_r;
      context_priv_mode_lo = context_priv_mode_r[pending_ctxtsw_physical_thread_id_r];
      context_translation_en_lo = context_translation_en_r[pending_ctxtsw_physical_thread_id_r];
      context_asid_lo = context_asid_r[pending_ctxtsw_physical_thread_id_r];
    end else if (commit_pkt.ctxtsw & pending_rpc_return_v_r) begin
      context_npc_lo = rpc_return_npc_r;
      context_priv_mode_lo = context_priv_mode_r[pending_ctxtsw_physical_thread_id_r];
      context_translation_en_lo = context_translation_en_r[pending_ctxtsw_physical_thread_id_r];
      context_asid_lo = context_asid_r[pending_ctxtsw_physical_thread_id_r];
    end else if (context_fwd_v) begin
      context_npc_lo = ctx_npc_write_v_lo ? ctx_npc_write_npc_lo : commit_pkt.npc;
      context_priv_mode_lo = commit_pkt.priv_n;
      context_translation_en_lo = commit_pkt.translation_en_n;
      context_asid_lo = trans_info_lo.asid;
    end else if (context_read_physical_thread_id_li < num_threads_p) begin
      context_npc_lo = context_npc_r[context_read_physical_thread_id_li];
      context_priv_mode_lo = context_priv_mode_r[context_read_physical_thread_id_li];
      context_translation_en_lo = context_translation_en_r[context_read_physical_thread_id_li];
      context_asid_lo = context_asid_r[context_read_physical_thread_id_li];
    end else begin
      context_npc_lo = '0;
      context_priv_mode_lo = 2'b11;
      context_translation_en_lo = 1'b0;
      context_asid_lo = '0;
    end
  end

  always_comb begin
    if (ctxtsw_target_fwd_v) begin
      ctxtsw_target_npc_lo = ctx_npc_write_npc_lo;
      ctxtsw_target_priv_mode_lo = commit_pkt.priv_n;
      ctxtsw_target_translation_en_lo = commit_pkt.translation_en_n;
      ctxtsw_target_asid_lo = trans_info_lo.asid;
    end else if (ctxtsw_target_resident_v_li && (ctxtsw_target_physical_thread_id_li < num_threads_p)) begin
      ctxtsw_target_npc_lo = context_npc_r[ctxtsw_target_physical_thread_id_li];
      ctxtsw_target_priv_mode_lo = context_priv_mode_r[ctxtsw_target_physical_thread_id_li];
      ctxtsw_target_translation_en_lo = context_translation_en_r[ctxtsw_target_physical_thread_id_li];
      ctxtsw_target_asid_lo = context_asid_r[ctxtsw_target_physical_thread_id_li];
    end else begin
      ctxtsw_target_npc_lo = '0;
      ctxtsw_target_priv_mode_lo = 2'b11;
      ctxtsw_target_translation_en_lo = 1'b0;
      ctxtsw_target_asid_lo = '0;
    end
  end

  always_comb begin
    if (fast_rpc_call_v_lo) begin
      fast_ctxtsw_target_npc_lo = rpc_resume_call_li
        ? context_npc_r[fast_ctxtsw_target_physical_thread_id_li] : rpc_entry_li;
      fast_ctxtsw_target_priv_mode_lo = context_priv_mode_r[fast_ctxtsw_target_physical_thread_id_li];
      fast_ctxtsw_target_translation_en_lo = context_translation_en_r[fast_ctxtsw_target_physical_thread_id_li];
      fast_ctxtsw_target_asid_lo = context_asid_r[fast_ctxtsw_target_physical_thread_id_li];
    end else if (fast_rpc_return_v_lo) begin
      fast_ctxtsw_target_npc_lo = rpc_return_npc_r;
      fast_ctxtsw_target_priv_mode_lo = context_priv_mode_r[fast_ctxtsw_target_physical_thread_id_li];
      fast_ctxtsw_target_translation_en_lo = context_translation_en_r[fast_ctxtsw_target_physical_thread_id_li];
      fast_ctxtsw_target_asid_lo = context_asid_r[fast_ctxtsw_target_physical_thread_id_li];
    end else if (fast_ctxtsw_target_fwd_v) begin
      fast_ctxtsw_target_npc_lo = ctx_npc_write_npc_lo;
      fast_ctxtsw_target_priv_mode_lo = commit_pkt.priv_n;
      fast_ctxtsw_target_translation_en_lo = commit_pkt.translation_en_n;
      fast_ctxtsw_target_asid_lo = trans_info_lo.asid;
    end else if (fast_ctxtsw_resident_v_li && (fast_ctxtsw_target_physical_thread_id_li < num_threads_p)) begin
      fast_ctxtsw_target_npc_lo = context_npc_r[fast_ctxtsw_target_physical_thread_id_li];
      fast_ctxtsw_target_priv_mode_lo = context_priv_mode_r[fast_ctxtsw_target_physical_thread_id_li];
      fast_ctxtsw_target_translation_en_lo = context_translation_en_r[fast_ctxtsw_target_physical_thread_id_li];
      fast_ctxtsw_target_asid_lo = context_asid_r[fast_ctxtsw_target_physical_thread_id_li];
    end else begin
      fast_ctxtsw_target_npc_lo = '0;
      fast_ctxtsw_target_priv_mode_lo = 2'b11;
      fast_ctxtsw_target_translation_en_lo = 1'b0;
      fast_ctxtsw_target_asid_lo = '0;
    end
  end

  bp_be_director
   #(.bp_params_p(bp_params_p))
   director
    (.clk_i(clk_i)
     ,.reset_i(reset_i)
     ,.cfg_bus_i(cfg_bus_i)
     ,.context_npc_i(context_npc_lo)
     ,.current_physical_thread_id_i(current_physical_thread_id_lo)
     ,.context_asid_i(context_asid_lo)
     ,.context_priv_i(context_priv_mode_lo)
     ,.context_translation_en_i(context_translation_en_lo)
     ,.dispatch_ctxtsw_v_i(dispatch_pkt.ctxtsw_v)
     ,.dispatch_ctxtsw_target_npc_i(ctxtsw_target_npc_lo)
     ,.dispatch_ctxtsw_target_physical_thread_id_i(ctxtsw_target_physical_thread_id_li)
     ,.dispatch_ctxtsw_target_asid_i(ctxtsw_target_asid_lo)
     ,.dispatch_ctxtsw_target_priv_i(ctxtsw_target_priv_mode_lo)
     ,.dispatch_ctxtsw_target_translation_en_i(ctxtsw_target_translation_en_lo)
     ,.pending_ctxtsw_v_i(pending_ctxtsw_v_r)
     ,.pending_ctxtsw_sent_i(pending_ctxtsw_sent_r | context_cache_miss_pending_r)
     ,.ctxtsw_launch_pending_i(ctxtsw_launch_pending_r)
     ,.ctxtsw_target_npc_i(committed_ctxtsw_target_npc_li)
     ,.ctxtsw_target_physical_thread_id_i(committed_ctxtsw_target_physical_thread_id_li)
     ,.ctxtsw_target_asid_i(committed_ctxtsw_target_asid_li)
     ,.ctxtsw_target_priv_i(committed_ctxtsw_target_priv_li)
     ,.ctxtsw_target_translation_en_i(committed_ctxtsw_target_translation_en_li)
     ,.fe_ctxtsw_ready_i(fe_ctxtsw_ready_i)
     ,.ctxtsw_launch_o(ctxtsw_launch_lo)

     ,.issue_pkt_i(issue_pkt)
     ,.expected_npc_o(expected_npc_lo)

     ,.fe_cmd_o(fe_cmd_o)
     ,.fe_cmd_v_o(fe_cmd_v_o)
     ,.fe_cmd_yumi_i(fe_cmd_yumi_i)

     ,.resume_o(resume_lo)
     ,.poison_isd_o(poison_isd_lo)
     ,.clear_iss_o(clear_iss_lo)
     ,.suppress_iss_o(suppress_iss_lo)
     ,.irq_waiting_i(irq_waiting_lo)
     ,.mem_busy_i(mem_busy_lo)
     ,.cmd_full_n_o(cmd_full_n_lo)
     ,.cmd_full_r_o(cmd_full_r_lo)

     ,.br_pkt_i(br_pkt)
     ,.commit_pkt_i(commit_pkt)
     );

  bp_be_detector
   #(.bp_params_p(bp_params_p))
   detector
    (.clk_i(clk_i)
     ,.reset_i(reset_i)

     ,.issue_pkt_i(issue_pkt)
     ,.cmd_full_i(cmd_full_r_lo)
     ,.credits_full_i(cache_req_credits_full_i)
     ,.credits_empty_i(cache_req_credits_empty_i)
     ,.mem_busy_i(mem_busy_lo)
     ,.mem_ordered_i(mem_ordered_lo)
     ,.register_seed_ready_i(register_seed_ready_lo)
     ,.fdiv_busy_i(fdiv_busy_lo)
     ,.idiv_busy_i(idiv_busy_lo)
     ,.current_physical_thread_id_i(scheduler_current_physical_thread_id_li)
     ,.retire_thread_id_i(retire_thread_id_lo)
     ,.ispec_v_o(ispec_v)
     ,.hazard_v_o(hazard_v)
     ,.ordered_v_o(ordered_v)
     ,.dispatch_pkt_i(dispatch_pkt)
     ,.commit_pkt_i(commit_pkt)
     ,.late_wb_pkt_i(late_wb_pkt)
     ,.late_wb_yumi_i(late_wb_yumi_li)
     );

  bp_be_scheduler
   #(.bp_params_p(bp_params_p))
   scheduler
    (.clk_i(clk_i)
     ,.reset_i(reset_i)

     ,.poison_isd_i(poison_isd_lo)
     ,.resume_i(resume_lo)
     ,.decode_info_i(decode_info_lo)
     ,.trans_info_i(trans_info_lo)
     ,.issue_pkt_o(issue_pkt)
     ,.suppress_iss_i(suppress_iss_lo | context_cache_active_li)
     ,.clear_iss_i(clear_iss_lo)
     ,.expected_npc_i(expected_npc_lo)
     ,.hazard_v_i(hazard_v)
     ,.ispec_v_i(ispec_v)
     ,.irq_pending_i(irq_pending_lo)
     ,.ordered_v_i(ordered_v)
     ,.pending_ctxtsw_sent_i(pending_ctxtsw_sent_r | context_cache_active_li)
     ,.context_cache_active_i(context_cache_active_li)

     ,.fe_queue_i(fe_queue_i)
     ,.fe_queue_v_i(fe_queue_v_i)
     ,.fe_queue_ready_and_o(fe_queue_ready_and_o)

     ,.dispatch_pkt_o(dispatch_pkt)
     ,.commit_pkt_i(commit_pkt)
     ,.iwb_pkt_i(iwb_pkt)
     ,.fwb_pkt_i(fwb_pkt)

     ,.late_wb_pkt_i(late_wb_pkt)
     ,.late_wb_v_i(late_wb_v_lo)
     ,.late_wb_force_i(late_wb_force_lo)
     ,.late_wb_yumi_o(late_wb_yumi_li)

     ,.current_physical_thread_id_i(scheduler_current_physical_thread_id_li)
     ,.current_virtual_context_id_i(current_virtual_context_id_r)
     ,.legacy_context_user_enable_i(~rpc_descriptor_valid_lo)
     ,.retire_thread_id_i(retire_thread_id_lo)
     ,.rpc_call_ready_i(rpc_call_ready_li)
     ,.rpc_call_ready_debug_i(rpc_call_ready_debug_li)
     ,.rpc_return_ready_i(rpc_return_ready_li)
     ,.rpc_token_i(rpc_descriptor_token_lo)
     ,.rpc_caller_context_i(rpc_caller_context_li)
     ,.rpc_server_context_i(rpc_server_context_li)
     ,.rpc_request_words_i(rpc_request_words_li)
     ,.rpc_install_v_i(rpc_regfile_install_v_li)
     ,.rpc_install_thread_id_i(rpc_regfile_install_thread_id_li)
     ,.rpc_install_line_index_i(rpc_regfile_install_line_index_li)
     ,.rpc_install_w_mask_i(rpc_regfile_install_w_mask_li)
     ,.rpc_install_w_data_i(rpc_regfile_install_w_data_li)
     ,.rpc_args_o(fast_rpc_args_lo)

     ,.rpush_w_v_i(scheduler_rpush_v_li)
     ,.rpush_fp_w_v_i(scheduler_rpush_fp_v_li)
     ,.rpush_tid_i(ctx_rpush_physical_thread_id_li)
     ,.rpush_reg_i(ctx_rpush_reg_lo)
     ,.rpush_data_i(ctx_rpush_data_lo)
     ,.context_cache_scan_r_v_i(context_cache_scan_r_v_li)
     ,.context_cache_scan_w_v_i(context_cache_scan_w_v_li)
     ,.context_cache_scan_physical_thread_id_i(context_cache_scan_physical_thread_id_li)
     ,.context_cache_scan_r_addr_i(context_cache_scan_r_addr_li)
     ,.context_cache_scan_w_addr_i(context_cache_scan_w_addr_li)
     ,.context_cache_scan_w_data_i(context_cache_scan_w_data_li)
     ,.context_cache_scan_r_data_o(context_cache_scan_r_data_lo)
     ,.context_cache_bulk_swap_v_i(context_cache_bulk_swap_v_li)
     ,.context_cache_bulk_swap_physical_thread_id_i(context_cache_victim_physical_thread_id_r)
     ,.context_cache_bulk_swap_w_mask_i(context_cache_bulk_swap_w_mask_li)
     ,.context_cache_bulk_swap_w_data_i(context_cache_bulk_swap_w_data_li)
     ,.context_cache_bulk_swap_r_data_o(context_cache_bulk_swap_r_data_lo)
     ,.context_cache_line_w_v_i(context_cache_line_w_v_li)
     ,.context_cache_line_physical_thread_id_i(context_cache_victim_physical_thread_id_r)
     ,.context_cache_line_index_i(context_cache_line_index_li)
     ,.context_cache_line_data_i(context_cache_line_data_li)
     ,.context_cache_fp_scan_r_v_i(context_cache_fp_scan_r_v_li)
     ,.context_cache_fp_scan_w_v_i(context_cache_fp_scan_w_v_li)
     ,.context_cache_fp_scan_physical_thread_id_i(context_cache_fp_scan_physical_thread_id_li)
     ,.context_cache_fp_scan_r_addr_i(context_cache_fp_scan_r_addr_li)
     ,.context_cache_fp_scan_w_addr_i(context_cache_fp_scan_w_addr_li)
     ,.context_cache_fp_scan_w_data_i(context_cache_fp_scan_w_data_li)
     ,.context_cache_fp_scan_r_data_o(context_cache_fp_scan_r_data_lo)
     ,.context_cache_drain_ready_o(context_cache_scheduler_drain_ready_lo)
     );

  bp_be_calculator_top
   #(.bp_params_p(bp_params_p))
   calculator
    (.clk_i(clk_i)
     ,.reset_i(reset_i)
     ,.cfg_bus_i(cfg_bus_i)

     ,.decode_info_o(decode_info_lo)
     ,.trans_info_o(trans_info_lo)
     ,.mem_busy_o(mem_busy_lo)
     ,.mem_ordered_o(mem_ordered_lo)
     ,.idiv_busy_o(idiv_busy_lo)
     ,.fdiv_busy_o(fdiv_busy_lo)

     ,.dispatch_pkt_i(dispatch_pkt)
     ,.br_pkt_o(br_pkt)
     ,.commit_pkt_o(commit_pkt)
     ,.iwb_pkt_o(iwb_pkt)
     ,.fwb_pkt_o(fwb_pkt)

     ,.late_wb_pkt_o(late_wb_pkt)
     ,.late_wb_v_o(late_wb_v_lo)
     ,.late_wb_force_o(late_wb_force_lo)
     ,.late_wb_yumi_i(late_wb_yumi_li)

     ,.cache_req_o(cache_req_o)
     ,.cache_req_metadata_o(cache_req_metadata_o)
     ,.cache_req_v_o(cache_req_v_o)
     ,.cache_req_yumi_i(cache_req_yumi_i)
     ,.cache_req_lock_i(cache_req_lock_i)
     ,.cache_req_metadata_v_o(cache_req_metadata_v_o)
     ,.cache_req_id_i(cache_req_id_i)
     ,.cache_req_critical_i(cache_req_critical_i)
     ,.cache_req_last_i(cache_req_last_i)
     ,.cache_req_credits_full_i(cache_req_credits_full_i)
     ,.cache_req_credits_empty_i(cache_req_credits_empty_i)

     ,.tag_mem_pkt_v_i(tag_mem_pkt_v_i)
     ,.tag_mem_pkt_i(tag_mem_pkt_i)
     ,.tag_mem_o(tag_mem_o)
     ,.tag_mem_pkt_yumi_o(tag_mem_pkt_yumi_o)

     ,.data_mem_pkt_v_i(data_mem_pkt_v_i)
     ,.data_mem_pkt_i(data_mem_pkt_i)
     ,.data_mem_o(data_mem_o)
     ,.data_mem_pkt_yumi_o(data_mem_pkt_yumi_o)

     ,.stat_mem_pkt_v_i(stat_mem_pkt_v_i)
     ,.stat_mem_pkt_i(stat_mem_pkt_i)
     ,.stat_mem_o(stat_mem_o)
     ,.stat_mem_pkt_yumi_o(stat_mem_pkt_yumi_o)

     ,.debug_irq_i(debug_irq_i)
     ,.timer_irq_i(timer_irq_i)
     ,.software_irq_i(software_irq_i)
     ,.m_external_irq_i(m_external_irq_i)
     ,.s_external_irq_i(s_external_irq_i)
     ,.irq_pending_o(irq_pending_lo)
     ,.irq_waiting_o(irq_waiting_lo)
     ,.cmd_full_n_i(cmd_full_n_lo)
     // Context switching
     ,.current_physical_thread_id_i(current_physical_thread_id_lo)
     ,.current_virtual_context_id_i(current_virtual_context_id_r)
     ,.legacy_context_user_enable_i(~rpc_descriptor_valid_lo)
     ,.retire_thread_id_i(retire_thread_id_lo)
     ,.csr_context_restore_v_i(csr_context_restore_v_li)
     ,.csr_context_apc_write_v_i(csr_context_apc_write_v_li)
     ,.csr_context_restore_reset_i(csr_context_restore_reset_li)
     ,.csr_context_restore_physical_thread_id_i(csr_context_restore_physical_thread_id_li)
     ,.csr_context_restore_data_i(csr_context_restore_data_li)
     ,.csr_context_restore_npc_i(csr_context_restore_npc_li)
     ,.rpc_context_prepare_v_i(rpc_prepare_csr_v_li)
     ,.rpc_context_prepare_physical_thread_id_i(rpc_prepare_target_physical_thread_id_li)
     ,.rpc_context_prepare_satp_i(rpc_prepare_server_satp_lo)
     ,.rpc_context_prepare_entry_i(rpc_prepare_server_entry_lo[0 +: vaddr_width_p])
     ,.csr_context_save_physical_thread_id_i(csr_context_save_physical_thread_id_li)
     ,.csr_context_save_data_o(csr_context_save_data_lo)
     ,.ctx_npc_write_v_o(ctx_npc_write_v_lo)
     ,.ctx_npc_write_rebind_o(ctx_npc_write_rebind_lo)
     ,.ctx_npc_write_rpc_entry_o(ctx_npc_write_rpc_entry_lo)
     ,.ctx_npc_write_virtual_context_id_o(ctx_npc_write_virtual_context_id_lo)
     ,.ctx_npc_write_npc_o(ctx_npc_write_npc_lo)
     ,.ctx_rpush_v_o(ctx_rpush_v_lo)
     ,.ctx_rpush_fp_v_o(ctx_rpush_fp_v_lo)
     ,.ctx_rpush_virtual_context_id_o(ctx_rpush_virtual_context_id_lo)
     ,.ctx_rpush_reg_o(ctx_rpush_reg_lo)
     ,.ctx_rpush_data_o(ctx_rpush_data_lo)
     ,.context_cache_dcache_v_i(context_cache_dcache_v_li)
     ,.context_cache_dcache_w_i(context_cache_dcache_w_li)
     ,.context_cache_dcache_id_i(context_cache_dcache_id_li)
     ,.context_cache_dcache_paddr_i(context_cache_dcache_paddr_li)
     ,.context_cache_dcache_data_i(context_cache_dcache_data_li)
     ,.context_cache_dcache_yumi_o(context_cache_dcache_yumi_lo)
     ,.context_cache_dcache_ready_o(context_cache_dcache_ready_lo)
     ,.context_cache_dcache_resp_v_o(context_cache_dcache_resp_v_lo)
     ,.context_cache_dcache_resp_id_o(context_cache_dcache_resp_id_lo)
     ,.context_cache_dcache_resp_data_o(context_cache_dcache_resp_data_lo)
     ,.miss_trace_status_i(miss_trace_status_i)
     ,.miss_trace_data_i(miss_trace_data_i)
     ,.miss_trace_ctrl_v_o(miss_trace_ctrl_v_o)
     ,.miss_trace_arm_o(miss_trace_arm_o)
     ,.miss_trace_clear_o(miss_trace_clear_o)
     ,.miss_trace_read_v_o(miss_trace_read_v_o)
     ,.miss_trace_read_source_o(miss_trace_read_source_o)
     ,.miss_trace_read_index_o(miss_trace_read_index_o)
     ,.icache_replay_ready_i(icache_replay_ready_i)
     ,.icache_replay_v_o(icache_replay_v_o)
     ,.icache_replay_paddr_o(icache_replay_paddr_o)
     ,.icache_prefix_status_i(icache_prefix_status_i)
     ,.icache_prefix_entry_v_o(icache_prefix_entry_v_o)
     ,.icache_prefix_entry_index_o(icache_prefix_entry_index_o)
     ,.icache_prefix_entry_paddr_o(icache_prefix_entry_paddr_o)
     ,.icache_prefix_count_v_o(icache_prefix_count_v_o)
     ,.icache_prefix_count_o(icache_prefix_count_o)
     ,.icache_prefix_trigger_v_o(icache_prefix_trigger_v_o)
     ,.icache_prefix_clear_v_o(icache_prefix_clear_v_o)
     ,.rpc_active_i(rpc_active_r)
     ,.rpc_fault_recovery_i(rpc_fault_recovery_enable_li)
     ,.rpc_prepare_ready_i(rpc_prepare_ready_li)
     ,.rpc_prepare_v_o(rpc_prepare_v_lo)
     ,.rpc_prepare_component_o(rpc_prepare_component_lo)
     ,.rpc_prepare_server_context_o(rpc_prepare_server_context_lo)
     ,.rpc_prepare_server_satp_o(rpc_prepare_server_satp_lo)
     ,.rpc_prepare_server_entry_o(rpc_prepare_server_entry_lo)
     ,.rpc_descriptor_valid_o(rpc_descriptor_valid_lo)
     ,.rpc_descriptor_token_o(rpc_descriptor_token_lo)
     ,.rpc_descriptor_caller_satp_o(rpc_descriptor_caller_satp_lo)
     ,.rpc_descriptor_server_satp_o(rpc_descriptor_server_satp_lo)
     ,.rpc_descriptor_server_entry_o(rpc_descriptor_server_entry_lo)
     ,.rpc_descriptor_server_sp_o(rpc_descriptor_server_sp_lo)
     ,.rpc_descriptor_server_gp_o(rpc_descriptor_server_gp_lo)
     ,.rpc_descriptor_server_tp_o(rpc_descriptor_server_tp_lo)
     ,.rpc_descriptor_caller_badge_o(rpc_descriptor_caller_badge_lo)
     ,.rpc_descriptor_config_o(rpc_descriptor_config_lo)
     ,.fast_ctxtsw_v_o(fast_ctxtsw_v_lo)
     ,.fast_ctxtsw_old_physical_thread_id_o(fast_ctxtsw_old_physical_thread_id_lo)
     ,.fast_ctxtsw_virtual_context_id_o(fast_ctxtsw_virtual_context_id_lo)
     ,.fast_ctxtsw_resume_npc_o(fast_ctxtsw_resume_npc_lo)
     ,.fast_rpc_call_v_o(fast_rpc_call_v_lo)
     ,.fast_rpc_return_v_o(fast_rpc_return_v_lo)
     ,.context_cache_drain_ready_o(context_cache_calculator_drain_ready_lo)
     ,.register_seed_ready_o(register_seed_ready_lo)
     );

endmodule
