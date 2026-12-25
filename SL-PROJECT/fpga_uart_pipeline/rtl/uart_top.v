module uart_top (
    input        CLOCK_50,
    input        KEY0,
    input        UART_RXD,
    output       UART_TXD,
    input        SW0,
    input        SW1,
    output       LEDR0,
    output       LEDR1,
    output       LEDR2,
    output       LEDR3
);

parameter BAUD_DIVIDER = 5208;
parameter HALF_BAUD    = BAUD_DIVIDER/2;

reg [12:0] baud_counter = 0;
reg        baud_tick    = 0;

always @(posedge CLOCK_50) begin
    if (baud_counter == BAUD_DIVIDER - 1) begin
        baud_counter <= 0;
        baud_tick    <= 1;
    end else begin
        baud_counter <= baud_counter + 1;
        baud_tick    <= 0;
    end
end

reg [25:0] heartbeat_cnt = 0;

always @(posedge CLOCK_50)
    heartbeat_cnt <= heartbeat_cnt + 1;

assign LEDR0 = heartbeat_cnt[25];

parameter IDLE  = 2'b00;
parameter START = 2'b01;
parameter DATA  = 2'b10;
parameter STOP  = 2'b11;

reg [1:0]  rx_state    = IDLE;
reg [2:0]  bit_index   = 0;
reg [7:0]  rx_shift    = 0;
reg [7:0]  rx_data     = 0;
reg        rx_valid    = 0;
reg        rx_ready    = 0;

reg rxd_sync1 = 1, rxd_sync2 = 1;

always @(posedge CLOCK_50) begin
    rxd_sync1 <= UART_RXD;
    rxd_sync2 <= rxd_sync1;
end

reg [12:0] rx_baud_cnt = 0;

reg overrun_flag  = 0;
reg framing_flag  = 0;

wire rst = ~KEY0;

always @(posedge CLOCK_50 or posedge rst) begin
    if (rst) begin
        rx_state     <= IDLE;
        bit_index    <= 0;
        rx_shift     <= 0;
        rx_data      <= 0;
        rx_valid     <= 0;
        rx_ready     <= 1;
        rx_baud_cnt  <= 0;
        overrun_flag <= 0;
        framing_flag <= 0;
    end else begin
        rx_valid <= 0;

        case (rx_state)

            IDLE: begin
                rx_baud_cnt <= 0;

                if (rxd_sync2 == 0) begin
                    if (!rx_ready)
                        overrun_flag <= 1;

                    rx_state    <= START;
                    rx_baud_cnt <= 0;
                end
            end

            START: begin
                if (rx_baud_cnt == HALF_BAUD - 1) begin
                    if (rxd_sync2 == 0) begin
                        rx_baud_cnt <= 0;
                        bit_index   <= 0;
                        rx_state    <= DATA;
                    end else begin
                        rx_state <= IDLE;
                    end
                end else begin
                    rx_baud_cnt <= rx_baud_cnt + 1;
                end
            end

            DATA: begin
                if (rx_baud_cnt == BAUD_DIVIDER - 1) begin
                    rx_baud_cnt         <= 0;
                    rx_shift[bit_index] <= rxd_sync2;

                    if (bit_index == 7) begin
                        rx_state <= STOP;
                    end else begin
                        bit_index <= bit_index + 1;
                    end
                end else begin
                    rx_baud_cnt <= rx_baud_cnt + 1;
                end
            end

            STOP: begin
                if (rx_baud_cnt == BAUD_DIVIDER - 1) begin
                    rx_baud_cnt <= 0;

                    if (rxd_sync2 == 1) begin
                        if (SW0) begin
                            framing_flag <= 1;
                        end else begin
                            rx_data  <= rx_shift;
                            rx_valid <= 1;
                            rx_ready <= 0;
                        end
                    end else begin
                        framing_flag <= 1;
                    end

                    rx_state <= IDLE;
                end else begin
                    rx_baud_cnt <= rx_baud_cnt + 1;
                end
            end

        endcase

        if (rx_valid)
            rx_ready <= 1;
    end
end

assign LEDR1 = overrun_flag;
assign LEDR2 = framing_flag | SW0;
assign LEDR3 = (rx_state != IDLE);

parameter TX_IDLE  = 2'b00;
parameter TX_START = 2'b01;
parameter TX_DATA  = 2'b10;
parameter TX_STOP  = 2'b11;

reg [1:0] tx_state   = TX_IDLE;
reg [7:0] tx_shift   = 0;
reg [2:0] tx_bit_idx = 0;
reg [12:0] tx_baud_cnt = 0;
reg        tx_line   = 1;

always @(posedge CLOCK_50 or posedge rst) begin
    if (rst) begin
        tx_state    <= TX_IDLE;
        tx_shift    <= 0;
        tx_bit_idx  <= 0;
        tx_baud_cnt <= 0;
        tx_line     <= 1;
    end else begin
        case (tx_state)

            TX_IDLE: begin
                tx_line     <= 1;
                tx_baud_cnt <= 0;

                if (rx_valid) begin
                    tx_shift   <= rx_data;
                    tx_bit_idx <= 0;
                    tx_state   <= TX_START;
                end
            end

            TX_START: begin
                tx_line <= 0;

                if (tx_baud_cnt == BAUD_DIVIDER - 1) begin
                    tx_baud_cnt <= 0;
                    tx_state    <= TX_DATA;
                end else begin
                    tx_baud_cnt <= tx_baud_cnt + 1;
                end
            end

            TX_DATA: begin
                tx_line <= tx_shift[tx_bit_idx];

                if (tx_baud_cnt == BAUD_DIVIDER - 1) begin
                    tx_baud_cnt <= 0;

                    if (tx_bit_idx == 7) begin
                        tx_state <= TX_STOP;
                    end else begin
                        tx_bit_idx <= tx_bit_idx + 1;
                    end
                end else begin
                    tx_baud_cnt <= tx_baud_cnt + 1;
                end
            end

            TX_STOP: begin
                tx_line <= 1;

                if (tx_baud_cnt == BAUD_DIVIDER - 1) begin
                    tx_baud_cnt <= 0;
                    tx_state    <= TX_IDLE;
                end else begin
                    tx_baud_cnt <= tx_baud_cnt + 1;
                end
            end

        endcase
    end
end

assign UART_TXD = tx_line;

endmodule