// Blank-time line rasterizer, 256 x 150 x 2 bits. Host segments are
// staged in the opposite bank. A commit exchanges the complete list at EOF.
// Automatic on-chip pool shot and trajectory plots also run without a PC.
module oracle_lines(
    input wire clk,rst_n,start,input wire [1:0] scene,
    input wire cmd,input wire [7:0] op,arg,input wire assist,
    input wire [9:0] x,y,input wire de,
    input wire ray_plot,input wire [15:0] ray_addr,input wire [1:0] ray_hue,
    output wire launch_ray,input wire ray_done,
    input wire aim,input wire [2:0] pocket,input wire [9:0] gx,gy,
    input wire [383:0] objects,input wire [39:0] bounds,
    input wire maze_plot,input wire [15:0] maze_addr,input wire maze_done,output wire maze_draw,input wire alt_ink,
    output reg [1:0] ink,output reg busy,late,output wire [5:0] imported
);
    reg [1:0] bitmap[0:38399];
    reg [33:0] segments[0:127];
    reg [33:0] segment;
    reg [7:0] ax,ay,bx,by;
    reg [5:0] wrnum,size,staged;
    reg page,pending;
    reg [15:0] clearing;
    reg [3:0] state;
    reg [7:0] x0,y0,x1,y1;
    reg [1:0] color;
    reg [5:0] index;
    reg [2:0] mode;
    reg [7:0] lenx,leny;
    reg signed [10:0] err;
    wire signed [11:0] twice=$signed({err,1'b0});
    wire inc_x=twice>-$signed({4'b0,leny}),inc_y=twice<$signed({4'b0,lenx});
    wire [15:0] raster_addr={y[9:2],x[9:2]};
    wire [9:0] left=bounds[9:0],right=bounds[19:10],top=bounds[29:20],bottom=bounds[39:30];
    wire [9:0] tarx=pocket==0 || pocket==3?49:pocket==1 || pocket==4?480:911;
    wire [9:0] tary=pocket<3?49:431;
    reg [19:0] geomx,geomy;
    reg [29:0] u,v;
    reg [7:0] gpx,gpy,tpx,tpy;
    reg [7:0] ttl;
    assign maze_draw=state==10;
    assign launch_ray=state==2;
    assign imported=ttl!=0?size:0;
    always @(posedge clk) begin
        ink<=bitmap[de?raster_addr:16'd0];
        if(state==1) bitmap[clearing]<=0;
        else if(state==3 && ray_plot && !mode[0] && !mode[1]) bitmap[ray_addr]<=ray_hue;
        else if(state==8) bitmap[{y0,x0}]<=color;
        else if(state==10 && maze_plot) bitmap[maze_addr]<=alt_ink?2'd1:2'd3;
        if(cmd && op==8'h45 && !pending && ay<150 && by<150)
            segments[{~page,wrnum}]<={arg[1:0],by,bx,ay,ax};
        segment<=segments[{page,index}];
        // Map table units back to pixels, reciprocal 273/262144.
        geomx<=(state==4?tarx:gx)*(right-left);
        geomy<=(state==4?tary:gy)*(bottom-top);
        u<=geomx*273;v<=geomy*546;
        if(state==4) begin gpx<=(left+u[27:18])>>2;gpy<=(top+v[27:18])>>2;end
        if(state==6) begin tpx<=(left+u[27:18])>>2;tpy<=(top+v[27:18])>>2;end
    end
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            wrnum<=0;size<=0;staged<=0;page<=0;pending<=0;state<=0;
            busy<=0;late<=0;index<=0;mode<=0;ttl<=0;
            clearing<=0;ax<=0;ay<=0;bx<=0;by<=0;
        end else begin
            if(cmd && !pending) case(op)
                8'h40:wrnum<=0;
                8'h41:ax<=arg;
                8'h42:ay<=arg;
                8'h43:bx<=arg;
                8'h44:by<=arg;
                8'h45:if(ay<150 && by<150 && wrnum<63)wrnum<=wrnum+1'b1;
                8'h46:if(wrnum==arg[5:0])begin pending<=1;staged<=wrnum;end
                default:;
            endcase
            if(!assist)begin
                pending<=0;ttl<=0;wrnum<=0;size<=0;
            end
            if(de && busy) begin late<=1;state<=0;busy<=0;end
            else case(state)
                0: if(start) begin
                    if(pending && assist) begin size<=staged;page<=~page;pending<=0;wrnum<=0;ttl<=18;end
                    else if(assist && ttl!=0) ttl<=ttl-1'b1;
                    clearing<=0;state<=1;busy<=1;index<=0;
                end
                1: if(clearing==38399) begin
                    mode<=(assist && imported!=0 && scene==0)?2:((aim && scene==0)?1:0);state<=2;
                end else clearing<=clearing+1'b1;
                2:state<=3;
                3:if(ray_done) begin
                    if(mode==1)state<=4;
                    else if(mode==2)state<=11;
                    else if(scene==2)state<=10;
                    else begin busy<=0;state<=0;end
                end
                4:state<=5;
                5:state<=6;
                6:state<=11;
                11:state<=12;
                12:begin
                    if(mode==1) begin
                        x0<=index==0?objects[9:2]:objects[57:50];y0<=index==0?objects[25:18]:objects[73:66];
                        x1<=index==0?gpx:tpx;y1<=index==0?gpy:tpy;color<=index==0?1:2;
                    end else begin {color,y1,x1,y0,x0}<=segment;end
                    state<=7;
                end
                7:begin
                    lenx<=x1>x0?x1-x0:x0-x1;leny<=y1>y0?y1-y0:y0-y1;
                    state<=9;
                end
                9:begin err<=$signed({3'd0,lenx})-$signed({3'd0,leny});state<=8;end
                8:if(x0==x1 && y0==y1)begin
                    if(index+1'b1==(mode==1?2:size)) begin state<=0;busy<=0;end
                    else begin index<=index+1'b1;state<=11;end
                end else begin
                    if(inc_x)x0<=x0<x1?x0+1'b1:x0-1'b1;
                    if(inc_y)y0<=y0<y1?y0+1'b1:y0-1'b1;
                    err<=err-(inc_x?$signed({3'd0,leny}):0)+(inc_y?$signed({3'd0,lenx}):0);
                end
                10:if(maze_done)begin busy<=0;state<=0;end
                default:state<=0;
            endcase
        end
    end
endmodule
