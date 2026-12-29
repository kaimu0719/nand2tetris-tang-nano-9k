/**
 * top: Hack Computer + LCD + UART 統合トップモジュール（Tang Nano 9K 実機用）
 *
 * Hack CPU が書いた Screen メモリ（0x4000-0x4FFF, 256×256 1bpp, 1行16ワード）の
 * 左端 240 列 × 256 行を LCD（MSP2807 / ILI9341, 240×320）に表示する。
 * LCD の下端 64 行（y=256..319）は背景色（白）で埋まる。
 *
 * アドレスマップ（Memory.v 準拠）:
 *   0x0000-0x0FFF : RAM    (4K words)
 *   0x1000        : LED    (io_addr=0x0, 書き込み)
 *   0x1001        : Button (io_addr=0x1, 読み出し, bit0=S2)
 *   0x1002        : UART_TX (io_addr=0x2, 書き込みで送信開始, 読み出し bit15=1 は書き込み不可)
 *   0x1003        : UART_RX (io_addr=0x3, 読み出し bit15=1 は未受信, 書き込みで次の受信待ち)
 *   0x4000-0x4FFF : Screen (4K words, CPU 書き込み → LCD 表示)
 *   0x6000        : Keyboard (bit0=S2 ボタン)
 *
 * ROM ファイルは合成時に ROM_FILE パラメータで指定する。
 * 空文字列（デフォルト）の場合は ROM は 0 埋めで CPU は停止する。
 */
`default_nettype none

`include "Include.v"

module top #(
    parameter ROM_FILE = "",
    parameter SIM      = 0      // 1 で LCD の初期化待ちを短縮（シミュレーション用）
) (
    input  wire        clk,       // 27 MHz
    input  wire        rst_n,     // S1 ボタン（active low）
    input  wire        btn,       // S2 ユーザボタン（active low）
    output wire [5:0]  led,       // 6 LED（active low）
    // UART（オンボード USB 経由, 115200 baud 8N1）
    output wire        uart_tx,
    input  wire        uart_rx,
    // LCD (MSP2807 / ILI9341)
    output wire        lcd_sck,
    output wire        lcd_mosi,
    output wire        lcd_dc,
    output wire        lcd_rst,
    output wire        lcd_cs
);

    // --- I/O バス ---
    wire        io_load;
    wire [3:0]  io_addr;
    wire [15:0] io_out;
    reg  [15:0] io_in;

    // --- Screen ポート（Computer → LCD） ---
    wire [11:0] screen_raddr;
    wire [15:0] screen_rdata;

    // --- Keyboard（bit0 = S2 ボタン, active high） ---
    wire [15:0] keyboard = {15'b0, ~btn};

    // --- Hack Computer ---
    Computer #(
        .ROM_FILE(ROM_FILE)
    ) u_computer (
        .clk          (clk),
        .reset        (~rst_n),
        .io_load      (io_load),
        .io_addr      (io_addr),
        .io_out       (io_out),
        .io_in        (io_in),
        .keyboard     (keyboard),
        .screen_raddr (screen_raddr),
        .screen_rdata (screen_rdata)
    );

    // --- LCD ドライバ ---
    LCD #(.SIM(SIM)) u_lcd (
        .clk          (clk),
        .rst_n        (rst_n),
        .lcd_sck      (lcd_sck),
        .lcd_mosi     (lcd_mosi),
        .lcd_dc       (lcd_dc),
        .lcd_rst      (lcd_rst),
        .lcd_cs       (lcd_cs),
        .done         (),
        .screen_raddr (screen_raddr),
        .screen_rdata (screen_rdata)
    );

    // --- LED レジスタ（0x1000 書き込み） ---
    reg [5:0] led_reg;
    assign led = ~led_reg;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            led_reg <= 6'h0;
        else if (io_load && io_addr == 4'h0)
            led_reg <= io_out[5:0];
    end

    // --- UART（0x1002 / 0x1003） ---
    wire [15:0] uart_tx_out;
    wire [15:0] uart_rx_out;

    UartTX u_uart_tx (
        .clk  (clk),
        .load (io_load && io_addr == 4'h2),
        .in   (io_out),
        .TX   (uart_tx),
        .out  (uart_tx_out)
    );

    UartRX u_uart_rx (
        .clk   (clk),
        .clear (io_load && io_addr == 4'h3),
        .RX    (uart_rx),
        .out   (uart_rx_out)
    );

    // --- I/O 読み出し MUX ---
    always @(*) begin
        case (io_addr)
            4'h1:    io_in = {15'b0, ~btn};  // Button: S2
            4'h2:    io_in = uart_tx_out;
            4'h3:    io_in = uart_rx_out;
            default: io_in = 16'h0000;
        endcase
    end

endmodule
