// Store formatting: byte lanes and write data for SB/SH/SW.
module rv32i_store_fmt (
    input  [1:0]  addr,
    input  [1:0]  size,           // funct3[1:0]
    input  [31:0] data,
    output reg [31:0] wdata,
    output reg [3:0]  be
);
    always @* begin
        case (size)
            2'b00:   begin wdata = {4{data[7:0]}};  be = 4'b0001 << addr; end
            2'b01:   begin wdata = {2{data[15:0]}}; be = addr[1] ? 4'b1100 : 4'b0011; end
            default: begin wdata = data;            be = 4'b1111; end
        endcase
    end
endmodule

// Load extraction and sign/zero extension for LB/LH/LW/LBU/LHU.
module rv32i_load_ext (
    input  [1:0]  addr,
    input  [2:0]  funct3,
    input  [31:0] word,
    output reg [31:0] y
);
    /* verilator lint_off UNUSEDSIGNAL */
    wire [31:0] shifted = word >> {addr, 3'b000};
    /* verilator lint_on UNUSEDSIGNAL */
    wire [7:0]  b = shifted[7:0];
    wire [15:0] h = addr[1] ? word[31:16] : word[15:0];
    always @* begin
        case (funct3)
            3'b000:  y = {{24{b[7]}}, b};
            3'b001:  y = {{16{h[15]}}, h};
            3'b100:  y = {24'b0, b};
            3'b101:  y = {16'b0, h};
            default: y = word;
        endcase
    end
endmodule
