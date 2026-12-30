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



module cic_integrator( clock, strobe, in_data,  out_data );

parameter WIDTH = 64;
// SPLIT=1 accepts an ordinary input, SPLIT=2 follows a split stage.
// In a chain the upper half of the preceding accumulator is already
// delayed by one clock. The default preserves a full-rate accumulator.
parameter SPLIT = 0;

input clock;
input strobe;
input signed [WIDTH-1:0] in_data;
output reg signed [WIDTH-1:0] out_data = 0;

generate
if (SPLIT == 0) begin : full_rate
    always @(posedge clock)
        if (strobe) out_data <= out_data + in_data;
end else begin : pipelined
    localparam L = WIDTH/2;
    reg carry = 0, finish = 0;
    wire [WIDTH-L-1:0] upper;
    if (SPLIT == 1) begin : head
        reg [WIDTH-L-1:0] saved;
        always @(posedge clock) if (strobe) saved <= in_data[WIDTH-1:L];
        assign upper = saved;
    end else begin : chained
        assign upper = in_data[WIDTH-1:L];
    end
    always @(posedge clock) begin
        finish <= strobe;
        if (strobe)
            {carry,out_data[L-1:0]} <= {1'b0,out_data[L-1:0]} + {1'b0,in_data[L-1:0]};
        if (finish)
            out_data[WIDTH-1:L] <= out_data[WIDTH-1:L] + upper + carry;
    end
end
endgenerate

endmodule
