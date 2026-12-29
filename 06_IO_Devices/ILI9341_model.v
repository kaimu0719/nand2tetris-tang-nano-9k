/**
 * ILI9341_model: LCD パネルの簡易モデル（シミュレーション専用）
 *
 * SPI（Mode 0, MSB ファースト）で届いたコマンドを解釈し、画素を gram に書き込む。
 * 対応コマンド: CASET(2A), PASET(2B), RAMWR(2C)。それ以外は log に記録するだけ。
 */
`default_nettype none

module ILI9341_model(
    input wire sck,
    input wire mosi,
    input wire dc,
    input wire rst,
    input wire cs
);
    reg [15:0] gram [0:240*320-1];

    reg [8:0]  log [0:31];      // 先頭32バイト（[8]=DC, [7:0]=データ）
    integer    n_bytes = 0;     // 受信バイト数
    integer    n_pixels = 0;    // 直近の RAMWR 以降に書かれた画素数
    integer    frames = 0;      // 240×320 画素を書き終えた回数
    reg        error = 0;       // 範囲外への書き込み、または SCK のアイドル違反

    reg [7:0]  shift = 0;
    reg [2:0]  bit_cnt = 0;
    reg [7:0]  cmd = 0;
    integer    n_param = 0;
    reg [31:0] param = 0;
    reg [15:0] xs = 0, xe = 0, ys = 0, ye = 0, px = 0, py = 0;
    wire [7:0] data = {shift[6:0], mosi};

    always @(posedge sck) begin
        if (cs || !rst) error = 1;
        else begin
            shift   <= data;
            bit_cnt <= bit_cnt + 1;
            if (bit_cnt == 7) receive(dc, data);
        end
    end

    // CS=High またはリセットで、送信途中のバイトは破棄される
    always @(posedge cs or negedge rst) bit_cnt <= 0;

    task receive;
        input       is_data;
        input [7:0] b;
        begin
            if (n_bytes < 32) log[n_bytes] = {is_data, b};
            n_bytes = n_bytes + 1;
            if (!is_data) begin
                cmd = b;
                n_param = 0;
                if (b == 8'h2C) begin
                    px = xs; py = ys; n_pixels = 0;
                end
            end else begin
                param = {param[23:0], b};
                n_param = n_param + 1;
                if (cmd == 8'h2A && n_param == 4) {xs, xe} = param;
                if (cmd == 8'h2B && n_param == 4) {ys, ye} = param;
                if (cmd == 8'h2C && n_param == 2) begin
                    n_param = 0;
                    if (px > 239 || py > 319 || py > ye) error = 1;
                    else gram[py * 240 + px] = param[15:0];
                    n_pixels = n_pixels + 1;
                    if (n_pixels == 240 * 320) frames = frames + 1;
                    if (px == xe) begin px = xs; py = py + 1; end
                    else px = px + 1;
                end
            end
        end
    endtask

endmodule
