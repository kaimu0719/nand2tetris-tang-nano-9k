/**
 * LCD: ILI9341 ドライバ（MSP2807 / Tang Nano 9K）
 *
 * 27 MHz システムクロックから 4-line SPI で MSP2807（ILI9341, 240×320）を制御し、
 * Hack の画面メモリ（256×256, 1bpp）を白黒で表示し続ける。
 *
 * 画面メモリの読み出し（同期読み出し、1サイクル遅延）:
 *   screen_raddr = {y[7:0], x[7:4]}（1行16ワード）
 *   screen_rdata の bit x[3:0] がその画素（bit0 が左端、1=黒、0=白）
 * LCD の幅は 240 なので右端16列は表示されず、y=256..319 は白で埋める。
 *
 * 1画面描き終えるたびに CASET から送り直し、次の画面を描く（約5画面/秒）。
 * done は最初の1画面を描き終えると 1 になり、以後 1 のまま。
 *
 * SPI Mode 0（CPOL=0, CPHA=0）/ MSB ファースト / 8bit ずつ送信
 * SCK = clk / 4 = 6.75 MHz（ILI9341 書き込み上限 10 MHz 内に収める）
 *
 * DCX 論理:
 *   lcd_dc = 0 → コマンド
 *   lcd_dc = 1 → データ／パラメータ
 *
 * SIM=1 にすると待機時間（RESET, SWRESET, SLPOUT 後の待機）を
 * 短縮してシミュレーションを高速化する。
 */
