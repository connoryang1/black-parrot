module bp_icache_replay_ctrl
 #(parameter paddr_width_p = 40
   , parameter els_p = 256
   , localparam index_width_lp = $clog2(els_p)
   , localparam count_width_lp = $clog2(els_p+1)
   )
  (input                                clk_i
   , input                              reset_i

   // The original one-line M-mode test ingress remains available and has
   // priority over background prefix traffic.
   , input                              direct_v_i
   , input [paddr_width_p-1:0]          direct_paddr_i
   , output logic                       direct_ready_o

   // M-mode configuration plane.
   , input                              entry_write_v_i
   , input [index_width_lp-1:0]         entry_write_index_i
   , input [paddr_width_p-1:0]          entry_write_paddr_i
   , input                              count_write_v_i
   , input [count_width_lp-1:0]         count_i
   , input                              clear_counters_i

   // S/M-mode launch plane.
   , input                              trigger_v_i
   , input                              trigger_range_v_i
   , input [index_width_lp-1:0]         trigger_start_i
   , input [count_width_lp-1:0]         trigger_count_i
   // Per-thread user-code ranges (BP_REPLAY_HWREC_UCODE) live above the
   // kernel table: an absolute range is checked against the table size, not
   // the published kernel count. A preempting trigger restarts a running
   // replay at its own range instead of being dropped (a kernel-code trigger
   // must not wait behind a user-code replay).
   , input                              trigger_abs_i
   , input                              trigger_preempt_i

   // Completed advisory-buffer residency query. A prefix entry spends one
   // cycle here before it may enter the UCE, so already-complete lines do not
   // get withdrawn and refetched on every context-switch trigger.
   , output logic                       resident_query_v_o
   , output logic [paddr_width_p-1:0]   resident_query_paddr_o
   , input                              resident_i

   // Detached UCE replay lane.
   , output logic                       replay_v_o
   , output logic [paddr_width_p-1:0]   replay_paddr_o
   , input                              replay_ready_i

   , output logic [63:0]                status_o
   );

  logic [paddr_width_p-1:0] prefix_mem [0:els_p-1];
  logic [count_width_lp-1:0] count_r, fetch_index_r, fetch_end_r, fetch_start_r;
  logic [index_width_lp-1:0] read_index_r;
  logic [paddr_width_p-1:0] entry_paddr_r;
  logic busy_r, read_pending_r, entry_valid_r, resident_query_pending_r;
  // 256 entries: 9-bit count and index fields; 512: 10-bit, and the
  // accepted-entry counter gives up the two extra status bits.
  localparam int acc_w_lp = 16 - 2*(count_width_lp - 9);
  logic [acc_w_lp-1:0] accepted_count_r;
  logic [7:0] trigger_count_r, dropped_trigger_count_r;
  logic [8:0] resident_drop_count_r;

  wire [count_width_lp:0] trigger_end =
    {{(count_width_lp+1-index_width_lp){1'b0}}, trigger_start_i}
    + {1'b0, trigger_count_i};
  wire trigger_range_valid = (trigger_count_i != '0)
    & (trigger_abs_i ? (trigger_end <= (count_width_lp+1)'(els_p))
                     : (trigger_end <= {1'b0, count_r}));

  wire prefix_accept = entry_valid_r & ~resident_query_pending_r
    & replay_ready_i & ~direct_v_i;
  wire start_read = busy_r & ~entry_valid_r & ~read_pending_r
                    & (fetch_index_r < fetch_end_r);

  assign direct_ready_o = replay_ready_i;
  assign resident_query_v_o = entry_valid_r & resident_query_pending_r;
  assign resident_query_paddr_o = entry_paddr_r;
  assign replay_v_o = direct_v_i
    | (entry_valid_r & ~resident_query_pending_r);
  assign replay_paddr_o = direct_v_i ? direct_paddr_i : entry_paddr_r;

  // bits  0     detached lane ready
  //       1     prefix replay active
  //       2     one table entry waiting for query/admission
  //       3     synchronous table read pending
  //      12:4   configured entry count   (512 entries: 13:4, then all
  //      21:13  next table index          fields below up to bit 37 shift
  //      37:22  accepted prefix entries   by 1-2 bits; accepted is 14 bits)
  //      45:38  accepted triggers
  //      53:46  triggers dropped while busy/unconfigured
  //      54     completed-buffer query pending
  //      63:55  prefix entries dropped as already resident
  assign status_o = {resident_drop_count_r, resident_query_pending_r
                     ,dropped_trigger_count_r, trigger_count_r
                     ,accepted_count_r, fetch_index_r, count_r
                     ,read_pending_r, entry_valid_r, busy_r, replay_ready_i};

  always_ff @(posedge clk_i) begin
    // Entries past the range being replayed may be written while it runs
    // (hardware append learning records residual misses during a replay).
    if (entry_write_v_i & (~busy_r | ({1'b0, entry_write_index_i} >= fetch_end_r)
                           | ({1'b0, entry_write_index_i} < fetch_start_r)))
      prefix_mem[entry_write_index_i] <= entry_write_paddr_i;

    if (reset_i) begin
      count_r <= '0;
      fetch_index_r <= '0;
      fetch_end_r <= '0;
      fetch_start_r <= '0;
      read_index_r <= '0;
      entry_paddr_r <= '0;
      busy_r <= 1'b0;
      read_pending_r <= 1'b0;
      entry_valid_r <= 1'b0;
      resident_query_pending_r <= 1'b0;
      accepted_count_r <= '0;
      trigger_count_r <= '0;
      dropped_trigger_count_r <= '0;
      resident_drop_count_r <= '0;
    end else begin
      // fetch_end_r is latched at the trigger, so a count write (an append
      // publishing a longer table) is safe during a replay.
      if (count_write_v_i)
        count_r <= count_i;

      if (clear_counters_i) begin
        accepted_count_r <= '0;
        trigger_count_r <= '0;
        dropped_trigger_count_r <= '0;
        resident_drop_count_r <= '0;
      end

      if (start_read) begin
        read_index_r <= fetch_index_r[index_width_lp-1:0];
        fetch_index_r <= fetch_index_r + 1'b1;
        read_pending_r <= 1'b1;
      end

      if (read_pending_r) begin
        entry_paddr_r <= prefix_mem[read_index_r];
        entry_valid_r <= 1'b1;
        resident_query_pending_r <= 1'b1;
        read_pending_r <= 1'b0;
      end

      if (entry_valid_r & resident_query_pending_r) begin
        resident_query_pending_r <= 1'b0;
        if (resident_i) begin
          entry_valid_r <= 1'b0;
          if (~clear_counters_i & ~&resident_drop_count_r)
            resident_drop_count_r <= resident_drop_count_r + 1'b1;
          if ((fetch_index_r >= fetch_end_r) & ~read_pending_r)
            busy_r <= 1'b0;
        end
      end

      if (prefix_accept) begin
        entry_valid_r <= 1'b0;
        if (~clear_counters_i & ~&accepted_count_r)
          accepted_count_r <= accepted_count_r + 1'b1;
        if ((fetch_index_r >= fetch_end_r) & ~read_pending_r)
          busy_r <= 1'b0;
      end

      // Last, so a (preempting) trigger overrides this cycle's read/accept updates.
      if (trigger_v_i) begin
        if ((~busy_r | trigger_preempt_i) & (trigger_abs_i | (count_r != '0))
            & (~trigger_range_v_i | trigger_range_valid)) begin
          busy_r <= 1'b1;
          fetch_index_r <= trigger_range_v_i
            ? {1'b0, trigger_start_i} : '0;
          fetch_start_r <= trigger_range_v_i
            ? {1'b0, trigger_start_i} : '0;
          fetch_end_r <= trigger_range_v_i
            ? trigger_end[count_width_lp-1:0] : count_r;
          read_pending_r <= 1'b0;
          entry_valid_r <= 1'b0;
          resident_query_pending_r <= 1'b0;
          if (~clear_counters_i & ~&trigger_count_r)
            trigger_count_r <= trigger_count_r + 1'b1;
        end else if (~clear_counters_i & ~&dropped_trigger_count_r)
          dropped_trigger_count_r <= dropped_trigger_count_r + 1'b1;
      end
    end
  end

  initial begin
    // 1024 entries are for BP_REPLAY_HWREC_UCODE: the kernel table is the low
    // 512 (reachable by the M-mode CSR fields), the user-code ranges the rest.
    assert (els_p == 256 || els_p == 512 || els_p == 1024)
      else $error("shared I-cache replay CSR encoding supports 256, 512 or 1024 entries");
    assert (paddr_width_p <= 64 - index_width_lp)
      else $error("shared I-cache replay entry does not fit one CSR payload");
  end

endmodule
