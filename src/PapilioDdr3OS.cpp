#include "PapilioDdr3OS.h"

#ifdef ENABLE_PAPILIO_OS

PapilioDdr3OS* PapilioDdr3OS::_instance = nullptr;

PapilioDdr3OS::PapilioDdr3OS(PapilioDdr3* device) : _device(device) {
    _instance = this;
    registerCommands();
}

void PapilioDdr3OS::registerCommands() {
    PapilioOS.registerCommand("ddr3", "help",     handleHelp,     "Show all ddr3 commands");
    PapilioOS.registerCommand("ddr3", "status",   handleStatus,   "Show DDR3 controller status");
    PapilioOS.registerCommand("ddr3", "train",    handleTrain,    "Show read training result:  train [retrain]");
    PapilioOS.registerCommand("ddr3", "read",     handleRead,     "Read 16-bit word:  read <addr>");
    PapilioOS.registerCommand("ddr3", "write",    handleWrite,    "Write 16-bit word: write <addr> <data>");
    PapilioOS.registerCommand("ddr3", "fill",     handleFill,     "Fill region:       fill <addr> <count> <value>");
    PapilioOS.registerCommand("ddr3", "dump",     handleDump,     "Hex dump:          dump <addr> [count]");
    PapilioOS.registerCommand("ddr3", "verify",   handleVerify,   "Hardware verify:   verify [walking|addr|random|fill] [start] [size]");
    PapilioOS.registerCommand("ddr3", "tutorial", handleTutorial, "Interactive step-by-step walkthrough");
}

void PapilioDdr3OS::handleHelp(int argc, char** argv) {
    Serial.println("ddr3 commands:");
    Serial.println("  status                        - controller state");
    Serial.println("  train [retrain]               - read training result, or train again");
    Serial.println("  read <addr>                   - read word at hex word address");
    Serial.println("  write <addr> <data>           - write word");
    Serial.println("  fill <addr> <count> <value>   - fill region");
    Serial.println("  dump <addr> [count=16]        - hex dump");
    Serial.println("  verify [walking|addr|random|fill] [start=0] [size=all]");
    Serial.println("  tutorial                      - guided walkthrough");
}

void PapilioDdr3OS::handleStatus(int argc, char** argv) {
    if (!_instance) return;
    PapilioDdr3* d = _instance->_device;
    if (!d->present()) {
        Serial.printf("DDR3 status: no DDR3 controller at 0x%04X (ID register does not match; is the FPGA loaded?)\r\n", d->getBaseAddress());
        return;
    }
    uint32_t csr = d->status();
    Serial.printf("DDR3 status: %s\r\n", (csr & DDR3_CSR_INIT_DONE) ? "READY (init_done)" : "NOT READY (waiting for init_done)");
    Serial.printf("  PLL lock:       %s\r\n", (csr & DDR3_CSR_PLL_LOCK) ? "yes" : "no");
    Serial.printf("  PHY ready:      %s\r\n", (csr & DDR3_CSR_PHY_READY) ? "yes" : "no");
    if (csr & DDR3_CSR_TIMEOUT)       Serial.println("  [!] training timed out");
    if (csr & DDR3_CSR_SELFTEST_FAIL) Serial.println("  [!] start-up self test failed");
    if (csr & DDR3_CSR_REF_OVERRUN)   Serial.println("  [!] refresh fell more than 8 behind");
    uint8_t mx = 0;
    uint8_t owed = d->refreshOwed(&mx);
    Serial.printf("  Refresh owed:   %u now, %u at most\r\n", owed, mx);
    Serial.printf("  Memory size:    %lu MB\r\n", d->getMemorySizeBytes() / (1024UL * 1024UL));
    Serial.printf("  Base address:   0x%04X\r\n", d->getBaseAddress());
    Serial.printf("  Page size:      %u words (%u bytes)\r\n", DDR3_PAGE_WORDS, DDR3_PAGE_BYTES);
}

void PapilioDdr3OS::handleTrain(int argc, char** argv) {
    if (!_instance) return;
    PapilioDdr3* d = _instance->_device;
    if (argc >= 2 && strncmp(argv[1], "retrain", 7) == 0) {
        Serial.print("  Training again... ");
        Serial.println(d->retrain() ? "done" : "FAILED (init_done did not come back)");
    }
    Ddr3Training t = d->training();
    Serial.println("DDR3 read training:");
    Serial.printf("  Burst slot of the first word: low byte %u, high byte %u\r\n", t.slot0, t.slot1);
    Serial.printf("  Read latency:     %u\r\n", t.readLatency);
    Serial.printf("  Clock stop phase: %u\r\n", t.stopPhase);
    Serial.printf("  Write early:      %s\r\n", t.writeEarly ? "yes" : "no");
    Serial.printf("  Write step:       %u\r\n", t.writeStep);
    Serial.printf("  Eye width:        %u\r\n", t.eye);
    Serial.printf("  Retries:          %u\r\n", t.attempts);
}

void PapilioDdr3OS::handleRead(int argc, char** argv) {
    if (!_instance || argc < 2) { Serial.println("Usage: ddr3 read <addr>"); return; }
    uint32_t addr = strtoul(argv[1], nullptr, 16);
    uint16_t data = _instance->_device->readWord(addr);
    Serial.printf("  [0x%07lX] = 0x%04X (%u)\r\n", addr, data, data);
}

void PapilioDdr3OS::handleWrite(int argc, char** argv) {
    if (!_instance || argc < 3) { Serial.println("Usage: ddr3 write <addr> <data>"); return; }
    uint32_t addr = strtoul(argv[1], nullptr, 16);
    uint16_t data = (uint16_t)strtoul(argv[2], nullptr, 16);
    _instance->_device->writeWord(addr, data);
    Serial.printf("  Wrote 0x%04X to [0x%07lX]\r\n", data, addr);
}

