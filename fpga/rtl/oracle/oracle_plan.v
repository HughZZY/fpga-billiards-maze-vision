// Compute a pocket shot from optical data. Table units: 960 x 480 between
// registration dots, felt x=30..930 y=30..450; ball diameter 36. Angles
// are tenths of degrees, clockwise from east. No access to browser state.
module oracle_plan(
    input wire clk,rst_n,start,freeze,input wire [55:0] normalized,
    input wire observed,input wire [2:0] force_pocket,input wire [7:0] friction,
    output reg ready,output reg [11:0] degrees,cut,output reg [6:0] power,
    output reg [2:0] pocket,output reg [9:0] ghost_x,ghost_y,
    output reg [9:0] cue_x,cue_y,obj_x,obj_y,output reg done,busy,
    input wire rod_start,output reg rod_ok,output reg [11:0] rod_angle
);
    localparam CAND=3,SQUARE=4,LENGTH=5,ROOT=6,
               OFFX=7,DIVX=8,OFFY=9,DIVY=10,VECTOR=11,ANGLE=12,RESULT=13,
               RANK=14,NEXT=15,PUBLISH=16,GEOMETRY=19,LATCH=20,
               SPEED_A=21,SPEED_B=22,SPEED_C=23,SPEED_D=24,SPEED_E=25,SPEED_F=26,SPEED_WAIT=27;
    reg [4:0] state;
    reg [9:0] cx,cy,tx,ty;
    reg [2:0] index,best_id;
    reg [11:0] best_angle,best_cut;
    reg [12:0] best_score;
    reg [6:0] best_power;
    reg [10:0] best_dist,best_ax,best_ay;
    reg [6:0] loss;
    reg [17:0] scaled_distance;
    reg [13:0] energy;
    reg signed [15:0] fine_x,fine_y;
    reg [9:0] best_x,best_y;
    function [9:0] rounded;
        input [13:0] q;
        begin rounded=q[13:4]+q[3];end
    endfunction
    // Signed two's-complement residue relative to the rounded centre.
    reg signed [4:0] subx,suby;
    reg [20:0] num;
    reg [10:0] den;
    reg kick;
    wire finish;
    wire [20:0] answer;
    vision_unsigned_divider #(.NUM_W(21),.DEN_W(11)) ratio(clk,rst_n,kick,num,den,,finish,,answer);
    // Aim at the mouth on the playing side, 6 units inside the hole center.
    wire [9:0] pocket_x=(index==0||index==3)?10'd49:(index==1||index==4)?10'd480:10'd911;
    wire [9:0] pocket_y=index<3?10'd49:10'd431;
    reg signed [11:0] ux,uy,gx,gy;
    wire [10:0] mx=ux<0?-ux:ux,my=uy<0?-uy:uy;
    reg [21:0] xx,yy,squared;
    reg [10:0] root,bitmask;
    wire [10:0] trial=root|bitmask;
    wire [21:0] tested=trial*trial;
    wire signed [11:0] hx=gx-$signed({2'b0,cx}),hy=gy-$signed({2'b0,cy});
    wire [11:0] ax=hx<0?-hx:hx,ay=hy<0?-hy:hy;
    reg signed [24:0] vx,vy;
    reg signed [16:0] angle;
    reg [3:0] step;
    reg second,measuring;
    // Second rectification uses the same four corner observations but
    // substitutes the green marker for the object. Vector points to cue.
    wire signed [15:0] rod_x=$signed({2'b0,normalized[13:0]})-$signed({2'b0,normalized[41:28]});
    wire signed [15:0] rod_y=$signed({2'b0,normalized[27:14]})-$signed({2'b0,normalized[55:42]});
    wire [15:0] abs_rod_x=rod_x[15]?-rod_x:rod_x,abs_rod_y=rod_y[15]?-rod_y:rod_y;
    reg [11:0] target_angle,cue_angle;
    // Keep four fractional bits through ghost construction and CORDIC.
    wire signed [15:0] dx=second?fine_x-$signed({2'b0,cx,4'd0})+subx:$signed({ux,4'd0});
    wire signed [15:0] dy=second?fine_y-$signed({2'b0,cy,4'd0})+suby:$signed({uy,4'd0});
    // Centidegrees, one vectoring microrotation per clock.
    function signed [16:0] atan_i;
        input [3:0] i;
        begin
            case(i)
            0:atan_i=4500;1:atan_i=2657;2:atan_i=1404;3:atan_i=713;
            4:atan_i=358;5:atan_i=179;6:atan_i=90;7:atan_i=45;
            8:atan_i=22;9:atan_i=11;10:atan_i=6;11:atan_i=3;
            12:atan_i=1;13:atan_i=1;default:atan_i=0;
            endcase
        end
    endfunction
    wire [16:0] norm=angle<0?angle+17'sd36000:angle;
    wire [11:0] distance=target_angle>=cue_angle?target_angle-cue_angle:cue_angle-target_angle;
    wire [11:0] deviation=distance>1800?3600-distance:distance;
    wire [12:0] cost={1'b0,deviation}+{5'b0,root[10:3]}+{7'b0,ax[11:6]}+{7'b0,ay[11:6]};

    reg [12:0] score;

    wire feasible=gx>=48 && gx<=912 && gy>=48 && gy<=432 && deviation<620 &&
                 (ax>=5 || ay>=5) && root>12 && (force_pocket>=6 || index==force_pocket);
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            rod_ok<=0;rod_angle<=0;measuring<=0;state<=0;busy<=0;done<=0;kick<=0;ready<=0;degrees<=0;cut<=0;power<=0;pocket<=7;
            ghost_x<=0;ghost_y<=0;cue_x<=0;cue_y<=0;obj_x<=0;obj_y<=0;
        end else begin
            done<=0;kick<=0;
            case(state)
            0:if(rod_start && !freeze)begin
                if(observed && (abs_rod_x>=320 || abs_rod_y>=320) && abs_rod_x<=4304 && abs_rod_y<=4304)begin
                    // Use the same vectoring engine and divider as the
                    // pocket solver, preserving its published solution.
                    fine_x<=rod_x;fine_y<=rod_y;cx<=0;cy<=0;subx<=0;suby<=0;
                    second<=1;measuring<=1;state<=VECTOR;busy<=1;
                end else rod_ok<=0;
            end else if(start && !freeze) begin
                measuring<=0;
                if(observed) begin
                    cx<=rounded(normalized[13:0]);cy<=rounded(normalized[27:14]);
                    tx<=rounded(normalized[41:28]);ty<=rounded(normalized[55:42]);
                    subx<=$signed({normalized[31],normalized[31:28]})-$signed({normalized[3],normalized[3:0]});
                    suby<=$signed({normalized[45],normalized[45:42]})-$signed({normalized[17],normalized[17:14]});
                    index<=0;best_score<=8191;best_id<=7;
                    state<=CAND;busy<=1;
                end else begin
                    ready<=0;pocket<=7;degrees<=0;power<=0;cut<=0;done<=1;
                    ghost_x<=0;ghost_y<=0;cue_x<=0;cue_y<=0;obj_x<=0;obj_y<=0;
                end
            end
            CAND:begin
                ux<=$signed({2'b0,pocket_x})-$signed({2'b0,tx});
                uy<=$signed({2'b0,pocket_y})-$signed({2'b0,ty});state<=SQUARE;
            end
            SQUARE:begin xx<=mx*mx;yy<=my*my;state<=LENGTH;end
            LENGTH:begin squared<=xx+yy;root<=0;bitmask<=1024;state<=ROOT;end
            ROOT:begin
                if(tested<=squared) root<=trial;
                bitmask<=bitmask>>1;
                if(bitmask==1)state<=OFFX;
            end
            OFFX:begin den<=root;num<=mx*576+(root>>1);kick<=1;state<=DIVX;end
            DIVX:if(finish)begin fine_x<=ux<0?{tx,4'd0}+answer[14:0]:{tx,4'd0}-answer[14:0];state<=OFFY;end
            OFFY:begin num<=my*576+(root>>1);gx<=(fine_x+8)>>>4;kick<=1;state<=DIVY;end
            DIVY:if(finish)begin fine_y<=uy<0?{ty,4'd0}+answer[14:0]:{ty,4'd0}-answer[14:0];second<=0;state<=VECTOR;end
            VECTOR:begin
                gy<=(fine_y+8)>>>4;
                vx<=dx<0?-($signed({dx,8'b0})):($signed({dx,8'b0}));
                vy<=dx<0?-($signed({dy,8'b0})):($signed({dy,8'b0}));
                angle<=dx<0?18000:0;step<=0;state<=ANGLE;
            end
            ANGLE:begin
                if(vy>0) begin vx<=vx+(vy>>>step);vy<=vy-(vx>>>step);angle<=angle+atan_i(step);end
                else if(vy<0) begin vx<=vx-(vy>>>step);vy<=vy+(vx>>>step);angle<=angle-atan_i(step);end
                step<=step+1'b1;if(step==13)state<=RESULT;
            end
            RESULT:begin
                den<=10;num<=norm+5;kick<=1;state<=GEOMETRY;
            end
            GEOMETRY:if(finish) begin
                if(measuring)begin
                    rod_angle<=answer>=3600?0:answer[11:0];rod_ok<=1;
                    busy<=0;state<=0;measuring<=0;
                end else if(second) begin cue_angle<=answer>=3600?0:answer[11:0];state<=RANK;end
                else begin target_angle<=answer>=3600?0:answer[11:0];second<=1;state<=VECTOR;end
            end
            RANK:begin
                score<=feasible?cost:8191;state<=LATCH;
            end
            LATCH:begin
                if(score<best_score)begin
                    best_angle<=cue_angle;best_cut<=deviation;best_dist<=root;best_ax<=ax;best_ay<=ay;
                    best_id<=index;best_score<=score;best_x<=gx[9:0];best_y<=gy[9:0];
                end
                state<=NEXT;
            end
            NEXT:begin index<=index+1'b1;state<=index==5?SPEED_A:CAND;end
            // v0^2 = 2*a*(cue travel + object travel / transfer^2).
            // a=1000*mu, v0=9*power. The LUT estimates
            // 16 / (0.985*cos(cut))^2, rounded conservatively by angle band.
            // Reuse the existing trial-square datapath for both square roots.
            SPEED_A:begin
                xx<=best_ax*best_ax;yy<=best_ay*best_ay;
                if(best_cut<=100)loss<=17;else if(best_cut<=150)loss<=18;
                else if(best_cut<=200)loss<=19;else if(best_cut<=250)loss<=20;
                else if(best_cut<=300)loss<=22;else if(best_cut<=350)loss<=25;
                else if(best_cut<=400)loss<=28;else if(best_cut<=450)loss<=33;
                else if(best_cut<=500)loss<=40;else if(best_cut<=550)loss<=50;
                else if(best_cut<=600)loss<=65;else loss<=79;
                state<=best_id==7?PUBLISH:SPEED_B;
            end
            SPEED_B:begin
                squared<=xx+yy;root<=0;bitmask<=1024;
                scaled_distance<=best_dist*loss;state<=SPEED_C;
            end
            SPEED_C:begin
                if(tested<=squared)root<=trial;
                bitmask<=bitmask>>1;
                if(bitmask==1)state<=SPEED_D;
            end
            SPEED_D:begin energy<=root+(scaled_distance>>4);state<=SPEED_E;end
            SPEED_E:begin
                // Reuse the geometry divider. Valid table distances give energy < 6800.
                num<=energy[12:0]*friction;den<=81;kick<=1;state<=SPEED_WAIT;
            end
            SPEED_WAIT:if(finish)begin
                squared<={answer,1'b0};root<=0;bitmask<=128;state<=SPEED_F;
            end
            SPEED_F:begin
                if(tested<=squared)root<=trial;
                bitmask<=bitmask>>1;
                if(bitmask==1)begin
                    best_power<=root>=98?7'd100:((tested<=squared?trial:root)+2);
                    state<=PUBLISH;
                end
            end
            PUBLISH:begin
                ready<=best_id!=7;pocket<=best_id;degrees<=best_id==7?0:best_angle;
                cut<=best_id==7?0:best_cut;power<=best_id==7?0:best_power;
                ghost_x<=best_id==7?0:best_x;ghost_y<=best_id==7?0:best_y;
                cue_x<=cx;cue_y<=cy;obj_x<=tx;obj_y<=ty;
                done<=1;busy<=0;state<=0;
            end
            default:state<=0;
            endcase
        end
    end
endmodule
