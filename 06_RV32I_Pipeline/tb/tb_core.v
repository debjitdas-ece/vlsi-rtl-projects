`timescale 1ns/1ps
// Runs one program on either core and reports pass/fail, cycles, CPI and branch statistics.
//   iverilog -DCORE_1CYC ...        single-cycle reference core
//   iverilog -P tb_core.PRED=1 ...  pipelined core, predictor 0/1/2
//   vvp sim +HEX=prog.hex +TRACE=out.txt [+MAXCYC=n]
module tb_core;
    parameter PRED = 0;
    parameter IDX  = 6;
    parameter HIST = IDX;      // gshare history bits
    parameter SPEC = 0;        // 1: speculative history with repair
    parameter HSHIFT = 0;      // history shift before the xor

    reg clk = 1'b0, rst_n = 1'b0;
    always #5 clk = ~clk;
    initial #42 rst_n = 1'b1;

    wire [31:0] imem_addr, imem_rdata, dmem_addr, dmem_wdata, dmem_rdata;
    wire [3:0]  dmem_we;
    wire        retire_valid;
    wire [31:0] retire_pc, retire_instr, retire_data;
    wire [4:0]  retire_rd;
    wire        perf_branch, perf_mispredict, perf_stall, perf_flush;
    wire        tohost_we;
    wire [31:0] tohost_val;

    mem_model u_mem (.clk(clk), .imem_addr(imem_addr), .imem_rdata(imem_rdata),
        .dmem_addr(dmem_addr), .dmem_we(dmem_we), .dmem_wdata(dmem_wdata), .dmem_rdata(dmem_rdata),
        .tohost_we(tohost_we), .tohost_val(tohost_val));

`ifdef CORE_1CYC
    rv32i_core_1cyc u_core (
`else
    rv32i_core_pipe #(.PRED(PRED), .IDX(IDX), .HIST(HIST), .SPEC(SPEC), .HSHIFT(HSHIFT)) u_core (
`endif
        .clk(clk), .rst_n(rst_n), .imem_addr(imem_addr), .imem_rdata(imem_rdata),
        .dmem_addr(dmem_addr), .dmem_we(dmem_we), .dmem_wdata(dmem_wdata), .dmem_rdata(dmem_rdata),
        .retire_valid(retire_valid), .retire_pc(retire_pc), .retire_instr(retire_instr),
        .retire_rd(retire_rd), .retire_data(retire_data),
        .perf_branch(perf_branch), .perf_mispredict(perf_mispredict),
        .perf_stall(perf_stall), .perf_flush(perf_flush));

    integer fd = 0, maxcyc = 2000000;
    integer cycles = 0, instret = 0, branches = 0, mispred = 0, stalls = 0, flushes = 0;
    integer cpi_milli;
    reg [1023:0] tracefile;
    reg have_trace;

    initial begin
        if ($value$plusargs("MAXCYC=%d", maxcyc)) ;
        have_trace = $value$plusargs("TRACE=%s", tracefile);
        if (have_trace) fd = $fopen(tracefile, "w");
    end

    always @(posedge clk) if (rst_n) begin
        cycles = cycles + 1;
        if (perf_branch)     branches = branches + 1;
        if (perf_mispredict) mispred  = mispred + 1;
        if (perf_stall)      stalls   = stalls + 1;
        if (perf_flush)      flushes  = flushes + 1;

        if (retire_valid) begin
            instret = instret + 1;
            if (have_trace) $fwrite(fd, "%08x %08x x%0d %08x\n", retire_pc, retire_instr, retire_rd, retire_data);
        end

        if (tohost_we) begin
            cpi_milli = (instret > 0) ? (cycles * 1000) / instret : 0;
            $display("");
            $display("RESULT %0s tohost=0x%08x cycles=%0d instret=%0d CPI=%0d.%03d branches=%0d mispredicts=%0d load_use_stalls=%0d flushes=%0d",
                     (tohost_val == 32'd1) ? "PASS" : "FAIL", tohost_val, cycles, instret,
                     cpi_milli / 1000, cpi_milli % 1000, branches, mispred, stalls, flushes);
            if (have_trace) $fclose(fd);
            $finish;
        end else if (cycles >= maxcyc) begin
            $display("");
            $display("RESULT TIMEOUT cycles=%0d instret=%0d", cycles, instret);
            if (have_trace) $fclose(fd);
            $finish;
        end
    end
endmodule
