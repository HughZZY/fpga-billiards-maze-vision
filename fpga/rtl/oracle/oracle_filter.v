// Centred 3x3 binomial kernel, one RGB888 sample/clock after DDR.
// Keep texture at edges. Use a joint decision for all three colour channels.
// At the frame border fall back to the centre sample. HTOTAL includes blank.
module oracle_filter #(parameter HTOTAL=1344)(
    input wire clk,rst_n,input wire [1:0] strength_sel,input wire sharpen,
    input wire [4:0] token,input wire [23:0] pixel,
    output wire [4:0] out_token,output reg [23:0] filtered,output reg [11:0] gradient
);
    // token={de,sof,eol,hs,vs}. Delays include the horizontal blanking.
    wire [4:0] middle;
    wire [23:0] mid,above;
    wire upper_valid;
    vision_delay #(.WIDTH(29),.CYCLES(HTOTAL)) row1(clk,rst_n,{token,pixel},{middle,mid});
    vision_delay #(.WIDTH(25),.CYCLES(HTOTAL)) row2(clk,rst_n,{middle[4],mid},{upper_valid,above});
    reg [4:0] tag;
    reg [71:0] prev,center;
    reg [2:0] valid;
    wire [71:0] right={above,mid,pixel};
    reg [9:0] h[0:8];
    reg [23:0] src_a,src_b,src_c,src_d;
    reg [7:0] blur[0:2];
    reg signed [8:0] detail[0:2],hold_detail[0:2];
    reg use_a,use_b,use_c,use_d;
    reg quiet0,quiet1;
    wire [8:0] abs_r=detail[2][8]?-detail[2]:detail[2];
    wire [8:0] abs_g=detail[1][8]?-detail[1]:detail[1];
    wire [8:0] abs_b=detail[0][8]?-detail[0]:detail[0];
    // Modes: bypass, light, adaptive and stronger chroma-noise control.
    wire [7:0] limit=strength_sel==3?8'd36:strength_sel==2?8'd21:8'd12;
    function [7:0] clean;
        input [7:0] raw;
        input signed [8:0] d;
        input small_delta,bypass;
        reg signed [10:0] result;
        begin
            result=$signed({3'd0,raw});
            if(!bypass)begin
                if(small_delta)result=result-(strength_sel==1?(d>>>1):d);
                else if(sharpen)result=result+(d>>>2);
            end
            clean=result<0?0:result>255?255:result[7:0];
        end
    endfunction
    // Reuse the same centred window as the denoiser. Both branches take 5 clocks.
    function [7:0] luma;
        input [23:0] v;
        begin luma={2'b0,v[23:18]}+{1'b0,v[15:9]}+{2'b0,v[7:2]};end
    endfunction
    reg [7:0] ul,um,ur,ml,mr,dl,dm,dr;
    reg [9:0] sum_l,sum_r,sum_u,sum_d,dx,dy;
    reg [10:0] mag;
    reg across;
    always @(posedge clk)begin
        ul<=luma(prev[71:48]);um<=luma(center[71:48]);ur<=luma(right[71:48]);
        ml<=luma(prev[47:24]);mr<=luma(right[47:24]);
        dl<=luma(prev[23:0]);dm<=luma(center[23:0]);dr<=luma(right[23:0]);
        sum_l<=ul+{ml,1'b0}+dl;sum_r<=ur+{mr,1'b0}+dr;
        sum_u<=ul+{um,1'b0}+ur;sum_d<=dl+{dm,1'b0}+dr;
        dx<=sum_l>=sum_r?sum_l-sum_r:sum_r-sum_l;
        dy<=sum_u>=sum_d?sum_u-sum_d:sum_d-sum_u;
        mag<=dx+dy;across<=dx>=dy;
        gradient<=!use_d?12'd0:{across,mag};
    end
    integer i;
    always @(posedge clk)begin
        tag<=middle;prev<=center;center<=right;valid<={valid[1:0],upper_valid && middle[4] && token[4]};
        src_a<=center[47:24];src_b<=src_a;src_c<=src_b;src_d<=src_c;
        use_a<=valid[1] && valid[0] && upper_valid && middle[4] && token[4];
        use_b<=use_a;use_c<=use_b;use_d<=use_c;
        for(i=0;i<9;i=i+1)
            h[i]<={2'b0,prev[8*i+:8]}+{1'b0,center[8*i+:8],1'b0}+right[8*i+:8];
        for(i=0;i<3;i=i+1)begin
            blur[i]<=({3'd0,h[i]}+{2'd0,h[i+3],1'b0}+h[i+6]+13'd8)>>4;
            detail[i]<=$signed({1'b0,src_b[8*i+:8]})-$signed({1'b0,blur[i]});
            hold_detail[i]<=detail[i];
            filtered[8*i+:8]<=clean(src_d[8*i+:8],hold_detail[i],quiet0 && quiet1,!use_d || strength_sel==0);
        end
        quiet0<=abs_r<limit && abs_b<limit;
        quiet1<=abs_g<limit;
    end
    vision_delay #(.WIDTH(5),.CYCLES(5)) tags(clk,rst_n,tag,out_token);
endmodule
