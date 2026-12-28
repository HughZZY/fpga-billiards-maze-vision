// Project a point into a rectangular table using homogeneous ratios of
// signed triangle areas. Registration order: A B / C D (top to bottom).
// Hx = L(P)*R(A)*R(C) / ( L(P)*R(A)*R(C) + R(P)*L(B)*L(D) )
// Hy = T(P)*B(A)*B(B) / ( T(P)*B(A)*B(B) + B(P)*T(C)*T(D) )
// Works for a tilted plane; assumes positive, non-self-intersecting corners.
// Coordinates enter in quarter camera pixels and leave in Q10.4 table units.
module oracle_rectify(
    input wire clk,rst_n,start,accept,input wire [383:0] points,
    output reg done,valid,output reg [55:0] normalized
);
    function signed [12:0] coord;
        input [15:0] raw;
        begin coord={1'b0,raw[9:0],raw[11:10]};end
    endfunction
    wire signed [12:0] ax=coord(points[207:192]),ay=coord(points[223:208]),
        bx=coord(points[255:240]),by=coord(points[271:256]),
        cx=coord(points[303:288]),cy=coord(points[319:304]),
        dx=coord(points[351:336]),dy=coord(points[367:352]);
    reg ball;
    wire signed [12:0] x=ball?coord(points[63:48]):coord(points[15:0]);
    wire signed [12:0] y=ball?coord(points[79:64]):coord(points[31:16]);
    reg signed [12:0] ux,uy,vx,vy;
    reg signed [25:0] a,b;
    wire signed [26:0] area=$signed({a[25],a})-$signed({b[25],b});
    wire [16:0] measure=area<=0?0:area[23:7];
    reg [16:0] reference0,reference1,reference2,reference3,horizontal,vertical;
    reg [33:0] wa,wb;
    reg [16:0] ma,mb;
    reg [33:0] prod;
    reg [33:0] first;
    reg [34:0] denom;
    reg [49:0] numerator;
    wire [49:0] ratio;
    wire finished;
    reg strobe;
    vision_unsigned_divider #(.NUM_W(50),.DEN_W(35)) norm(
        clk,rst_n,strobe,numerator,denom,,finished,,ratio);
    reg [3:0] state;
    reg [2:0] which;
    reg row;
    always @(posedge clk or negedge rst_n)begin
        if(!rst_n)begin state<=0;which<=0;ball<=0;row<=0;done<=0;valid<=0;normalized<=0;strobe<=0;end
        else begin
            done<=0;strobe<=0;
            case(state)
            0: if(start)begin
                which<=0;ball<=0;row<=0;valid<=accept;
                if(accept)state<=1;else begin done<=1;normalized<=0;end
            end
            1:begin
                case(which)
                    0,1,5: begin ux<=bx-ax;uy<=by-ay;end
                    2,6,7: begin ux<=dx-cx;uy<=dy-cy;end
                    3: begin ux<=x-ax;uy<=y-ay;end
                    default: begin ux<=bx-x;uy<=by-y;end
                endcase
                case(which)
                    0,2,3: begin vx<=cx-ax;vy<=cy-ay;end
                    1,4,7: begin vx<=dx-bx;vy<=dy-by;end
                    5: begin vx<=x-ax;vy<=y-ay;end
                    default:begin vx<=cx-x;vy<=cy-y;end
                endcase
                state<=2;
            end
            2:begin a<=ux*vy;b<=uy*vx;state<=3;end
            3:begin
                if(measure==0 || ((which<3 || which==7) && measure<1000))valid<=0;
                case(which)
                    0:reference0<=measure;
                    1:reference1<=measure;
                    2:reference2<=measure;
                    7:reference3<=measure;
                    3,5:horizontal<=measure;
                    default:vertical<=measure;
                endcase
                which<=which==2?7:which==7?3:which+1'b1;
                state<=which==4 || which==6?10:1;
            end
            // Opposite edges need BOTH endpoint ratios. Normalise together
            // to preserve 16+ significant bits even for a small table.
            10:begin ma<=row?reference2:reference1;mb<=reference3;state<=11;end
            11:begin prod<=ma*mb;ma<=row?reference1:reference2;mb<=reference0;state<=12;end
            12:begin wa<=prod;prod<=ma*mb;state<=13;end
            13:begin wb<=prod;state<=14;end
            14:if(!valid || wa[33] || wb[33])state<=4;
               else begin wa<=wa<<1;wb<=wb<<1;end
            4:begin ma<=horizontal;mb<=wa[33:17];state<=5;end
            5:begin prod<=ma*mb;ma<=vertical;mb<=wb[33:17];state<=6;end
            6:begin first<=prod;prod<=ma*mb;state<=7;end
            7:begin
                denom<={1'b0,first}+prod;
                // 960*16=15360=2^14-2^10, 480*16=2^13-2^9
                numerator<=row?({first,13'd0}-{first,9'd0}):({first,14'd0}-{first,10'd0});
                state<=8;
            end
            8:begin numerator<=numerator+(denom>>1);strobe<=1;state<=9;end
            9:if(finished)begin
                normalized<={ratio[13:0],normalized[55:14]};
                if(row && ball)begin state<=0;done<=1;end
                else begin
                    if(row)begin which<=3;ball<=1;end
                    row<=~row;state<=1;
                end
            end
            default:state<=0;
            endcase
        end
    end
endmodule
