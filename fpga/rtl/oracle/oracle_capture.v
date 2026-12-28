// Capture one coherent 128x75 RGB565 thumbnail from the selected video stream.
// Snapshot writes never contend with UART reads. No backpressure to live video.
// Header = 128 bytes, little endian. CRC-CCITT over header and pixels, init FFFF.
module oracle_capture #(
    parameter [7:0] BUILD=8'hb0
)(
    input wire clk, rst_n, de, sof, eol,
    input wire [9:0] x, y, input wire [23:0] pixel,
    input wire [7:0] mode, seen, keys,
    input wire [31:0] ticks, stamp, key_counts,
    input wire [35:0] exposure, input wire [43:0] wb,
    input wire [23:0] health, input wire [671:0] app,
    input wire ready, output wire send, output reg [7:0] data,
    input wire [1:0] painted, input wire [23:0] backdrop
);
    reg [31:0] frame_id, previous_stamp, unique_frames;
    reg [15:0] errors;
    reg armed;
    wire bad_pixel = (armed && de && (eol!=(x==1023))) || (sof && !de);
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin frame_id<=0; unique_frames<=0; previous_stamp<=0; errors<=0; armed<=0; end
        else begin
            if(sof) begin
                armed<=1;
                frame_id<=frame_id+1'b1;
                if(stamp!=previous_stamp) unique_frames<=unique_frames+1'b1;
                previous_stamp<=stamp;
            end
            if(bad_pixel && !(&errors)) errors<=errors+1'b1;
        end
    end
    reg [15:0] snapshot [0:9599];
    reg [15:0] q;
    reg [1023:0] header;
    reg grabbing, active, compact, plane;
    wire [14:0] payload_end=compact?15'd128:plane?15'd28928:15'd19328;
    reg [14:0] pos;
    wire [14:0] offset=pos-15'd128;
    wire [13:0] index={y[9:3],x[9:3]};
    wire sample = de && (x[2:0]==4) && (y[2:0]==4) && y<600;
    // LABP appends the 256x150 two-bit line raster, four adjacent cells
    // per byte, leftmost first in bits 1:0. Both planes share a frame/CRC.
    reg [7:0] lines [0:9599];
    reg [7:0] line_byte;
    reg [5:0] group_bits;
    wire [13:0] line_offset=pos-15'd19328;
    wire [23:0] background=plane && |painted ? backdrop : pixel;
    always @(posedge clk) begin
        if(grabbing && sample) snapshot[index]<={background[23:19],background[15:10],background[7:3]};
        if(grabbing && plane && de && x[1:0]==2 && y[1:0]==2 && y<600)begin
            group_bits<={painted,group_bits[5:2]};
            if(x[3:2]==3) lines[{y[9:2],x[9:4]}]<={painted,group_bits};
        end
        if(active && plane && pos>=19328 && pos<28928)line_byte<=lines[line_offset];
        if(active && !compact && pos>=128 && pos<19328) q<=snapshot[offset[14:1]];
    end
    reg [15:0] crc;
    function [15:0] crc_byte;
        input [15:0] prior;
        input [7:0] value;
        integer k;
        reg [15:0] c;
        begin
            c=prior^{value,8'b0};
            for(k=0;k<8;k=k+1) c=c[15]?((c<<1)^16'h1021):(c<<1);
            crc_byte=c;
        end
    endfunction
    assign send=active && ready;
    always @* begin
        if(pos<128) data=header[7:0];
        else if(pos<payload_end) data=pos>=19328?line_byte:(pos[0]?q[15:8]:q[7:0]);
        else data=pos[0]?crc[15:8]:crc[7:0];
    end
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin grabbing<=0; active<=0; compact<=0; plane<=0; pos<=0; crc<=16'hffff; end
        else if(!active) begin
            if(sof) begin
                compact<=mode[2];
                plane<=mode[3] && !mode[2];
                grabbing<=!mode[2];
                if(mode[2]) begin active<=1; pos<=0; crc<=16'hffff; end
                header<={app,key_counts,health,4'b0,wb,4'b0,exposure,errors,unique_frames,
                          stamp,ticks,frame_id,keys,seen,mode,BUILD,mode[2]?32'h4d42414c:mode[3]?32'h5042414c:32'h4342414c};
            end
            if(grabbing && de && eol && y==599) begin
                active<=1; grabbing<=0; pos<=0; crc<=16'hffff;
            end
        end else if(send) begin
            if(pos<128) header<={8'd0,header[1023:8]};
            if(pos<payload_end) crc<=crc_byte(crc,data);
            if(pos==payload_end+1'b1) active<=0;
            pos<=pos+1'b1;
        end
    end
endmodule
