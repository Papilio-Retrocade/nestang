// Papilio Retrocade: Tang Primer 20K module (GW2A-LV18PG256C8/I7) with the 16-bit W9825G6KH SDRAM

package configPackage;

    // 32 MiB: 4 banks x 8K rows x 512 columns x 16 bits
    localparam SDRAM_DATA_WIDTH = 16;
    localparam SDRAM_ROW_WIDTH = 13;      // 8K rows
    localparam SDRAM_COL_WIDTH = 9;       // 512 cols
    localparam SDRAM_BANK_WIDTH = 2;      // 4 banks

endpackage