void PapilioDdr3OS::handleFill(int argc, char** argv) {
    if (!_instance || argc < 4) { Serial.println("Usage: ddr3 fill <addr> <count> <value>"); return; }
    uint32_t addr  = strtoul(argv[1], nullptr, 16);
    uint32_t count = strtoul(argv[2], nullptr, 0);
    uint16_t val   = (uint16_t)strtoul(argv[3], nullptr, 16);
    _instance->_device->fill(addr, count, val);
    Serial.printf("  Filled %lu words at 0x%07lX with 0x%04X\r\n", count, addr, val);
}

void PapilioDdr3OS::handleDump(int argc, char** argv) {
    if (!_instance || argc < 2) { Serial.println("Usage: ddr3 dump <addr> [count=16]"); return; }
    uint32_t addr  = strtoul(argv[1], nullptr, 16);
    uint32_t count = (argc >= 3) ? strtoul(argv[2], nullptr, 0) : 16;
    if (count > 256) count = 256;
    PapilioDdr3* d = _instance->_device;
    uint16_t buf[8];
    for (uint32_t i = 0; i < count; i += 8) {
        uint32_t n = min((uint32_t)8, count - i);
        d->readBlock(addr + i, buf, n);
        Serial.printf("  %07lX: ", addr + i);
        for (uint32_t j = 0; j < n; j++) Serial.printf("%04X ", buf[j]);
        Serial.println("");
    }
}

const char* PapilioDdr3OS::patternName(Ddr3Pattern p) {
    switch (p) {
        case DDR3_PAT_WALKING: return "walking-ones";
        case DDR3_PAT_ADDR:    return "address-as-data";
        case DDR3_PAT_RANDOM:  return "pseudo-random";
        case DDR3_PAT_FILL:    return "fill(0xA5A5)";
        default:               return "unknown";
    }
}

Ddr3Pattern PapilioDdr3OS::parsePattern(const char* s) {
    if (!s) return DDR3_PAT_WALKING;
    if (strncmp(s, "addr",   4) == 0) return DDR3_PAT_ADDR;
    if (strncmp(s, "random", 6) == 0) return DDR3_PAT_RANDOM;
    if (strncmp(s, "fill",   4) == 0) return DDR3_PAT_FILL;
    return DDR3_PAT_WALKING;
}

void PapilioDdr3OS::handleVerify(int argc, char** argv) {
    if (!_instance) return;
    PapilioDdr3* d = _instance->_device;
    Ddr3Pattern pat = (argc >= 2) ? parsePattern(argv[1]) : DDR3_PAT_WALKING;
    uint32_t start  = (argc >= 3) ? strtoul(argv[2], nullptr, 16) : 0;
    uint32_t size   = (argc >= 4) ? strtoul(argv[3], nullptr, 0) : DDR3_TOTAL_WORDS - start;
    Serial.printf("  Starting hardware verify: %s from 0x%07lX, %lu words...\r\n", patternName(pat), start, size);
    d->startVerify(pat, start, size);
    uint32_t t0 = millis();
    delay(1);
    while (d->verifyRunning()) { delay(100); Serial.print("."); }
    uint32_t elapsed = millis() - t0;
    Serial.println("");
    bool ok = d->verifyPassed();
    Serial.printf("  Done in %lu ms. Result: %s\r\n", elapsed, ok ? "PASS" : "FAIL");
    if (!ok) Serial.printf("  First failure at word address: 0x%07lX\r\n", d->verifyFailAddress());
}

void PapilioDdr3OS::handleTutorial(int argc, char** argv) {
    if (!_instance) return;
    PapilioDdr3* d = _instance->_device;

    Serial.println("\r\n=== DDR3 Tutorial ===");
    Serial.println("This walks through the 128 MB DDR3 on your Papilio Retrocade.\r\n");

    Serial.println("Step 1: Check that the DDR3 controller has started.");
    Serial.println("  Try: ddr3 status");
    Serial.println("  At power-up the FPGA starts the DDR3 and trains the read path, which takes a few tens of ms.");
    if (!d->isReady()) Serial.println("  [WARNING] DDR3 is not ready. Check the FPGA bitstream and the DDR3 pins.");
    else               Serial.println("  [OK] DDR3 is ready.");

    Serial.println("\r\nStep 2: What training found.");
    Serial.println("  Try: ddr3 train");

    Serial.println("\r\nStep 3: Write and read a word.");
    Serial.println("  Writing 0xBEEF to word address 0x000010...");
    d->writeWord(0x000010, 0xBEEF);
    uint16_t v = d->readWord(0x000010);
    Serial.printf("  Read back: 0x%04X  %s\r\n", v, (v == 0xBEEF) ? "[PASS]" : "[FAIL - check FPGA]");

    Serial.println("\r\nStep 4: Hardware verify of a small region (walking ones, 4096 words).");
    bool ok = d->verify(DDR3_PAT_WALKING, 0, 4096);
    Serial.printf("  Result: %s\r\n", ok ? "PASS" : "FAIL");

    Serial.println("\r\nStep 5: A full verify covers all 128 MB.");
    Serial.println("  Try: ddr3 verify addr");

    Serial.println("\r\n=== Tutorial complete ===");
    Serial.println("More:");
    Serial.println("  ddr3 dump 0 32          - look at the first 32 words");
    Serial.println("  ddr3 fill 0 1000 DEAD   - fill a region");
    Serial.println("  ddr3 verify random      - pseudo-random pattern test");
}

#endif // ENABLE_PAPILIO_OS
