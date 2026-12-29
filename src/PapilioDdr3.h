#pragma once

/**
 * @file PapilioDdr3.h
 * @brief Wishbone DDR3 controller API for Papilio Retrocade (128 MB DDR3 of the Tang Primer 20K module)
 *
 * Same calls as PapilioSdram (begin, isReady, readWord, writeWord, readBlock, writeBlock, fill,
 * startVerify / verifyRunning / verifyPassed / verifyFailAddress / verify), plus the training result.
 *
 * The memory is 64 M words of 16 bits (26-bit word address). It is reached two ways:
 *   - direct: write DIR_ADDR, then read or write DIR_DATA (any address, two bus transfers)
 *   - paged window: PAGE selects a page of 1024 words, the window at base + 0x100 shows it (one transfer per word)
 *
 * The hardware verify engine runs at DDR3 speed and does not use the SPI bus while it runs.
 *
 * @example
 *   PapilioDdr3 ddr3(0xA000);
 *   if (ddr3.begin()) {
 *       ddr3.writeWord(0x000000, 0xABCD);
 *       uint16_t v = ddr3.readWord(0x000000);          // 0xABCD
 *       bool ok = ddr3.verify(DDR3_PAT_ADDR, 0, 65536);
 *   }
 */

#include <Arduino.h>
#include <WishboneSPI.h>

// ============================================================
// Register offsets (relative to the base address)
// ============================================================
#define DDR3_REG_CSR         0x0000  ///< read: [0] init_done [1] pll_lock [2] timeout [3] selftest_fail [4] phy_ready [5] ref_overrun; write [8] = retrain
#define DDR3_REG_PAGE        0x0004  ///< [15:0] page number
#define DDR3_REG_DIR_ADDR    0x0008  ///< [25:0] direct word address
#define DDR3_REG_DIR_DATA    0x000C  ///< [15:0] direct data (a read reads the DDR3, a write writes it)
#define DDR3_REG_VFY_CTRL    0x0010  ///< write: [7] start, [1:0] pattern; read: [9] pass, [8] done, [0] running
#define DDR3_REG_VFY_START   0x0014  ///< [25:0] verify start (word address)
#define DDR3_REG_VFY_SIZE    0x0018  ///< [26:0] verify size (words), 0 = nothing to do (passes)
#define DDR3_REG_VFY_FAIL    0x001C  ///< [25:0] first failing word address (read only)
#define DDR3_REG_TRAIN0      0x0020  ///< [2:0] slot0 [5:3] slot1 [7:6] read latency [9:8] stop phase [10] write early [25:16] attempts
#define DDR3_REG_TRAIN1      0x0024  ///< [15:0] write step, [22:16] eye width
#define DDR3_REG_REFRESH     0x0028  ///< [3:0] refreshes owed now, [7:4] most owed so far, [8] overrun (never expected)
#define DDR3_REG_ID          0x002C  ///< 0xDD300001
#define DDR3_REG_SIZE        0x0030  ///< 0x04000000 words

// CSR bits
#define DDR3_CSR_INIT_DONE    (1 << 0)
#define DDR3_CSR_PLL_LOCK     (1 << 1)
#define DDR3_CSR_TIMEOUT      (1 << 2)
#define DDR3_CSR_SELFTEST_FAIL (1 << 3)
#define DDR3_CSR_PHY_READY    (1 << 4)
#define DDR3_CSR_REF_OVERRUN  (1 << 5)
#define DDR3_CSR_RETRAIN      (1 << 8)

// Verify control bits
#define DDR3_VFY_START_BIT    (1 << 7)
#define DDR3_VFY_RUNNING_BIT  (1 << 0)
#define DDR3_VFY_DONE_BIT     (1 << 8)
#define DDR3_VFY_PASS_BIT     (1 << 9)

#define DDR3_ID_VALUE         0xDD300001UL

// ============================================================
// Memory parameters
// ============================================================
#define DDR3_TOTAL_BYTES      (128UL * 1024 * 1024)
#define DDR3_TOTAL_WORDS      (DDR3_TOTAL_BYTES / 2)     ///< 64 M words of 16 bits
#define DDR3_PAGE_WORDS       1024U
#define DDR3_PAGE_BYTES       2048U
#define DDR3_NUM_PAGES        65536U
#define DDR3_WINDOW_OFFSET    0x0100                      ///< local offset of the paged window

/** Verification patterns (same as PapilioSdram) */
enum Ddr3Pattern {
    DDR3_PAT_WALKING = 0,   ///< walking ones
    DDR3_PAT_ADDR    = 1,   ///< address as data
    DDR3_PAT_RANDOM  = 2,   ///< pseudo-random (LFSR)
    DDR3_PAT_FILL    = 3    ///< fill with 0xA5A5
};

/** What the controller found while training the read path at start-up */
struct Ddr3Training {
    uint8_t  slot0;       ///< burst slot of the first word, low byte lane
    uint8_t  slot1;       ///< burst slot of the first word, high byte lane
    uint8_t  readLatency; ///< 0..3
    uint8_t  stopPhase;   ///< phase the clock restarts at
    bool     writeEarly;
    uint16_t attempts;    ///< training retries
    uint16_t writeStep;
    uint8_t  eye;         ///< width of the passing read-gate window
};

class PapilioDdr3 {
public:
    /** @param baseAddress extended-tier base address (0xA000 is the BASE_ADDR default of papilio_ddr3_wb) */
    explicit PapilioDdr3(uint16_t baseAddress = 0xA000);

    /** Wait for init_done (DDR3 start-up and read training take about 40 ms). @return true when ready */
    bool begin(uint32_t timeoutMs = 1000);

    /** @return true when the controller finished its start-up */
    bool isReady();

    /** @return the CSR (see DDR3_CSR_* bits) */
    uint32_t status();

    /** @return true if the ID register reads 0xDD300001 (the gateware is in the FPGA at this base address) */
    bool present();

    /** Run the start-up and training again. The contents of the DDR3 are lost. @return true when ready again */
    bool retrain(uint32_t timeoutMs = 1000);

    /** Read what training found. */
    Ddr3Training training();

    /** @return the number of refreshes that are owed right now; maxOwed gets the largest number seen */
    uint8_t refreshOwed(uint8_t* maxOwed = nullptr);

    // Direct access, any address, two bus transfers per word
    uint16_t readWord(uint32_t wordAddr);
    void     writeWord(uint32_t wordAddr, uint16_t data);

    // Paged block access, one bus transfer per word, pages change by themselves
    void writeBlock(uint32_t wordAddr, const uint16_t* data, uint32_t count);
    void readBlock(uint32_t wordAddr, uint16_t* data, uint32_t count);
    void fill(uint32_t wordAddr, uint32_t count, uint16_t value);

    // Hardware verify
    void     startVerify(Ddr3Pattern pattern = DDR3_PAT_WALKING, uint32_t startWordAddr = 0, uint32_t wordCount = DDR3_TOTAL_WORDS);
    bool     verifyRunning();
    bool     verifyPassed();
    uint32_t verifyFailAddress();
    bool     verify(Ddr3Pattern pattern = DDR3_PAT_WALKING, uint32_t startWordAddr = 0, uint32_t wordCount = DDR3_TOTAL_WORDS);

    uint32_t getMemorySizeBytes() { return DDR3_TOTAL_BYTES; }
    uint16_t getBaseAddress()     { return _base; }

private:
    uint16_t _base;
    uint32_t _currentPage;

    void     _setPage(uint16_t page);
    uint32_t _readReg32(uint16_t offset);
    void     _writeReg32(uint16_t offset, uint32_t value);
};
