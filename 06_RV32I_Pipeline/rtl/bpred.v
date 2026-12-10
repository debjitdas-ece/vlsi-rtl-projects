// Branch predictor, looked up in IF and updated when the branch resolves in EX.
//   PRED = 0 : static not-taken
//   PRED = 1 : 2-bit saturating-counter BHT indexed by PC
//   PRED = 2 : gshare (PC xor global history)
// The index used at fetch travels down the pipeline and is used again for the update,
// so the update always hits the same counter even though the history has moved on.
// The global history is updated at resolve time (non-speculative), so it lags the fetch
// stage by the branches still in flight.
/* verilator lint_off UNUSEDSIGNAL */
module bpred #(
    parameter PRED = 0,
    parameter IDX  = 6
)(
    input              clk,
    input              rst_n,
    input  [31:0]      pc,
    output             pred_taken,
    output [IDX-1:0]   pred_idx,
    input              upd_en,
    input  [IDX-1:0]   upd_idx,
    input              upd_taken
);
    generate
    if (PRED == 0) begin : g_static
        assign pred_taken = 1'b0;
        assign pred_idx   = {IDX{1'b0}};
    end else begin : g_dyn
        reg [1:0]     bht [0:(1<<IDX)-1];
        reg [IDX-1:0] ghr;
        integer i;

        wire [IDX-1:0] pc_bits = pc[IDX+1:2];
        assign pred_idx   = (PRED == 2) ? (pc_bits ^ ghr) : pc_bits;
        assign pred_taken = bht[pred_idx][1];

        always @(posedge clk) begin
            if (!rst_n) begin
                for (i = 0; i < (1<<IDX); i = i + 1) bht[i] <= 2'b01;   // weakly not-taken
                ghr <= {IDX{1'b0}};
            end else if (upd_en) begin
                if (upd_taken) begin
                    if (bht[upd_idx] != 2'b11) bht[upd_idx] <= bht[upd_idx] + 2'b01;
                end else begin
                    if (bht[upd_idx] != 2'b00) bht[upd_idx] <= bht[upd_idx] - 2'b01;
                end
                ghr <= {ghr[IDX-2:0], upd_taken};
            end
        end
    end
    endgenerate
endmodule
/* verilator lint_on UNUSEDSIGNAL */
