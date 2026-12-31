//
// cic - A Cascaded Integrator-Comb filter
//
// Copyright (c) 2008 Alex Shovkoplyas, VE3NEA
// Copyright (c) 2013 Phil Harman, VK6PH
// Copyright (c) 2015 Jeremy McDermond, NH6Z
//
// This library is free software; you can redistribute it and/or
// modify it under the terms of the GNU Library General Public
// License as published by the Free Software Foundation; either
// version 2 of the License, or (at your option) any later version.
// This library is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
// Library General Public License for more details.
// You should have received a copy of the GNU Library General Public
// License along with this library; if not, write to the
// Free Software Foundation, Inc., 51 Franklin St, Fifth Floor,
// Boston, MA  02110-1301, USA.


// 2013 Jan 26	- Modified to accept decimation values from 1-40. VK6APH 
// 2026 Jun 14	- (eu2av-Yurij) Added output saturation limits and simple
//				  round-half-up to prevent wrap-around on full-scale signals.
//				  Convergent rounding was tested but rejected because it cost
//				  ~5k LE and broke timing.

module cic(reset, decimation, clock, in_strobe,  out_strobe, in_data, out_data);

  //design parameters
  parameter STAGES = 6; //  Sections of both Comb and Integrate
  parameter MIN_DECIMATION = 2;  // If MIN = MAX, we are single-rate filter
  parameter MAX_DECIMATION = 40;
  parameter IN_WIDTH = 18;
  parameter OUT_WIDTH = 18;

  // derived parameters
  parameter ACC_WIDTH = IN_WIDTH + (STAGES * $clog2(MAX_DECIMATION));
  
  input [$clog2(MAX_DECIMATION):0] decimation; 
  input reset;
  input clock;
  input in_strobe;
  output reg out_strobe = 0;
reg comb_strobe = 0;

  input signed [IN_WIDTH-1:0] in_data;
  output signed [OUT_WIDTH-1:0] out_data;

  // Saturation limits for the final output width.
  localparam signed [OUT_WIDTH-1:0] MAX_OUT = {1'b0, {(OUT_WIDTH-1){1'b1}}};
  localparam signed [OUT_WIDTH-1:0] MIN_OUT = {1'b1, {(OUT_WIDTH-1){1'b0}}};

//------------------------------------------------------------------------------
//                               control
//------------------------------------------------------------------------------
reg [$clog2(MAX_DECIMATION)-1:0] sample_no = 0;

// Reset the decimation phase on every clock, including when the previous
// stage is idle. Leave the wide arithmetic free running. The receiver masks
// its settling interval while old comb and FIR history is displaced.
wire [$clog2(MAX_DECIMATION):0] period =
    (MIN_DECIMATION == MAX_DECIMATION) ? MAX_DECIMATION[$clog2(MAX_DECIMATION):0] : decimation;
always @(posedge clock) begin
    if (reset) begin
        sample_no <= 0;
        comb_strobe <= 1'b0;
    end else if (in_strobe) begin
        if (sample_no == (period - 1'b1)) begin
            sample_no <= 0;
            comb_strobe <= 1'b1;
        end else begin
            sample_no <= sample_no + 1'b1;
            comb_strobe <= 1'b0;
        end
    end else comb_strobe <= 1'b0;
end

//------------------------------------------------------------------------------
//                                stages
//------------------------------------------------------------------------------

wire signed [ACC_WIDTH-1:0] integrator_data [0:STAGES];
wire signed [ACC_WIDTH-1:0] comb_data [0:STAGES];


assign integrator_data[0] = in_data;
assign comb_data[0] = integrator_data[STAGES];

// Stage two accepts one sample every 5 or more clocks. Its 73-bit sums
// finish one clock later. Delay their consumption, but keep the output
// pipeline aligned to the previous completed comb sample as before.
// The second decimator is fed by the R>=5 first decimator. Even at
// 1536 kHz output this gives 5 * 8 = 40 system clocks between jobs.
localparam SPLIT_SUM = (STAGES == 11 && ACC_WIDTH == 73 && MIN_DECIMATION == 8);
reg comb_late = 0;
always @(posedge clock) comb_late <= !reset && comb_strobe;
wire comb_enable = SPLIT_SUM ? comb_late : comb_strobe;


genvar j;
generate
  for (j=0; j<STAGES; j=j+1)
    begin : cic_stages

    cic_integrator #(.WIDTH(ACC_WIDTH), .SPLIT(SPLIT_SUM ? (j == 0 ? 1 : 2) : 0)) cic_integrator_inst(
      .clock(clock),
      .strobe(in_strobe),
      .in_data(integrator_data[j]),
      .out_data(integrator_data[j+1])
      );


    if (!SPLIT_SUM) begin : parallel_comb
        cic_comb #(ACC_WIDTH) cic_comb_inst(
          .clock(clock),
          .strobe(comb_enable),
          .in_data(comb_data[j]),
          .out_data(comb_data[j+1])
          );
    end
  end
  if (SPLIT_SUM) begin : serial_comb
      cic_comb_shared #(.WIDTH(ACC_WIDTH),.STAGES(STAGES)) shared(
        .clock(clock), .strobe(comb_enable), .in_data(comb_data[0]),
        .out_data(comb_data[STAGES])
      );
  end
endgenerate




//------------------------------------------------------------------------------
//                            output rounding
//------------------------------------------------------------------------------

// Only four bit windows are possible for 5..40, three for 8..32.
// Separate slice selection, signed rounding and saturation. A single
// unsigned rounding bit in the sum would zero-extend negative samples.
localparam LO = $clog2(MIN_DECIMATION);
localparam HI = $clog2(MAX_DECIMATION);
localparam NB = HI - LO + 1;
wire [OUT_WIDTH:0] windows [0:NB-1];
genvar b;
generate
  for (b=0; b<NB; b=b+1) begin : select_window
    localparam MSB = IN_WIDTH + ((LO+b)*STAGES) - 1;
    assign windows[b] = comb_data[STAGES][MSB -: (OUT_WIDTH+1)];
  end
endgenerate

integer idx;
reg [OUT_WIDTH:0] slice;
reg signed [OUT_WIDTH:0] rounded;
reg signed [OUT_WIDTH-1:0] result;
reg valid1 = 0, valid2 = 0;
always @(posedge clock) begin
  // Take the smallest exponent that can represent the decimation.
  slice <= windows[NB-1];
  for (idx=NB-2;idx>=0;idx=idx-1)
    if (decimation <= (1 << (LO+idx))) slice <= windows[idx];
  rounded <= $signed({slice[OUT_WIDTH],slice[OUT_WIDTH:1]})
           + $signed({{OUT_WIDTH{1'b0}},slice[0]});
  result <= (rounded > MAX_OUT) ? MAX_OUT :
            (rounded < MIN_OUT) ? MIN_OUT : rounded[OUT_WIDTH-1:0];
  valid1 <= !reset && comb_strobe;
  valid2 <= !reset && valid1;
  out_strobe <= !reset && valid2;
end
assign out_data = result;
endmodule