`default_nettype none

module LCD #(
    parameter SIM = 0
) (
    input  wire clk,        // 27 MHz
    input  wire rst_n,      // 非同期アクティブ Low リセット
    output reg  lcd_sck,
    output reg  lcd_mosi,
    output reg  lcd_dc,
    output reg  lcd_rst,
    output reg  lcd_cs,
    output reg  done,       // 最初の1画面の描画完了で 1

    // 画面メモリの読み出しポート
    output wire [11:0] screen_raddr,
    input  wire [15:0] screen_rdata
);

    // ===== タイミング定数（27 MHz 基準） =====
    localparam [21:0] BOOT_WAIT        = SIM ? 22'd10  : 22'd270;        //  10us
    localparam [21:0] RST_LOW_DURATION = SIM ? 22'd27  : 22'd27_000;     //   1ms
    localparam [21:0] RST_WAIT         = SIM ? 22'd120 : 22'd3_240_000;  // 120ms
    localparam [21:0] SWRESET_WAIT     = SIM ? 22'd5   : 22'd135_000;    //   5ms
    localparam [21:0] SLPOUT_WAIT      = SIM ? 22'd120 : 22'd3_240_000;  // 120ms

    // ===== コマンド／パラメータ ROM =====
    // [10:9] = 後続待機コード (00:なし, 01:5ms, 10:120ms)
    // [8]    = DC (0:コマンド, 1:データ)
    // [7:0]  = 送信バイト
    localparam ROM_DEPTH = 18;
    localparam [4:0] ROM_FRAME_START = 5'd7; // CASET（2画面目以降はここから）
    reg [10:0] cmd_rom [0:ROM_DEPTH-1];

    initial begin
        cmd_rom[ 0] = {2'b01, 1'b0, 8'h01}; // SWRESET → wait 5ms
        cmd_rom[ 1] = {2'b10, 1'b0, 8'h11}; // SLPOUT  → wait 120ms
        cmd_rom[ 2] = {2'b00, 1'b0, 8'h3A}; // COLMOD
        cmd_rom[ 3] = {2'b00, 1'b1, 8'h55}; //   16bpp (RGB565)
        cmd_rom[ 4] = {2'b00, 1'b0, 8'h36}; // MADCTL
        cmd_rom[ 5] = {2'b00, 1'b1, 8'h48};
        cmd_rom[ 6] = {2'b00, 1'b0, 8'h29}; // DISPON
        cmd_rom[ 7] = {2'b00, 1'b0, 8'h2A}; // CASET
        cmd_rom[ 8] = {2'b00, 1'b1, 8'h00};
        cmd_rom[ 9] = {2'b00, 1'b1, 8'h00};
        cmd_rom[10] = {2'b00, 1'b1, 8'h00};
        cmd_rom[11] = {2'b00, 1'b1, 8'hEF}; //   239
        cmd_rom[12] = {2'b00, 1'b0, 8'h2B}; // PASET
        cmd_rom[13] = {2'b00, 1'b1, 8'h00};
        cmd_rom[14] = {2'b00, 1'b1, 8'h00};
        cmd_rom[15] = {2'b00, 1'b1, 8'h01};
        cmd_rom[16] = {2'b00, 1'b1, 8'h3F}; //   319
        cmd_rom[17] = {2'b00, 1'b0, 8'h2C}; // RAMWR
    end

    // ===== トップレベル FSM =====
    localparam [3:0] S_BOOT       = 4'd0;  // 起動直後 lcd_rst=High で安定化
    localparam [3:0] S_RESET_LOW  = 4'd1;
    localparam [3:0] S_RESET_HIGH = 4'd2;
    localparam [3:0] S_ROM_LOAD   = 4'd3;
    localparam [3:0] S_ROM_BUSY   = 4'd4;
    localparam [3:0] S_ROM_WAIT   = 4'd5;
    localparam [3:0] S_ROM_NEXT   = 4'd6;
    localparam [3:0] S_PIXEL_READ = 4'd7;  // 画面メモリの読み出し待ち
    localparam [3:0] S_PIXEL_LOAD = 4'd8;
    localparam [3:0] S_PIXEL_BUSY = 4'd9;

    reg [3:0]  state;
    reg [4:0]  rom_idx;
    reg [21:0] wait_cnt;
    reg [21:0] wait_target;

    // ===== 描画位置と画素 =====
    localparam [7:0] X_LAST = 8'd239;
    localparam [8:0] Y_LAST = 9'd319;

    reg [7:0] x;
    reg [8:0] y;
    reg       low_byte;     // 0=上位バイト, 1=下位バイト
    reg       black;        // 送信中の画素の色（上位・下位で同じ値を使う）

    assign screen_raddr = {y[7:0], x[7:4]};
    wire pixel_black = !y[8] && screen_rdata[x[3:0]]; // y>=256 は白

    // ===== 下位 FSM（1バイト SPI 送信） =====
    localparam [1:0] B_IDLE     = 2'd0;
    localparam [1:0] B_TRANSMIT = 2'd1;
    localparam [1:0] B_DONE_S   = 2'd2;

    reg [1:0] bstate;
    reg       byte_start;     // 1サイクルパルス
    reg [7:0] byte_data;
    reg [4:0] bit_phase;      // 0..31 (8bit × 4cyc/bit)
    reg [7:0] shift;

    // ----- トップレベル FSM -----
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state          <= S_BOOT;
            rom_idx        <= 5'd0;
            wait_cnt       <= 22'd0;
            wait_target    <= 22'd0;
            x              <= 8'd0;
            y              <= 9'd0;
            low_byte       <= 1'b0;
            black          <= 1'b0;
            done           <= 1'b0;
            byte_start     <= 1'b0;
            byte_data      <= 8'd0;
            lcd_rst        <= 1'b1;
            lcd_cs         <= 1'b1;
            lcd_dc         <= 1'b0;
        end else begin
            byte_start <= 1'b0; // デフォルト 0、ロード時のみ 1 サイクル

            case (state)
                S_BOOT: begin
                    lcd_rst <= 1'b1;
                    lcd_cs  <= 1'b1;
                    if (wait_cnt >= BOOT_WAIT) begin
                        wait_cnt <= 22'd0;
                        state    <= S_RESET_LOW;
                    end else begin
                        wait_cnt <= wait_cnt + 22'd1;
                    end
                end

                S_RESET_LOW: begin
                    lcd_rst <= 1'b0;
                    if (wait_cnt >= RST_LOW_DURATION) begin
                        wait_cnt <= 22'd0;
                        state    <= S_RESET_HIGH;
                    end else begin
                        wait_cnt <= wait_cnt + 22'd1;
                    end
                end

                S_RESET_HIGH: begin
                    lcd_rst <= 1'b1;
                    if (wait_cnt >= RST_WAIT) begin
                        wait_cnt <= 22'd0;
                        rom_idx  <= 5'd0;
                        lcd_cs   <= 1'b0;          // 連続送信開始 → CS=Low
                        state    <= S_ROM_LOAD;
                    end else begin
                        wait_cnt <= wait_cnt + 22'd1;
                    end
                end

                S_ROM_LOAD: begin
                    // ROM から 1 エントリ取り出して送信を依頼
                    lcd_dc    <= cmd_rom[rom_idx][8];
                    byte_data <= cmd_rom[rom_idx][7:0];
                    case (cmd_rom[rom_idx][10:9])
                        2'b01:   wait_target <= SWRESET_WAIT;
                        2'b10:   wait_target <= SLPOUT_WAIT;
                        default: wait_target <= 22'd0;
                    endcase
                    byte_start <= 1'b1;
                    state      <= S_ROM_BUSY;
                end

                S_ROM_BUSY: begin
                    if (bstate == B_DONE_S) begin
                        if (wait_target != 22'd0) begin
                            wait_cnt <= 22'd0;
                            state    <= S_ROM_WAIT;
                        end else begin
                            state <= S_ROM_NEXT;
                        end
                    end
                end

                S_ROM_WAIT: begin
                    if (wait_cnt >= wait_target) begin
                        wait_cnt <= 22'd0;
                        state    <= S_ROM_NEXT;
                    end else begin
                        wait_cnt <= wait_cnt + 22'd1;
                    end
                end

                S_ROM_NEXT: begin
                    if (rom_idx == ROM_DEPTH - 1) begin
                        // RAMWR を送り終えた → ピクセルフェーズへ
                        x        <= 8'd0;
                        y        <= 9'd0;
                        low_byte <= 1'b0;
                        state    <= S_PIXEL_READ;
                    end else begin
                        rom_idx <= rom_idx + 5'd1;
                        state   <= S_ROM_LOAD;
                    end
                end

                S_PIXEL_READ: begin
                    // screen_raddr は確定済み。次のサイクルで screen_rdata が有効になる
                    state <= S_PIXEL_LOAD;
                end

                S_PIXEL_LOAD: begin
                    lcd_dc <= 1'b1;
                    // 白=0xFFFF, 黒=0x0000 なので上位・下位バイトは同じ値。
                    // 途中で CPU が書き換えても色が混ざらないよう、上位の送信時に色を決める
                    if (!low_byte) begin
                        black     <= pixel_black;
                        byte_data <= {8{~pixel_black}};
                    end else begin
                        byte_data <= {8{~black}};
                    end
                    byte_start <= 1'b1;
                    state      <= S_PIXEL_BUSY;
                end

                S_PIXEL_BUSY: begin
                    if (bstate == B_DONE_S) begin
                        low_byte <= ~low_byte;
                        state    <= S_PIXEL_READ;
                        if (low_byte) begin
                            if (x != X_LAST) begin
                                x <= x + 8'd1;
                            end else if (y != Y_LAST) begin
                                x <= 8'd0;
                                y <= y + 9'd1;
                            end else begin
                                // 1画面完了 → 書き込み位置を先頭に戻して描き直す
                                done    <= 1'b1;
                                rom_idx <= ROM_FRAME_START;
                                state   <= S_ROM_LOAD;
                            end
                        end
                    end
                end

                default: state <= S_BOOT;
            endcase
        end
    end

    // ----- 下位 FSM: 1バイト SPI 送信（SCK = clk/4） -----
    // bit_phase[1:0] = 00: SCK=0  （MOSI セットアップ済み）
    //                = 01: SCK<=1（次サイクル立ち上がり → スレーブがサンプリング）
    //                = 10: SCK=1
    //                = 11: SCK<=0, MOSI を次のビットへ更新
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            bstate    <= B_IDLE;
            bit_phase <= 5'd0;
            shift     <= 8'd0;
            lcd_sck   <= 1'b0;
            lcd_mosi  <= 1'b0;
        end else begin
            case (bstate)
                B_IDLE: begin
                    lcd_sck <= 1'b0;
                    if (byte_start) begin
                        shift     <= byte_data;
                        bit_phase <= 5'd0;
                        lcd_mosi  <= byte_data[7];   // MSB を最初にセット
                        bstate    <= B_TRANSMIT;
                    end
                end

                B_TRANSMIT: begin
                    bit_phase <= bit_phase + 5'd1;
                    case (bit_phase[1:0])
                        2'b01: lcd_sck <= 1'b1;     // 立ち上がりエッジ
                        2'b11: begin
                            lcd_sck <= 1'b0;        // 立ち下がりエッジ
                            if (bit_phase[4:2] != 3'd7) begin
                                shift    <= {shift[6:0], 1'b0};
                                lcd_mosi <= shift[6];
                            end
                        end
                        default: ;
                    endcase
                    if (bit_phase == 5'd31) begin
                        bstate <= B_DONE_S;
                    end
                end

                B_DONE_S: begin
                    lcd_sck <= 1'b0;
                    bstate  <= B_IDLE;
                end

                default: bstate <= B_IDLE;
            endcase
        end
    end

endmodule
