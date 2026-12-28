// A frozen frame is published after its last complete RGB burst. Reading a
// previous completed bank is always preferable to exposing a partial capture.
module oracle_commit #(
    parameter integer WORDS=115200
)(
    input wire clk,rst_n,start,write, input wire [1:0] bank, input wire pause,
    output reg [1:0] published, output reg [7:0] short_gray
);
    reg [16:0] words;
    reg [1:0] writing;
    reg pending;
    reg [7:0] lost;
    wire [7:0] next_lost=lost+1'b1;
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            words<=0; pending<=0; writing<=0; published<=2'd3;
            short_gray<=0; lost<=0;
        end else if(start) begin
            if(pending && !(&lost)) begin
                lost<=next_lost; short_gray<=next_lost^(next_lost>>1);
            end
            pending<=!pause; writing<=bank; words<=0;
        end else if(write && pending) begin
            if(words==WORDS-1) begin
                published<=writing; pending<=0;
            end else words<=words+1'b1;
        end
    end
endmodule

// One event per excursion. The source registered Gray code crosses to video.
module oracle_event_count(
    input wire clk,rst_n,event_in,
    output reg [7:0] gray
);
    reg [7:0] counter;
    reg previous;
    wire [7:0] count=counter+1'b1;
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin counter<=0; previous<=0; gray<=0; end
        else begin
            previous<=event_in;
            if(event_in && !previous && !(&counter)) begin
                counter<=count; gray<=count^(count>>1);
            end
        end
    end
endmodule

module oracle_health(
    input wire clk,rst_n, input wire [23:0] async_gray,output reg [23:0] counts
);
    (* async_reg="true" *) reg [23:0] meta, sync;
    function [7:0] decode;
        input [7:0] g;
        integer n;
        begin
            decode[7]=g[7];
            for(n=6;n>=0;n=n-1) decode[n]=g[n]^decode[n+1];
        end
    endfunction
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin meta<=0; sync<=0; counts<=0; end
        else begin
            meta<=async_gray; sync<=meta;
            counts<={decode(sync[23:16]),decode(sync[15:8]),decode(sync[7:0])};
        end
    end
endmodule

// Instrument the write side in its own source clock. Publish the last completed
// frame (not a rolling counter sampled across the clock boundary).
module oracle_input_audit(
    input wire clk,rst_n,sof,valid,full,input wire [8:0] used,
    output reg [43:0] stats,output wire [7:0] gray
);
    reg [17:0] words;
    reg [11:0] blocked;
    reg [8:0] peak;
    reg [4:0] starts;
    reg [7:0] wrong;
    reg armed;
    oracle_event_count overflow(clk,rst_n,sof && armed && blocked!=0,gray);
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            words<=0; blocked<=0; peak<=0; starts<=0; stats<=0; armed<=0; wrong<=0;
        end else if(sof) begin
            stats<={wrong,peak,blocked[8:0],words};
            if(armed && words!=115200 && !(&wrong)) wrong<=wrong+1'b1;
            words<={17'd0,valid}; blocked<={11'd0,valid && full}; peak<=0;
            if(!(&starts)) starts<=starts+1'b1;
            if(starts>=1) armed<=1;
        end else if(valid) begin
            if(!(&words)) words<=words+1'b1;
            if(full && !(&blocked)) blocked<=blocked+1'b1;
            if(used>peak)peak<=used;
        end
    end
endmodule
