//
//  HPSDR - High Performance Software Defined Radio
//
//  Metis code.
//
//  This program is free software; you can redistribute it and/or modify
//  it under the terms of the GNU General Public License as published by
//  the Free Software Foundation; either version 2 of the License, or
//  (at your option) any later version.
//
//  This program is distributed in the hope that it will be useful,
//  but WITHOUT ANY WARRANTY; without even the implied warranty of
//  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
//  GNU General Public License for more details.
//
//  You should have received a copy of the GNU General Public License
//  along with this program; if not, write to the Free Software
//  Foundation, Inc., 59 Temple Place, Suite 330, Boston, MA  02111-1307  USA


//  Metis code copyright 2010, 2011, 2012, 2013 Alex Shovkoplyas, VE3NEA.


module rgmii_send (
  input  [7:0] data     ,
  input        tx_enable,
  output       active   ,
  input        clock    ,
  //hardware pins
  output [3:0] PHY_TX   ,
  output       PHY_TX_EN,
  input        clock_250,
  output reg   PHY_TX_CLOCK = 0
);


//-----------------------------------------------------------------------------
//                            shift reg
//-----------------------------------------------------------------------------
localparam     PREAMBLE_BYTES = 64'h55555555555555D5;
localparam     PREAMB_LEN     = 4'd8                ;
localparam     HI_BIT         = 8*PREAMB_LEN - 1    ;
reg [HI_BIT:0] shift_reg                            ;
reg [     3:0] bytes_left                           ;






//-----------------------------------------------------------------------------
//                           state machine
//-----------------------------------------------------------------------------
localparam ST_IDLE = 1, ST_SEND = 2, ST_GAP = 4;
reg [2:0]  state   = ST_IDLE                   ;


wire sending = tx_enable | (state == ST_SEND);
assign active = sending | (state == ST_GAP);


always @(posedge clock)
  begin
    if (sending) shift_reg <= {shift_reg[HI_BIT-8:0], data};
    else shift_reg <= PREAMBLE_BYTES;

    case (state)
      ST_IDLE :
        //receiving the first payload byte
        if (tx_enable) state <= ST_SEND;

      ST_SEND :
        //receiving payload data
        if (tx_enable) bytes_left <= PREAMB_LEN - 4'd1;
        //purging shift register
        else if (bytes_left != 0) bytes_left <= bytes_left - 4'd1;
        //starting inter-frame gap
        else begin bytes_left <= 4'd12; state <= ST_GAP; end

      ST_GAP :
        if (bytes_left != 0) bytes_left <= bytes_left - 4'd1;
        else state <= ST_IDLE;
    endcase
  end

//-----------------------------------------------------------------------------
//                             output
//-----------------------------------------------------------------------------
// CV: both edges of the forwarded 125 MHz clock and all data use the
// same 250 MHz PLL counter. The byte tag and data share the same rising
// 125 -> rising 250 transfer. No assumed power-up phase of a toggle divider.
reg [7:0] wire_byte;
reg wire_en = 0, byte_tag = 0;
always @(posedge clock) begin
    wire_byte <= shift_reg[HI_BIT -: 8];
    wire_en <= sending;
    byte_tag <= !byte_tag;
end

reg [8:0] capture_word = 0, saved_word = 0;
reg capture_tag = 0, last_tag = 0, first_half = 0;
reg [4:0] lane = 0, pad_data = 0;
reg lane_is_low = 0, falling_low = 0;
always @(posedge clock_250) begin
    capture_word <= {wire_en,wire_byte};
    capture_tag <= byte_tag;
    saved_word <= capture_word;
    last_tag <= capture_tag;
    first_half <= capture_tag ^ last_tag;
    lane <= {saved_word[8], first_half ? saved_word[3:0] : saved_word[7:4]};
    lane_is_low <= first_half;
    pad_data <= lane;
end
assign {PHY_TX_EN,PHY_TX} = pad_data;
// Change edges between adjacent core registers. Leave the full
// four nanoseconds for routes from the core to all six pad registers.
always @(negedge clock_250) begin
    falling_low <= lane_is_low;
    PHY_TX_CLOCK <= falling_low;
end
endmodule
