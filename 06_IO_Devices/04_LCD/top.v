/**
 * top: LCD 単体の動作確認（Tang Nano 9K 実機用）
 *
 * 画面メモリの代わりに 16×16 画素の市松模様を LCD に渡す。左上のマスは黒。
 * 下端の 64 行（y=256..319）は白になる。
 */
`default_nettype none

`include "Include.v"

module top(
    input  wire clk,       // 27 MHz
    input  wire rst_n,     // S1 ボタン（active low）
    output wire lcd_sck,
    output wire lcd_mosi,
    output wire lcd_dc,
    output wire lcd_rst,
    output wire lcd_cs,
    output wire done
);
    wire [11:0] screen_raddr;   // {y[7:0], x[7:4]}
    reg  [15:0] screen_rdata;

    // x[4] と y[4] が同じマスを黒にする（BSRAM と同じ1サイクル遅延）
    always @(posedge clk)
        screen_rdata <= {16{screen_raddr[0] == screen_raddr[8]}};

    LCD u_lcd (
        .clk          (clk),
        .rst_n        (rst_n),
        .lcd_sck      (lcd_sck),
        .lcd_mosi     (lcd_mosi),
        .lcd_dc       (lcd_dc),
        .lcd_rst      (lcd_rst),
        .lcd_cs       (lcd_cs),
        .done         (done),
        .screen_raddr (screen_raddr),
        .screen_rdata (screen_rdata)
    );

endmodule
