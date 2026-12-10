`timescale 1ns/1ps
// Unified 64 KB RAM with one combinational instruction port, one combinational data
// read port and a byte-enable write port, plus two memory-mapped locations:
//   0x1000_0000  tohost : any store ends the run (value 1 = PASS, (n<<1)|1 = FAIL in test n)
//   0x1000_0004  putc   : a store prints the low byte as a character
// Load a program with  +HEX=<file>  (one 32-bit hex word per line, as $readmemh expects).
module mem_model #(
    parameter AW = 14                     // 2**14 words = 64 KB
)(
    input         clk,
    input  [31:0] imem_addr,
    output [31:0] imem_rdata,
    input  [31:0] dmem_addr,
    input  [3:0]  dmem_we,
    input  [31:0] dmem_wdata,
    output [31:0] dmem_rdata,
    output reg        tohost_we,
    output reg [31:0] tohost_val
);
    reg [31:0] mem [0:(1<<AW)-1];
    reg [1023:0] hexfile;
    integer i;

    initial begin
        for (i = 0; i < (1<<AW); i = i + 1) mem[i] = 32'b0;
        tohost_we = 1'b0; tohost_val = 32'b0;
        if ($value$plusargs("HEX=%s", hexfile)) $readmemh(hexfile, mem);
        else $display("mem_model: no +HEX given");
    end

    wire i_ok = (imem_addr[31:AW+2] == 0);
    wire d_ok = (dmem_addr[31:AW+2] == 0);
    assign imem_rdata = i_ok ? mem[imem_addr[AW+1:2]] : 32'b0;
    assign dmem_rdata = d_ok ? mem[dmem_addr[AW+1:2]] : 32'b0;

    always @(posedge clk) begin
        tohost_we <= 1'b0;
        if (|dmem_we) begin
            if (dmem_addr == 32'h1000_0000) begin
                tohost_we <= 1'b1; tohost_val <= dmem_wdata;
            end else if (dmem_addr == 32'h1000_0004) begin
                $write("%c", dmem_wdata[7:0]);
            end else if (d_ok) begin
                if (dmem_we[0]) mem[dmem_addr[AW+1:2]][7:0]   <= dmem_wdata[7:0];
                if (dmem_we[1]) mem[dmem_addr[AW+1:2]][15:8]  <= dmem_wdata[15:8];
                if (dmem_we[2]) mem[dmem_addr[AW+1:2]][23:16] <= dmem_wdata[23:16];
                if (dmem_we[3]) mem[dmem_addr[AW+1:2]][31:24] <= dmem_wdata[31:24];
            end
        end
    end
endmodule
