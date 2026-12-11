// =============================================================================
// tb_uart_uvm.sv  -  UVM environment for uart_core (vlsi-rtl-projects/03_UART)
// DUT      : uart_core  (baud_gen + fifo_sync x2 + uart_tx + uart_rx), 50 MHz clk
// Frame    : start(0) | dbit data bits LSB first | optional parity | 1 or 2 stop(1)
// Tests    : +TEST=uart_rand_test | uart_cfg_sweep_test | uart_tx_phase_test | uart_framing_err_test
// Plusargs : +N=<items>   (default 40)
// Compile order in the lab: Baud_rate.v fifo_sync.v Uart_tx.v Uart_rx.v uart_core.v tb_uart_uvm.sv
// =============================================================================
`timescale 1ns/1ps
`include "uvm_macros.svh"
import uvm_pkg::*;

`define UART_BIT 432   // clks/bit = 16 * ((50e6/115200)/16) with baud_gen defaults

// ---------------------------------------------------------------- interface --
interface uart_if(input logic clk);
  logic rst = 1'b1;
  logic sp_t = 0, p_en = 0, psel = 0, cts_n = 0;
  logic [3:0] dbit = 4'd8;
  logic tx_wr_en = 0;  logic [7:0] tx_wr_data = 0;
  logic rx_rd_en = 0,  rx_line = 1;
  logic tx_full, tx_empty, rx_empty, rx_full, rx_overrun_err, frame_err, parity_err, rts_n, tx_line;
  logic [7:0] rx_rd_data;
endinterface

// ------------------------------------------------------------- transactions --
typedef enum bit {RX_FRAME = 1'b0, TX_BYTE = 1'b1} dir_e;

class uart_item extends uvm_sequence_item;
  rand dir_e     dir;
  rand bit [7:0] data;
  rand bit [3:0] dbit;                    // 5..8 data bits
  rand bit [1:0] par;                     // 0 none, 1 even, 2 odd
  rand bit       two_stop, bad_par, bad_stop;
  rand bit [8:0] gap;                     // idle clks before the item: randomises phase vs baud tick
  bit            allow_bad_stop = 0;      // knob (not random)
  constraint c_cfg { dbit inside {[5:8]}; par inside {[0:2]}; gap < 432; }
  constraint c_bad {
    (par == 0)         -> (bad_par == 0);
    (dir == TX_BYTE)   -> (bad_par == 0 && bad_stop == 0);
    (!allow_bad_stop)  -> (bad_stop == 0);
  }
  `uvm_object_utils(uart_item)
  function new(string name = "uart_item"); super.new(name); endfunction
  function string convert2string();
    return $sformatf("%s data=%02h dbit=%0d par=%0d 2stop=%0b badP=%0b badS=%0b gap=%0d",
                     dir.name(), data, dbit, par, two_stop, bad_par, bad_stop, gap);
  endfunction
endclass

