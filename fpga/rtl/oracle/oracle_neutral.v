// SC500CS colour metering in the 52 MHz display clock domain.
// Gain = green / channel in Q8. Search for neutral pixels AFTER applying
// measured sensor priors. Accumulate linear, black-corrected data BEFORE
// correction. This avoids rejecting all neutrals on a green-biased sensor.
// A scene with no reliable reference must never reset gains to unity.
module oracle_neutral #(
    parameter [9:0] SEED_R=388,SEED_B=504
)(
    input wire clk,rst_n,de,sof,input wire [23:0] linear,
    input wire [31:0] stamp,input wire registered_table,input wire [21:0] config_wb,input wire [15:0] sample_xy,
    output reg [9:0] red,blue,output reg [15:0] confidence,output reg [7:0] meter
);
    reg [9:0] x,y;
    wire [9:0] xx=sof?0:x,yy=sof?0:y;
    reg [31:0] previous;
    reg active;
    reg [1:0] method;
    reg [9:0] tx,ty;
    wire [10:0] dx=xx>tx?xx-tx:tx-xx,dy=yy>ty?yy-ty:ty-yy;
    reg [7:0] r0,g0,b0,r1,g1,b1,r2,g2,b2;
    reg [9:0] nr,nb;
    reg check0,check1,check2,patch0,patch1;
    reg neutral_r,neutral_b;
    reg [15:0] n;
    reg [23:0] rs,gs,bs;
    reg [23:0] meter_total;
    reg [25:0] acc_y;
    wire [9:0] lower=g0-(g0>>2);
    wire [9:0] upper={2'b0,g0}+{3'b0,g0[7:1]};
    // One sample per 4 x 4 cell, aligned away from the line border.
    // 38400 samples/frame. 16-bit count, 24-bit component sums.
    always @(posedge clk or negedge rst_n)begin
        if(!rst_n)begin
            x<=0;y<=0;previous<=0;active<=0;method<=0;tx<=512;ty<=300;
            check0<=0;check1<=0;check2<=0;
            n<=0;rs<=0;gs<=0;bs<=0;acc_y<=0;
        end else begin
            if(sof)begin
                previous<=stamp;active<=stamp!=previous && stamp!=0;
                method<=config_wb[21:20];tx<={sample_xy[15:8],2'b00};ty<={sample_xy[7:0],2'b00};
                n<=0;rs<=0;gs<=0;bs<=0;acc_y<=0;
            end else if(check2)begin
                rs<=rs+r2;gs<=gs+g2;bs<=bs+b2;n<=n+1'b1;
            end
            if(de)begin
                x<=xx+1'b1;
                y<=xx==1023?(yy==599?0:yy+1'b1):yy;
                if(xx[1:0]==2 && yy[1:0]==2)acc_y<=acc_y+linear[15:8];
            end
            {r0,g0,b0}<=linear;
            nr<={2'b0,linear[23:16]}+{3'd0,linear[23:17]};
            nb<={1'b0,linear[7:0],1'b0};
            check0<=active && de && xx[1:0]==2 && yy[1:0]==2;
            patch0<=dx<32 && dy<32;
            neutral_r<=nr>=lower && nr<=upper;
            neutral_b<=nb>=lower && nb<=upper;
            patch1<=patch0;
            check1<=check0 && g0>=(method==3?28:registered_table?112:48) && g0<224 && r0>=10 && b0>=8 && r0<230 && b0<230;
            {r1,g1,b1}<={r0,g0,b0};
            check2<=check1 && (method==3?patch1:(neutral_r && neutral_b));
            {r2,g2,b2}<={r1,g1,b1};
        end
    end
    // Only the final average uses division. One shared iterative unit.
    reg [31:0] num;
    reg [23:0] den,saved_b,saved_g;
    reg start;
    wire done;
    wire [31:0] quotient;
    vision_unsigned_divider #(.NUM_W(32),.DEN_W(24)) divider(clk,rst_n,start,num,den,,done,,quotient);
    reg [2:0] state;
    reg [9:0] want_r,want_b;
    reg [1:0] mode_snapshot;
    reg update;
    function [9:0] anchor;
        input [31:0] ratio;input [9:0] prior;input patch;
        reg [9:0] bounded;
        begin
            bounded=ratio>800?800:ratio<160?160:ratio[9:0];
            // Shrink global estimates towards a fixed, non-unity camera white
            // point. A user-selected grey patch has no prior bias.
            anchor=patch?bounded:({2'd0,bounded}+{1'd0,bounded,1'b0}+prior+12'd2)>>2;
        end
    endfunction
    function [9:0] approach;
        input [9:0] current,target;
        reg [10:0] difference;
        reg [4:0] step;
        begin
            difference=current>target?current-target:target-current;
            step=difference>64?12:difference>24?6:difference>10?3:difference>3?1:0;
            approach=current>target?current-step:current+step;
        end
    endfunction
    always @(posedge clk or negedge rst_n)begin
        if(!rst_n)begin
            state<=0;start<=0;num<=0;den<=1;red<=SEED_R;blue<=SEED_B;
            want_r<=SEED_R;want_b<=SEED_B;mode_snapshot<=0;update<=0;
            confidence<=0;meter<=0;
        end else begin
            start<=0;
            // Publish only between frames. Pipeline samples on the following clock.
            if(sof)begin
                if(config_wb[21:20]==2)begin red<=config_wb[19:10];blue<=config_wb[9:0];end
                else if(update && config_wb[21:20]==mode_snapshot && mode_snapshot!=1)begin
                    red<=approach(red,want_r);blue<=approach(blue,want_b);
                end
                update<=0;
                if(active && state==0)begin
                    confidence<=n;mode_snapshot<=method;
                    num<=acc_y;den<=38400;start<=1;state<=1;
                    saved_b<=bs;saved_g<=gs;meter_total<=rs;
                    if(n<(method==3?16:registered_table?32:128) || !rs || !bs)state<=4;
                end
            end
            case(state)
                1:if(done)begin
                    meter<=quotient[7:0];num<={saved_g,8'b0};
                    den<=meter_total;start<=1;state<=2;
                end
                2:if(done)begin
                    want_r<=anchor(quotient,SEED_R,mode_snapshot==3);
                    den<=saved_b;start<=1;state<=3;
                end
                3:if(done)begin
                    want_b<=anchor(quotient,SEED_B,mode_snapshot==3);
                    update<=1;state<=0;
                end
                4:if(done)begin meter<=quotient[7:0];state<=0;end
                default:;
            endcase
        end
    end
endmodule
