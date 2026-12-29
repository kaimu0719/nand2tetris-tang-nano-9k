`timescale 10ns/1ns
`default_nettype none
`include "../../06_IO_Devices/ILI9341_model.v"

/**
 * LCD_tb: ILI9341 ドライバのテストベンチ
 *
 * - 乱数で埋めた画面メモリを表示させ、パネルモデルに届いた全画素を照合する
 * - 1画面目の途中以降に画面メモリを書き換え、2画面目に反映されることを確認する
 * - 初期化シーケンス、リセットパルス、SPI の違反がないことを確認する
 */
module LCD_tb();

    reg         clk   = 0;
    reg         rst_n = 0;
    wire        lcd_sck, lcd_mosi, lcd_dc, lcd_rst, lcd_cs, done;
    wire [11:0] screen_raddr;
    reg  [15:0] screen_rdata;

    always #1 clk = ~clk;

    LCD #(.SIM(1)) dut (
        .clk(clk), .rst_n(rst_n),
        .lcd_sck(lcd_sck), .lcd_mosi(lcd_mosi),
        .lcd_dc(lcd_dc), .lcd_rst(lcd_rst), .lcd_cs(lcd_cs),
        .done(done),
        .screen_raddr(screen_raddr), .screen_rdata(screen_rdata)
    );

    ILI9341_model panel(
        .sck(lcd_sck), .mosi(lcd_mosi), .dc(lcd_dc), .rst(lcd_rst), .cs(lcd_cs)
    );

    // ----- 画面メモリ（Memory.v と同じ同期読み出し） -----
    reg [15:0] screen [0:4095];
    always @(posedge clk) screen_rdata <= screen[screen_raddr];

    integer i, x, y;
    integer fail = 0;
    reg [15:0] word, expected;

    task fill_random;
        for (i = 0; i < 4096; i = i + 1) screen[i] = $random;
    endtask

    // 先頭 rows 行の画素を画面メモリと照合する
    task check_image;
        input integer rows;
        for (y = 0; y < rows; y = y + 1)
            for (x = 0; x < 240; x = x + 1) begin
                word     = (y < 256) ? screen[y * 16 + x / 16] : 16'h0000;
                expected = word[x % 16] ? 16'h0000 : 16'hFFFF;
                if (panel.gram[y * 240 + x] !== expected) begin
                    if (fail < 10)
                        $display("FAIL [pixel x=%0d y=%0d]: expected=%04h got=%04h",
                                 x, y, expected, panel.gram[y * 240 + x]);
                    fail = fail + 1;
                end
            end
    endtask

    // ----- 初期化シーケンス（SWRESET .. RAMWR） -----
    reg [8:0] init_seq [0:17];
    initial begin
        init_seq[ 0] = 9'h001; init_seq[ 1] = 9'h011;                         // SWRESET, SLPOUT
        init_seq[ 2] = 9'h03A; init_seq[ 3] = 9'h155;                         // COLMOD 16bpp
        init_seq[ 4] = 9'h036; init_seq[ 5] = 9'h148; init_seq[ 6] = 9'h029;  // MADCTL, DISPON
        init_seq[ 7] = 9'h02A; init_seq[ 8] = 9'h100; init_seq[ 9] = 9'h100;  // CASET 0..239
        init_seq[10] = 9'h100; init_seq[11] = 9'h1EF;
        init_seq[12] = 9'h02B; init_seq[13] = 9'h100; init_seq[14] = 9'h100;  // PASET 0..319
        init_seq[15] = 9'h101; init_seq[16] = 9'h13F;
        init_seq[17] = 9'h02C;                                                // RAMWR
    end

    reg rst_low_seen = 0;
    always @(negedge lcd_rst) rst_low_seen = 1;

    initial begin
        $dumpfile("LCD_tb.vcd");
        $dumpvars(0, LCD_tb);
        $display("------------------------");
        $display("Testbench: LCD (ILI9341 driver)");

        fill_random();
        #10 rst_n = 1;

        // 波形は初期化と最初の数行だけ残す（全画面だと巨大になるため）
        wait (panel.n_pixels == 500);
        $dumpoff;

        // 1画面目
        wait (panel.frames == 1);
        if (done !== 1'b0) begin $display("FAIL [done]: high too early"); fail = fail + 1; end
        check_image(320);
        for (i = 0; i < 18; i = i + 1)
            if (panel.log[i] !== init_seq[i]) begin
                $display("FAIL [init byte %0d]: expected=%03h got=%03h", i, init_seq[i], panel.log[i]);
                fail = fail + 1;
            end

        // 2画面目: 書き換えた内容が反映される
        fill_random();
        wait (panel.n_pixels == 240 * 40);
        if (done !== 1'b1) begin $display("FAIL [done]: not high after frame 1"); fail = fail + 1; end
        check_image(40);

        if (!rst_low_seen || !lcd_rst) begin $display("FAIL [reset pulse]"); fail = fail + 1; end
        if (panel.error) begin $display("FAIL [SPI protocol]"); fail = fail + 1; end

        if (fail == 0) $display("passed");
        else           $display("%0d failures", fail);
        $display("------------------------");
        $finish;
    end

    // タイムアウトガード
    initial begin
        #20_000_000;
        $display("FAIL [timeout]");
        $finish;
    end

endmodule
