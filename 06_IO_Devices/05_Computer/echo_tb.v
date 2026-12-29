`timescale 1ns/1ps
`default_nettype none

/**
 * echo_tb: Hack Computer + UART の結合テストベンチ
 *
 * echo.hack を実行し、パソコン側から 115200 baud で間隔を空けずに送ったバイトが、
 * すべて同じ順序で返ってくることを確認する。
 */
module echo_tb();

    localparam real CLK_HALF = 18.5185;     // 27 MHz
    localparam real BIT      = 8680.556;    // 115200 baud（パソコン側の正確な値）
    localparam      N        = 250;    // 遅れが蓄積しないことを見るため長めにする

    reg        clk     = 0;
    reg        rst_n   = 0;
    reg        uart_rx = 1;                 // パソコン → ボード
    wire       uart_tx;                     // ボード → パソコン
    wire [5:0] led;

    always #(CLK_HALF) clk = ~clk;

    top #(.ROM_FILE("echo.hack"), .SIM(1)) dut (
        .clk(clk), .rst_n(rst_n), .btn(1'b1), .led(led),
        .uart_tx(uart_tx), .uart_rx(uart_rx),
        .lcd_sck(), .lcd_mosi(), .lcd_dc(), .lcd_rst(), .lcd_cs()
    );

    reg [7:0] sent [0:N-1];
    reg [7:0] got;
    integer   i, j, k;
    integer   n_got = 0;
    integer   fail = 0;

    // パソコン側の送信
    initial begin
        for (i = 0; i < N; i = i + 1) sent[i] = $random;
        sent[0] = 8'h41; sent[1] = 8'h00; sent[2] = 8'hFF; sent[3] = 8'h55; sent[4] = 8'h80;

        $display("------------------------");
        $display("Testbench: top (Computer + UART echo)");
        #200 rst_n = 1;
        #(BIT * 3);
        for (i = 0; i < N; i = i + 1) begin
            uart_rx = 0; #(BIT);
            for (j = 0; j < 8; j = j + 1) begin uart_rx = sent[i][j]; #(BIT); end
            uart_rx = 1; #(BIT);
        end
    end

    // パソコン側の受信: 各ビットの中央でサンプリングする
    always @(negedge uart_tx) if (rst_n) begin
        #(BIT / 2);
        if (uart_tx !== 1'b0) begin $display("FAIL [start bit]"); fail = fail + 1; end
        for (k = 0; k < 8; k = k + 1) begin #(BIT); got[k] = uart_tx; end
        #(BIT);
        if (uart_tx !== 1'b1) begin $display("FAIL [stop bit]"); fail = fail + 1; end
        if (got !== sent[n_got]) begin
            $display("FAIL [byte %0d]: expected=%02h got=%02h", n_got, sent[n_got], got);
            fail = fail + 1;
        end
        n_got = n_got + 1;
    end

    // 全バイトを送る時間 + 余裕の後に判定する
    initial begin
        #(BIT * 10 * (N + 3));
        if (n_got != N) begin $display("FAIL [count]: expected=%0d got=%0d", N, n_got); fail = fail + 1; end
        if (led !== ~sent[N-1][5:0]) begin $display("FAIL [led]"); fail = fail + 1; end
        if (fail == 0) $display("passed (%0d bytes)", n_got);
        $display("------------------------");
        $finish;
    end

endmodule
