// Display only, two clocks. The detector always sees the pre-effect image.
module oracle_effects(
    input wire clk,input wire [9:0] x,input wire [23:0] pixel,
    input wire [7:0] gradient,threshold,input wire [2:0] mode,
    input wire enable,split,output reg [23:0] result
);
    wire [7:0] r=pixel[23:16],g=pixel[15:8],b=pixel[7:0];
    wire [9:0] y_sum={2'b0,r}+{1'b0,g,1'b0}+b+10'd2;
    // Select the warm targets, the blue target and the cyan cue rim.
    wire warm=r>=74 && r>g && b<r[7:1] && g>=r[7:2];
    wire cool=b>=74 && b>g && r<b[7:1];
    reg [23:0] base;
    reg [7:0] y;
    reg outline,divider,colour,clip,bright,stripe;
    reg [2:0] select;
    always @(posedge clk)begin
        base<=pixel;y<=y_sum[9:2];
        colour<=warm || cool;
        clip<=r>=245 || g>=245 || b>=245;
        bright<=r>=215 && g>=215 && b>=215;
        stripe<=x[2];
        outline<=gradient>=threshold;
        select<=!enable || (split && x<512)?3'd0:mode;
        divider<=enable && mode!=0 && split && (x==511 || x==512);
        if(divider)result<=24'h38a2eb;
        else case(select)
            1:result<={3{y}};
            2:result<=colour?base:{3{1'b0,y[7:1]}};
            3:result<=outline?24'hffffff:24'h000000;
            4:result<=outline?24'hffe040:base;
            5:result<=~base;
            6:result<=clip?(stripe?24'hff2440:24'h950025):
                       bright?(stripe?24'hffcd2c:24'hc56408):base;
            7:result<=outline?24'h32ffec:{3'b0,base[23:19],3'b0,base[15:11],2'b0,base[7:2]};
            default:result<=base;
        endcase
    end
endmodule
