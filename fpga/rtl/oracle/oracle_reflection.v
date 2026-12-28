// Spatially calibrated glare subtraction. A black field on the tablet exposes
// the ambient reflection to the camera, with the four fiducials left in place.
// One 64x38 RGB map in on-chip RAM. Bilinear reconstruction uses two vertical
// multiplies per 16 pixels plus a horizontal incremental interpolator.
// A tile in which the reference alone clips cannot recover scene details.
module oracle_reflection(
    input wire clk,rst_n,input wire [4:0] token,input wire [23:0] pixel,
    input wire table_ok,arm_page,updated,input wire [39:0] bounds,
    input wire ctrl,input wire [1:0] control,
    output reg [23:0] corrected,output reg [4:0] tag,
    output reg saturated,output reg [7:0] veil,
    output reg calibrated,acquiring,output wire enabled,view_map,
    output reg [11:0] hot_count,output reg [9:0] corrected_tiles
);
    wire de=token[4],sof=token[3];
    reg [9:0] xx,yy;
    wire [9:0] x=sof?0:xx,y=sof?0:yy;
    always @(posedge clk or negedge rst_n)
        if(!rst_n)begin xx<=0;yy<=0;end
        else if(de)begin xx<=x+1'b1;yy<=x==1023?(y==599?0:y+1'b1):y;end
    reg [39:0] saved;
    reg [1:0] selection;
    reg [1:0] evidence;
    reg latched;
    reg mismatch;
    reg [11:0] clipped;
    reg [9:0] affected;
    reg [1:0] requested;
    wire [9:0] l=saved[9:0],r=saved[19:10],t=saved[29:20],b=saved[39:30];
    function away;
        input [9:0] a,z;
        begin away=a>z+11'd10 || z>a+11'd10;end
    endfunction
    assign enabled=selection!=0;
    assign view_map=selection==3 && calibrated && !arm_page;
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n)begin
            saved<=0;selection<=1;requested<=1;corrected_tiles<=0;calibrated<=0;acquiring<=0;latched<=0;
            hot_count<=0;evidence<=0;mismatch<=0;
        end else begin
            mismatch<=away(l,bounds[9:0]) || away(r,bounds[19:10]) ||
                      away(t,bounds[29:20]) || away(b,bounds[39:30]);
            if(updated)begin
                evidence<={evidence[0],arm_page && table_ok};
                if(!arm_page)latched<=0;
            end
            if(sof)begin
                selection<=requested;
                if(!table_ok || (calibrated && mismatch))begin
                    calibrated<=0;acquiring<=0;hot_count<=0;corrected_tiles<=0;
                    if(requested==3)requested<=1;
                end else if(acquiring)begin
                    calibrated<=arm_page;acquiring<=0;latched<=arm_page;hot_count<=clipped;corrected_tiles<=affected;
                end else if(&evidence && arm_page && !latched && enabled)begin
                    saved<=bounds;acquiring<=1;calibrated<=0;
                end
            end
            // 0 bypass (retain reference), 1 correct, 2 re-arm, 3 same-frame comparison.
            if(ctrl)begin
                requested<=control==2 || (control==3 && !calibrated)?1:control;
                if(control==2)begin
                    corrected_tiles<=0;
                    calibrated<=0;acquiring<=0;latched<=0;evidence<=0;hot_count<=0;
                end
            end
        end
    end
    reg [23:0] map[0:2431];
    reg [23:0] q;
    reg [10:0] sum[0:2];
    wire [23:0] sample={sum[2][10:3],sum[1][10:3],sum[0][10:3]};
    wire [5:0] column=x[9:4];
    wire [9:0] vy=y<8?0:y-8;
    wire [5:0] base_y=vy[9:4];
    wire [5:0] row=base_y==37?37:base_y+x[0];
    wire [5:0] col=column==63?63:column+x[1];
    wire capture=acquiring && de && y[3:0]==7 && x[3:0]==12;
    wire protect=sample[15:8]>180 || sample[23:16]>210 || sample[7:0]>210;
    wire interior=x>l+11'd19 && x+11'd11<r && y>t+11'd15 && y+11'd15<b;
    wire visible_bias=sample[23:16]>=12 || sample[15:8]>=12 || sample[7:0]>=12;
    integer i;
    always @(posedge clk)begin
        q<=map[{row,col}];
        if(capture)map[{y[9:4],column}]<=sample;
        if(sof)begin clipped<=0;affected<=0;end
        else if(capture && interior)begin
            if(protect)clipped<=clipped+1'b1;
            else if(visible_bias && !(&affected))affected<=affected+1'b1;
        end
        for(i=0;i<3;i=i+1)begin
            if(x[3:0]==4)sum[i]<=pixel[8*i+:8];
            else if(x[3:0]<12)sum[i]<=sum[i]+pixel[8*i+:8];
        end
    end
    reg [23:0] top;
    reg signed [13:0] slope[0:2];
    reg [11:0] a[0:2],left[0:2],right[0:2];
    reg signed [17:0] value[0:2];
    reg signed [13:0] step[0:2];
    wire [7:0] vr=value[2][15:8],vg=value[1][15:8],vb=value[0][15:8];
    // At x=8+16k 'value' becomes the reference for column k.
    always @(posedge clk)begin
        if(x[3:0]==1 || x[3:0]==3)top<=q;
        for(i=0;i<3;i=i+1)begin
            slope[i]<=($signed({1'b0,q[i*8+:8]})-$signed({1'b0,top[i*8+:8]}))*$signed({1'b0,vy[3:0]});
            a[i]<={top[i*8+:8],4'b0};
            if(x[3:0]==3)left[i]<=a[i]+slope[i];
            if(x[3:0]==5)right[i]<=a[i]+slope[i];
            if(x[3:0]==7)begin
                step[i]<=$signed({1'b0,right[i]})-$signed({1'b0,left[i]});
                value[i]<={2'b0,left[i],4'b0};
            end else value[i]<=value[i]+step[i];
        end
    end
    // Do not learn the green reference indicators or subtract the corner dots.
    wire inside_map=calibrated && enabled && !arm_page && x>l+11'd15 && x+11'd15<r && y>t+11'd15 && y+11'd15<b;
    wire invalid_cell=(vg>180 || vr>210 || vb>210);
    function [7:0] remove_veil;
        input [7:0] v,dark;
        reg [7:0] bias;
        begin
            bias=dark<5?0:dark-4;
            remove_veil=v>bias?v-bias:0;
        end
    endfunction
    always @(posedge clk)begin
        tag<=token;veil<=inside_map?vg:0;saturated<=inside_map && invalid_cell;
        if(!inside_map)corrected<=pixel;
        else if(invalid_cell)corrected<=pixel;
        else corrected<={remove_veil(pixel[23:16],vr),remove_veil(pixel[15:8],vg),remove_veil(pixel[7:0],vb)};
    end
endmodule