// what the checker compares: byte + the two error flags
class uart_obs extends uvm_object;
  bit [7:0] data;  bit par_err, frame_err;
  `uvm_object_utils(uart_obs)
  function new(string name = "uart_obs"); super.new(name); endfunction
  function bit same(uart_obs o);
    return (data == o.data) && (par_err == o.par_err) && (frame_err == o.frame_err);
  endfunction
  function string convert2string();
    return $sformatf("data=%02h perr=%0b ferr=%0b", data, par_err, frame_err);
  endfunction
endclass

// ------------------------------------------------------------------ driver ---
class uart_drv extends uvm_driver #(uart_item);
  `uvm_component_utils(uart_drv)
  virtual uart_if vif;
  uvm_analysis_port #(uart_item) ap;
  function new(string n, uvm_component p); super.new(n, p); endfunction
  function void build_phase(uvm_phase phase);
    ap = new("ap", this);
    if (!uvm_config_db#(virtual uart_if)::get(this, "", "vif", vif)) `uvm_fatal("NOVIF", "no vif");
  endfunction

  task run_phase(uvm_phase phase);
    wait (vif.rst === 1'b0);
    repeat (5) @(negedge vif.clk);
    forever begin
      seq_item_port.get_next_item(req);
      drive(req);
      seq_item_port.item_done();
    end
  endtask

  task drive(uart_item it);
    @(negedge vif.clk);
    vif.dbit = it.dbit;  vif.p_en = (it.par != 0);  vif.psel = (it.par == 2);  vif.sp_t = it.two_stop;
    repeat (it.gap + 2) @(negedge vif.clk);
    if (it.dir == RX_FRAME) rx_frame(it); else tx_byte(it);
  endtask

  // serial -> DUT, then host pops the RX FIFO
  task rx_frame(uart_item it);
    bit [8:0] m9;  bit [7:0] m;  bit pb;  int tmo;
    m9 = (9'd1 << it.dbit) - 9'd1;  m = m9[7:0];
    pb = (it.par == 2) ? ~^(it.data & m) : ^(it.data & m);
    if (it.bad_par) pb = ~pb;
    vif.rx_line = 0;  repeat (`UART_BIT) @(negedge vif.clk);
    for (int i = 0; i < it.dbit; i++) begin
      vif.rx_line = it.data[i];  repeat (`UART_BIT) @(negedge vif.clk);
    end
    if (it.par != 0) begin vif.rx_line = pb;  repeat (`UART_BIT) @(negedge vif.clk); end
    vif.rx_line = it.bad_stop ? 1'b0 : 1'b1;  repeat (`UART_BIT) @(negedge vif.clk);
    if (it.two_stop) begin vif.rx_line = it.bad_stop ? 1'b0 : 1'b1;  repeat (`UART_BIT) @(negedge vif.clk); end
    vif.rx_line = 1;
    ap.write(it);                                   // expected result goes to the reference model
    tmo = 0;
    while (vif.rx_empty && tmo < 4 * `UART_BIT) begin @(negedge vif.clk); tmo++; end
    if (vif.rx_empty) `uvm_error("RX_DROP", $sformatf("DUT dropped RX frame: %s", it.convert2string()))
    else begin vif.rx_rd_en = 1;  @(negedge vif.clk);  vif.rx_rd_en = 0; end
    repeat (2 * `UART_BIT) @(negedge vif.clk);
  endtask

  // host writes TX FIFO, serial output is decoded by the monitor
  task tx_byte(uart_item it);
    ap.write(it);
    vif.tx_wr_data = it.data;  vif.tx_wr_en = 1;  @(negedge vif.clk);  vif.tx_wr_en = 0;
    repeat (14 * `UART_BIT) @(negedge vif.clk);
  endtask
endclass

// ----------------------------------------------------------------- monitor ---
class uart_mon extends uvm_monitor;
  `uvm_component_utils(uart_mon)
  virtual uart_if vif;
  uvm_analysis_port #(uart_obs) ap_rx_act, ap_tx_act;
  function new(string n, uvm_component p); super.new(n, p); endfunction
  function void build_phase(uvm_phase phase);
    ap_rx_act = new("ap_rx_act", this);  ap_tx_act = new("ap_tx_act", this);
    if (!uvm_config_db#(virtual uart_if)::get(this, "", "vif", vif)) `uvm_fatal("NOVIF", "no vif");
  endfunction
  task run_phase(uvm_phase phase);
    fork mon_rx(); mon_tx(); join
  endtask

  // host side: every FIFO pop, with the error flags of the last received frame
  task mon_rx();
    uart_obs o;
    forever begin
      @(posedge vif.clk);
      if (vif.rx_rd_en && !vif.rx_empty) begin
        o = uart_obs::type_id::create("rx_act");
        o.data = vif.rx_rd_data;  o.par_err = vif.parity_err;  o.frame_err = vif.frame_err;
        ap_rx_act.write(o);
      end
    end
  endtask

  // serial side: strict receiver - samples at 1.5 bit after the falling edge, then every bit time
  task mon_tx();
    uart_obs o;  bit [7:0] d, m;  bit [8:0] m9;  bit pe, po, s2, pb, stop_ok;  int nd;
    forever begin
      @(negedge vif.tx_line);
      nd = vif.dbit;  pe = vif.p_en;  po = vif.psel;  s2 = vif.sp_t;
      repeat (`UART_BIT + `UART_BIT / 2) @(posedge vif.clk);
      d = 0;
      for (int i = 0; i < nd; i++) begin d[i] = vif.tx_line;  repeat (`UART_BIT) @(posedge vif.clk); end
      pb = 0;
      if (pe) begin pb = vif.tx_line;  repeat (`UART_BIT) @(posedge vif.clk); end
      stop_ok = vif.tx_line;
      if (s2) begin repeat (`UART_BIT) @(posedge vif.clk);  stop_ok = stop_ok & vif.tx_line; end
      m9 = (9'd1 << nd) - 9'd1;  m = m9[7:0];
      o = uart_obs::type_id::create("tx_act");
      o.data = d;
      o.par_err   = pe && (pb != (po ? ~^(d & m) : ^(d & m)));
      o.frame_err = !stop_ok;
      ap_tx_act.write(o);
    end
  endtask
endclass

// --------------------------------------------------------- reference model ---
class uart_ref extends uvm_subscriber #(uart_item);
  `uvm_component_utils(uart_ref)
  uvm_analysis_port #(uart_obs) ap_rx_exp, ap_tx_exp;
  function new(string n, uvm_component p); super.new(n, p); endfunction
  function void build_phase(uvm_phase phase);
    ap_rx_exp = new("ap_rx_exp", this);  ap_tx_exp = new("ap_tx_exp", this);
  endfunction
  function void write(uart_item t);
    uart_obs o;  bit [8:0] m9;
    m9 = (9'd1 << t.dbit) - 9'd1;
    o = uart_obs::type_id::create("exp");
    o.data = t.data & m9[7:0];
    if (t.dir == RX_FRAME) begin
      o.par_err = (t.par != 0) && t.bad_par;  o.frame_err = t.bad_stop;  ap_rx_exp.write(o);
    end else begin
      o.par_err = 0;  o.frame_err = 0;  ap_tx_exp.write(o);
    end
  endfunction
endclass

// -------------------------------------------------------------- scoreboard ---
`uvm_analysis_imp_decl(_rxe)
`uvm_analysis_imp_decl(_rxa)
`uvm_analysis_imp_decl(_txe)
`uvm_analysis_imp_decl(_txa)

class uart_sb extends uvm_scoreboard;
  `uvm_component_utils(uart_sb)
  uvm_analysis_imp_rxe #(uart_obs, uart_sb) rxe;
  uvm_analysis_imp_rxa #(uart_obs, uart_sb) rxa;
  uvm_analysis_imp_txe #(uart_obs, uart_sb) txe;
  uvm_analysis_imp_txa #(uart_obs, uart_sb) txa;
  uart_obs q_rxe[$], q_rxa[$], q_txe[$], q_txa[$];
  int rx_pass, rx_fail, tx_pass, tx_fail;
  function new(string n, uvm_component p); super.new(n, p); endfunction
  function void build_phase(uvm_phase phase);
    rxe = new("rxe", this);  rxa = new("rxa", this);  txe = new("txe", this);  txa = new("txa", this);
  endfunction
  function void write_rxe(uart_obs o); q_rxe.push_back(o);  cmp_rx(); endfunction
  function void write_rxa(uart_obs o); q_rxa.push_back(o);  cmp_rx(); endfunction
  function void write_txe(uart_obs o); q_txe.push_back(o);  cmp_tx(); endfunction
  function void write_txa(uart_obs o); q_txa.push_back(o);  cmp_tx(); endfunction

  function void cmp_rx();
    uart_obs e, a;
    while (q_rxe.size() > 0 && q_rxa.size() > 0) begin
      e = q_rxe.pop_front();  a = q_rxa.pop_front();
      if (e.same(a)) rx_pass++;
      else begin rx_fail++;
        `uvm_error("RX_MISMATCH", $sformatf("exp {%s} act {%s}", e.convert2string(), a.convert2string()))
      end
    end
  endfunction
  function void cmp_tx();
    uart_obs e, a;
    while (q_txe.size() > 0 && q_txa.size() > 0) begin
      e = q_txe.pop_front();  a = q_txa.pop_front();
      if (e.same(a)) tx_pass++;
      else begin tx_fail++;
        `uvm_error("TX_MISMATCH", $sformatf("exp {%s} act {%s}", e.convert2string(), a.convert2string()))
      end
    end
  endfunction
  function void check_phase(uvm_phase phase);
    if (q_rxe.size() + q_rxa.size() + q_txe.size() + q_txa.size() != 0)
      `uvm_error("UNMATCHED", $sformatf("left over: rx exp=%0d act=%0d, tx exp=%0d act=%0d",
                 q_rxe.size(), q_rxa.size(), q_txe.size(), q_txa.size()))
  endfunction
  function void report_phase(uvm_phase phase);
    `uvm_info("SB", $sformatf("RX pass=%0d fail=%0d | TX pass=%0d fail=%0d", rx_pass, rx_fail, tx_pass, tx_fail), UVM_NONE)
  endfunction
endclass

// ---------------------------------------------------------------- coverage ---
class uart_cov extends uvm_subscriber #(uart_item);
  `uvm_component_utils(uart_cov)
  uart_item it;
  int cfg_hits[string];
  covergroup cg;
    cp_dir:   coverpoint it.dir  { bins rx = {RX_FRAME}; bins tx = {TX_BYTE}; }
    cp_dbit:  coverpoint it.dbit { bins d5 = {5}; bins d6 = {6}; bins d7 = {7}; bins d8 = {8}; }
    cp_par:   coverpoint it.par  { bins none = {0}; bins even = {1}; bins odd = {2}; }
    cp_stop:  coverpoint it.two_stop;
    cp_phase: coverpoint it.gap  { bins q0 = {[0:107]}; bins q1 = {[108:215]}; bins q2 = {[216:323]}; bins q3 = {[324:431]}; }
    x_cfg:    cross cp_dbit, cp_par, cp_stop;
    x_phase:  cross cp_dir, cp_phase;
  endgroup
  function new(string n, uvm_component p); super.new(n, p); cg = new(); endfunction
  function string key(int d, int p, int s);
    return $sformatf("d%0d %-4s %0dstop", d, (p == 0) ? "none" : (p == 1) ? "even" : "odd", s);
  endfunction
  function void write(uart_item t);
    string k;
    it = t;  cg.sample();
    k = key(t.dbit, t.par, t.two_stop ? 2 : 1);
    if (!cfg_hits.exists(k)) cfg_hits[k] = 0;
    cfg_hits[k] = cfg_hits[k] + 1;
  endfunction
  function void report_phase(uvm_phase phase);
    string k;
    `uvm_info("COV", $sformatf("functional coverage (all) = %0.1f%%", cg.get_coverage()), UVM_NONE)
    for (int d = 5; d <= 8; d++) for (int p = 0; p < 3; p++) for (int s = 1; s <= 2; s++) begin
      k = key(d, p, s);
      if (cfg_hits.exists(k)) `uvm_info("COV", $sformatf("%s hits=%0d", k, cfg_hits[k]), UVM_NONE)
      else                    `uvm_info("COV", $sformatf("%s HOLE", k), UVM_NONE)
    end
  endfunction
endclass

// --------------------------------------------------------------- env / seqs --
class uart_env extends uvm_env;
  `uvm_component_utils(uart_env)
  uvm_sequencer #(uart_item) sqr;
  uart_drv drv;  uart_mon mon;  uart_ref rf;  uart_sb sb;  uart_cov cv;
  function new(string n, uvm_component p); super.new(n, p); endfunction
  function void build_phase(uvm_phase phase);
    sqr = uvm_sequencer#(uart_item)::type_id::create("sqr", this);
    drv = uart_drv::type_id::create("drv", this);
    mon = uart_mon::type_id::create("mon", this);
    rf  = uart_ref::type_id::create("rf",  this);
    sb  = uart_sb ::type_id::create("sb",  this);
    cv  = uart_cov::type_id::create("cv",  this);
  endfunction
  function void connect_phase(uvm_phase phase);
    drv.seq_item_port.connect(sqr.seq_item_export);
    drv.ap.connect(rf.analysis_export);   drv.ap.connect(cv.analysis_export);
    rf.ap_rx_exp.connect(sb.rxe);         rf.ap_tx_exp.connect(sb.txe);
    mon.ap_rx_act.connect(sb.rxa);        mon.ap_tx_act.connect(sb.txa);
  endfunction
endclass

class uart_rand_seq extends uvm_sequence #(uart_item);
  `uvm_object_utils(uart_rand_seq)
  int unsigned n = 40;
  function new(string name = "uart_rand_seq"); super.new(name); endfunction
  task body();
    repeat (n) begin
      req = uart_item::type_id::create("req");
      start_item(req);
      if (!req.randomize()) `uvm_error("RND", "randomize failed")
      finish_item(req);
    end
  endtask
endclass

// TX only, 8N1, write phase swept across one baud period
class uart_tx_phase_seq extends uvm_sequence #(uart_item);
  `uvm_object_utils(uart_tx_phase_seq)
  int unsigned n = 12;
  function new(string name = "uart_tx_phase_seq"); super.new(name); endfunction
  task body();
    for (int i = 0; i < n; i++) begin
      req = uart_item::type_id::create("req");
      start_item(req);
      if (!req.randomize() with { dir == TX_BYTE; dbit == 8; par == 0; two_stop == 0; gap == i * 36; })
        `uvm_error("RND", "randomize failed")
      finish_item(req);
    end
  endtask
endclass

// RX only, corrupted stop bit
class uart_framing_seq extends uvm_sequence #(uart_item);
  `uvm_object_utils(uart_framing_seq)
  int unsigned n = 6;
  function new(string name = "uart_framing_seq"); super.new(name); endfunction
  task body();
    repeat (n) begin
      req = uart_item::type_id::create("req");
      req.allow_bad_stop = 1;
      start_item(req);
      if (!req.randomize() with { dir == RX_FRAME; bad_stop == 1; two_stop == 0; })
        `uvm_error("RND", "randomize failed")
      finish_item(req);
    end
  endtask
endclass

// every data-bits x parity x stop-bits combination once as RX and once as TX (48 items)
class uart_cfg_sweep_seq extends uvm_sequence #(uart_item);
  `uvm_object_utils(uart_cfg_sweep_seq)
  function new(string name = "uart_cfg_sweep_seq"); super.new(name); endfunction
  task body();
    bit ok;
    for (int d = 5; d <= 8; d++) for (int p = 0; p < 3; p++) for (int st = 0; st < 2; st++) for (int r = 0; r < 2; r++) begin
      req = uart_item::type_id::create("req");
      start_item(req);
      if (r == 0) ok = req.randomize() with { dbit == d; par == p; two_stop == st; dir == RX_FRAME; };
      else        ok = req.randomize() with { dbit == d; par == p; two_stop == st; dir == TX_BYTE;  };
      if (!ok) `uvm_error("RND", "randomize failed")
      finish_item(req);
    end
  endtask
endclass

// ------------------------------------------------------------------- tests ---
class uart_base_test extends uvm_test;
  `uvm_component_utils(uart_base_test)
  uart_env env;
  int n;
  function new(string name, uvm_component p); super.new(name, p); endfunction
  function void build_phase(uvm_phase phase);
    env = uart_env::type_id::create("env", this);
    if (!$value$plusargs("N=%d", n)) n = 40;
  endfunction
endclass

class uart_rand_test extends uart_base_test;
  `uvm_component_utils(uart_rand_test)
  function new(string name, uvm_component p); super.new(name, p); endfunction
  task run_phase(uvm_phase phase);
    uart_rand_seq s = uart_rand_seq::type_id::create("s");
    s.n = n;
    phase.raise_objection(this);
    s.start(env.sqr);
    #100000;
    phase.drop_objection(this);
  endtask
endclass

class uart_tx_phase_test extends uart_base_test;
  `uvm_component_utils(uart_tx_phase_test)
  function new(string name, uvm_component p); super.new(name, p); endfunction
  task run_phase(uvm_phase phase);
    uart_tx_phase_seq s = uart_tx_phase_seq::type_id::create("s");
    if (n < 12) s.n = n;
    phase.raise_objection(this);
    s.start(env.sqr);
    #100000;
    phase.drop_objection(this);
  endtask
endclass

class uart_framing_err_test extends uart_base_test;
  `uvm_component_utils(uart_framing_err_test)
  function new(string name, uvm_component p); super.new(name, p); endfunction
  task run_phase(uvm_phase phase);
    uart_framing_seq s = uart_framing_seq::type_id::create("s");
    phase.raise_objection(this);
    s.start(env.sqr);
    #100000;
    phase.drop_objection(this);
  endtask
endclass

class uart_cfg_sweep_test extends uart_base_test;
  `uvm_component_utils(uart_cfg_sweep_test)
  function new(string name, uvm_component p); super.new(name, p); endfunction
  task run_phase(uvm_phase phase);
    uart_cfg_sweep_seq s = uart_cfg_sweep_seq::type_id::create("s");
    phase.raise_objection(this);
    s.start(env.sqr);
    #100000;
    phase.drop_objection(this);
  endtask
endclass

// --------------------------------------------------------------------- top ---
module tb;
  logic clk = 0;
  always #10 clk = ~clk;                         // 50 MHz
  uart_if vif(clk);

  uart_core dut (
    .clk(clk), .rst(vif.rst), .sp_t(vif.sp_t), .p_en(vif.p_en), .psel(vif.psel), .cts_n(vif.cts_n),
    .tx_wr_en(vif.tx_wr_en), .rx_rd_en(vif.rx_rd_en), .rx_line(vif.rx_line),
    .dbit(vif.dbit), .tx_wr_data(vif.tx_wr_data),
    .tx_full(vif.tx_full), .tx_empty(vif.tx_empty), .rx_empty(vif.rx_empty), .rx_full(vif.rx_full),
    .rx_overrun_err(vif.rx_overrun_err), .frame_err(vif.frame_err), .parity_err(vif.parity_err),
    .rts_n(vif.rts_n), .tx_line(vif.tx_line), .rx_rd_data(vif.rx_rd_data)
  );

  initial begin
    vif.rst = 1;  repeat (10) @(posedge clk);  vif.rst = 0;
  end

  initial begin
    string tn;
    if ($test$plusargs("WAVES")) begin $dumpfile("dump.vcd");  $dumpvars(1, tb); end   // waveform only with +WAVES
    uvm_config_db#(virtual uart_if)::set(null, "*", "vif", vif);
    if (!$value$plusargs("TEST=%s", tn)) tn = "uart_rand_test";
    run_test(tn);
  end
endmodule
