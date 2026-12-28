// Three-cycle glyph pipe. All values are held for a full visible raster.
module oracle_hud(
    input wire clk,rst_n,sof,input wire [9:0] x,y,
    input wire [1:0] scene,input wire locked,found,good,assist,debug,
    input wire black_page,reference_ok,registered_ok,pair_seen,still,unreachable,
    input wire [11:0] angle,input wire [11:0] bearing,input wire [2:0] pocket,
    input wire [2:0] fx,input wire looking,rod_ok,split,
    input wire [7:0] fps,input wire [15:0] age,input wire [9:0] metric,input wire [7:0] alternate,
    output reg highlight,dim,output reg [23:0] ink
);
    localparam MILK=24'hf1f1da,GOLD=24'hffbc50,JADE=24'h49efc4,GRAY=24'h87a3af;
    reg [15:0] show_a,show_b,val_a,val_b,a,b;
    reg [4:0] n;
    function [15:0] shift;
        input [15:0] old;input next;integer j;reg [15:0] w;
        begin
            w=old;
            for(j=0;j<4;j=j+1)if(old[j*4+:4]>4) w[j*4+:4]=old[j*4+:4]+3;
            shift={w[14:0],next};
        end
    endfunction
    always @(posedge clk or negedge rst_n)
        if(!rst_n)begin n<=0;show_a<=0;show_b<=0;end
        else if(sof)begin
            n<=16;a<=0;b<=0;val_a<=debug?fps:scene==0?angle:metric;val_b<=debug?age:scene==2?alternate:bearing;
        end else if(n!=0)begin
            a<=shift(a,val_a[15]);b<=shift(b,val_b[15]);
            val_a<=val_a<<1;val_b<=val_b<<1;n<=n-1'b1;
        end else begin show_a<=a;show_b<=b;end
    function [6:0] decimal;
        input [3:0] digit;begin decimal={2'b0,digit}+1'b1;end
    endfunction
    reg [7:0] g;
    reg [31:0] fx_text;
    always @* case(fx)
        0:fx_text={8'd128,8'd129,8'd0,8'd0}; // original
        1:fx_text={8'd130,8'd24,8'd0,8'd0};
        2:fx_text={8'd131,8'd132,8'd22,8'd133};
        3:fx_text={8'd134,8'd135,8'd136,8'd137};
        4:fx_text={8'd128,8'd129,8'd138,8'd139};
        5:fx_text={8'd64,8'd133,8'd0,8'd0};
        6:fx_text={8'd140,8'd141,8'd142,8'd143};
        default:fx_text={8'd144,8'd145,8'd139,8'd146};
    endcase
    reg [23:0] pigment;
    reg [7:0] glyph;
    reg [3:0] row,c1,c2;
    reg d1,d2;
    reg [23:0] p1,p2;
    wire [15:0] bits;
    wire [5:0] col=x[9:4];
    always @* begin
        g=0;pigment=MILK;
        if(y>=16 && y<32)begin
            if(col<17)begin
                pigment=col<4?MILK:col<10?JADE:GOLD;
                case(col)
                    1:g=scene==0?21:scene==1?45:scene==2?47:111;
                    2:g=scene==0?22:scene==1?46:scene==2?48:112;
                    4:g=scene==0?(looking?147:150):split?120:0;
                    5:g=scene==0?(looking?148:151):split?121:0;
                    6:g=scene==0?(looking?149:152):0;
                    7:g=scene==0 && !looking?26:0;
                    10:g=fx_text[31:24];11:g=fx_text[23:16];
                    12:g=fx_text[15:8];13:g=fx_text[7:0];
                    default:g=0;
                endcase
            end else if(col>=48)begin
                pigment=col<54?(locked?GOLD:GRAY):assist?JADE:GRAY;
                case(col)
                    49:g=locked?27:29;50:g=locked?28:30;
                    53:g=reference_ok?71:0;54:g=reference_ok?72:0;55:g=reference_ok?73:0;
                    58:g=assist?57:55;59:g=assist?58:56;
                    default:g=0;
                endcase
            end else if(debug)begin
                pigment=good?JADE:GOLD;
                case(col)
                    18:g=53;19:g=54;21:g=decimal(show_a[7:4]);22:g=decimal(show_a[3:0]);
                    23:g=60;24:g=19;25:g=61;
                    30:g=62;31:g=63;
                    33:g=decimal(show_b[15:12]);34:g=decimal(show_b[11:8]);
                    35:g=decimal(show_b[7:4]);36:g=decimal(show_b[3:0]);
                    41:g=good?43:41;42:g=good?44:42;
                    default:g=0;
                endcase
            end else if(black_page)begin
                pigment=reference_ok?JADE:GOLD;
                case(col)
                    22:g=64;23:g=50;24:g=65;25:g=66;
                    26:g=reference_ok?67:40;27:g=reference_ok?68:0;
                    30:g=reference_ok?69:0;31:g=reference_ok?70:0;32:g=reference_ok?51:0;
                    default:g=0;
                endcase
            end else if(scene==0)begin
                pigment=col<32?GOLD:24'h69cfff;
                case(col)
                    18:g=150;19:g=151;
                    21:g=found?decimal(show_a[15:12]):registered_ok?85:0;
                    22:g=found?decimal(show_a[11:8]):registered_ok?86:0;
                    23:g=found?decimal(show_a[7:4]):0;24:g=found?18:0;
                    25:g=found?decimal(show_a[3:0]):0;26:g=found?20:0;
                    28:g=found?26:0;29:g=found?pocket+2:0;
                    33:g=148;34:g=149;
                    36:g=rod_ok?decimal(show_b[15:12]):registered_ok?81:0;
                    37:g=rod_ok?decimal(show_b[11:8]):registered_ok?36:0;
                    38:g=rod_ok?decimal(show_b[7:4]):0;39:g=rod_ok?18:0;
                    40:g=rod_ok?decimal(show_b[3:0]):0;41:g=rod_ok?20:0;
                    default:g=0;
                endcase
            end else if(scene==2)begin
                pigment=(found && col<32)?24'h69cfff:24'hffcf55;
                case(col)
                    22:g=found?91:unreachable?31:74;
                    23:g=found?92:unreachable?96:75;
                    24:g=found?93:unreachable?97:35;
                    25:g=found?94:unreachable?0:36;
                    27:g=found && show_a[11:8]!=0?decimal(show_a[11:8]):0;
                    28:g=found && show_a[11:4]!=0?decimal(show_a[7:4]):0;
                    29:g=found?decimal(show_a[3:0]):0;30:g=found?95:0;
                    34:g=found && alternate!=0?93:0;35:g=found && alternate!=0?94:0;
                    36:g=found && alternate!=0?3:0;
                    38:g=found && alternate!=0 && show_b[11:8]!=0?decimal(show_b[11:8]):0;
                    39:g=found && alternate!=0 && show_b[11:4]!=0?decimal(show_b[7:4]):0;
                    40:g=found && alternate!=0?decimal(show_b[3:0]):0;
                    41:g=found && alternate!=0?95:0;
                    default:g=0;
                endcase
            end else if(scene==3)begin
                pigment=JADE;
                case(col)
                    26:g=locked?71:122;27:g=locked?99:123;28:g=locked?100:0;
                    default:g=0;
                endcase
            end else begin
                pigment=found?JADE:GOLD;
                case(col)
                    26:g=found?106:31;27:g=found?107:32;
                    29:g=found?decimal(show_a[11:8]):35;
                    30:g=found?decimal(show_a[7:4]):36;
                    31:g=found?decimal(show_a[3:0]):0;
                    default:g=0;
                endcase
            end
        end
    end
    oracle_font font(clk,glyph,row,bits);
    always @(posedge clk) begin
        glyph<=g;row<=y[3:0];c1<=x[3:0];c2<=c1;d1<=y<44;d2<=d1;
        p1<=pigment;p2<=p1;highlight<=bits[~c2];ink<=p2;dim<=d2;
    end
endmodule
