`include "rv32i_defs.vh"
module rv32i_alu (
    input  [31:0] a,
    input  [31:0] b,
    input  [3:0]  ctrl,
    output reg [31:0] y
);
    wire [4:0] sh = b[4:0];
    always @* begin
        case (ctrl)
            `ALU_ADD:  y = a + b;
            `ALU_SUB:  y = a - b;
            `ALU_SLL:  y = a << sh;
            `ALU_SLT:  y = {31'b0, ($signed(a) < $signed(b))};
            `ALU_SLTU: y = {31'b0, (a < b)};
            `ALU_XOR:  y = a ^ b;
            `ALU_SRL:  y = a >> sh;
            `ALU_SRA:  y = $signed(a) >>> sh;
            `ALU_OR:   y = a | b;
            `ALU_AND:  y = a & b;
            default:   y = 32'b0;
        endcase
    end
endmodule

// Branch comparator: funct3 selects BEQ/BNE/BLT/BGE/BLTU/BGEU
module rv32i_branch_cmp (
    input  [31:0] a,
    input  [31:0] b,
    input  [2:0]  funct3,
    output reg    taken
);
    always @* begin
        case (funct3)
            3'b000:  taken = (a == b);
            3'b001:  taken = (a != b);
            3'b100:  taken = ($signed(a) <  $signed(b));
            3'b101:  taken = ($signed(a) >= $signed(b));
            3'b110:  taken = (a <  b);
            3'b111:  taken = (a >= b);
            default: taken = 1'b0;
        endcase
    end
endmodule
