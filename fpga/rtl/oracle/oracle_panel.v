// Four independent indicators and two four-digit common anode modules.
// SEL drives PNP9012 high-side switches through RN4/RN5. Low turns ON.
 // DIG sinks current. Both groups idle HIGH. Switch SW6 routes these pins.
module oracle_panel(
    input wire clk,rst_n,sof,commit,seen,clean,linked,locked,valid_result,
    input wire [1:0] scene,input wire [15:0] value,input wire [31:0] ticks,stamp,
    input wire [11:0] second_value,input wire second_valid,
    output reg [3:0] led,output reg [7:0] segments,digits,
    output reg [7:0] measured_fps,output reg [15:0] age_ms
);
    reg [25:0] second;
    reg [7:0] frames;
    reg [15:0] scan;
    reg [31:0] age;
    reg [15:0] estimate;
    reg [7:0] fps;
    reg [4:0] shift;
    reg [15:0] input_a,input_b;
    reg [15:0] display_a,display_b,work_a,work_b;
    function [15:0] bcd_shift;
        input [15:0] old;input next;
        integer i;reg [15:0] tmp;
        begin
            tmp=old;
            for(i=0;i<4;i=i+1) if(old[4*i+:4]>=5)tmp[4*i+:4]=old[4*i+:4]+3;
            bcd_shift={tmp[14:0],next};
        end
    endfunction
    function [7:0] decode;
        input [3:0] v;
        begin
            case(v)
                0:decode=8'hc0;1:decode=8'hf9;2:decode=8'ha4;3:decode=8'hb0;
                4:decode=8'h99;5:decode=8'h92;6:decode=8'h82;7:decode=8'hf8;
                8:decode=8'h80;9:decode=8'h90;default:decode=8'hbf;
            endcase
        end
    endfunction
    reg [31:0] bcd;
    reg [3:0] interval;
    reg [1:0] last_scene;
    reg last_valid,last_valid_b,was_locked,have_value,have_second,prepared_point,point;
    reg second_point,prepared_second;
    // Change the scan buffer only while all eight transistors are off.
    wire refresh_now=(scene!=last_scene || locked!=was_locked || interval==0 || valid_result!=last_valid || second_valid!=last_valid_b);
    wire [2:0] digit=scan[15:13];
    wire [4:0] digitpos={digit[2],~digit[1:0],2'b0};
    always @(posedge clk or negedge rst_n)
        if(!rst_n) begin
            second<=0;frames<=0;fps<=0;measured_fps<=0;scan<=0;led<=0;segments<=255;digits<=255;
            bcd<=32'hffffffff;last_valid_b<=0;have_second<=0;prepared_second<=0;second_point<=0;point<=0;interval<=0;was_locked<=0;last_scene<=0;last_valid<=0;have_value<=0;prepared_point<=0;
            age<=0;estimate<=0;age_ms<=0;shift<=0;work_a<=0;work_b<=0;display_a<=16'hffff;display_b<=16'hffff;
        end else begin
            scan<=scan+1'b1;
            led<={locked,linked,clean,seen};
            if(second==52001999) begin
                second<=0;fps<=frames;frames<=commit;
            end else begin
                second<=second+1'b1;
                if(commit) frames<=frames+1'b1;
            end
            if(sof) begin
                age<=stamp!=0?ticks-stamp:0;estimate<=0;
                interval<=interval==11?0:interval+1'b1;
                last_scene<=scene;last_valid<=valid_result;last_valid_b<=second_valid;was_locked<=locked;measured_fps<=fps;
                if(refresh_now)begin
                    input_a<=value;input_b<={4'd0,second_value};
                    have_value<=valid_result;have_second<=second_valid;
                    prepared_point<=scene==0 && valid_result;
                    prepared_second<=scene==0 && second_valid;
                    work_a<=0;work_b<=0;shift<=16;
                end
            end else if(age>=50000 && estimate<9999) begin
                age<=age-32'd50000;estimate<=estimate+1'b1;
            end else age_ms<=estimate;
            if(shift!=0) begin
                shift<=shift-1'b1;
                input_a<=input_a<<1;input_b<=input_b<<1;
                work_a<=bcd_shift(work_a,input_a[15]);
                work_b<=bcd_shift(work_b,input_b[15]);
            end else begin display_a<=have_value?work_a:16'hffff;display_b<=have_second?work_b:16'hffff;end
            // 793 complete scans/s at 52 MHz. Blank for ~3.7 us, with
            // 1.85 us each for transistor turnoff and segment settling.
            if(scan==0 && shift==0 && !sof) begin
                bcd<={display_b,display_a};point<=prepared_point;second_point<=prepared_second;
            end
            if(scan[12:0]<192) digits<=8'hff;
            else digits<=~(8'b1<<digit);
            if(scan[12:0]==96)segments<=decode(bcd[digitpos+:4]) & (((point && digit==2) || (second_point && digit==6))?8'h7f:8'hff);
        end
endmodule
