`timescale 10ns/1ns
`default_nettype none

/**
 * UartTX_tb: 1バイトの波形、連続送信、バッファが埋まったときの動作を確認する
 */
module UartTX_tb();

    // シミュレーション用に BAUD_DIV を小さくする（実機は234）
    localparam BAUD_DIV = 8;

    reg         clk  = 0;
    reg         load = 0;
    reg  [15:0] in   = 0;
    wire        TX;
    wire [15:0] out;

    always #1 clk = ~clk;

    UartTX #(.BAUD_DIV(BAUD_DIV)) dut(
        .clk(clk),
        .load(load),
        .in(in),
        .TX(TX),
        .out(out)
    );

    integer fail = 0;
    integer i;

    // load を1クロックだけ入力する（信号は立ち下がりで変える）
    task write;
        input [7:0] data;
        begin
            in = {8'b0, data}; load = 1;
            @(negedge clk);
            load = 0;
        end
    endtask

    task check_full;
        input expected;
        if (out !== {expected, 15'b0}) begin
            $display("FAIL [out]: got=%h expected bit15=%b", out, expected);
            fail = fail + 1;
        end
    endtask

    // 現在のクロックから始まる10ビットを、全クロックで照合する
    // 送信順: start(0), D0..D7, stop(1)
    task check_frame;
        input [7:0] data;
        reg   [9:0] expected;
        begin
            expected = {1'b1, data, 1'b0};
            for (i = 0; i < 10 * BAUD_DIV; i = i + 1) begin
                if (TX !== expected[i / BAUD_DIV]) begin
                    $display("FAIL [bit%0d]: data=0x%02x got=%b expected=%b",
                             i / BAUD_DIV, data, TX, expected[i / BAUD_DIV]);
                    fail = fail + 1;
                end
                @(negedge clk);
            end
        end
    endtask

    task check_idle;
        repeat (3 * BAUD_DIV) begin
            if (TX !== 1'b1) begin $display("FAIL [idle]: TX is low"); fail = fail + 1; end
            @(negedge clk);
        end
    endtask

    // 1バイトだけ送る
    task send_one;
        input [7:0] data;
        begin
            check_full(0);
            write(data);
            @(negedge clk);     // バッファ → シフトレジスタ
            check_full(0);      // 送信中でも次を受け取れる
            check_frame(data);
            check_idle();
        end
    endtask

    initial begin
        $dumpfile("UartTX_tb.vcd");
        $dumpvars(0, UartTX_tb);

        $display("------------------------");
        $display("Testbench: UartTX");

        @(negedge clk);
        check_idle();
        send_one(8'h41);
        send_one(8'h69);
        send_one(8'hFF);
        send_one(8'h00);
        send_one(8'h55);
        send_one(8'hAA);

        // 送信中に次を予約すると、隙間なく続けて送られる。
        // バッファが埋まっている間の書き込み（0xEE）は無視される。
        write(8'h12);
        @(negedge clk);
        fork
            begin
                check_frame(8'h12);
                check_frame(8'h34);
                check_frame(8'h56);
                check_idle();
            end
            begin
                repeat (5) @(negedge clk);
                write(8'h34);
                check_full(1);
                write(8'hEE);
                check_full(1);
                wait (out[15] === 1'b0);
                @(negedge clk);
                write(8'h56);
                check_full(1);
            end
        join
        check_full(0);

        if (fail == 0) $display("passed");
        $display("------------------------");
        $finish;
    end

endmodule
