// Single-clock ISP. The white-balanced linear stream drives the classifiers,
// the independently graded stream drives the screen and optional thumbnail.
module oracle_color(
    input wire clk,rst_n,input wire [4:0] token,input wire [23:0] sensor,
    input wire [31:0] stamp,input wire [21:0] wb_control,input wire [15:0] sample_xy,
    input wire [31:0] grade,input wire boost,registered_table,
    input wire arm_page,updated,input wire [39:0] bounds,input wire glare_cmd,input wire [1:0] glare_value,
    output wire map_ready,taking,allowed,map_view,clipped,
    output wire [11:0] hot,output wire [7:0] reflection,
    output wire [4:0] tags,output wire [23:0] analysis,output reg [23:0] image,
    output wire [43:0] status,output wire [7:0] edge_strength,output wire [9:0] corrected_tiles
);
    wire [4:0] smoothed_tag;
    wire [23:0] smoothed;
    reg [31:0] opt;
    reg [1:0] style;
    always @(posedge clk or negedge rst_n)
        if(!rst_n)begin opt<=32'h06808080;style<=1;end
        else if(token[3])begin opt<=grade;style<=boost?2'd2:grade[27:26];end
    // Compare unsaturated Sobel magnitudes along the dominant normal.
    // Retain one peak across a plateau, not both sides of every transition.
    wire [11:0] slope,middle;
    wire [10:0] upper;
    wire [4:0] clean_tags;
    wire [23:0] clean_rgb;
    reg [11:0] peak,left;
    reg [10:0] up,down;
    reg [7:0] gradient;
    vision_delay #(.WIDTH(12),.CYCLES(1344)) grad1(clk,rst_n,slope,middle);
    vision_delay #(.WIDTH(11),.CYCLES(1344)) grad2(clk,rst_n,middle[10:0],upper);
    vision_delay #(.WIDTH(29),.CYCLES(1346)) aligned(clk,rst_n,
        {clean_tags,clean_rgb},{smoothed_tag,smoothed});
    wire [10:0] before_g=peak[11]?left[10:0]:up;
    wire [10:0] after_g=peak[11]?middle[10:0]:down;
    wire supported=before_g>=peak[10:2] || after_g>=peak[10:2];
    always @(posedge clk) begin
        peak<=middle;left<=peak;up<=upper;down<=slope[10:0];
        gradient<=peak[10:0]>before_g && peak[10:0]>=after_g && supported?
                  (|peak[10:9]?8'd255:peak[8:1]):8'd0;
    end
    // Match gain (3), reflection (1), and tone/grade (6).
    vision_delay #(.WIDTH(8),.CYCLES(10)) edge_pipe(clk,rst_n,gradient,edge_strength);
    oracle_filter noise(clk,rst_n,opt[25:24],opt[28],token,sensor,clean_tags,clean_rgb,slope);
    function [7:0] floor_black;
        input [7:0] v;begin floor_black=v<16?0:v-8'd16;end
    endfunction
    wire [23:0] linear={floor_black(smoothed[23:16]),floor_black(smoothed[15:8]),floor_black(smoothed[7:0])};
    wire [9:0] gr,gb;
    wire [15:0] votes;
    wire [7:0] average;
    oracle_neutral meter(clk,rst_n,smoothed_tag[4],smoothed_tag[3],linear,stamp,registered_table,
        (arm_page || map_ready) && wb_control[21:20]==0?{2'd1,wb_control[19:0]}:wb_control,
        sample_xy,gr,gb,votes,average);
    assign status={votes,average,gr,gb};
    reg [23:0] data0,balanced;
    reg [17:0] rp,bp;
    reg [7:0] g1;
    function [7:0] q8;
        input [17:0] v;
        reg [18:0] rounded;
        begin rounded={1'b0,v}+128;q8=|rounded[18:16]?255:rounded[15:8];end
    endfunction
    always @(posedge clk)begin
        data0<=linear;
        rp<=data0[23:16]*gr;bp<=data0[7:0]*gb;g1<=data0[15:8];
        balanced<={q8(rp),g1,q8(bp)};
    end
    wire [23:0] tone,compensated;
    wire [4:0] ref_tags,gtags;
    wire invalid;wire [7:0] veil;
    oracle_reflection reference_field(clk,rst_n,gtags,balanced,registered_table,arm_page,
        updated,bounds,glare_cmd,glare_value,compensated,ref_tags,invalid,veil,map_ready,taking,allowed,map_view,hot,corrected_tiles);
    // Compare matched pixels from this frame, without changing analysis.
    reg [23:0] original;
    reg [9:0] column;
    always @(posedge clk)begin
        original<=balanced;
        if(ref_tags[3])column<=1;
        else if(ref_tags[4])column<=column+1'b1;
    end
    wire [23:0] display_input=map_view && (ref_tags[3] || !column[9])?original:compensated;
    genvar c;
    generate for(c=0;c<3;c=c+1)begin: gamma
        oracle_curve lut(clk,{style,display_input[c*8+:8]},tone[c*8+:8]);
    end endgenerate
    wire [9:0] ysum={2'b0,tone[23:16]}+{1'b0,tone[15:8],1'b0}+tone[7:0]+2;
    reg [7:0] luma,y2;
    reg [23:0] rgb0;
    reg signed [17:0] chroma[0:2];
    reg signed [11:0] mixed[0:2];
    reg signed [20:0] scaled[0:2];
    reg [7:0] brightness,contrast,saturation;
    function [7:0] limit;
        input signed [21:0] v;
        begin limit=v<0?0:v>255?255:v[7:0];end
    endfunction
    integer i;
    always @(posedge clk)begin
        brightness<=opt[23:16];contrast<=opt[15:8];saturation<=opt[7:0];
        luma<=ysum[9:2];rgb0<=tone;y2<=luma;
        for(i=0;i<3;i=i+1)begin
            chroma[i]<=($signed({1'b0,rgb0[i*8+:8]})-$signed({1'b0,luma}))*$signed({1'b0,saturation});
            mixed[i]<=$signed({4'd0,y2})+((chroma[i]+18'sd64)>>>7)-12'sd128;
            scaled[i]<=mixed[i]*$signed({1'b0,contrast});
            image[i*8+:8]<=limit(((scaled[i]+21'sd64)>>>7)+$signed({1'b0,brightness}));
        end
    end
    // 3 clocks black/gains, 1 curve, 5 colour controls.
    vision_delay #(.WIDTH(5),.CYCLES(3)) t0(clk,rst_n,smoothed_tag,gtags);
    vision_delay #(.WIDTH(38),.CYCLES(6)) t1(clk,rst_n,{ref_tags,compensated,invalid,veil},{tags,analysis,clipped,reflection});
endmodule
