/*
--------------------------------------------------------------------------------
This library is free software; you can redistribute it and/or
modify it under the terms of the GNU Library General Public
License as published by the Free Software Foundation; either
version 2 of the License, or (at your option) any later version.
This library is distributed in the hope that it will be useful,
but WITHOUT ANY WARRANTY; without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
Library General Public License for more details.
You should have received a copy of the GNU Library General Public
License along with this library; if not, write to the
Free Software Foundation, Inc., 51 Franklin St, Fifth Floor,
Boston, MA  02110-1301, USA.
--------------------------------------------------------------------------------
*/


//------------------------------------------------------------------------------
//           Copyright (c) 2008 Alex Shovkoplyas, VE3NEA
//------------------------------------------------------------------------------

//------------------------------------------------------------------------------
//           Copyright (c) 2013,2015 Phil Harman, VK6(A)PH 
//------------------------------------------------------------------------------

// 2013 Jan 26 - varcic now accepts 2...40 as decimation and CFIR
//               replaced with Polyphase FIR - VK6APH
// 2015 Apr 20 - cic now by Jeremy McDermond, NH6Z
//					- single polyphase FIR Filter
//      Jul 25 - add reset to CORDIC, CIC and FIR for Sync operation
//05/05/2026//eu2av//========================================================
// Module: tPDF_dither_22bit
//14/06/2026//eu2av-Yurij//=================================================
// - Registered rate0/rate1 (sample_rate decoder outputs) to break the long
//   combinational path from the C&C CDC output to the CIC control logic.
//   This was required to close timing after adding CIC output saturation.
// - rate0 widened to [6:0] earlier to match the 7-bit CIC decimation port.
//=============================================================

module receiver2(
  input reset,
  input clock,                  //122.88 MHz
  input [31:0] frequency,
  input [15:0] sample_rate,
  output out_strobe,
  input signed [15:0] in_data,
  output signed [23:0] out_data_I,
  output signed [23:0] out_data_Q
  );

