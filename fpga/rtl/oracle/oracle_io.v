// HX1P35A physical controls. Presses are latched until the compositor's next SOF.
module oracle_keys #(parameter integer TICKS=780000) (
    input wire clk, rst_n,
    input wire [3:0] keys_n,
    output reg [3:0] press, output wire [3:0] held
);
    (* async_reg="true" *) reg [3:0] meta, sync;
    reg [3:0] stable;
    reg [19:0] duration [0:3];
    integer n;
    assign held = ~stable;
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            meta<=15; sync<=15; stable<=15; press<=0;
            for(n=0;n<4;n=n+1) duration[n]<=0;
        end else begin
            meta<=keys_n; sync<=meta; press<=0;
            for(n=0;n<4;n=n+1) begin
                if(sync[n]==stable[n]) duration[n]<=0;
                else if(duration[n]==TICKS-1) begin
                    duration[n]<=0;
                    stable[n]<=sync[n];
                    press[n]<=!sync[n];
                end else duration[n]<=duration[n]+1'b1;
            end
        end
    end
endmodule

// 8N1 at 2 Mbaud from the 52 MHz pixel clock.
module oracle_serial #(parameter integer DIV=26)(
    input wire clk, rst_n, rx, send, input wire [7:0] data,
    output wire tx, ready,
    output reg valid, output reg [7:0] op, arg,
    input wire stream, output reg received_ok, output reg [7:0] received
);
    reg [9:0] sh;
    reg [3:0] bits;
    reg [5:0] phase;
    assign ready=(bits==0);
    assign tx=sh[0];
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin sh<=10'h3ff; bits<=0; phase<=0; end
        else if(ready) begin
            if(send) begin sh<={1'b1,data,1'b0}; bits<=10; phase<=DIV-1; end
        end else if(phase==0) begin
            phase<=DIV-1; bits<=bits-1'b1; sh<={1'b1,sh[9:1]};
        end else phase<=phase-1'b1;
    end

    (* async_reg="true" *) reg [1:0] rx_sync;
    reg [3:0] rbits;
    reg [5:0] rphase;
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            rx_sync<=3; rbits<=0; rphase<=0; received<=0; received_ok<=0;
        end else begin
            rx_sync<={rx_sync[0],rx}; received_ok<=0;
            if(rbits==0) begin
                if(!rx_sync[1]) begin rbits<=10; rphase<=(DIV/2)-1; end
            end else if(rphase!=0) rphase<=rphase-1'b1;
            else begin
                rphase<=DIV-1; rbits<=rbits-1'b1;
                if(rbits==10) begin if(rx_sync[1]) rbits<=0; end
                else if(rbits==1) received_ok<=rx_sync[1];
                else received<={rx_sync[1],received[7:1]};
            end
        end
    end
    // Commands: A5 op arg (5A xor op xor arg), 5 ms gap timeout.
    reg [1:0] parser;
    reg [17:0] idle;
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin valid<=0; parser<=0; idle<=0; op<=0; arg<=0; end
        else begin
            valid<=0;
            if(stream) begin idle<=0; parser<=0; end
            else if(received_ok) begin
                idle<=0;
                case(parser)
                    0: if(received==8'ha5) parser<=1;
                    1: begin op<=received; parser<=2; end
                    2: begin arg<=received; parser<=3; end
                    3: begin valid<=(received==(8'h5a^op^arg)); parser<=0; end
                endcase
            end else if(&idle) parser<=0;
            else idle<=idle+1'b1;
        end
    end
endmodule
