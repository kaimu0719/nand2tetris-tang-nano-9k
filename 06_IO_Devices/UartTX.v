/**
 * UartTX: UART送信モジュール（8N1、115200 baud @ 27MHz）
 *
 * load=1 のとき in[7:0] を送信する。送信中でも次の1バイトをバッファに予約でき、
 * 前のバイトのストップビットに続けて隙間なく送信する。
 * バッファが埋まっている間は out[15]=1（書き込み不可）。このとき load=1 は無視する。
 *
 * ビット順: スタートビット(0), D0..D7（LSBファースト）, ストップビット(1)
 *
 * BAUD_DIV = クロック周波数 / ボーレート
 *   例: 27MHz / 115200 ≈ 234
 */
`default_nettype none

module UartTX #(
  parameter BAUD_DIV = 234
)(
  input         clk,
  input         load,
  input  [15:0] in,
  output        TX,
  output [15:0] out
);
  // シフトレジスタ: [stop=1, D7..D0, start=0] の10ビット
  // TX = shift[0] を1ビットずつ送り出す
  reg [9:0] shift    = 10'b1111111111; // アイドル時は全1 (TX=1)
  reg [7:0] baud_cnt = 0; // ボーレートカウンタ
  reg [3:0] bit_cnt  = 0; // 送信ビット番号 (0=start .. 9=stop)
  reg       busy     = 0; // 送信中

  // 次に送るバイトのバッファ
  reg [7:0] next = 0;
  reg       full = 0;

  assign TX  = shift[0];
  assign out = {full, 15'b0};

  wire bit_end  = (baud_cnt == BAUD_DIV - 1);
  wire byte_end = busy && bit_end && bit_cnt == 9; // ストップビット送信完了

  always @(posedge clk) begin
    if (full && (!busy || byte_end)) begin
      // バッファのバイトを [stop=1, D7..D0, start=0] としてシフトレジスタに移す
      shift    <= {1'b1, next, 1'b0};
      baud_cnt <= 0;
      bit_cnt  <= 0;
      busy     <= 1;
      full     <= 0;
    end else if (busy) begin
      if (bit_end) begin
        // 1ビット分の時間が経過 → 右シフト（上位は1で埋める）
        baud_cnt <= 0;
        shift    <= {1'b1, shift[9:1]};
        if (byte_end)
          busy <= 0;
        else
          bit_cnt <= bit_cnt + 1;
      end else begin
        baud_cnt <= baud_cnt + 1;
      end
    end

    if (load && !full) begin
      next <= in[7:0];
      full <= 1;
    end
  end

endmodule
