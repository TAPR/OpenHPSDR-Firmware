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


module ip_send (
  input reset,
  input clock,
  input tx_enable,
  output active,

  input [7:0] data_in,
  output [7:0] data_out,
  input is_icmp,
  input [15:0] length,
  input [31:0] local_ip,
  input [31:0] destination_ip
  );
  
  
  
//-----------------------------------------------------------------------------
//                              ip header
//-----------------------------------------------------------------------------
//icmp or udp code
wire [7:0] protocol_code = is_icmp? 8'd1 : 8'd17;


// The header loaded on the last idle cycle is the packet snapshot.
reg [15:0] ip_id = 0;
reg [15:0] total_length;
reg [16:0] src_sum, dst_sum, fixed_sum;
reg [17:0] address_sum, header_sum;
reg [18:0] sum;
reg [16:0] fold;
reg [15:0] checksum;
reg [4:0] first = 0;

//ip header
localparam HDR_LEN = 5'd22;
localparam HI_BIT = HDR_LEN * 8 - 1;
// The length and checksum slots are filled while the EtherType is shifting out.
wire [HI_BIT:0] tx_bits = {16'h0800, 16'h4500, length, ip_id,
                            24'h000080, protocol_code, 16'b0, local_ip, destination_ip};
reg [4:0] byte_no = 0;


//shift register
reg [HI_BIT:0] shift_reg;
assign data_out = shift_reg[HI_BIT -: 8];




//-----------------------------------------------------------------------------
//                            state machine
//-----------------------------------------------------------------------------
localparam false = 1'b0, true = 1'b1;
reg sending = false;

assign active = tx_enable | sending;

  
always @(posedge clock)  
  begin
  //tx data
  // Cycle 1 sees the preloaded header. Reduce pairs, then fold the two carries.
  first <= {first[3:0], active && !sending};
  total_length <= shift_reg[143:128] + 16'd20;
  src_sum <= {1'b0,shift_reg[63:48]} + shift_reg[47:32];
  dst_sum <= {1'b0,shift_reg[31:16]} + shift_reg[15:0];
  fixed_sum <= 17'h0c500 + shift_reg[127:112] + shift_reg[87:80];
  address_sum <= src_sum + dst_sum;
  header_sum <= fixed_sum + total_length;
  sum <= address_sum + header_sum;
  fold <= {1'b0,sum[15:0]} + sum[18:16];
  checksum <= ~(fold[15:0] + {{15{1'b0}},fold[16]});

  if (active) begin
    shift_reg <= {shift_reg[HI_BIT-8:0], data_in};
    // After 2 shifts length occupies [159:144], after 6 checksum is [127:112].
    if (first[0]) shift_reg[159:144] <= total_length;
    if (first[4]) shift_reg[127:112] <= checksum;
  end
  else shift_reg <= tx_bits;
  
  //send while payload is coming
  if (tx_enable) begin byte_no <= HDR_LEN - 5'd1; sending <= true; end
    else if (byte_no == 1) begin
      // Advance the id just before we send the entire packet header
      ip_id[15:0] <= ip_id[15:0] + 16'd1;
      byte_no <= 0;
    end
  //purge shift register
  else if (byte_no != 0) byte_no <= byte_no - 5'd1;
  //done
  else sending <= false;
  end
  
  
endmodule
  
