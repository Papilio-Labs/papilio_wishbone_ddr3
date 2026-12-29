#include "PapilioDdr3.h"

PapilioDdr3::PapilioDdr3(uint16_t baseAddress)
    : _base(baseAddress), _currentPage(0xFFFFFFFFUL) {}

uint32_t PapilioDdr3::_readReg32(uint16_t offset) {
    return wishboneRead32(_base + offset);
}

void PapilioDdr3::_writeReg32(uint16_t offset, uint32_t value) {
    wishboneWrite32(_base + offset, value);
}

void PapilioDdr3::_setPage(uint16_t page) {
    if (page != _currentPage) {
        _writeReg32(DDR3_REG_PAGE, page);
        _currentPage = page;
    }
}

bool PapilioDdr3::begin(uint32_t timeoutMs) {
    uint32_t deadline = millis() + timeoutMs;
    while ((int32_t)(millis() - deadline) < 0) {
        if (isReady()) return true;
        delay(1);
    }
    return false;
}

uint32_t PapilioDdr3::status() {
    return _readReg32(DDR3_REG_CSR);
}

bool PapilioDdr3::isReady() {
    return (status() & DDR3_CSR_INIT_DONE) != 0;
}

bool PapilioDdr3::present() {
    return _readReg32(DDR3_REG_ID) == DDR3_ID_VALUE;
}

bool PapilioDdr3::retrain(uint32_t timeoutMs) {
    _writeReg32(DDR3_REG_CSR, DDR3_CSR_RETRAIN);
    delay(2);                                   // init_done drops within a few bus clocks
    return begin(timeoutMs);
}

Ddr3Training PapilioDdr3::training() {
    uint32_t t0 = _readReg32(DDR3_REG_TRAIN0);
    uint32_t t1 = _readReg32(DDR3_REG_TRAIN1);
    Ddr3Training t;
    t.slot0       = t0 & 0x7;
    t.slot1       = (t0 >> 3) & 0x7;
    t.readLatency = (t0 >> 6) & 0x3;
    t.stopPhase   = (t0 >> 8) & 0x3;
    t.writeEarly  = (t0 >> 10) & 1;
    t.attempts    = (t0 >> 16) & 0x3FF;
    t.writeStep   = t1 & 0xFFFF;
    t.eye         = (t1 >> 16) & 0x7F;
    return t;
}

uint8_t PapilioDdr3::refreshOwed(uint8_t* maxOwed) {
    uint32_t r = _readReg32(DDR3_REG_REFRESH);
    if (maxOwed) *maxOwed = (r >> 4) & 0xF;
    return r & 0xF;
}

uint16_t PapilioDdr3::readWord(uint32_t wordAddr) {
    _writeReg32(DDR3_REG_DIR_ADDR, wordAddr & (DDR3_TOTAL_WORDS - 1));
    return (uint16_t)(_readReg32(DDR3_REG_DIR_DATA) & 0xFFFF);
}

void PapilioDdr3::writeWord(uint32_t wordAddr, uint16_t data) {
    _writeReg32(DDR3_REG_DIR_ADDR, wordAddr & (DDR3_TOTAL_WORDS - 1));
    _writeReg32(DDR3_REG_DIR_DATA, data);
}

void PapilioDdr3::writeBlock(uint32_t wordAddr, const uint16_t* data, uint32_t count) {
    while (count > 0) {
        uint16_t page    = (uint16_t)(wordAddr / DDR3_PAGE_WORDS);
        uint32_t pageOff = wordAddr % DDR3_PAGE_WORDS;
        uint32_t chunk   = min((uint32_t)(DDR3_PAGE_WORDS - pageOff), count);
        uint16_t wbAddr  = _base + DDR3_WINDOW_OFFSET + (uint16_t)(pageOff * 4);
        _setPage(page);
        for (uint32_t i = 0; i < chunk; i++) wishboneWrite32(wbAddr + (i * 4), data[i]);
        wordAddr += chunk; data += chunk; count -= chunk;
    }
}

void PapilioDdr3::readBlock(uint32_t wordAddr, uint16_t* data, uint32_t count) {
    while (count > 0) {
        uint16_t page    = (uint16_t)(wordAddr / DDR3_PAGE_WORDS);
        uint32_t pageOff = wordAddr % DDR3_PAGE_WORDS;
        uint32_t chunk   = min((uint32_t)(DDR3_PAGE_WORDS - pageOff), count);
        uint16_t wbAddr  = _base + DDR3_WINDOW_OFFSET + (uint16_t)(pageOff * 4);
        _setPage(page);
        for (uint32_t i = 0; i < chunk; i++) data[i] = (uint16_t)(wishboneRead32(wbAddr + (i * 4)) & 0xFFFF);
        wordAddr += chunk; data += chunk; count -= chunk;
    }
}

void PapilioDdr3::fill(uint32_t wordAddr, uint32_t count, uint16_t value) {
    while (count > 0) {
        uint16_t page    = (uint16_t)(wordAddr / DDR3_PAGE_WORDS);
        uint32_t pageOff = wordAddr % DDR3_PAGE_WORDS;
        uint32_t chunk   = min((uint32_t)(DDR3_PAGE_WORDS - pageOff), count);
        uint16_t wbAddr  = _base + DDR3_WINDOW_OFFSET + (uint16_t)(pageOff * 4);
        _setPage(page);
        for (uint32_t i = 0; i < chunk; i++) wishboneWrite32(wbAddr + (i * 4), value);
        wordAddr += chunk; count -= chunk;
    }
}

void PapilioDdr3::startVerify(Ddr3Pattern pattern, uint32_t startWordAddr, uint32_t wordCount) {
    startWordAddr &= (DDR3_TOTAL_WORDS - 1);
    if (wordCount > DDR3_TOTAL_WORDS - startWordAddr) wordCount = DDR3_TOTAL_WORDS - startWordAddr;   // stay inside the memory
    _writeReg32(DDR3_REG_VFY_START, startWordAddr);
    _writeReg32(DDR3_REG_VFY_SIZE, wordCount);
    _writeReg32(DDR3_REG_VFY_CTRL, ((uint32_t)pattern & 0x3) | DDR3_VFY_START_BIT);
}

bool PapilioDdr3::verifyRunning() {
    return (_readReg32(DDR3_REG_VFY_CTRL) & DDR3_VFY_RUNNING_BIT) != 0;
}

bool PapilioDdr3::verifyPassed() {
    return (_readReg32(DDR3_REG_VFY_CTRL) & DDR3_VFY_PASS_BIT) != 0;
}

uint32_t PapilioDdr3::verifyFailAddress() {
    return _readReg32(DDR3_REG_VFY_FAIL) & (DDR3_TOTAL_WORDS - 1);
}

bool PapilioDdr3::verify(Ddr3Pattern pattern, uint32_t startWordAddr, uint32_t wordCount) {
    startVerify(pattern, startWordAddr, wordCount);
    delay(1);
    while (verifyRunning()) { delay(10); yield(); }
    return verifyPassed();
}
