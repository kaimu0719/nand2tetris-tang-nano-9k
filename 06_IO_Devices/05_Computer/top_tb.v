`timescale 10ns/1ns
`default_nettype none
`include "../../06_IO_Devices/ILI9341_model.v"

/**
 * top_tb: Hack Computer + LCD の結合テストベンチ
 *
 * screen.hack を実行し、パネルモデルに届いた画像が階段模様になることを確認する。
 */
module top_tb();

    reg        clk   = 0;
    reg        rst_n = 0;
    wire [5:0] led;
    wire       lcd_sck, lcd_mosi, lcd_dc, lcd_rst, lcd_cs;

    always #1 clk = ~clk;

    top #(.ROM_FILE("screen.hack"), .SIM(1)) dut (
        .clk(clk), .rst_n(rst_n), .btn(1'b1), .led(led),
        .uart_tx(), .uart_rx(1'b1),
        .lcd_sck(lcd_sck), .lcd_mosi(lcd_mosi),
        .lcd_dc(lcd_dc), .lcd_rst(lcd_rst), .lcd_cs(lcd_cs)
    );

    ILI9341_model panel(
        .sck(lcd_sck), .mosi(lcd_mosi), .dc(lcd_dc), .rst(lcd_rst), .cs(lcd_cs)
    );

    integer x, y;
    integer fail = 0;
    reg [15:0] expected;

    initial begin
        $display("------------------------");
        $display("Testbench: top (Computer + LCD)");
        #10 rst_n = 1;

        // プログラムの終了（LED=1）を待つ
        wait (led === 6'b111110);
        if (panel.frames != 0) begin $display("FAIL: program too slow"); fail = fail + 1; end
        // S1 と同じリセットをかけ、LCD に最初から描き直させる。画面メモリは消えない。
        // CPU は止めたままにしてシミュレーションを速くする
        force dut.u_computer.reset = 1'b1;
        rst_n = 0;
        #10 rst_n = 1;
        wait (panel.frames == 1);

        for (y = 0; y < 320; y = y + 1)
            for (x = 0; x < 240; x = x + 1) begin
                // 16画素単位の階段: ブロック y/16 は左から y/16+1 ワードが黒
                expected = (y < 256 && x / 16 <= y / 16) ? 16'h0000 : 16'hFFFF;
                if (panel.gram[y * 240 + x] !== expected) begin
                    if (fail < 10)
                        $display("FAIL [pixel x=%0d y=%0d]: expected=%04h got=%04h",
                                 x, y, expected, panel.gram[y * 240 + x]);
                    fail = fail + 1;
                end
            end
        if (panel.error) begin $display("FAIL [SPI protocol]"); fail = fail + 1; end

        if (fail == 0) $display("passed");
        else           $display("%0d failures", fail);
        $display("------------------------");
        $finish;
    end

    // タイムアウトガード
    initial begin
        #40_000_000;
        $display("FAIL [timeout]");
        $finish;
    end

endmodule
