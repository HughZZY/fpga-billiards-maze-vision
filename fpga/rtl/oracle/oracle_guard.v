// An overlay is an explicit registration decision. Reject isolated coloured
// highlights, partial views and moving false positives before rendering.
module oracle_guard(
    input wire clk,rst_n,commit,input wire [7:0] valid,input wire [383:0] objects,
    input wire [39:0] bounds,input wire [1:0] scene,
    output reg table_ok,balls_ok,output reg updated
);
    wire [9:0] l=bounds[9:0],r=bounds[19:10],t=bounds[29:20],b=bounds[39:30];
    wire [9:0] x=objects[9:0],y=objects[25:16],u=objects[57:48],v=objects[73:64];
    wire [15:0] cw=objects[47:32],co=objects[95:80];
    wire [9:0] a=objects[201:192],c=objects[249:240],d=objects[297:288],e=objects[345:336];
    wire [9:0] f=objects[217:208],g=objects[265:256],h=objects[313:304],i=objects[361:352];
    function [9:0] delta;
        input [9:0] p,q;begin delta=p>q?p-q:q-p;end
    endfunction
    function sized;
        input [15:0] n;begin sized=n>=9 && n<=900;end
    endfunction
    wire quadrants=&valid[7:4] && r>l+11'd220 && b>t+11'd108;
    wire similar=delta(a,d)<116 && delta(c,e)<116 && delta(f,g)<108 && delta(h,i)<108;
    wire four=sized(objects[239:224]) && sized(objects[287:272]) &&
              sized(objects[335:320]) && sized(objects[383:368]);
    wire interior=x>l+11'd8 && x+11'd8<r && y>t+11'd8 && y+11'd8<b &&
                  u>l+11'd8 && u+11'd8<r && v>t+11'd8 && v+11'd8<b;
    wire [17:0] dots={2'b0,objects[239:224]}+objects[287:272]+objects[335:320]+objects[383:368];
    wire ring_scale=objects[143:128]<(dots>>1) && cw<(dots>>1);
    wire rim=ring_scale && valid[2] && sized(objects[143:128]) &&
             delta(x,objects[105:96])<=5 && delta(y,objects[121:112])<=5;
    wire pair=(scene!=0 || rim) && (&valid[1:0]) && cw>=9 && co>=9 && cw<1100 && co<1100 &&
              (cw>>2)<co && (co>>3)<cw;
    reg [9:0] px,py,pu,pv;
    reg [1:0] last_scene;
    reg [2:0] registration,stationary;
    reg [2:0] delay_commit;
    reg geom,quality,located,still;
    wire stable=delta(x,px)<5 && delta(y,py)<5 && delta(u,pu)<5 && delta(v,pv)<5;
    always @(posedge clk or negedge rst_n)begin
        if(!rst_n)begin
            px<=0;py<=0;pu<=0;pv<=0;registration<=0;stationary<=0;
            table_ok<=0;balls_ok<=0;delay_commit<=0;updated<=0;last_scene<=0;
        end else begin
            delay_commit<={delay_commit[1:0],commit};updated<=delay_commit[2];
            last_scene<=scene;
            geom<=quadrants && similar;quality<=four;located<=interior && pair;still<=stable;
            if(scene!=last_scene)begin registration<=0;stationary<=0;balls_ok<=0;table_ok<=0;end
            else if(delay_commit[0])begin
                px<=x;py<=y;pu<=u;pv<=v;
                registration<={registration[1:0],geom && quality};
                stationary<={stationary[1:0],located && still};
                table_ok<=geom && quality && (&registration[1:0]);
                balls_ok<=geom && quality && (&registration[1:0]) && located && still && (&stationary[1:0]);
            end
        end
    end
endmodule
