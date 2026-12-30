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
// 2026 Jun 14 - (eu2av-Yurij)
// - Removed unused cic_comp module (dead code).
// - cic_comb itself unchanged.
//------------------------------------------------------------------------------



module cic_comb( clock, strobe,  in_data,  out_data );

parameter WIDTH = 64;

input clock;
input strobe;
input signed [WIDTH-1:0] in_data;
output reg signed [WIDTH-1:0] out_data;

reg signed [WIDTH-1:0] prev_data = 0;

always @(posedge clock)  
  if (strobe) 
    begin
    out_data <= in_data - prev_data;
    prev_data <= in_data;
    end



endmodule

// (Unused cic_comp module removed during DSP audit.)

// Time-share the second decimator's 11 comb stages. Each RAM word
// holds {previous input, previous output} of one original stage.
// Advance to the next stage using the OLD output. Feeding the newly
// computed difference forward would advance the filter by ten samples.
// Three clocks per stage, plus the input capture. This instance has at
// least 40 clocks between strobes; the full-rate comb above is separate.
module cic_comb_shared #(parameter WIDTH=73, parameter STAGES=11) (
    input clock, input strobe,
    input signed [WIDTH-1:0] in_data,
    output reg signed [WIDTH-1:0] out_data = 0
);
    localparam L=WIDTH/2, AW=$clog2(STAGES);
    localparam [1:0] IDLE=0, LOW=1, HIGH=2, STORE=3;
    reg [1:0] phase = IDLE;
    reg [AW-1:0] index=0;
    wire [AW-1:0] read_index =
        (phase == IDLE || index == STAGES-1) ? {AW{1'b0}} : index + 1'b1;
    (* ramstyle = "M10K" *) reg [2*WIDTH-1:0] history [0:STAGES-1];
    reg [2*WIDTH-1:0] ram_data, ram_q;
    (* preserve *) reg [2*WIDTH-1:0] pair;
    reg [WIDTH-1:0] current;
    reg [L:0] low_diff;
    reg [WIDTH-L-1:0] high_diff;
    wire [WIDTH-1:0] previous = pair[2*WIDTH-1:WIDTH];
    wire [WIDTH-1:0] difference = {high_diff,low_diff[L-1:0]};

    integer k;
    initial for(k=0;k<STAGES;k=k+1) history[k]=0;

    always @(posedge clock) begin
        // Prefetch stage zero in IDLE. In LOW start reading the next
        // stage, in HIGH register the M10K result, in STORE capture it
        // locally. The subtractor never sees a raw RAM output. The old
        // pair is still available to STORE on that same edge.
        ram_data <= history[read_index];
        ram_q <= ram_data;
        pair <= ram_q;
        if (phase == STORE) history[index] <= {current,difference};
        case (phase)
            IDLE: if (strobe) begin
                current <= in_data;
                phase <= LOW;
            end
            LOW: begin
                low_diff <= {1'b0,current[L-1:0]} - {1'b0,previous[L-1:0]};
                phase <= HIGH;
            end
            HIGH: begin
                high_diff <= current[WIDTH-1:L] - previous[WIDTH-1:L] - low_diff[L];
                phase <= STORE;
            end
            STORE: begin
                current <= pair[WIDTH-1:0];
                index <= read_index;
                if (index == STAGES-1) begin
                    out_data <= difference;
                    phase <= IDLE;
                end else phase <= LOW;
            end
        endcase
    end
endmodule