// Keep ADC selection, frequency and reset at the same pipeline depth.
(* dont_merge, maxfan = 80 *) reg local_reset = 1'b1;
reg [31:0] local_frequency;
(* dont_merge *) reg [4:0] rate_hit;
reg signed [15:0] local_in_data;
always @(posedge clock) begin
    local_reset <= reset;
    local_frequency <= frequency;
    rate_hit <= {sample_rate == 16'd1536, sample_rate == 16'd768,
                 sample_rate == 16'd384, sample_rate == 16'd192, sample_rate == 16'd96};
    local_in_data <= in_data;
end

wire signed [21:0] cordic_outdata_I;
wire signed [21:0] cordic_outdata_Q;

// [1.2] Wires for dithered CORDIC output (22-bit)
wire signed [21:0] cordic_dithered_I;
wire signed [21:0] cordic_dithered_Q;

reg [6:0] rate0;
reg [5:0] rate1;
reg [6:0] rate0_next;   // combinational decoder output
reg [5:0] rate1_next;

//------------------------------------------------------------------------------
//                               cordic
//------------------------------------------------------------------------------

cordic cordic_inst(
  .reset(local_reset),
  .clock(clock),
  .in_data(local_in_data),             //16 bit
  .frequency(local_frequency),         //32 bit
  .out_data_I(cordic_outdata_I), //22 bit
  .out_data_Q(cordic_outdata_Q)
  );

//------------------------------------------------------------------------------
// [1.2] TPDF Dither insertion (after CORDIC, before first CIC)
//------------------------------------------------------------------------------
// Breaks up quantization correlation before decimation
tPDF_dither_22bit dither_I(
   .clock(clock), 
   .reset(local_reset),
   .in_data(cordic_outdata_I), 
   .out_data(cordic_dithered_I)
);

tPDF_dither_22bit dither_Q(
   .clock(clock), 
   .reset(local_reset),
   .in_data(cordic_outdata_Q), 
   .out_data(cordic_dithered_Q)
);
  
//------------------------------------------------------------------------------
// Select CIC decimation rates based on local_sample_rate
//------------------------------------------------------------------------------
// Combinational decoder produces the next rate values...
always @ (*)
begin
	case (rate_hit)
	 5'd0: begin rate0_next = 7'd40; rate1_next = 6'd32; end
	 5'd1: begin rate0_next = 7'd20; rate1_next = 6'd32; end
	 5'd2: begin rate0_next = 7'd10; rate1_next = 6'd32; end
	 5'd4: begin rate0_next = 7'd5;  rate1_next = 6'd32; end
	 5'd8: begin rate0_next = 7'd5;  rate1_next = 6'd16; end
	 5'd16: begin rate0_next = 7'd5;  rate1_next = 6'd8;  end
  default: begin rate0_next = 7'd40; rate1_next = 6'd32; end
	endcase
end

// ...registered to break the long combinational path from the C&C local_sample_rate
// CDC output to the CIC control logic.
always @ (posedge clock)
begin
	if (local_reset) begin
		rate0 <= 7'd40;
		rate1 <= 6'd32;
	end else begin
		rate0 <= rate0_next;
		rate1 <= rate1_next;
	end
end
  
//------------------------------------------------------------------------------
// Receive CIC filters followed by FIR filter
//------------------------------------------------------------------------------
// Match the second stage's rate to the first stage's three output registers.
reg [5:0] rate_d1, rate_d2, rate_d3;
always @(posedge clock) begin
    rate_d1 <= rate1;
    rate_d2 <= rate_d1;
    rate_d3 <= rate_d2;
end
// Isolate the dither sum from the first integrator carry chain.
reg signed [21:0] sample_i, sample_q;
reg [6:0] rate0_q;
reg [5:0] rate1_q;
always @(posedge clock) begin
    sample_i <= cordic_dithered_I;
    sample_q <= cordic_dithered_Q;
    rate0_q <= rate0;
    rate1_q <= rate_d3;
end

// All DDCs and the DAC reference share clock and reset. Every supported
// output period (80, 160, 320, 640, 1280, 2560 clocks) divides 2560.
// A DDC changing rate can rejoin an unchanged channel on this grid.
// Do not restart the tuning oscillator or disturb other DDCs on a rate edit.
localparam [11:0] LAST_TICK = 12'd2559;
reg [11:0] grid_count = 0;
reg [4:0] previous_rate = 0;
(* dont_merge, maxfan = 64 *) reg filter_reset = 1'b1;
always @(posedge clock) begin
    if (local_reset || grid_count == LAST_TICK)
        grid_count <= 0;
    else
        grid_count <= grid_count + 1'b1;
    previous_rate <= rate_hit;
    // Allow the pipelined rate decoder to fill on a common Run restart.
    // On a live rate change, wait for the next matching tick.
    if (local_reset || rate_hit != previous_rate)
        filter_reset <= 1'b1;
    else if (grid_count == 12'd7)
        filter_reset <= 1'b0;
end

wire decimA_avail, decimB_avail;
wire signed [17:0] decimA_real;
wire signed [17:0] decimA_imag;
wire signed [23:0] decimB_real, decimB_imag;

wire cic_outstrobe_2;
wire signed [23:0] cic_outdata_I2;
wire signed [23:0] cic_outdata_Q2;

//I channel - [1.2] Use dithered input instead of direct CORDIC output
cic #(.STAGES(3), .MIN_DECIMATION(5), .MAX_DECIMATION(40), .IN_WIDTH(22), .OUT_WIDTH(18))
 cic_inst_I2(.reset(filter_reset),
			 .decimation(rate0_q),
			 .clock(clock), 
			 .in_strobe(1'b1),
			 .out_strobe(decimA_avail),
			 .in_data(sample_i),  // [1.2] Changed from cordic_outdata_I
			 .out_data(decimA_real)
			 );
			 
//Q channel - [1.2] Use dithered input
cic #(.STAGES(3), .MIN_DECIMATION(5), .MAX_DECIMATION(40), .IN_WIDTH(22), .OUT_WIDTH(18)) 
 cic_inst_Q2(.reset(filter_reset),
			 .decimation(rate0_q),
			 .clock(clock), 
			 .in_strobe(1'b1),
			 .out_strobe(),
			 .in_data(sample_q),  // [1.2] Changed from cordic_outdata_Q
			 .out_data(decimA_imag)
			 );			
			

wire cic_outstrobe_1;
wire signed [22:0] cic_outdata_I1;
wire signed [22:0] cic_outdata_Q1;

cic #(.STAGES(11), .MIN_DECIMATION(8), .MAX_DECIMATION(32), .IN_WIDTH(18), .OUT_WIDTH(24)) 
 varcic_inst_I1(.reset(filter_reset),
			 .decimation(rate1_q),
			 .clock(clock), 
			 .in_strobe(decimA_avail),
			 .out_strobe(decimB_avail),
			 .in_data(decimA_real),
			 .out_data(decimB_real)
			 );
				 

//Q channel
cic #(.STAGES(11), .MIN_DECIMATION(8), .MAX_DECIMATION(32), .IN_WIDTH(18), .OUT_WIDTH(24)) 
 varcic_inst_Q1(.reset(filter_reset),
			 .decimation(rate1_q),
			 .clock(clock), 
			 .in_strobe(decimA_avail),
			 .out_strobe(),
			 .in_data(decimA_imag),
			 .out_data(decimB_imag)
			 );
				 

wire signed [23:0] fir_i, fir_q;
wire fir_valid;
firX2R2 fir3 (filter_reset, clock, decimB_avail, decimB_real, decimB_imag,
             fir_valid, fir_i, fir_q);

// A reset rephases sample counters without resetting thousands of data bits.
// Keep the sample cadence but send zero while both CIC pipelines and the
// 256-tap FIR refill. 160 pairs cover 128 FIR pairs plus 32 for CIC settling.
reg [7:0] settling = 8'd160;
always @(posedge clock) begin
    if (filter_reset)
        settling <= 8'd160;
    else if (fir_valid && settling != 0)
        settling <= settling - 1'b1;
end
assign out_strobe = fir_valid && !filter_reset;
assign out_data_I = (settling == 0) ? fir_i : 24'sd0;
assign out_data_Q = (settling == 0) ? fir_q : 24'sd0;

endmodule


//05/05/2026//eu2av//==============================================================================
// Module: tPDF_dither_22bit
// Description: TPDF dither for 22-bit signed data
//              Adds triangular noise (-4..+4 LSB) to decorrelate quantization
//==============================================================================
module tPDF_dither_22bit(
   input  clock,
   input  reset,
   input  signed [21:0] in_data,   // 22-bit input
   output signed [21:0] out_data   // 22-bit output
);

   reg [7:0] lfsr;
   wire signed [3:0] dither;  // Range -4..+4 (TPDF)

   // 8-bit LFSR (polynomial x^8 + x^6 + x^5 + x^4 + 1)
   // Period = 255 states, sufficient for audio/baseband applications
   always @(posedge clock) begin
      if (reset) 
         lfsr <= 8'b00000001;
      else 
         lfsr <= {lfsr[6:0], lfsr[7] ^ lfsr[5] ^ lfsr[4] ^ lfsr[3]};
   end

   // TPDF generation: difference of two 3-bit uniform sequences
   // Result range: -4 .. +4 (4-bit signed)
   assign dither = $signed(lfsr[7:5]) - $signed(lfsr[2:0]);

   // Add dither to input signal with proper sign extension
   // dither[3] is the sign bit, extend it to match 22-bit width
   assign out_data = in_data + {{18{dither[3]}}, dither[3:0]};

endmodule

