/**
 * Hack Data Memory for Tang Nano 9K
 *
 * Address map (15-bit):
 *   0x0000 - 0x0FFF : RAM    (4K words)
 *   0x1000 - 0x100F : I/O    (16 devices, external)
 *   0x4000 - 0x4FFF : Screen (4K words, 256x256 1bpp)  ← Tang Nano 9K BRAM 制約のため縮小
 *   0x6000          : Keyboard (external, read-only)
 *
 * BRAM 推論のため読み出しはすべて条件なし同期読み出しに統一。
 * out はセレクト信号を 1 サイクル遅延させた組み合わせ MUX で出力する。
 * Computer.v の 2 フェーズ stall と組み合わせることで正しいタイミングを保証。
 */

`default_nettype none

module Memory #(
  parameter RAM_DEPTH    = 4096,
  parameter RAM_ADDR_BITS = 12,
  parameter SCR_DEPTH    = 4096,
  parameter SCR_ADDR_BITS = 12
)(
  input clk,
  input [15:0] in,
  input load,
  input [14:0] address,

  // I/O bus
  output io_load,
  output [3:0]  io_addr,
  output [15:0] io_out,
  input  [15:0] io_in,

  // Keyboard (0x6000, read-only)
  input [15:0] keyboard,

  output [15:0] out,

  // Screen dual-port: CPU writes, LCD reads independently
  input  [SCR_ADDR_BITS-1:0] screen_raddr,
  output reg [15:0]          screen_rdata
);

  // ---- Address decode (combinational) ----
  wire ram_sel    = (address[14:12] == 3'b000);                // 0x0000-0x0FFF
  wire io_sel     = (address[14:4]  == 11'b001_0000_0000);     // 0x1000-0x100F
  wire screen_sel = (address[14:12] == 3'b100);                // 0x4000-0x4FFF (4K)
  wire kbd_sel    = (address[14:12] == 3'b110);                // 0x6000-0x6FFF

  // ---- I/O bus (combinational) ----
  assign io_load = load && io_sel;
  assign io_addr = address[3:0];
  assign io_out  = in;

  // ---- RAM: 単一ポート BSRAM (CPU R/W) ----
  // 条件なし同期読み出し → Yosys が BSRAM として推論できる
  (* ram_style = "block" *)
  reg [15:0] ram [0:RAM_DEPTH-1];
  reg [15:0] ram_rdata;
  wire       ram_we = load && ram_sel;
  always @(posedge clk) begin
    if (ram_we) ram[address[RAM_ADDR_BITS-1:0]] <= in;
    ram_rdata <= ram[address[RAM_ADDR_BITS-1:0]];
  end

  // ---- Screen: SDP BSRAM (ポートA=CPU 書き込みのみ, ポートB=LCD 読み出しのみ) ----
  // TDP（DP）は GW1N-9C の配置制約で 8 個入らないため SDP を採用。
  // 制限: CPU からの screen 読み出しは 0 を返す（描画専用プログラムには影響なし）。
  (* ram_style = "block" *)
  reg [15:0] screen [0:SCR_DEPTH-1];
  wire       scr_we = load && screen_sel;
  // ポートA: CPU 書き込みのみ
  always @(posedge clk) begin
    if (scr_we) screen[address[SCR_ADDR_BITS-1:0]] <= in;
  end
  // ポートB: LCD 読み出しのみ
  always @(posedge clk) begin
    screen_rdata <= screen[screen_raddr];
  end

  // ---- 出力 MUX ----
  // BSRAM の出力は 1 サイクル遅延するため、セレクト信号も同様に 1 サイクル遅延させる
  reg ram_sel_r, scr_sel_r, io_sel_r, kbd_sel_r;
  reg [15:0] io_in_r, keyboard_r;
  always @(posedge clk) begin
    ram_sel_r  <= ram_sel;
    scr_sel_r  <= screen_sel;
    io_sel_r   <= io_sel;
    kbd_sel_r  <= kbd_sel;
    io_in_r    <= io_in;
    keyboard_r <= keyboard;
  end

  // 注意: scr_sel_r のときは 0 を返す（SDP 化により CPU から screen を読めない）
  assign out = ram_sel_r ? ram_rdata    :
               io_sel_r  ? io_in_r      :
               kbd_sel_r ? keyboard_r   :
                           16'h0000;

endmodule
