// Run from source/ with Icarus Verilog.
// iverilog -g2012 -s rx_sync_tb -o rx_sync.vvp ../tests/rx_sync.sv receiver2.v cordic.v cic.v cic_comb.v cic_integrator.v
// vvp rx_sync.vvp
//
// Check the actual two CIC stages at the FIR input. This test only needs
// their strobes, so terminate the FIR ports here without vendor RAMs.
`timescale 1ns/1ps
module firX2R2(input reset, clock, valid, input signed [23:0] i, q,
               output ready, output signed [23:0] out_i, out_q);
    assign ready = valid;
    assign out_i = i;
    assign out_q = q;
endmodule

module rx_sync_tb;
    reg clk = 0, reset = 1;
    reg [15:0] rate_a = 1536, rate_b = 48;
    wire a, b;
    always #4 clk = !clk;
    receiver2 rx_a(reset, clk, 32'h20000000, rate_a, a, 16'd0, , );
    receiver2 rx_b(reset, clk, 32'h20000000, rate_b, b, 16'd0, , );

    task check_pair(input integer period);
        integer n, last, count;
        begin
            // Allow one 48 kHz interval plus the receiver pipeline.
            repeat (3200) @(negedge clk);
            last = -1;
            count = 0;
            for (n = 0; n < 40*period; n = n+1) begin
                @(negedge clk);
                if (a !== b || (a !== 0 && a !== 1))
                    $fatal(1, "DDC phase mismatch at %0d kHz, clock %0d", rate_a, n);
                if (a) begin
                    if (last >= 0 && n-last != period)
                        $fatal(1, "Wrong decimation at %0d kHz", rate_a);
                    count = count + 1;
                    last = n;
                end
            end
            if (count != 40) $fatal(1, "Missing strobe at %0d kHz", rate_a);
        end
    endtask

    initial begin
        repeat (30) @(negedge clk);
        reset = 0;
        repeat (9703) @(negedge clk);
        reset = 1;
        repeat (11322) @(negedge clk);
        rate_a = 192; rate_b = 192; reset = 0;
        check_pair(320); // Two FIR inputs per 192 kHz output sample.

        rate_b = 48;
        repeat (8197) @(negedge clk);
        rate_b = 192; // Rejoin a running channel.
        check_pair(320);

        rate_a = 1536;
        repeat (2570) @(negedge clk);
        rate_b = 1536;
        check_pair(40);
        $display("PASS paired DDC restart and live rate changes");
        $finish;
    end
endmodule
