// Camera-space geometric predictor. Q6 positions and a scaled signed vector.
// Integrate ~1 screen pixel per clock, reflect on calibrated limits and
// latch the early flight for the intercept scene. No game data.
module oracle_ray(
    input wire clk,rst_n,go,input wire [1:0] scene,
    input wire [383:0] objects,input wire [7:0] present,input wire [39:0] bounds,
    input wire [5:0] radius,input wire lock,
    output reg plot,output reg [15:0] addr,output reg [1:0] hue,
    output reg [9:0] endpoint_x,endpoint_y,contact_x,contact_y,
    output reg [2:0] bounces,output reg hit,valid,done,
    output reg signed [10:0] vx,vy
);
    wire [9:0] x=objects[9:0],y=objects[25:16];
    reg [9:0] oldx,oldy;
    reg previous;
    wire signed [10:0] sx=$signed({1'b0,x})-$signed({1'b0,oldx});
    wire signed [10:0] sy=$signed({1'b0,y})-$signed({1'b0,oldy});
    reg signed [17:0] px,py;
    reg signed [11:0] dx,dy;
    wire [9:0] ix=px[15:6],iy=py[15:6];
    wire [10:0] adx=dx[11]?-dx:dx,ady=dy[11]?-dy:dy;
    wire [10:0] margin={5'b0,radius};
    reg [39:0] rails;
    wire [10:0] l=rails[9:0]+margin,r=rails[19:10]-margin;
    wire [10:0] t=rails[29:20]+margin,b=rails[39:30]-margin;
    wire back_x=(ix<=l && dx<0)||(ix>=r && dx>0);
    wire back_y=(iy<=t && dy<0)||(iy>=b && dy>0);
    reg [11:0] steps;
    reg [2:0] state;
    reg [11:0] prev_qx,prev_qy,anchor_x,anchor_y;
    reg [2:0] count;
    reg [1:0] gaps;
    reg [3:0] quiet;
    reg lock_valid;
    // Capture a single trajectory after four consistent displacements.
    // Repaint exactly this forecast until the ball reaches the landing strip.
    wire [11:0] qx={x,objects[11:10]},qy={y,objects[27:26]};
    wire consistent=(vx==0 || sx==0 || vx[10]==sx[10]) &&
                     (vy==0 || sy==0 || vy[10]==sy[10]);
    wire signed [12:0] qdx=$signed({1'b0,qx})-$signed({1'b0,anchor_x});
    wire signed [12:0] qdy=$signed({1'b0,qy})-$signed({1'b0,anchor_y});
    wire [10:0] floor_y={1'b0,bounds[39:30]};
    wire [10:0] table_h=floor_y-bounds[29:20];
    wire landed={1'b0,y}+(table_h>>4)>=floor_y;
    wire enough=(qdy>36 || qdy< -36) && (qdx>32 || qdx< -32);
    wire flight=previous && (sx>2 || sx< -2 || sy>2 || sy< -2);
    wire usable=present[0] && objects[47:32]>=10 && objects[47:32]<1200;
    wire plausible=sx<52 && sx> -52 && sy<52 && sy> -52;

    reg [9:0] start_x,start_y;
    reg signed [10:0] start_dx,start_dy;
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            count<=0;gaps<=0;quiet<=0;state<=0;previous<=0;oldx<=0;oldy<=0;vx<=0;vy<=0;plot<=0;done<=0;
            hit<=0;valid<=0;endpoint_x<=0;endpoint_y<=0;contact_x<=0;contact_y<=0;
            bounces<=0;hue<=0;addr<=0;lock_valid<=0;
        end else begin
            plot<=0;done<=0;
            case(state)
                0: if(go) begin
                    if(scene!=1)begin
                        valid<=0;previous<=0;lock_valid<=0;count<=0;gaps<=0;quiet<=0;
                    end else if(lock)valid<=lock_valid;
                    else begin
                        previous<=usable;
                        oldx<=x;oldy<=y;prev_qx<=qx;prev_qy<=qy;
                        vx<=sx;vy<=sy;
                        if(!usable)begin
                            count<=0;
                            if(gaps==2)begin valid<=0;lock_valid<=0;end
                            else gaps<=gaps+1'b1;
                        end else begin
                            gaps<=0;
                            if(landed || (previous && !plausible))begin
                                valid<=0;lock_valid<=0;count<=0;quiet<=0;
                            end else if(lock_valid)begin
                                if(flight)quiet<=0;
                                else if(quiet==10)begin valid<=0;lock_valid<=0;quiet<=0;end
                                else quiet<=quiet+1'b1;
                            end else if(!flight)begin
                                count<=0;
                            end else if(count==0 || !consistent)begin
                                anchor_x<=prev_qx;anchor_y<=prev_qy;count<=1;
                            end else if(count>=3 && enough)begin
                                start_x<=x;start_y<=y;
                                start_dx<=qdx[10:0];start_dy<=qdy[10:0];
                                rails<=bounds;count<=0;quiet<=0;
                                valid<=1;lock_valid<=1;
                            end else if(count<6)count<=count+1'b1;
                            else count<=0;
                        end
                    end
                    state<=1;
                end
                1: begin
                    px<={2'd0,start_x,6'd0};py<={2'd0,start_y,6'd0};
                    dx<=start_dx;dy<=start_dy;
                    steps<=0;bounces<=0;hit<=0;contact_x<=0;contact_y<=0;
                    state<=valid?2:4;
                end
                2: if(dx==0 && dy==0) begin valid<=0;state<=4;end
                   else if(adx>64 || ady>64) begin dx<=dx>>>1;dy<=dy>>>1;end
                   else if(adx<32 && ady<32) begin dx<=dx<<<1;dy<=dy<<<1;end
                   else state<=3;
                3: begin
                    plot<=!steps[4] || hit;addr<={iy[9:2],ix[9:2]};hue<=hit?2'd2:2'd1;
                    endpoint_x<=ix;endpoint_y<=iy;
                    steps<=steps+1'b1;
                    if(steps>=3000 || (scene==1 && back_y && dy>0) ||
                        ((back_x || back_y) && bounces>=(scene==1?4:1))) state<=4;
                    else begin
                        if(back_x || back_y) bounces<=bounces+1'b1;
                        if(back_x) dx<=-dx;else px<=px+dx;
                        if(back_y) dy<=-dy;else py<=py+dy;
                    end
                end
                4: begin done<=1;state<=0;end
                default:state<=0;
            endcase
        end
    end
endmodule

// Offline geometric preview. Direct camera ray with Q8 position, stepping
// 2..4 pixels per major-axis sample. Time-share two DSPs across all balls
// and the contact cross product. End at the first cushion in each branch.
// This path has no UART or tablet inputs, and makes no speed assumption.
module oracle_beam(
    input wire clk,rst_n,go,valid,
    input wire [31:0] white,marker,
    input wire [47:0] orange,input wire [63:0] extra,
    input wire [39:0] bounds,
    output reg plot,done,output wire [15:0] addr,output wire [1:0] ink,
    output reg [1:0] hit
);
    reg [3:0] state;
    reg signed [18:0] px,py;
    reg signed [12:0] dx,dy;
    reg signed [12:0] tangent_x,tangent_y;
    reg [18:0] contact_x,contact_y;
    reg [1:0] stage;
    reg deflect;
    wire [9:0] x=px[17:8],y=py[17:8];
    wire [9:0] left=bounds[9:0],right=bounds[19:10],top=bounds[29:20],bottom=bounds[39:30];
    wire [9:0] width=right-left;
    wire [14:0] offset=width*15'd13;
    wire [14:0] diam=width*15'd19;
    wire [5:0] diameter=diam[14:9]+diam[8];
    reg [11:0] radius_sq;
    reg [9:0] l,r,t,b;
    wire stop_x=(x<=l && dx<0)||(x>=r && dx>0);
    wire stop_y=(y<=t && dy<0)||(y>=b && dy>0);
    wire [12:0] mx=dx<0?-dx:dx,my=dy<0?-dy:dy;
    reg [10:0] steps;
    reg [2:0] slot;
    reg [9:0] ox,oy;
    reg candidate;
    always @* begin
        case(slot)
            0:begin ox=orange[9:0];oy=orange[25:16];candidate=orange[47:32]>=12;end
            1:begin ox=extra[11:2];oy=extra[23:14];candidate=extra[31:24]>=20;end
            default:begin ox=extra[43:34];oy=extra[55:46];candidate=extra[63:56]>=20;end
        endcase
    end
    function signed [12:0] sub;
        input [11:0] a,c;
        begin sub=$signed({1'b0,a[9:0],a[11:10]})-$signed({1'b0,c[9:0],c[11:10]});end
    endfunction
    wire signed [10:0] ax=$signed({1'b0,ox})-$signed({1'b0,x});
    wire signed [10:0] ay=$signed({1'b0,oy})-$signed({1'b0,y});
    reg signed [10:0] nx,ny,ux,uy,vx,vy;
    reg signed [21:0] aa,bb;
    wire signed [22:0] area=$signed({aa[21],aa})-$signed({bb[21],bb});
    wire signed [22:0] limit=$signed({11'b0,diameter,6'b0});
    reg [1:0] h0,h1;
    reg [9:0] sx0,sx1,sy0,sy1;
    always @(posedge clk)begin
        ux<=state==6?dx[10:0]:ax;uy<=state==6?dy[10:0]:ay;
        vx<=state==6?ny:ax;vy<=state==6?nx:ay;
        aa<=ux*vx;bb<=uy*vy;
        h0<=state==3 && slot<3 && candidate?slot[1:0]+2'd1:0;h1<=h0;
        sx0<=ox;sy0<=oy;sx1<=sx0;sy1<=sy0;
        radius_sq<=diameter*diameter;
        l<=left+offset[14:8];r<=right-offset[14:8];
        t<=top+offset[14:8];b<=bottom-offset[14:8];
    end
    assign addr={y[9:2],x[9:2]};
    assign ink=stage==1?2'd2:2'd3;
    // Combinational write address sampled at the clock edge in oracle_lines.
    always @* plot=state==2 && !px[18] && !py[18] && y<600;
    always @(posedge clk or negedge rst_n)
        if(!rst_n)begin state<=0;done<=0;steps<=0;hit<=0;stage<=0;deflect<=0;slot<=0;end
        else begin
            done<=0;
            case(state)
                0:if(go)begin
                    stage<=0;hit<=0;steps<=0;deflect<=0;
                    px<={1'b0,white[9:0],white[11:10],6'b0};
                    py<={1'b0,white[25:16],white[27:26],6'b0};
                    dx<=sub(white[11:0],marker[11:0]);dy<=sub(white[27:16],marker[27:16]);
                    state<=valid?1:12;
                end
                1:if(dx==0 && dy==0)state<=12;
                  else if(mx>1023 || my>1023)begin dx<=dx>>>1;dy<=dy>>>1;end
                  else if(mx<512 && my<512)begin dx<=dx<<<1;dy<=dy<<<1;end
                  else state<=2;
                2:begin
                    steps<=steps+1'b1;slot<=0;
                    if(stop_x || stop_y || steps>=600)begin
                        if(stage==1 && deflect)begin
                            px<=contact_x;py<=contact_y;stage<=2;
                            dx<=tangent_x;dy<=tangent_y;steps<=0;state<=1;
                        end else state<=12;
                    end else state<=stage==0?3:4;
                end
                3:begin
                    slot<=slot+1'b1;
                    if(h1!=0 && aa+bb<={10'b0,radius_sq})begin
                        hit<=h1;contact_x<=px;contact_y<=py;
                        nx<=$signed({1'b0,sx1})-$signed({1'b0,x});
                        ny<=$signed({1'b0,sy1})-$signed({1'b0,y});
                        px<={1'b0,sx1,8'd0};py<={1'b0,sy1,8'd0};state<=6;
                    end else if(slot==4)state<=4;
                end
                4:begin px<=px+dx;py<=py+dy;state<=2;end
                6:state<=7;
                7:state<=8;
                8:begin
                    // For equal masses the object moves along the contact
                    // normal. The cue retains its tangential component.
                    dx<=nx;dy<=ny;stage<=1;steps<=0;
                    deflect<=area>limit || area< -limit;
                    tangent_x<=area<0?-ny:ny;tangent_y<=area<0?nx:-nx;
                    state<=1;
                end
                12:begin done<=1;state<=0;end
                default:state<=0;
            endcase
        end
endmodule
