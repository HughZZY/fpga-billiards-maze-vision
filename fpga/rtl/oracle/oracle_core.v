// ORACLE LAB. Controls apply on SOF. Every measured state originates from
// the camera. Serial input configures parameters or optional display lines.
module oracle_core (
    input wire clk,rst_n,input wire [3:0] keys_n,switches,
    input wire uart_rx,output wire uart_tx,
    output wire [3:0] led,output wire [7:0] segments,digits,output wire [23:0] ae_rgb,
    output wire ae_de,ae_sof,ae_freeze,freeze_ddr,
    input wire [43:0] audit,input wire [23:0] health,input wire [7:0] seen,
    input wire [35:0] exposure,
    input wire [31:0] ticks,stamp,
    input wire in_de,in_sof,in_eol,in_hs,in_vs,input wire [23:0] in_rgb,
    output wire out_de,out_sof,out_eol,out_hs,out_vs,output reg [23:0] out_rgb
);
    wire [3:0] press,held;
    oracle_keys buttons(clk,rst_n,keys_n,press,held);
    wire tx_send,tx_ready,cmd,rx_cmd;
    wire [7:0] tx_data,op,arg;
    oracle_serial serial(clk,rst_n,uart_rx,tx_send,tx_data,uart_tx,tx_ready,rx_cmd,op,arg,1'b0,,);
    (* async_reg="true" *) reg [3:0] sw_meta,sw_sync;
    reg [3:0] sw,previous_sw,saved_sw;
    // SW2 low makes the UART output-only. Gate before the key decoder,
    // ISP, mode registers and line RAM. Only physical buttons remain live.
    assign cmd=rx_cmd && sw_sync[1] && sw[1];
    reg host_prev;
    reg [7:0] ttl;
    // A lost heartbeat returns control to the physical keys as well.
    wire isolate=(host_prev && !sw[1]) || (sof && ttl==1 && !cmd);
    wire linked=sw[1] && (ttl!=0);
    wire assist=linked;
    reg look_req;
    wire local_look=!assist && look_req && scene==0;
    wire rod_ok;
    wire [11:0] bearing;
    reg [31:0] key_counts;
    reg [3:0] pending,events;
    reg [1:0] next_view,view,scene_req,scene;
    reg lock,extended,tap_raw,raw,compact,plane_req;
    reg [7:0] minimum;
    reg [5:0] radius;
    reg [2:0] pocket_req;
    reg [9:0] set_r,set_b;
    reg [21:0] wb_c;
    wire [43:0] wb;
    reg [2:0] variant,variant_req;
    reg [7:0] threshold,threshold_req;
    localparam [7:0] friction=8'd125;
    reg split,split_req;
    reg sight;
    reg [1:0] choose_ball;
    wire [7:0] edge_strength;
    assign freeze_ddr=scene==3 && lock;
    wire de,sof,eol,hs,vs;
    wire [23:0] rgb,graded;
    reg [31:0] grade,staged_grade;
    reg [15:0] sample_xy;
    reg [7:0] staged_x;
    reg [1:0] ui_req,ui;
    wire [383:0] objects;
    wire [63:0] extra;
    wire [383:0] transmitted;
    genvar lane;
    generate for(lane=0;lane<8;lane=lane+1)begin: wire_extra
        assign transmitted[lane*48+:48]={objects[lane*48+32+:16],
            extra[lane*8+4+:4],objects[lane*48+16+:12],
            extra[lane*8+:4],objects[lane*48+:12]};
    end endgenerate
    wire [7:0] present,masks;
    wire [39:0] bounds;
    wire table_ok,balls_ok,updated,solved,ray_valid;
    wire map_ready,taking,allowed,map_view,clipped;
    wire [11:0] hot;
    wire [9:0] corrected_tiles;
    wire [7:0] reflection;
    wire [10:0] midx=({1'b0,bounds[19:10]}+bounds[9:0])>>1;
    wire [10:0] midy=({1'b0,bounds[39:30]}+bounds[29:20])>>1;
    wire [9:0] greenx=objects[153:144],greeny=objects[169:160];
    wire tabs=greenx+11'd42>midx && greenx<midx+11'd42 && greeny+11'd42>midy && greeny<midy+11'd42;
    wire arm_page=scene==0 && table_ok && present[3] && !present[1] && !present[2] && tabs;
    // Metering is before WB and grading. Require sustained changes in
    // distinct exposures, with a gap between the dark and bright thresholds.
    // Manual UART settings override the preset until physical takeover.
    reg adaptive,dim_table;
    reg [2:0] light_count;
    wire [7:0] meter=wb[27:20];
    wire different_light=dim_table ? meter>=28 : meter<=21;
    wire use_dim=dim_table && (scene==0 || scene==2);
    wire [9:0] preset_r=use_dim?10'd324:10'd296;
    wire [9:0] preset_b=use_dim?10'd552:10'd484;
    wire [7:0] preset_floor=use_dim?8'd46:8'd98;
    always @(posedge clk or negedge rst_n)begin
        if(!rst_n)begin light_count<=0;dim_table<=0;end
        else if(updated)begin
            if(!different_light || meter==0 || arm_page || taking || map_ready || lock)
                light_count<=0;
            else if(&light_count)begin light_count<=0;dim_table<=!dim_table;end
            else light_count<=light_count+1'b1;
        end
    end
    wire maze_valid,unreachable,maze_write,maze_done,maze_draw;
    wire [7:0] steps,walls,alternate;
    wire alt_ink;
    wire [15:0] maze_address;
    wire permit=scene==0?(local_look?rod_ok:solved):scene==1?ray_valid:scene==2?maze_valid:1'b1;
    oracle_color isp(clk,rst_n,{in_de,in_sof,in_eol,in_hs,in_vs},in_rgb,stamp,
        wb_c,sample_xy,grade,sw[0],table_ok,arm_page,updated,bounds,(cmd && op==20) || isolate,isolate?2'd1:arg[1:0],
        map_ready,taking,allowed,map_view,clipped,hot,reflection,{de,sof,eol,hs,vs},rgb,graded,wb,edge_strength,corrected_tiles);
    assign ae_rgb=rgb;assign ae_de=de;assign ae_sof=sof;assign ae_freeze=grade[29] || arm_page || taking || map_ready || freeze_ddr;
    // During the first active pixel, use exactly the values the registers
    // will hold after this edge. D5 is button[0], silk-screen KEY1.
    wire cycle_fx=assist?(pending[2] && scene==3):pending[0];
    wire [2:0] chosen_fx=cycle_fx?variant_req+3'd1:variant_req;
    wire [1:0] display_view=sof?next_view:view;
    reg [9:0] cx,cy;
    wire [9:0] x=sof?0:cx,y=sof?0:cy;
    wire [9:0] px,py;
    wire [23:0] camera;
    wire aiming=sight && assist && scene==0 && !lock;
    // Select one target for the on-board six-pocket solver. P1 on
    // the wire always remains the raw orange channel, even when absent.
    wire [1:0] selected=scene!=0?0:choose_ball!=0?choose_ball:
                        present[1]?0:extra[31:24]>=20?1:extra[63:56]>=20?2:0;
    wire [31:0] other=selected==1?extra[31:0]:extra[63:32];
    wire [47:0] obj_alt={8'd0,other[31:24],4'd0,other[13:12],other[23:14],
                        4'd0,other[1:0],other[11:2]};
    wire [383:0] chosen={objects[383:96],selected==0?objects[95:48]:obj_alt,objects[47:0]};
    wire [7:0] found_mask={present[7:2],selected==0?present[1]:other[31:24]>=20,present[0]};
    reg [15:0] anim;
    integer k;
    always @(posedge clk or negedge rst_n)begin
        if(!rst_n)begin
            sw_meta<=0;sw_sync<=0;sw<=4'b1110;host_prev<=1;previous_sw<=0;saved_sw<=0;
            cx<=0;cy<=0;next_view<=0;view<=0;scene_req<=0;scene<=0;
            pending<=0;events<=0;lock<=0;extended<=0;tap_raw<=0;raw<=0;compact<=1;plane_req<=0;
            adaptive<=1;minimum<=98;radius<=16;sight<=0;choose_ball<=0;key_counts<=0;anim<=0;ttl<=0;pocket_req<=7;
            look_req<=0;set_r<=296;set_b<=484;wb_c<={2'd2,10'd296,10'd484};
            grade<=32'h06808080;staged_grade<=32'h06808080;
            sample_xy<=16'h804b;staged_x<=128;ui_req<=0;ui<=0;variant<=0;variant_req<=0;
            threshold<=28;threshold_req<=28;split<=0;split_req<=0;
        end else begin
            sw_meta<=switches;sw_sync<=sw_meta;host_prev<=sw[1];
            if(de) begin cx<=x+1'b1;cy<=x==1023?(y==599?0:y+1'b1):y;end
            pending<=(sof?4'd0:pending)|press|((cmd && op==1)?arg[3:0]:4'd0);
            for(k=0;k<4;k=k+1) if(press[k])key_counts[8*k+:8]<=key_counts[8*k+:8]+1'b1;
            if(sof)begin
                if(adaptive)begin
                    minimum<=preset_floor;wb_c<={2'd2,preset_r,preset_b};
                end
                events<=pending;anim<=anim+1'b1;
                saved_sw<=previous_sw;previous_sw<=sw_sync;
                if(previous_sw==saved_sw && saved_sw==sw_sync)sw<=sw_sync;
                if(ttl!=0)ttl<=ttl-1'b1;
                view<=next_view;raw<=tap_raw;ui<=ui_req;
                scene<=pending[3]?scene_req+1'b1:scene_req;
                if(pending[3])scene_req<=scene_req+1'b1;
                variant<=chosen_fx;threshold<=threshold_req;split<=split_req;
                if(cycle_fx)variant_req<=chosen_fx;
                if(pending[3] || scene!=scene_req || (pending[1] && (assist || scene==0)))lock<=0;
                else if((scene!=3 && !table_ok) || arm_page)lock<=0;
                else if(!assist && pending[2])lock<=!lock && permit;
                else if(assist && pending[0] && permit)lock<=1;
                if(!assist && pending[1])begin
                    if(scene==0)look_req<=!look_req;
                    else split_req<=!split_req;
                end
                if(!assist && pending[3])split_req<=0;
                if(assist && pending[2] && scene==0)pocket_req<=pocket_req>=5?(pocket_req==5?7:0):pocket_req+1'b1;
                if(pending[3] || scene!=scene_req)pocket_req<=7;
            end
            if(isolate)begin
                // Discard a previous UART lock, target and host-selected view.
                pending<=0;lock<=0;ttl<=0;sight<=0;choose_ball<=0;pocket_req<=7;
                next_view<=0;ui_req<=0;variant_req<=0;split_req<=0;
                tap_raw<=0;extended<=0;compact<=1;plane_req<=0;
                adaptive<=1;minimum<=preset_floor;radius<=16;wb_c<={2'd2,preset_r,preset_b};
                look_req<=0;set_r<=preset_r;set_b<=preset_b;grade<=32'h06808080;staged_grade<=32'h06808080;
            end else if(cmd)begin
                ttl<=120;
                case(op)
                    2:next_view<=arg[1:0];
                    3:tap_raw<=arg[0];
                    4:if(arg>=24 && arg<=240)begin minimum<=arg;adaptive<=0;end
                    5:extended<=arg[0];
                    6:scene_req<=arg[1:0];
                    7:if(arg>=3 && arg<=48)radius<=arg[5:0];
                    8:begin compact<=arg[0];plane_req<=arg[1];end
                    9:pocket_req<=arg[2:0];
                    10:if(arg>=32)set_r<={arg,2'b0};
                    11:if(arg>=32)set_b<={arg,2'b0};
                    12:begin wb_c<={arg[1:0],set_r,set_b};adaptive<=0;end
                    13:staged_x<=arg;
                    14:if(arg<150)sample_xy<={staged_x,arg};
                    15:staged_grade[23:16]<=arg;
                    16:staged_grade[15:8]<=arg;
                    17:staged_grade[7:0]<=arg;
                    18:grade<={2'd0,arg[5:0],staged_grade[23:0]};
                    19:ui_req<=arg[1:0];
                    21:variant_req<=arg[2:0];
                    22:if(arg!=0)threshold_req<=arg;
                    24:split_req<=arg[0];
                    25:sight<=arg[0];
                    26:if(!lock && arg<=2)choose_ball<=arg[1:0];
                    27:adaptive<=arg[0];
                    default:;
                endcase
            end
        end
    end
    wire [31:0] measurement_stamp;
    wire commit;
    oracle_measure eyes(clk,rst_n,de,sof,x,y,rgb,minimum,scene==0,clipped,stamp,objects,measurement_stamp,commit,present,masks,bounds,extra);
    oracle_guard registration(clk,rst_n,commit,found_mask,chosen,bounds,scene,table_ok,balls_ok,updated);
    wire plan_done,plan_busy;
    wire [11:0] deg,cut;
    wire [6:0] force_value;
    wire [2:0] pocket;
    wire [9:0] gx,gy,cuex,cuey,objx,objy;
    wire [9:0] endx,endy,contact_x,contact_y;
    wire ray_plot,ray_hit,ray_go,ray_done;
    wire rect_done,rect_valid;
    wire [55:0] table_xy;
    // Fuse the white centre and annulus only after the geometric rim gate.
    // Coordinates are quarter pixels, with fractional bits at [11:10].
    function [15:0] fused;
        input [15:0] centre,ring;
        reg [13:0] total;
        begin
            total={centre[9:0],centre[11:10]}*3+{ring[9:0],ring[11:10]}+2;
            fused={4'd0,total[3:2],total[13:4]};
        end
    endfunction
    wire [31:0] white_xy={fused(objects[31:16],objects[127:112]),fused(objects[15:0],objects[111:96])};
    // Re-use one homography and one CORDIC. First transform the object
    // ball, then transform the shaft marker while the plot RAM clears.
    reg measuring_rod;
    wire rod_request=scene==0 && plan_done && !lock;
    wire rod_seen=table_ok && present[0] && present[2] && present[3] &&
        objects[191:176]>=9 && objects[191:176]<600 && objects[47:32]>=8 &&
        objects[143:128]>=8 && !arm_page;
    always @(posedge clk or negedge rst_n)
        if(!rst_n)measuring_rod<=0;
        else if(rod_request)measuring_rod<=1;
        else if(rect_done || scene!=0)measuring_rod<=0;
    wire [383:0] sample_points=scene==1?{objects[383:96],objects[47:0],16'd0,6'd0,endy,6'd0,endx}:
        {chosen[383:96],measuring_rod?objects[191:144]:chosen[95:48],chosen[47:32],white_xy};
    oracle_rectify geometry(clk,rst_n,(updated && scene==0 && !lock) || rod_request || (ray_done && scene==1),
        scene==1?ray_valid:rod_request?rod_seen:balls_ok,sample_points,rect_done,rect_valid,table_xy);
    oracle_plan solver(clk,rst_n,rect_done && scene==0 && !measuring_rod,lock,table_xy,rect_valid,pocket_req,friction,
        solved,deg,cut,force_value,pocket,gx,gy,cuex,cuey,objx,objy,plan_done,plan_busy,
        rect_done && scene==0 && measuring_rod,rod_ok,bearing);
    wire [2:0] bounces;
    wire [15:0] ray_addr;
    wire [1:0] ray_color,ink;
    wire signed [10:0] velocity_x,velocity_y;
    oracle_ray motion(clk,rst_n,ray_go,scene,objects,(table_ok && scene==1)?present:8'd0,bounds,radius,lock,
        ray_plot,ray_addr,ray_color,endx,endy,contact_x,contact_y,bounces,ray_hit,
        ray_valid,ray_done,velocity_x,velocity_y);
    oracle_maze navigator(clk,rst_n,de,sof,x,y,rgb,masks,bounds,scene==2,table_ok,
        updated,lock,maze_draw,maze_valid,unreachable,steps,walls,maze_write,maze_address,maze_done,alternate,alt_ink);
    wire drawing,late;
    // Freeze the displayed start positions with the shot. The live positions
    // keep updating over UART so the user can compare after the strike.
    reg [73:0] saved_pos;
    reg [39:0] saved_bounds;
    always @(posedge clk) if(updated && !lock)begin
        saved_pos<=chosen[73:0];saved_bounds<=bounds;
    end
    wire [5:0] imported;
    wire beam_plot,beam_done;
    wire [15:0] beam_addr;
    wire [1:0] beam_color,beam_hit;
    oracle_beam beam(clk,rst_n,ray_go && local_look,rod_ok && table_ok,white_xy,objects[175:144],
        objects[95:48],extra,bounds,beam_plot,beam_done,beam_addr,beam_color,beam_hit);
    wire redraw=updated && !(scene==0 && !assist && lock);
    oracle_lines strokes(clk,rst_n,redraw,scene,cmd,op,arg,assist,x,y,de,
        local_look?beam_plot:ray_plot,local_look?beam_addr:ray_addr,local_look?beam_color:ray_color,
        ray_go,local_look?beam_done:ray_done,solved && !aiming && !local_look,pocket,gx,gy,{310'b0,saved_pos},saved_bounds,
        maze_write,maze_address,maze_done,maze_draw,alt_ink,ink,drawing,late,imported);
    wire [7:0] fps;
    wire [15:0] age_ms;
    // SW3 high enables the optical overlays. SW4 low opens maintenance
    // readouts. A UART override can force a clean view or diagnostics.
    wire diag=ui==2 || (ui==0 && !sw[3]);
    wire good=(&seen) && !late && health==0;
    wire found=scene==0?solved:permit;
    // Keep one rectified intercept coordinate for a captured trajectory.
    // Corner noise on later frames must not change the announced result.
    reg landing_saved;
    reg [9:0] landing;
    always @(posedge clk or negedge rst_n)begin
        if(!rst_n)begin landing_saved<=0;landing<=0;end
        else if(scene!=1 || !ray_valid)landing_saved<=0;
        else if(rect_done && rect_valid && !landing_saved)begin
            landing<=table_xy[13:4]+table_xy[3];landing_saved<=1;
        end
    end
    wire [9:0] metric=scene==1?landing:scene==2?{2'd0,steps}:scene==3?{7'd0,variant}+1'b1:bearing[9:0];
    wire [9:0] metric_y=scene==2?{2'd0,walls}:scene==0?corrected_tiles:endy;
    // The panel is read by humans. Ignore sub-degree solver jitter and
    // blink-length interruptions, but never extend the validity of K1.
    reg [11:0] shown_angle;
    reg [3:0] display_hold;
    always @(posedge clk or negedge rst_n)begin
        if(!rst_n)begin shown_angle<=0;display_hold<=0;end
        else if(sof)begin
            if(scene!=0 || !table_ok || arm_page)display_hold<=0;
            else if(solved)begin
                display_hold<=12;
                if(lock || !display_hold || deg>shown_angle+2 || shown_angle>deg+2)
                    shown_angle<=deg;
            end else if(display_hold!=0)display_hold<=display_hold-1'b1;
        end
    end
    reg [11:0] shown_rod;
    reg [3:0] rod_hold;
    always @(posedge clk or negedge rst_n)
        if(!rst_n)begin shown_rod<=0;rod_hold<=0;end
        else if(sof)begin
            if(scene!=0 || !table_ok || arm_page)rod_hold<=0;
            else if(rod_ok)begin
                rod_hold<=8;
                if(lock || !rod_hold || bearing>shown_rod+1 || shown_rod>bearing+1)shown_rod<=bearing;
            end else if(rod_hold!=0)rod_hold<=rod_hold-1'b1;
        end
    wire [11:0] aux_value=scene==0?shown_rod:scene==2?{4'd0,alternate}:{4'd0,fps};
    wire aux_valid=scene==0?rod_hold!=0:scene==2?(maze_valid && alternate!=0):fps!=0;
    oracle_panel panel(clk,rst_n,sof,commit,&seen,good,linked,lock,scene==0?display_hold!=0:permit,scene,
        scene==0?{4'd0,shown_angle}:{6'd0,metric},ticks,stamp,aux_value,aux_valid,led,segments,digits,fps,age_ms);
    wire glyph,dim;
    wire [23:0] text_color;
    oracle_hud hud(clk,rst_n,sof,x,y,scene,lock,found,good,assist && imported!=0,diag,
        arm_page,map_ready,table_ok,&found_mask[2:0],balls_ok,unreachable,deg,bearing,pocket,variant,local_look,rod_ok,split,
        fps,age_ms,metric,alternate,glyph,dim,text_color);
    wire [23:0] class_rgb=|masks[7:4]?24'hff46d4:masks[0]?24'he7f1fc:
        masks[1]?24'hffad43:masks[2]?24'h40deff:masks[3]?24'h32ff79:24'h07121e;
    wire [23:0] base_rgb=map_view?((x==511 || x==512)?24'h38a2eb:graded):
                         display_view==2?class_rgb:display_view==3?rgb:graded;
    wire [23:0] effect;
    oracle_effects effects(clk,x,base_rgb,edge_strength,
        sof?threshold_req:threshold,sof?chosen_fx:variant,
        display_view==0 && !map_view,sof?split_req:split,effect);
    // Matched to the 4-clock output stage. Draw the predicted catch point
    // over the camera view without borrowing the billiards line memory.
    reg [9:0] gap_x,gap_y;
    reg [10:0] taxi;
    reg under,gate,dot,tip;
    always @(posedge clk)begin
        gap_x<=x>endx?x-endx:endx-x;
        gap_y<=y>endy?y-endy:endy-y;
        under<=y>=endy;
        taxi<=gap_x+gap_y;
        gate<=under && gap_x<=38 && gap_y>=5 && gap_y<=11;
        dot<=gap_x<4 && gap_y<4;
        tip<=gate || dot || (taxi>=15 && taxi<=18);
    end
    reg [23:0] c3;
    reg [1:0] ink2,ink3;
    reg visible;
    wire [23:0] route=ink3==1?24'hffcf55:ink3==2?24'h53f5c7:24'h69cfff;
    wire vision_mode=table_ok && ((scene==0 && (aiming?imported!=0:local_look?rod_ok:solved)) || (scene==1 && ray_valid) || scene==2);
    wire show_ui=view==0 && ui!=1 && (diag || ui==3 || sw[2]) && (!assist || diag || vision_mode || (scene==0 && table_ok));
    wire [23:0] faded={2'b0,c3[23:18],2'b0,c3[15:10],2'b0,c3[7:2]}+24'h050e1a;
    // Latch the actual HDMI colour index in the same cycle as out_rgb.
    // The thumbnail under each line must contain the unobscured backdrop.
    reg [1:0] painted;
    reg [23:0] backdrop;
    always @(posedge clk)begin
        c3<=effect;ink2<=ink;ink3<=ink2;
        painted<=0;backdrop<=c3;
        if(!show_ui || map_view) out_rgb<=c3;
        else if(glyph && (!aiming || diag)) out_rgb<=text_color;
        else if(dim && (!aiming || diag)) out_rgb<=faded;
        else if(scene==1 && vision_mode && tip && view==0)out_rgb<=24'h36fff0;
        else if(visible && vision_mode && ink3!=0 && view==0)begin
            out_rgb<=route;painted<=ink3;
        end
        else out_rgb<=c3;
    end
    always @(posedge clk or negedge rst_n)if(!rst_n) visible<=0;else if(sof)visible<=measurement_stamp!=0;
    vision_delay #(.WIDTH(49),.CYCLES(4)) monitor(clk,rst_n,{x,y,graded,de,sof,eol,hs,vs},
        {px,py,camera,out_de,out_sof,out_eol,out_hs,out_vs});
    // Pack optional controls into the unused top bits of eight coordinates.
    wire [47:0] settings={hot>255?8'hff:hot[7:0],sample_xy,grade[23:0]};
    wire [671:0] report={
        (assist?sight:local_look),split,radius,threshold[7:6],imported,selected,variant,pocket_req,minimum,
        wb_c[21:20],grade[29:24],fps,
        settings[47:42],metric_y,settings[41:36],metric,settings[35:30],(scene==2?{2'd0,alternate}:objy),settings[29:24],objx,
        settings[23:18],cuey,settings[17:12],cuex,settings[11:6],gy,settings[5:0],gx,
        friction[7:4],cut,threshold[5:1],pocket,threshold[0],force_value,friction[3:0],deg,
        measurement_stamp,transmitted,
        table_ok,late,(scene==2?maze_valid:solved && scene==0),ray_valid,(scene==2?unreachable:ray_hit),(scene==0?{rod_ok,bearing[11:10]}:bounces),present,ui,linked,lock,sw,arm_page,map_ready,taking,allowed,map_view,balls_ok,scene};
    wire maze_plane=plane_req && !compact && scene==2 && view==0 && !raw;
    oracle_capture #(.BUILD(8'hdc)) capture(
        .clk(clk),.rst_n(rst_n),.de(out_de),.sof(out_sof),.eol(out_eol),
        .x(px),.y(py),.pixel(raw?camera:out_rgb),
        .mode({raw,extended,scene,maze_plane,compact,view}),.seen(seen),.keys({events,held}),
        .painted(painted),.backdrop(backdrop),
        .ticks(ticks),.stamp(stamp),.key_counts(key_counts),.exposure(exposure),.wb(extended?audit:wb),
        .health(health),.app(report),.ready(tx_ready),.send(tx_send),.data(tx_data));
endmodule
