`include "rv32i_defs.vh"
// Single-cycle RV32I reference core. Same ports as the pipelined core; CPI = 1.
module rv32i_core_1cyc #(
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
    output reg        retire_valid,
    output reg [31:0] retire_pc,
    output reg [31:0] retire_instr,
    output reg [4:0]  retire_rd,
    output reg [31:0] retire_data,
    output        perf_branch,
    output        perf_mispredict,
    output        perf_stall,
    output        perf_flush
);
    reg [31:0] pc;
    assign imem_addr = pc;
    wire [31:0] instr = imem_rdata;

    wire [4:0] rs1, rs2, rd;
    wire [31:0] imm;
    wire [2:0] funct3;
    wire [3:0] alu_ctrl;
    wire [1:0] a_sel;
    wire b_imm, reg_write, mem_read, mem_write, is_branch, is_jal, is_jalr, uses_rs1, uses_rs2;
    rv32i_decode u_dec (.instr(instr), .rs1(rs1), .rs2(rs2), .rd(rd), .imm(imm), .funct3(funct3),
        .alu_ctrl(alu_ctrl), .a_sel(a_sel), .b_imm(b_imm), .reg_write(reg_write), .mem_read(mem_read),
        .mem_write(mem_write), .is_branch(is_branch), .is_jal(is_jal), .is_jalr(is_jalr),
        .uses_rs1(uses_rs1), .uses_rs2(uses_rs2));
    wire _unused_ok = &{1'b0, uses_rs1, uses_rs2};

    wire [31:0] rv1, rv2, wb_data;
    rv32i_regfile #(.BYPASS(0)) u_rf (.clk(clk), .we(reg_write), .waddr(rd), .wdata(wb_data),
                        .raddr1(rs1), .raddr2(rs2), .rdata1(rv1), .rdata2(rv2));

    wire [31:0] opa = (a_sel == `A_PC) ? pc : (a_sel == `A_ZERO) ? 32'b0 : rv1;
    wire [31:0] opb = b_imm ? imm : rv2;
    wire [31:0] alu_y;
    rv32i_alu u_alu (.a(opa), .b(opb), .ctrl(alu_ctrl), .y(alu_y));

    wire br_taken;
    rv32i_branch_cmp u_cmp (.a(rv1), .b(rv2), .funct3(funct3), .taken(br_taken));

    // memory
    wire [31:0] st_data; wire [3:0] st_be;
    rv32i_store_fmt u_st (.addr(alu_y[1:0]), .size(funct3[1:0]), .data(rv2), .wdata(st_data), .be(st_be));
    assign dmem_addr  = alu_y;
    assign dmem_wdata = st_data;
    assign dmem_we    = (mem_write && rst_n) ? st_be : 4'b0000;
    wire [31:0] ld_data;
    rv32i_load_ext u_ld (.addr(alu_y[1:0]), .funct3(funct3), .word(dmem_rdata), .y(ld_data));

    wire [31:0] link = pc + 32'd4;
    assign wb_data = mem_read ? ld_data : (is_jal | is_jalr) ? link : alu_y;

    wire [31:0] next_pc = is_jal ? pc + imm :
                          is_jalr ? ((rv1 + imm) & 32'hFFFF_FFFE) :
                          (is_branch && br_taken) ? pc + imm : link;

    always @(posedge clk) begin
        if (!rst_n) begin
            pc <= RESET_PC;
            retire_valid <= 1'b0; retire_pc <= 32'b0; retire_instr <= 32'b0;
            retire_rd <= 5'b0; retire_data <= 32'b0;
        end else begin
            pc <= next_pc;
            retire_valid <= 1'b1;
            retire_pc    <= pc;
            retire_instr <= instr;
            retire_rd    <= (reg_write && rd != 5'd0) ? rd : 5'd0;
            retire_data  <= (reg_write && rd != 5'd0) ? wb_data : 32'b0;
        end
    end

    assign perf_branch     = is_branch;
    assign perf_mispredict = 1'b0;
    assign perf_stall      = 1'b0;
    assign perf_flush      = 1'b0;
endmodule
