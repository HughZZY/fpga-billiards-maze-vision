// Frame-synchronous colour moments. Eight independent masks, a shared
// restoring divider and a coherent result bus. Coordinates are camera pixels.
// P0..3 white, amber, cyan and green. P4..7 NW,NE,SW,SE registration marks.
module oracle_measure(
    input wire clk,rst_n,de,sof,input wire [9:0] x,y,input wire [23:0] rgb,
    input wire [7:0] minimum,input wire cue_ring,blocked, input wire [31:0] stamp,
    output reg [383:0] objects,output reg [31:0] measured_stamp,
    output reg commit,output reg [7:0] object_valid,
    output wire [7:0] class_mask,output wire [39:0] bounds,output reg [63:0] extra
);
    wire [7:0] r=rgb[23:16],g=rgb[15:8],b=rgb[7:0];
    wire [7:0] hi=(r>g)?(r>b?r:b):(g>b?g:b);
    wire [7:0] lo=(r<g)?(r<b?r:b):(g<b?g:b);
    wire [8:0] r4={1'b0,r}-{3'd0,r[7:2]};
    wire [8:0] g4={1'b0,g}-{3'd0,g[7:2]};
    wire [8:0] b4={1'b0,b}-{3'd0,b[7:2]};
    wire magenta=r>=minimum && b>=minimum && g<r4 && g<b4 && b>r[7:1] && r>b[7:1];
    // Some sensors produce strongly coloured demosaic pixels at the very
    // first/last rows. Do not feed those border transients to the corner sums.
    wire [3:0] markers=(magenta && x>=6 && y>=6 && x<1018 && y<594)?(4'b0001<<{y>=300,x[9]}):0;
    wire white=lo>=minimum && {1'b0,lo}>=({1'b0,hi}-{3'b0,hi[7:2]}-(cue_ring?hi[7:4]:4'd0));
    // Pool markers use separated hue bands. A dark shaft or cloth cannot
    // contribute a long tail to the object ball's first moment.
    wire [7:0] floor_r=minimum<74?74:minimum;
    wire [7:0] floor_c=minimum>74?74:minimum;
    // Leave a guard band between orange (< 11/16 R) and yellow (>= 3/4 R).
    wire [8:0] orange_hi=r4-{5'd0,r[7:4]};
    wire amber=cue_ring?(r>=floor_r && g<orange_hi && g>r[7:2] && b<g4 && b<r[7:1]):
                         (r>=minimum && g<(r-(r>>4)) && b<g4 && g>r[7:3] && b<r[7:1]);
    wire [9:0] prev_x=objects[9:0],prev_y=objects[25:16];
    wire near_cue=x+11'd24>=prev_x && x<=prev_x+11'd24 && y+11'd24>=prev_y && y<=prev_y+11'd24;
    wire local_rim=cue_ring && object_valid[0] && object_valid[2];
    // Boosting blue also brightens the cloth. In bright pool mode its
    // highlights reach B=100. Apply the floor both on first acquisition
    // and in the local window so they cannot drag the ring off centre.
    wire [7:0] ring_floor=cue_ring && minimum>=90 ? 8'd108 : floor_c;
    wire cyan=b>=ring_floor && g>=floor_c && r<b[7:1] && r<g4 && g>b[7:1] &&
              (local_rim?(near_cue && b>=g):(b>=88 && b>=g+9'd6));
    wire lime=g>=minimum && (cue_ring?r<g[7:1]:r<g4) && b<g[7:1];
    wire yellow=cue_ring && r>=floor_r && g>=floor_r && g>=r4 && r>g[7:1] && b<g[7:1] && b<r[7:1];
    wire blue=cue_ring && b>=floor_r && g<b[7:1] && r<b[7:1];
    wire [9:0] x0=objects[4*48+:10], y0=objects[4*48+16+:10];
    wire [9:0] x1=objects[5*48+:10], y1=objects[5*48+16+:10];
    wire [9:0] x2=objects[6*48+:10], y2=objects[6*48+16+:10];
    wire [9:0] x3=objects[7*48+:10], y3=objects[7*48+16+:10];
    wire [9:0] left=({1'b0,x0}+{1'b0,x2})>>1;
    wire [9:0] right=({1'b0,x1}+{1'b0,x3})>>1;
    wire [9:0] top=({1'b0,y0}+{1'b0,y1})>>1;
    wire [9:0] bottom=({1'b0,y2}+{1'b0,y3})>>1;
    wire calibrated=(&object_valid[7:4]) && right>left+11'd166 && bottom>top+11'd82;
    wire [9:0] lowx=calibrated?left:10'd32,highx=calibrated?right:10'd992;
    wire [9:0] lowy=calibrated?top:10'd32,highy=calibrated?bottom:10'd568;
    assign bounds={highy,lowy,highx,lowx};
    wire roi=x>lowx && x<highx && y>lowy && y<highy;
    // For a pool shot, only accept neutral samples near the most recently
    // measured cyan rim. Distant white reflections cannot move the centroid.
    wire [9:0] ring_x=objects[105:96],ring_y=objects[121:112];
    wire [10:0] rdx=x>ring_x?x-ring_x:ring_x-x,rdy=y>ring_y?y-ring_y:ring_y-y;
    wire useful_white=white && (!cue_ring || (object_valid[2] && rdx<=16 && rdy<=16));
    assign class_mask={markers,roi && !blocked?{lime,cyan,amber,useful_white}:4'd0};
    // A three-pixel run suppresses isolated hot pixels and colour fringing.
    // Keep the centre coordinate aligned with the masks, including markers.
    wire [9:0] instant={roi && !blocked && blue,roi && !blocked && yellow,class_mask};
    reg [9:0] bits,mid_bits,prev_bits,x_mid,y_mid;
    reg mid_de;
    reg [9:0] ax,ay;
    reg clear,eof;
    reg [31:0] prev,frame_stamp;
    reg fresh;
    reg [24:0] sx[0:9],sy[0:9];
    reg [15:0] area[0:9];
    integer k;
    always @(posedge clk) begin
        mid_bits<=de?instant:0;prev_bits<=mid_bits;mid_de<=de;x_mid<=x;y_mid<=y;
        if(mid_de && !x_mid[0] && !y_mid[0])
            bits<=cue_ring?mid_bits & ((prev_bits & instant) | 10'b0011110000):mid_bits;
        else bits<=0;
        ax<=x_mid;ay<=y_mid;clear<=sof;
        eof<=de && x==1023 && y==599;
        for(k=0;k<10;k=k+1) begin
            if(clear) begin sx[k]<=0;sy[k]<=0;area[k]<=0;end
            else if(bits[k] && !area[k][15]) begin
                sx[k]<=sx[k]+ax;sy[k]<=sy[k]+ay;area[k]<=area[k]+1'b1;
            end
        end
    end
    reg [26:0] remx,remy,divisor;
    reg [11:0] qx,qy,bit_sel;
    reg [15:0] n;
    reg [3:0] idx;
    reg [31:0] gold;
    reg [2:0] state;
    // Reuse one temporal filter during the ten sequential divisions. The
    // count is always from this exposure, so a missing ball disappears now.
    wire [11:0] fx,fy;
    wire usable=idx>=8 ? (n>=32 && n<1050) : (n>=5 && n<2400);
    oracle_centroid centres(clk,rst_n,cue_ring,idx,state==3,state==5,
                            usable,qx,qy,fx,fy);
    wire [31:0] item={|n[15:8]?8'hff:n[7:0],fy,fx};
    reg [383:0] work;
    reg [7:0] present;
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            state<=0;prev<=0;fresh<=0;frame_stamp<=0;commit<=0;object_valid<=0;
            measured_stamp<=0;objects<=0;idx<=0;extra<=0;
        end else begin
            commit<=0;
            if(sof) begin fresh<=stamp!=prev && stamp!=0;prev<=stamp;frame_stamp<=stamp;end
            case(state)
                0: if(eof && fresh) begin idx<=0;state<=1;end
                1: begin
                    remx<={sx[idx],2'b0}+(area[idx]>>1);remy<={sy[idx],2'b0}+(area[idx]>>1);divisor<={area[idx],11'd0};
                    n<=area[idx];qx<=0;qy<=0;bit_sel<=2048;state<=2;
                end
                2: begin
                    if(remx>=divisor) begin remx<=remx-divisor;qx<=qx|bit_sel;end
                    if(remy>=divisor) begin remy<=remy-divisor;qy<=qy|bit_sel;end
                    divisor<=divisor>>1;bit_sel<=bit_sel>>1;
                    if(bit_sel==1) state<=3;
                end
                3:state<=4;
                4:state<=5;
                5: begin
                    // Preserve the subpixel remainder in each coordinate's
                    // upper bits for perspective rectification and PC analysis.
                    if(idx<8)begin
                        work<={n,n==0?16'd0:{4'd0,fy[1:0],fy[11:2]},n==0?16'd0:{4'd0,fx[1:0],fx[11:2]},work[383:48]};
                        present<={n>=5 && n<2400,present[7:1]};
                    end
                    if(idx==8)gold<=n>=32 && n<1050?item:0;
                    idx<=idx+1'b1;
                    if(idx==9) begin
                        objects<=work;object_valid<=present;
                        extra<={n>=32 && n<1050?item:32'd0,gold};
                        measured_stamp<=frame_stamp;commit<=1;state<=0;
                    end else state<=1;
                end
            endcase
        end
    end
endmodule

// Quarter-pixel centres, one history slot per mask. Only filter the pool
// ball masks. The cue marker, corners and non-pool scenes stay responsive.
module oracle_centroid(
    input wire clk,rst_n,pool,input wire [3:0] idx,
    input wire compare_now,publish,valid,input wire [11:0] x,y,
    output wire [11:0] fx,fy
);
    reg [25:0] history[0:15];
    reg [25:0] last;
    reg primed;
    wire [11:0] px=last[11:0],py=last[23:12];
    reg [11:0] dx,dy;
    reg repeat_xy,confirm;
    wire tracked=pool && primed && last[25] && valid && (idx<3 || idx>=8);
    // A subpixel wobble stays inside the dead band. Isolated deviations
    // up to 10 pixels get one exposure to confirm. Pass large moves at once.
    wire quiet=dx<4 && dy<4;
    wire suspect=dx<=40 && dy<=40 && !quiet && !last[24];
    assign fx=repeat_xy?px:x;
    assign fy=repeat_xy?py:y;
    always @(posedge clk)begin
        last<=history[idx];
        if(compare_now)begin
            dx<=x>px?x-px:px-x;
            dy<=y>py?y-py:py-y;
        end
        repeat_xy<=tracked && (quiet || suspect);
        confirm<=tracked && suspect;
        if(publish)history[idx]<={valid,confirm,fy,fx};
    end
    always @(posedge clk or negedge rst_n)
        if(!rst_n)primed<=0;
        else if(!pool)primed<=0;
        else if(publish && idx==9)primed<=1;
endmodule
