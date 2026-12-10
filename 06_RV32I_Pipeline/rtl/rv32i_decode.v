`include "rv32i_defs.vh"
// Combinational RV32I decoder (no CSR/ECALL; FENCE is a NOP).
module rv32i_decode (
    input  [31:0] instr,
    output [4:0]  rs1,
    output [4:0]  rs2,
    output [4:0]  rd,
    output reg [31:0] imm,
    output [2:0]  funct3,
    output reg [3:0] alu_ctrl,
    output reg [1:0] a_sel,
    output reg    b_imm,        // ALU operand B = imm
    output reg    reg_write,
    output reg    mem_read,
    output reg    mem_write,
    output reg    is_branch,
    output reg    is_jal,
    output reg    is_jalr,
    output reg    uses_rs1,
    output reg    uses_rs2
);
    wire [6:0] opcode = instr[6:0];
    assign rs1    = instr[19:15];
    assign rs2    = instr[24:20];
    assign rd     = instr[11:7];
    assign funct3 = instr[14:12];
    wire f7b5 = instr[30];

    wire [31:0] imm_i = {{20{instr[31]}}, instr[31:20]};
    wire [31:0] imm_s = {{20{instr[31]}}, instr[31:25], instr[11:7]};
    wire [31:0] imm_b = {{19{instr[31]}}, instr[31], instr[7], instr[30:25], instr[11:8], 1'b0};
    wire [31:0] imm_u = {instr[31:12], 12'b0};
    wire [31:0] imm_j = {{11{instr[31]}}, instr[31], instr[19:12], instr[20], instr[30:21], 1'b0};

    // ALU operation from funct3 (used by OP and OP-IMM)
    reg [3:0] alu_f3;
    always @* begin
        case (funct3)
            3'b000: alu_f3 = (opcode == 7'b0110011 && f7b5) ? `ALU_SUB : `ALU_ADD;
            3'b001: alu_f3 = `ALU_SLL;
            3'b010: alu_f3 = `ALU_SLT;
            3'b011: alu_f3 = `ALU_SLTU;
            3'b100: alu_f3 = `ALU_XOR;
            3'b101: alu_f3 = f7b5 ? `ALU_SRA : `ALU_SRL;
            3'b110: alu_f3 = `ALU_OR;
            default: alu_f3 = `ALU_AND;
        endcase
    end

    always @* begin
        imm = 32'b0; alu_ctrl = `ALU_ADD; a_sel = `A_RS1; b_imm = 1'b0;
        reg_write = 1'b0; mem_read = 1'b0; mem_write = 1'b0;
        is_branch = 1'b0; is_jal = 1'b0; is_jalr = 1'b0;
        uses_rs1 = 1'b0; uses_rs2 = 1'b0;
        case (opcode)
            7'b0110111: begin imm = imm_u; a_sel = `A_ZERO; b_imm = 1'b1; reg_write = 1'b1; end          // LUI
            7'b0010111: begin imm = imm_u; a_sel = `A_PC;   b_imm = 1'b1; reg_write = 1'b1; end          // AUIPC
            7'b1101111: begin imm = imm_j; is_jal = 1'b1; reg_write = 1'b1; end                          // JAL
            7'b1100111: begin imm = imm_i; is_jalr = 1'b1; reg_write = 1'b1; uses_rs1 = 1'b1; end        // JALR
            7'b1100011: begin imm = imm_b; is_branch = 1'b1; uses_rs1 = 1'b1; uses_rs2 = 1'b1; end       // BRANCH
            7'b0000011: begin imm = imm_i; b_imm = 1'b1; mem_read = 1'b1; reg_write = 1'b1; uses_rs1 = 1'b1; end   // LOAD
            7'b0100011: begin imm = imm_s; b_imm = 1'b1; mem_write = 1'b1; uses_rs1 = 1'b1; uses_rs2 = 1'b1; end   // STORE
            7'b0010011: begin imm = imm_i; b_imm = 1'b1; alu_ctrl = alu_f3; reg_write = 1'b1; uses_rs1 = 1'b1; end // OP-IMM
            7'b0110011: begin alu_ctrl = alu_f3; reg_write = 1'b1; uses_rs1 = 1'b1; uses_rs2 = 1'b1; end           // OP
            default: ; // FENCE and anything unsupported: NOP
        endcase
    end
endmodule
