// 19x9 maze. Cell centres in game units are 48*(column+1), 48*(row+1).
// Probe optical marks in active video, then run a bounded FIFO breadth-first
// search during vertical blank. Parent directions are retained for rendering.
module oracle_maze(
    input wire clk,rst_n,de,sof,input wire [9:0] x,y,input wire [23:0] rgb,
    input wire [7:0] masks,input wire [39:0] bounds,
    input wire enable,registered,start,hold,draw,
    output reg solved,no_route,output reg [7:0] steps,walls,
    output wire writing,output wire [15:0] address,output reg done,
    output reg [7:0] alternate,output wire alt_ink
);
    wire [9:0] l=bounds[9:0],r=bounds[19:10],t=bounds[29:20],b=bounds[39:30];
    wire [14:0] first_x=l*15'd20+(r-l);
    wire [13:0] first_y=t*14'd10+(b-t);
    reg [14:0] next_x;
    reg [13:0] next_y;
    reg [3:0] row;
    reg [4:0] col;
    reg sample_line;
    wire [7:0] cr=rgb[23:16],cg=rgb[15:8],cb=rgb[7:0];
    wire blue=cb>=92 && cb>{1'b0,cg}+{2'b0,cg[7:1]} && cb>{1'b0,cr}+{2'b0,cr[7:1]};
    reg [2:0] hit1,hit2;
    wire [2:0] hit={blue,masks[1:0]};
    wire [2:0] vote=(hit1 & hit2) | (hit1 & hit) | (hit2 & hit);
    wire probe=de && enable && !hold && sample_line && col<19 && x*15'd20>=next_x+15'd12;
    wire [8:0] index={row,col};
    reg [7:0] seen,wall_count;
    reg [8:0] source,target;
    reg white,orange,duplicate;
    reg [7:0] xtab[0:18],ytab[0:8];
    always @(posedge clk or negedge rst_n)begin
        if(!rst_n)begin
            row<=0;col<=0;seen<=0;wall_count<=0;next_y<=0;next_x<=0;
            white<=0;orange<=0;duplicate<=0;sample_line<=0;source<=0;target<=0;
        end else if(!hold)begin
            hit1<=hit;hit2<=hit1;
            if(sof)begin
                next_y<=first_y;row<=0;seen<=0;wall_count<=0;white<=0;orange<=0;duplicate<=0;
            end
            if(de && x==0)begin
                next_x<=first_x;col<=0;
                sample_line<=!sof && row<9 && y*14'd10>=next_y;
            end
            if(probe)begin
                col<=col+1'b1;next_x<=next_x+(r-l);seen<=seen+1'b1;
                if(vote[0])begin
                    source<=index;white<=1;if(white)duplicate<=1;
                end else if(vote[1])begin
                    target<=index;orange<=1;if(orange)duplicate<=1;
                end else if(vote[2])wall_count<=wall_count+1'b1;
            end
            if(de && x==1023 && sample_line)begin
                next_y<=next_y+(b-t);row<=row+1'b1;sample_line<=0;
            end
        end
    end
    // Low nibble: 0 free, 1 wall, 2 start, 4..7 BFS parent, 12..15
    // detour parent. High byte: position along the shortest path, starting
    // at 1 at the target. Each probe clears both passes' state for its cell.
    reg [11:0] cells[0:287];
    reg [8:0] fifo[0:170];
    reg [7:0] head,tail;
    reg [8:0] current,neighbor,cursor;
    reg [1:0] dir;
    reg [4:0] state;
    reg in_range;
    reg [11:0] value;
    reg [7:0] cx,cy,ex,ey;
    reg [8:0] parent;
    reg search_alt;
    reg [8:0] seed,join_at,branch_next;
    reg [7:0] seed_rank,span;
    reg [8:0] gap;
    reg detour;
    wire free_cell=search_alt ? (value[11:4]==0 && !value[3] && value[3:0]!=1) : value[3:0]==0;
    function [8:0] previous;
        input [8:0] cell_id;input [1:0] d;
        begin
            case(d)
                0:previous=cell_id+1'b1;
                1:previous=cell_id-1'b1;
                2:previous=cell_id+9'd32;
                3:previous=cell_id-9'd32;
            endcase
        end
    endfunction
    assign writing=state==11 && solved;
    assign address={cy,cx};
    assign alt_ink=detour;
    always @(posedge clk)begin
        if(probe)begin
            xtab[col]<=x[9:2];ytab[row]<=y[9:2];
            cells[index]<=vote[0]?12'd2:vote[1]?12'd0:vote[2]?12'd1:12'd0;
        end else if(state==5 && in_range && free_cell)
            cells[neighbor]<={8'd0,search_alt,1'b1,dir};
        else if(state==14)cells[cursor]<={seed_rank,value[3:0]};
        if(state==1)fifo[0]<=seed;
        else if(state==5 && in_range && free_cell)fifo[tail]<=neighbor;
        if(state==2 && head!=tail)current<=fifo[head];
        if(state==4)value<=cells[in_range?neighbor:9'd0];
        else if(state==8 || state==13)value<=cells[cursor];
        else if(state==15)value<=cells[seed];
    end
    always @(posedge clk or negedge rst_n)begin
        if(!rst_n)begin
            state<=0;solved<=0;no_route<=0;steps<=0;walls<=0;done<=0;
            head<=0;tail<=0;dir<=0;neighbor<=0;in_range<=0;
            alternate<=0;span<=0;detour<=0;search_alt<=0;seed_rank<=0;
        end else begin
            done<=0;
            if(!enable)begin state<=0;solved<=0;no_route<=0;steps<=0;walls<=0;alternate<=0;end
            else case(state)
                0:if(start && !hold)begin
                    walls<=wall_count;steps<=0;solved<=0;no_route<=0;
                    alternate<=0;span<=0;search_alt<=0;seed<=source;
                    if(registered && seen==171 && white && orange && !duplicate)state<=1;
                end else if(draw)begin
                    if(solved)begin
                        // Paint the bypass first. The shortest path then
                        // owns both junction pixels and every common section.
                        cursor<=span!=0?join_at:target;detour<=span!=0;
                        alternate<=span!=0?steps-span:8'd0;state<=7;
                    end else begin done<=1;state<=12;end
                end
                1:begin head<=0;tail<=1;state<=2;end
                2:if(head==tail)begin
                    if(!search_alt)begin no_route<=1;state<=0;end
                    else if(seed==source)begin solved<=1;state<=0;end
                    else state<=15;
                end else begin head<=head+1'b1;dir<=0;state<=3;end
                3:if(!search_alt && current==target)begin
                    cursor<=target;seed_rank<=1;state<=13;
                end else begin
                    case(dir)
                        0:begin neighbor<=current-1'b1;in_range<=current[4:0]!=0;end
                        1:begin neighbor<=current+1'b1;in_range<=current[4:0]!=18;end
                        2:begin neighbor<=current-32;in_range<=current[8:5]!=0;end
                        3:begin neighbor<=current+32;in_range<=current[8:5]!=8;end
                    endcase
                    state<=4;
                end
                4:state<=5;
                5:begin
                    if(in_range && free_cell)tail<=tail+1'b1;
                    gap<={1'b0,value[11:4]}-{1'b0,seed_rank};
                    state<=6;
                end
                6:begin
                    if(search_alt && in_range && current!=seed && !gap[8] && gap[7:0]>span)begin
                        span<=gap[7:0];join_at<=neighbor;branch_next<=current;
                    end
                    dir<=dir+1'b1;state<=dir==3?2:3;
                end
                7:begin cx<=xtab[cursor[4:0]];cy<=ytab[cursor[8:5]];state<=8;end
                8:if(!detour && cursor==source)begin state<=12;done<=1;end else state<=9;
                9:begin
                    if(detour && cursor==join_at)begin parent<=branch_next;state<=10;end
                    else if(detour && !value[3])begin cursor<=target;detour<=0;state<=7;end
                    else begin parent<=previous(cursor,value[1:0]);state<=10;end
                end
                10:begin ex<=xtab[parent[4:0]];ey<=ytab[parent[8:5]];state<=11;end
                11:if(cx==ex && cy==ey)begin
                    cursor<=parent;if(detour)alternate<=alternate+1'b1;state<=8;
                end else if(cx!=ex)cx<=cx<ex?cx+1'b1:cx-1'b1;
                else cy<=cy<ey?cy+1'b1:cy-1'b1;
                12:if(!draw)state<=0;
                // Mark one shortest path. Seed a flood at each path vertex
                // in target-to-source order, never re-entering the path.
                // Each off-path component is visited once from its first
                // contact. Keep its farthest rejoin, breaking ties by BFS
                // distance. Shared entrance/exit corridors remain usable.
                13:state<=14;
                14:if(cursor==source)begin
                    steps<=seed_rank-1'b1;seed_rank<=1;search_alt<=1;seed<=target;state<=1;
                end else if(!value[2] || seed_rank>=171)state<=0;
                else begin cursor<=previous(cursor,value[1:0]);seed_rank<=seed_rank+1'b1;state<=13;end
                15:state<=16;
                16:begin seed<=previous(seed,value[1:0]);seed_rank<=seed_rank+1'b1;state<=1;end
                default:state<=0;
            endcase
        end
    end
endmodule
