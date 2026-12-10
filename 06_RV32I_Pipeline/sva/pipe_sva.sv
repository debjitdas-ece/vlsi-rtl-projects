// Hazard and control invariants for rv32i_core_pipe, attached with bind (RTL untouched).
module rv32i_pipe_sva (
    input        clk,
    input        rst_n,
    input        stall,
    input        ex_redirect,
    input        ifid_valid,
    input        idex_valid,
    input        idex_uses_rs1,
    input        idex_uses_rs2,
    input [4:0]  idex_rs1,
    input [4:0]  idex_rs2,
    input        exmem_valid,
    input        exmem_reg_write,
    input        exmem_mem_read,
    input [4:0]  exmem_rd,
    input        memwb_valid,
    input        memwb_reg_write,
    input [4:0]  memwb_rd,
    input        mispredict,
    input        fwdA_mem,
    input        fwdB_mem,
    input        fwdA_wb,
    input        fwdB_wb,
    input [31:0] pc,
    input [3:0]  dmem_we,
    input [4:0]  retire_rd,
    input [31:0] retire_data
);
    // No stale register after a load: an instruction never reaches EX needing a register
    // that a load, now in MEM, has not yet fetched. The load-use stall must have prevented it.
    a_no_stale_load_rs1 : assert property (@(posedge clk) disable iff (!rst_n)
        !(idex_valid && idex_uses_rs1 && idex_rs1 != 5'd0 && exmem_valid && exmem_mem_read && exmem_rd == idex_rs1));
    a_no_stale_load_rs2 : assert property (@(posedge clk) disable iff (!rst_n)
        !(idex_valid && idex_uses_rs2 && idex_rs2 != 5'd0 && exmem_valid && exmem_mem_read && exmem_rd == idex_rs2));

    // A stall freezes the PC and puts a bubble into EX.
    a_stall_holds_pc    : assert property (@(posedge clk) disable iff (!rst_n) stall |=> $stable(pc));
    a_stall_bubble      : assert property (@(posedge clk) disable iff (!rst_n) stall |=> !idex_valid);

    // A redirect from EX kills both younger instructions, and never coincides with a stall.
    a_flush_kills_young : assert property (@(posedge clk) disable iff (!rst_n) ex_redirect |=> (!ifid_valid && !idex_valid));
    a_redirect_no_stall : assert property (@(posedge clk) disable iff (!rst_n) !(ex_redirect && stall));

    // Memory is only written by a valid instruction (no wrong-path stores).
    a_store_only_valid  : assert property (@(posedge clk) disable iff (!rst_n) (dmem_we != 4'b0000) |-> exmem_valid);

    // x0 never appears as a written value.
    a_x0_not_written    : assert property (@(posedge clk) disable iff (!rst_n) (retire_rd == 5'd0) |-> (retire_data == 32'b0));

    // A mispredicted branch always redirects the fetch.
    a_mispredict_redirects : assert property (@(posedge clk) disable iff (!rst_n) mispredict |-> ex_redirect);

    // x0 is never a forwarding source.
    a_no_fwd_from_x0_mem : assert property (@(posedge clk) disable iff (!rst_n) (fwdA_mem || fwdB_mem) |-> (exmem_rd != 5'd0));
    a_no_fwd_from_x0_wb  : assert property (@(posedge clk) disable iff (!rst_n) (fwdA_wb  || fwdB_wb)  |-> (memwb_rd  != 5'd0));

    // Forwarding is selected whenever an operand matches an older producer in MEM, or in WB when MEM does not match.
    a_fwdA_mem_selected : assert property (@(posedge clk) disable iff (!rst_n)
        (idex_valid && idex_uses_rs1 && idex_rs1 != 5'd0 && exmem_valid && exmem_reg_write && exmem_rd == idex_rs1) |-> fwdA_mem);
    a_fwdB_mem_selected : assert property (@(posedge clk) disable iff (!rst_n)
        (idex_valid && idex_uses_rs2 && idex_rs2 != 5'd0 && exmem_valid && exmem_reg_write && exmem_rd == idex_rs2) |-> fwdB_mem);
    a_fwdA_wb_selected  : assert property (@(posedge clk) disable iff (!rst_n)
        (idex_valid && idex_uses_rs1 && idex_rs1 != 5'd0 && memwb_valid && memwb_reg_write && memwb_rd == idex_rs1
         && !(exmem_valid && exmem_reg_write && exmem_rd == idex_rs1)) |-> fwdA_wb);
    a_fwdB_wb_selected  : assert property (@(posedge clk) disable iff (!rst_n)
        (idex_valid && idex_uses_rs2 && idex_rs2 != 5'd0 && memwb_valid && memwb_reg_write && memwb_rd == idex_rs2
         && !(exmem_valid && exmem_reg_write && exmem_rd == idex_rs2)) |-> fwdB_wb);

    // Make sure the interesting cases actually happen.
    c_stall      : cover property (@(posedge clk) disable iff (!rst_n) stall);
    c_redirect   : cover property (@(posedge clk) disable iff (!rst_n) ex_redirect);
    c_fwd_mem    : cover property (@(posedge clk) disable iff (!rst_n) fwdA_mem);
    c_fwd_wb     : cover property (@(posedge clk) disable iff (!rst_n) fwdA_wb);
endmodule

// Register file: a write in the same cycle must be visible to the read ports (pipeline variant only).
module rv32i_rf_sva #(parameter BYPASS = 1)(
    input clk, input we, input [4:0] waddr, input [31:0] wdata,
    input [4:0] raddr1, input [4:0] raddr2, input [31:0] rdata1, input [31:0] rdata2
);
    generate if (BYPASS != 0) begin : g_bypass
        a_write_through1 : assert property (@(posedge clk) (we && waddr != 5'd0 && waddr == raddr1) |-> (rdata1 == wdata));
        a_write_through2 : assert property (@(posedge clk) (we && waddr != 5'd0 && waddr == raddr2) |-> (rdata2 == wdata));
    end endgenerate
    a_x0_reads_zero : assert property (@(posedge clk) (raddr1 == 5'd0) |-> (rdata1 == 32'b0));
endmodule

bind rv32i_core_pipe rv32i_pipe_sva u_sva (.*);
bind rv32i_regfile   rv32i_rf_sva #(.BYPASS(BYPASS)) u_rf_sva (.*);
