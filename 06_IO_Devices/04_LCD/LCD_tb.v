`timescale 10ns/1ns
`default_nettype none

/**
 * LCD_tb: ILI9341 ドライバの結合テストベンチ
 *
 * - SIM=1, ピクセルバイト数を 8（=4 ピクセル）に縮めて高速化
 * - SCK の立ち上がりエッジで MOSI をサンプリングし、バイト列を採取
 * - 期待バイト列（初期化＋描画）と比較
 * - lcd_rst の Low→High 遷移を検出
 * - SPI Mode 0（SCK アイドル Low）の検証
 */
module LCD_tb();

    reg         clk   = 0;
    reg         rst_n = 0;
    wire        lcd_sck;
    wire        lcd_mosi;
    wire        lcd_dc;
    wire        lcd_rst;
    wire        lcd_cs;
    wire        done;

    always #1 clk = ~clk;  // 周期 = 2 (= clk 27MHz 相当)

    localparam [17:0] TEST_PIXEL_BYTES = 18'd8;   // 4 ピクセル分
    localparam        N_ROM_BYTES      = 18;
    localparam        N_TOTAL          = N_ROM_BYTES + TEST_PIXEL_BYTES;

    LCD #(
        .SIM(1),
        .TOTAL_PIXEL_BYTES(TEST_PIXEL_BYTES)
    ) dut (
        .clk(clk), .rst_n(rst_n),
        .lcd_sck(lcd_sck), .lcd_mosi(lcd_mosi),
        .lcd_dc(lcd_dc), .lcd_rst(lcd_rst), .lcd_cs(lcd_cs),
        .done(done)
    );

    // ----- SCK 立ち上がりエッジで MOSI をサンプリング -----
    reg       sck_prev   = 1'b0;
    reg [7:0] byte_buf   = 8'd0;
    reg [3:0] bit_count  = 4'd0;
    reg       capt_dc    = 1'b0;
    reg [8:0] captured [0:255]; // [8]=DC, [7:0]=byte
    integer   capt_idx   = 0;

    // SPI Mode 0 の SCK アイドル Low チェック
    reg sck_idle_violation = 1'b0;

    always @(posedge clk) begin
        sck_prev <= lcd_sck;

        // CS=High 中に SCK=High なら Mode 0 違反
        if (lcd_cs && lcd_sck) sck_idle_violation <= 1'b1;

        if (!lcd_cs) begin
            if (lcd_sck && !sck_prev) begin
                // 立ち上がりエッジ
                if (bit_count == 4'd0) capt_dc <= lcd_dc;
                byte_buf <= {byte_buf[6:0], lcd_mosi};
                if (bit_count == 4'd7) begin
                    captured[capt_idx] <= {capt_dc, byte_buf[6:0], lcd_mosi};
                    capt_idx           <= capt_idx + 1;
                    bit_count          <= 4'd0;
                end else begin
                    bit_count <= bit_count + 4'd1;
                end
            end
        end else begin
            bit_count <= 4'd0;
        end
    end

    // ----- lcd_rst パルス監視 -----
    reg rst_low_seen     = 1'b0;
    reg rst_back_to_high = 1'b0;
    always @(posedge clk) begin
        if (!lcd_rst)                  rst_low_seen     <= 1'b1;
        if (rst_low_seen && lcd_rst)   rst_back_to_high <= 1'b1;
    end

    // ----- 期待バイト列 -----
    reg [8:0] expected [0:N_TOTAL-1];
    integer   k;
    integer   fail = 0;

    initial begin
        // 初期化シーケンス
        expected[ 0] = {1'b0, 8'h01}; // SWRESET
        expected[ 1] = {1'b0, 8'h11}; // SLPOUT
        expected[ 2] = {1'b0, 8'h3A}; // COLMOD
        expected[ 3] = {1'b1, 8'h55};
        expected[ 4] = {1'b0, 8'h36}; // MADCTL
        expected[ 5] = {1'b1, 8'h48};
        expected[ 6] = {1'b0, 8'h29}; // DISPON
        // 描画シーケンス
        expected[ 7] = {1'b0, 8'h2A}; // CASET
        expected[ 8] = {1'b1, 8'h00};
        expected[ 9] = {1'b1, 8'h00};
        expected[10] = {1'b1, 8'h00};
        expected[11] = {1'b1, 8'hEF};
        expected[12] = {1'b0, 8'h2B}; // PASET
        expected[13] = {1'b1, 8'h00};
        expected[14] = {1'b1, 8'h00};
        expected[15] = {1'b1, 8'h01};
        expected[16] = {1'b1, 8'h3F};
        expected[17] = {1'b0, 8'h2C}; // RAMWR
        // ピクセル: 0xF8, 0x00 を交互に
        for (k = 0; k < TEST_PIXEL_BYTES; k = k + 1) begin
            expected[N_ROM_BYTES + k] = {1'b1, (k[0] ? 8'h00 : 8'hF8)};
        end
    end

    initial begin
        $dumpfile("LCD_tb.vcd");
        $dumpvars(0, LCD_tb);

        $display("------------------------");
        $display("Testbench: LCD (ILI9341 driver)");

        // リセット解除
        #10 rst_n = 1;

        // done 待ち
        wait (done == 1'b1);

        // 数サイクル待って残処理を流す
        repeat (10) @(posedge clk);

        $display("Captured %0d bytes (expected %0d)", capt_idx, N_TOTAL);

        // バイト総数チェック
        if (capt_idx !== N_TOTAL) begin
            $display("FAIL [count]: expected=%0d got=%0d", N_TOTAL, capt_idx);
            fail = 1;
        end

        // バイト列比較
        for (k = 0; k < N_TOTAL; k = k + 1) begin
            if (k < capt_idx) begin
                if (captured[k] !== expected[k]) begin
                    $display("FAIL [byte %0d]: expected DC=%b 0x%02h  got DC=%b 0x%02h",
                             k,
                             expected[k][8], expected[k][7:0],
                             captured[k][8], captured[k][7:0]);
                    fail = 1;
                end
            end
        end

        // RESET パルスチェック
        if (!rst_low_seen) begin
            $display("FAIL [reset]: lcd_rst Low not observed");
            fail = 1;
        end
        if (!rst_back_to_high) begin
            $display("FAIL [reset]: lcd_rst did not return High");
            fail = 1;
        end

        // SCK アイドルチェック
        if (sck_idle_violation) begin
            $display("FAIL [SPI mode0]: SCK was High while CS=High");
            fail = 1;
        end

        if (fail == 0) $display("passed");
        $display("------------------------");
        $finish;
    end

    // タイムアウトガード
    initial begin
        #2_000_000;
        $display("FAIL [timeout]");
        $finish;
    end

endmodule
