// Branch predictor, looked up in IF and updated when the branch resolves in EX.
//   PRED = 0 : static not-taken
//   PRED = 1 : 2-bit saturating-counter BHT indexed by PC
//   PRED = 2 : gshare (PC xor global history)
// The index used at fetch travels down the pipeline and is used again for the update,
// so the update always hits the same counter even though the history has moved on.
//
// Global history (gshare):
//   HIST bits long, folded (xor) down to IDX bits when HIST > IDX.
//   HSHIFT   : left shift applied to the folded history before it is xor-ed with the PC bits.
//   SPEC = 0 : history is updated when a branch resolves in EX (non-speculative); it lags
//              fetch by the branches still in flight.
//   SPEC = 1 : history is updated at fetch with the predicted direction and repaired from a
//              per-instruction snapshot when EX redirects the fetch.
/* verilator lint_off UNUSEDSIGNAL */
module bpred #(
    parameter PRED = 0,
    parameter IDX  = 6,
    parameter HIST = IDX,
    parameter SPEC = 0,
    parameter HSHIFT = 0          // shift the history left before the xor (0 = xor with the low PC bits)
)(
    input              clk,
    input              rst_n,
    input  [31:0]      pc,
    output             pred_taken,
    output [IDX-1:0]   pred_idx,
    output [HIST-1:0]  hist,          // history seen by the instruction being fetched (snapshot)
    // speculative history (SPEC = 1)
    input              spec_en,       // a branch is being fetched this cycle
    input              spec_taken,    // ... with this predicted direction
    input              repair_en,     // EX redirects the fetch
    input  [HIST-1:0]  repair_hist,   // history to restore
    // resolve-time update
    input              upd_en,
    input  [IDX-1:0]   upd_idx,
    input              upd_taken
);
    generate
    if (PRED == 0) begin : g_static
        assign pred_taken = 1'b0;
        assign pred_idx   = {IDX{1'b0}};
        assign hist       = {HIST{1'b0}};
    end else begin : g_dyn
        reg [1:0]      bht [0:(1<<IDX)-1];
        reg [HIST-1:0] ghr;
        reg [IDX-1:0]  hfold;
        integer i, k;

        // fold the history down to the index width
        always @* begin
            hfold = {IDX{1'b0}};
            for (k = 0; k < HIST; k = k + 1) hfold[k % IDX] = hfold[k % IDX] ^ ghr[k];
        end

        wire [IDX-1:0] pc_bits = pc[IDX+1:2];
        wire [IDX-1:0] hshifted = hfold << HSHIFT;
        assign pred_idx   = (PRED == 2) ? (pc_bits ^ hshifted) : pc_bits;
        assign pred_taken = bht[pred_idx][1];
        assign hist       = ghr;

        wire [HIST:0] shift_spec = {ghr, spec_taken};
        wire [HIST:0] shift_upd  = {ghr, upd_taken};

        always @(posedge clk) begin
            if (!rst_n) begin
                for (i = 0; i < (1<<IDX); i = i + 1) bht[i] <= 2'b01;   // weakly not-taken
                ghr <= {HIST{1'b0}};
            end else begin
                if (upd_en) begin
                    if (upd_taken) begin
                        if (bht[upd_idx] != 2'b11) bht[upd_idx] <= bht[upd_idx] + 2'b01;
                    end else begin
                        if (bht[upd_idx] != 2'b00) bht[upd_idx] <= bht[upd_idx] - 2'b01;
                    end
                end
                if (SPEC != 0) begin
                    if (repair_en)     ghr <= repair_hist;
                    else if (spec_en)  ghr <= shift_spec[HIST-1:0];
                end else if (upd_en) begin
                    ghr <= shift_upd[HIST-1:0];
                end
            end
        end
    end
    endgenerate
endmodule
/* verilator lint_on UNUSEDSIGNAL */
