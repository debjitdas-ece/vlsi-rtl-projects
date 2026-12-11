`include "rv32i_defs.vh"
// 5-stage RV32I pipeline: IF - ID - EX - MEM - WB.
//
//  * Forwarding from EX/MEM and MEM/WB into EX; the register file is write-through (WB -> ID).
//  * Load-use hazard: 1-cycle stall (bubble into EX, IF/ID and PC held).
//  * Branches are predicted in IF (pre-decode of the fetched word) and resolved in EX.
//    A misprediction flushes IF/ID and ID/EX: 2-cycle penalty.
//  * JAL is redirected in IF (no penalty). JALR is resolved in EX (2-cycle penalty).
//  * Instruction and data memories are asynchronous-read, so MEM data is available in-cycle.
module rv32i_core_pipe #(
    parameter PRED     = 0,            // 0 static not-taken, 1 2-bit BHT, 2 gshare
    parameter IDX      = 6,            // predictor index bits
    parameter HIST     = IDX,          // global-history bits (gshare)
    parameter SPEC     = 0,            // 1: speculative global history with repair
    parameter HSHIFT   = 0,            // history shift before the xor with the PC bits
    parameter RESET_PC = 32'h0
)(
    input         clk,
    input         rst_n,
    output [31:0] imem_addr,
    input  [31:0] imem_rdata,
    output [31:0] dmem_addr,
    output [3:0]  dmem_we,
    output [31:0] dmem_wdata,
    input  [31:0] dmem_rdata,
    output        retire_valid,
    output [31:0] retire_pc,
    output [31:0] retire_instr,
    output [4:0]  retire_rd,
    output [31:0] retire_data,
    output        perf_branch,
    output        perf_mispredict,
    output        perf_stall,
    output        perf_flush
);
    localparam [31:0] NOP = 32'h0000_0013;

    // =====================================================================
    // Pipeline registers
    // =====================================================================
    reg [31:0] pc;

    reg        ifid_valid;
    reg [31:0] ifid_pc, ifid_instr;
    reg        ifid_pred_taken;
    reg [IDX-1:0] ifid_pred_idx;
    reg [HIST-1:0] ifid_hist;

    reg        idex_valid;
    reg [31:0] idex_pc, idex_instr, idex_rs1v, idex_rs2v, idex_imm;
    reg [4:0]  idex_rs1, idex_rs2, idex_rd;
    reg [2:0]  idex_funct3;
    reg [3:0]  idex_alu_ctrl;
    reg [1:0]  idex_a_sel;
    reg        idex_b_imm, idex_reg_write, idex_mem_read, idex_mem_write;
    reg        idex_is_branch, idex_is_jal, idex_is_jalr;
    reg        idex_uses_rs1, idex_uses_rs2;
    reg        idex_pred_taken;
    reg [IDX-1:0] idex_pred_idx;
    reg [HIST-1:0] idex_hist;

    reg        exmem_valid;
    reg [31:0] exmem_pc, exmem_instr, exmem_result, exmem_rs2v;
    reg [4:0]  exmem_rd;
    reg [2:0]  exmem_funct3;
    reg        exmem_reg_write, exmem_mem_read, exmem_mem_write;

    reg        memwb_valid;
    reg [31:0] memwb_pc, memwb_instr, memwb_data;
    reg [4:0]  memwb_rd;
    reg        memwb_reg_write;

    // =====================================================================
    // IF
    // =====================================================================
    assign imem_addr = pc;
    wire [31:0] if_instr = imem_rdata;
    wire if_is_br  = (if_instr[6:0] == 7'b1100011);
    wire if_is_jal = (if_instr[6:0] == 7'b1101111);
    wire [31:0] if_imm_b = {{19{if_instr[31]}}, if_instr[31], if_instr[7], if_instr[30:25], if_instr[11:8], 1'b0};
    wire [31:0] if_imm_j = {{11{if_instr[31]}}, if_instr[31], if_instr[19:12], if_instr[20], if_instr[30:21], 1'b0};

    wire             bp_taken;
    wire [IDX-1:0]   bp_idx;
    wire             upd_en;
    wire [IDX-1:0]   upd_idx;
    wire             upd_taken;
    wire [HIST-1:0]  bp_hist;
    wire             repair_en;
    wire [HIST-1:0]  repair_hist;
    wire             spec_en;
    bpred #(.PRED(PRED), .IDX(IDX), .HIST(HIST), .SPEC(SPEC), .HSHIFT(HSHIFT)) u_bp (
        .clk(clk), .rst_n(rst_n), .pc(pc), .pred_taken(bp_taken), .pred_idx(bp_idx), .hist(bp_hist),
        .spec_en(spec_en), .spec_taken(if_is_br & bp_taken), .repair_en(repair_en), .repair_hist(repair_hist),
        .upd_en(upd_en), .upd_idx(upd_idx), .upd_taken(upd_taken));
    wire if_pred_taken = if_is_br & bp_taken;

    wire stall, ex_redirect;
    wire [31:0] ex_target;
    reg  [31:0] pc_next;
    always @* begin
        if (ex_redirect)        pc_next = ex_target;
        else if (stall)         pc_next = pc;
        else if (if_is_jal)     pc_next = pc + if_imm_j;
        else if (if_pred_taken) pc_next = pc + if_imm_b;
        else                    pc_next = pc + 32'd4;
    end

    // =====================================================================
    // ID
    // =====================================================================
    wire [4:0]  dec_rs1, dec_rs2, dec_rd;
    wire [31:0] dec_imm;
    wire [2:0]  dec_funct3;
    wire [3:0]  dec_alu_ctrl;
    wire [1:0]  dec_a_sel;
    wire dec_b_imm, dec_reg_write, dec_mem_read, dec_mem_write;
    wire dec_is_branch, dec_is_jal, dec_is_jalr, dec_uses_rs1, dec_uses_rs2;
    rv32i_decode u_dec (.instr(ifid_instr), .rs1(dec_rs1), .rs2(dec_rs2), .rd(dec_rd), .imm(dec_imm),
        .funct3(dec_funct3), .alu_ctrl(dec_alu_ctrl), .a_sel(dec_a_sel), .b_imm(dec_b_imm),
        .reg_write(dec_reg_write), .mem_read(dec_mem_read), .mem_write(dec_mem_write),
        .is_branch(dec_is_branch), .is_jal(dec_is_jal), .is_jalr(dec_is_jalr),
        .uses_rs1(dec_uses_rs1), .uses_rs2(dec_uses_rs2));

    wire        wb_we = memwb_valid & memwb_reg_write;
    wire [31:0] rf_rdata1, rf_rdata2;
    rv32i_regfile u_rf (.clk(clk), .we(wb_we), .waddr(memwb_rd), .wdata(memwb_data),
        .raddr1(dec_rs1), .raddr2(dec_rs2), .rdata1(rf_rdata1), .rdata2(rf_rdata2));

    // load-use hazard: the instruction in ID needs a register that a load in EX is still fetching
    assign stall = ifid_valid & idex_valid & idex_mem_read & (idex_rd != 5'd0) &
                   ((dec_uses_rs1 & (dec_rs1 == idex_rd)) | (dec_uses_rs2 & (dec_rs2 == idex_rd)));

    // =====================================================================
    // EX
    // =====================================================================
    wire fwdA_mem = idex_uses_rs1 & exmem_valid & exmem_reg_write & (exmem_rd != 5'd0) & (exmem_rd == idex_rs1);
    wire fwdA_wb  = idex_uses_rs1 & memwb_valid & memwb_reg_write & (memwb_rd != 5'd0) & (memwb_rd == idex_rs1);
    wire fwdB_mem = idex_uses_rs2 & exmem_valid & exmem_reg_write & (exmem_rd != 5'd0) & (exmem_rd == idex_rs2);
    wire fwdB_wb  = idex_uses_rs2 & memwb_valid & memwb_reg_write & (memwb_rd != 5'd0) & (memwb_rd == idex_rs2);
    wire [31:0] fwd_a = fwdA_mem ? exmem_result : fwdA_wb ? memwb_data : idex_rs1v;
    wire [31:0] fwd_b = fwdB_mem ? exmem_result : fwdB_wb ? memwb_data : idex_rs2v;

    wire [31:0] opa = (idex_a_sel == `A_PC) ? idex_pc : (idex_a_sel == `A_ZERO) ? 32'b0 : fwd_a;
    wire [31:0] opb = idex_b_imm ? idex_imm : fwd_b;
    wire [31:0] alu_y;
    rv32i_alu u_alu (.a(opa), .b(opb), .ctrl(idex_alu_ctrl), .y(alu_y));

    wire br_taken;
    rv32i_branch_cmp u_cmp (.a(fwd_a), .b(fwd_b), .funct3(idex_funct3), .taken(br_taken));

    wire [31:0] link        = idex_pc + 32'd4;
    wire [31:0] ex_result   = (idex_is_jal | idex_is_jalr) ? link : alu_y;
    wire [31:0] jalr_target = (fwd_a + idex_imm) & 32'hFFFF_FFFE;
    wire [31:0] br_target   = idex_pc + idex_imm;

    wire actual_taken = idex_is_branch & br_taken;
    wire mispredict   = idex_valid & idex_is_branch & (actual_taken != idex_pred_taken);
    assign ex_redirect = idex_valid & (idex_is_jalr | mispredict);
    assign ex_target   = idex_is_jalr ? jalr_target : (actual_taken ? br_target : link);

    assign upd_en    = idex_valid & idex_is_branch;
    assign upd_idx   = idex_pred_idx;
    assign upd_taken = actual_taken;

    // speculative history: advance on every branch that really enters IF/ID, restore on a redirect
    assign spec_en   = if_is_br & ~stall & ~ex_redirect;
    assign repair_en = ex_redirect;
    /* verilator lint_off UNUSEDSIGNAL */
    wire [HIST:0] hist_shifted = {idex_hist, actual_taken};
    /* verilator lint_on UNUSEDSIGNAL */
    assign repair_hist = idex_is_branch ? hist_shifted[HIST-1:0] : idex_hist;

    // =====================================================================
    // MEM
    // =====================================================================
    wire [31:0] st_data; wire [3:0] st_be;
    rv32i_store_fmt u_st (.addr(exmem_result[1:0]), .size(exmem_funct3[1:0]), .data(exmem_rs2v),
                          .wdata(st_data), .be(st_be));
    assign dmem_addr  = exmem_result;
    assign dmem_wdata = st_data;
    assign dmem_we    = (exmem_valid & exmem_mem_write) ? st_be : 4'b0000;
    wire [31:0] ld_data;
    rv32i_load_ext u_ld (.addr(exmem_result[1:0]), .funct3(exmem_funct3), .word(dmem_rdata), .y(ld_data));
    wire [31:0] mem_data = exmem_mem_read ? ld_data : exmem_result;

    // =====================================================================
    // WB / retire
    // =====================================================================
    assign retire_valid = memwb_valid;
    assign retire_pc    = memwb_pc;
    assign retire_instr = memwb_instr;
    assign retire_rd    = (memwb_reg_write && memwb_rd != 5'd0) ? memwb_rd : 5'd0;
    assign retire_data  = (memwb_reg_write && memwb_rd != 5'd0) ? memwb_data : 32'b0;

    assign perf_branch     = idex_valid & idex_is_branch;
    assign perf_mispredict = mispredict;
    assign perf_stall      = stall;
    assign perf_flush      = ex_redirect;

    // =====================================================================
    // Sequential
    // =====================================================================
    always @(posedge clk) begin
        if (!rst_n) begin
            pc <= RESET_PC;
            ifid_valid <= 1'b0; ifid_pc <= 32'b0; ifid_instr <= NOP; ifid_pred_taken <= 1'b0; ifid_pred_idx <= {IDX{1'b0}}; ifid_hist <= {HIST{1'b0}};
            idex_valid <= 1'b0; idex_pc <= 32'b0; idex_instr <= NOP; idex_rs1v <= 32'b0; idex_rs2v <= 32'b0;
            idex_imm <= 32'b0; idex_rs1 <= 5'b0; idex_rs2 <= 5'b0; idex_rd <= 5'b0; idex_funct3 <= 3'b0;
            idex_alu_ctrl <= 4'b0; idex_a_sel <= 2'b0; idex_b_imm <= 1'b0; idex_reg_write <= 1'b0;
            idex_mem_read <= 1'b0; idex_mem_write <= 1'b0; idex_is_branch <= 1'b0; idex_is_jal <= 1'b0;
            idex_is_jalr <= 1'b0; idex_pred_taken <= 1'b0; idex_pred_idx <= {IDX{1'b0}}; idex_hist <= {HIST{1'b0}};
            idex_uses_rs1 <= 1'b0; idex_uses_rs2 <= 1'b0;
            exmem_valid <= 1'b0; exmem_pc <= 32'b0; exmem_instr <= NOP; exmem_result <= 32'b0; exmem_rs2v <= 32'b0;
            exmem_rd <= 5'b0; exmem_funct3 <= 3'b0; exmem_reg_write <= 1'b0; exmem_mem_read <= 1'b0; exmem_mem_write <= 1'b0;
            memwb_valid <= 1'b0; memwb_pc <= 32'b0; memwb_instr <= NOP; memwb_data <= 32'b0; memwb_rd <= 5'b0; memwb_reg_write <= 1'b0;
        end else begin
            pc <= pc_next;

            // ---- IF/ID ----
            if (ex_redirect) begin
                ifid_valid <= 1'b0; ifid_instr <= NOP; ifid_pred_taken <= 1'b0;
            end else if (!stall) begin
                ifid_valid <= 1'b1; ifid_pc <= pc; ifid_instr <= if_instr;
                ifid_pred_taken <= if_pred_taken; ifid_pred_idx <= bp_idx; ifid_hist <= bp_hist;
            end

            // ---- ID/EX ----
            if (ex_redirect | stall) begin
                idex_valid <= 1'b0; idex_instr <= NOP;
                idex_reg_write <= 1'b0; idex_mem_read <= 1'b0; idex_mem_write <= 1'b0;
                idex_is_branch <= 1'b0; idex_is_jal <= 1'b0; idex_is_jalr <= 1'b0; idex_pred_taken <= 1'b0;
                idex_uses_rs1 <= 1'b0; idex_uses_rs2 <= 1'b0;
            end else begin
                idex_valid <= ifid_valid; idex_pc <= ifid_pc; idex_instr <= ifid_instr;
                idex_rs1v <= rf_rdata1; idex_rs2v <= rf_rdata2; idex_imm <= dec_imm;
                idex_rs1 <= dec_rs1; idex_rs2 <= dec_rs2; idex_rd <= dec_rd; idex_funct3 <= dec_funct3;
                idex_alu_ctrl <= dec_alu_ctrl; idex_a_sel <= dec_a_sel; idex_b_imm <= dec_b_imm;
                idex_reg_write <= dec_reg_write; idex_mem_read <= dec_mem_read; idex_mem_write <= dec_mem_write;
                idex_is_branch <= dec_is_branch; idex_is_jal <= dec_is_jal; idex_is_jalr <= dec_is_jalr;
                idex_pred_taken <= ifid_pred_taken; idex_pred_idx <= ifid_pred_idx; idex_hist <= ifid_hist;
                idex_uses_rs1 <= dec_uses_rs1; idex_uses_rs2 <= dec_uses_rs2;
            end

            // ---- EX/MEM ----
            exmem_valid <= idex_valid; exmem_pc <= idex_pc; exmem_instr <= idex_instr;
            exmem_result <= ex_result; exmem_rs2v <= fwd_b; exmem_rd <= idex_rd; exmem_funct3 <= idex_funct3;
            exmem_reg_write <= idex_reg_write; exmem_mem_read <= idex_mem_read; exmem_mem_write <= idex_mem_write;

            // ---- MEM/WB ----
            memwb_valid <= exmem_valid; memwb_pc <= exmem_pc; memwb_instr <= exmem_instr;
            memwb_data <= mem_data; memwb_rd <= exmem_rd; memwb_reg_write <= exmem_reg_write;
        end
    end
endmodule
