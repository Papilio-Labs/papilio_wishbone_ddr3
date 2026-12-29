#include "PapilioDdr3OS.h"

#ifdef ENABLE_PAPILIO_OS

PapilioDdr3OS* PapilioDdr3OS::_instance = nullptr;

PapilioDdr3OS::PapilioDdr3OS(PapilioDdr3* device) : _device(device) {
    _instance = this;
    registerCommands();
}

void PapilioDdr3OS::registerCommands() {
    // Addresses and data are hex words (a 0x prefix is fine); counts are decimal or 0x hex.
    static const PapilioArgSpec addrArg[]  = {{"addr", PAPILIO_ARG_STRING, true, "Hex word address, e.g. 0x10"}};
    static const PapilioArgSpec writeArgs[] = {
        {"addr", PAPILIO_ARG_STRING, true, "Hex word address"},
        {"data", PAPILIO_ARG_STRING, true, "Hex 16-bit value"},
    };
    static const PapilioArgSpec fillArgs[] = {
        {"addr", PAPILIO_ARG_STRING, true, "Hex word address"},
        {"count", PAPILIO_ARG_INT, true, "Number of words"},
        {"value", PAPILIO_ARG_STRING, true, "Hex 16-bit value"},
    };
    static const PapilioArgSpec dumpArgs[] = {
        {"addr", PAPILIO_ARG_STRING, true, "Hex word address"},
        {"count", PAPILIO_ARG_INT, false, "Words to show, 1-256 (default 16)"},
    };
    static const PapilioArgSpec verifyArgs[] = {
        {"pattern", PAPILIO_ARG_STRING, false, "walking, addr, random or fill (default walking)"},
        {"start", PAPILIO_ARG_STRING, false, "Hex start word address (default 0)"},
        {"size", PAPILIO_ARG_INT, false, "Words to test (default: to the end)"},
    };
    static const PapilioArgSpec trainArg[] = {{"mode", PAPILIO_ARG_FLAG, false, "retrain to train again; omit to show the result"}};

    PapilioOS.registerCommand("ddr3", "help",     handleHelp,     "Show all ddr3 commands", nullptr, 0, true, false);
    PapilioOS.registerCommand("ddr3", "status",   handleStatus,   "Show DDR3 controller status", nullptr, 0, true, false);
    PapilioOS.registerCommand("ddr3", "train",    handleTrain,    "Show read training result: train [retrain]", trainArg, 1, false, false);
    PapilioOS.registerCommand("ddr3", "read",     handleRead,     "Read a 16-bit word", addrArg, 1, true, false);
    PapilioOS.registerCommand("ddr3", "write",    handleWrite,    "Write a 16-bit word", writeArgs, 2, false, false);
    PapilioOS.registerCommand("ddr3", "fill",     handleFill,     "Fill a region with a value", fillArgs, 3, false, false);
    PapilioOS.registerCommand("ddr3", "dump",     handleDump,     "Hex dump of words", dumpArgs, 2, true, false);
    PapilioOS.registerCommand("ddr3", "verify",   handleVerify,   "Hardware verify, waits for the result (long runs outlast a machine call: use verifystart)", verifyArgs, 3, false, false);
    PapilioOS.registerCommand("ddr3", "verifystart",  handleVerifyStart,  "Start a hardware verify and return at once", verifyArgs, 3, false, false);
    PapilioOS.registerCommand("ddr3", "verifyresult", handleVerifyResult, "Show whether the verify is running, and its result", nullptr, 0, true, false);
    PapilioOS.registerCommand("ddr3", "tutorial", handleTutorial, "Interactive step-by-step walkthrough (people only)", nullptr, 0, true, true);
}

void PapilioDdr3OS::handleHelp(int argc, char** argv) {
    PapilioOS.out().println("ddr3 commands:");
    PapilioOS.out().println("  status                        - controller state");
    PapilioOS.out().println("  train [retrain]               - read training result, or train again");
    PapilioOS.out().println("  read <addr>                   - read word at hex word address");
    PapilioOS.out().println("  write <addr> <data>           - write word");
    PapilioOS.out().println("  fill <addr> <count> <value>   - fill region");
    PapilioOS.out().println("  dump <addr> [count=16]        - hex dump");
    PapilioOS.out().println("  verify [walking|addr|random|fill] [start=0] [size=all]");
    PapilioOS.out().println("  verifystart [pattern] [start] [size] - start a verify, return at once");
    PapilioOS.out().println("  verifyresult                  - running, PASS or FAIL");
    PapilioOS.out().println("  tutorial                      - guided walkthrough");
}

void PapilioDdr3OS::handleStatus(int argc, char** argv) {
    if (!_instance) return;
    PapilioDdr3* d = _instance->_device;
    if (!d->present()) {
        PapilioOS.out().printf("DDR3 status: no DDR3 controller at 0x%04X (ID register does not match; is the FPGA loaded?)\r\n", d->getBaseAddress());
        return;
    }
    uint32_t csr = d->status();
    PapilioOS.out().printf("DDR3 status: %s\r\n", (csr & DDR3_CSR_INIT_DONE) ? "READY (init_done)" : "NOT READY (waiting for init_done)");
    PapilioOS.out().printf("  PLL lock:       %s\r\n", (csr & DDR3_CSR_PLL_LOCK) ? "yes" : "no");
    PapilioOS.out().printf("  PHY ready:      %s\r\n", (csr & DDR3_CSR_PHY_READY) ? "yes" : "no");
    if (csr & DDR3_CSR_TIMEOUT)       PapilioOS.out().println("  [!] training timed out");
    if (csr & DDR3_CSR_SELFTEST_FAIL) PapilioOS.out().println("  [!] start-up self test failed");
    if (csr & DDR3_CSR_REF_OVERRUN)   PapilioOS.out().println("  [!] refresh fell more than 8 behind");
    uint8_t mx = 0;
    uint8_t owed = d->refreshOwed(&mx);
    PapilioOS.out().printf("  Refresh owed:   %u now, %u at most\r\n", owed, mx);
    PapilioOS.out().printf("  Memory size:    %lu MB\r\n", d->getMemorySizeBytes() / (1024UL * 1024UL));
    PapilioOS.out().printf("  Base address:   0x%04X\r\n", d->getBaseAddress());
    PapilioOS.out().printf("  Page size:      %u words (%u bytes)\r\n", DDR3_PAGE_WORDS, DDR3_PAGE_BYTES);
}

void PapilioDdr3OS::handleTrain(int argc, char** argv) {
    if (!_instance) return;
    PapilioDdr3* d = _instance->_device;
    if (argc >= 2 && strncmp(argv[1], "retrain", 7) == 0) {
        PapilioOS.out().print("  Training again... ");
        PapilioOS.out().println(d->retrain() ? "done" : "FAILED (init_done did not come back)");
    }
    Ddr3Training t = d->training();
    PapilioOS.out().println("DDR3 read training:");
    PapilioOS.out().printf("  Burst slot of the first word: low byte %u, high byte %u\r\n", t.slot0, t.slot1);
    PapilioOS.out().printf("  Read latency:     %u\r\n", t.readLatency);
    PapilioOS.out().printf("  Clock stop phase: %u\r\n", t.stopPhase);
    PapilioOS.out().printf("  Write early:      %s\r\n", t.writeEarly ? "yes" : "no");
    PapilioOS.out().printf("  Write step:       %u\r\n", t.writeStep);
    PapilioOS.out().printf("  Eye width:        %u\r\n", t.eye);
    PapilioOS.out().printf("  Retries:          %u\r\n", t.attempts);
}

void PapilioDdr3OS::handleRead(int argc, char** argv) {
    if (!_instance || argc < 2) { PapilioOS.out().println("Usage: ddr3 read <addr>"); return; }
    uint32_t addr = strtoul(argv[1], nullptr, 16);
    uint16_t data = _instance->_device->readWord(addr);
    PapilioOS.out().printf("  [0x%07lX] = 0x%04X (%u)\r\n", addr, data, data);
}

void PapilioDdr3OS::handleWrite(int argc, char** argv) {
    if (!_instance || argc < 3) { PapilioOS.out().println("Usage: ddr3 write <addr> <data>"); return; }
    uint32_t addr = strtoul(argv[1], nullptr, 16);
    uint16_t data = (uint16_t)strtoul(argv[2], nullptr, 16);
    _instance->_device->writeWord(addr, data);
    PapilioOS.out().printf("  Wrote 0x%04X to [0x%07lX]\r\n", data, addr);
}

void PapilioDdr3OS::handleFill(int argc, char** argv) {
    if (!_instance || argc < 4) { PapilioOS.out().println("Usage: ddr3 fill <addr> <count> <value>"); return; }
    uint32_t addr  = strtoul(argv[1], nullptr, 16);
    uint32_t count = strtoul(argv[2], nullptr, 0);
    uint16_t val   = (uint16_t)strtoul(argv[3], nullptr, 16);
    _instance->_device->fill(addr, count, val);
    PapilioOS.out().printf("  Filled %lu words at 0x%07lX with 0x%04X\r\n", count, addr, val);
}

void PapilioDdr3OS::handleDump(int argc, char** argv) {
    if (!_instance || argc < 2) { PapilioOS.out().println("Usage: ddr3 dump <addr> [count=16]"); return; }
    uint32_t addr  = strtoul(argv[1], nullptr, 16);
    uint32_t count = (argc >= 3) ? strtoul(argv[2], nullptr, 0) : 16;
    if (count > 256) count = 256;
    PapilioDdr3* d = _instance->_device;
    uint16_t buf[8];
    for (uint32_t i = 0; i < count; i += 8) {
        uint32_t n = min((uint32_t)8, count - i);
        d->readBlock(addr + i, buf, n);
        PapilioOS.out().printf("  %07lX: ", addr + i);
        for (uint32_t j = 0; j < n; j++) PapilioOS.out().printf("%04X ", buf[j]);
        PapilioOS.out().println("");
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
    PapilioOS.out().printf("  Starting hardware verify: %s from 0x%07lX, %lu words...\r\n", patternName(pat), start, size);
    d->startVerify(pat, start, size);
    uint32_t t0 = millis();
    delay(1);
    while (d->verifyRunning()) { delay(100); PapilioOS.out().print("."); }
    uint32_t elapsed = millis() - t0;
    PapilioOS.out().println("");
    bool ok = d->verifyPassed();
    PapilioOS.out().printf("  Done in %lu ms. Result: %s\r\n", elapsed, ok ? "PASS" : "FAIL");
    if (!ok) PapilioOS.out().printf("  First failure at word address: 0x%07lX\r\n", d->verifyFailAddress());
}

void PapilioDdr3OS::handleVerifyStart(int argc, char** argv) {
    if (!_instance) return;
    PapilioDdr3* d = _instance->_device;
    Ddr3Pattern pat = (argc >= 2) ? parsePattern(argv[1]) : DDR3_PAT_WALKING;
    uint32_t start = (argc >= 3) ? strtoul(argv[2], nullptr, 16) : 0;
    uint32_t size  = (argc >= 4) ? strtoul(argv[3], nullptr, 0) : DDR3_TOTAL_WORDS - start;
    d->startVerify(pat, start, size);
    PapilioOS.out().printf("  Verify started: %s from 0x%07lX, %lu words. Use ddr3 verifyresult.\r\n", patternName(pat), start, size);
}

void PapilioDdr3OS::handleVerifyResult(int argc, char** argv) {
    if (!_instance) return;
    PapilioDdr3* d = _instance->_device;
    if (d->verifyRunning()) {
        PapilioOS.out().println("  Verify: running");
        return;
    }
    if (d->verifyPassed()) PapilioOS.out().println("  Verify: PASS");
    else PapilioOS.out().printf("  Verify: FAIL, first failure at word address 0x%07lX\r\n", d->verifyFailAddress());
}

void PapilioDdr3OS::handleTutorial(int argc, char** argv) {
    if (!_instance) return;
    PapilioDdr3* d = _instance->_device;

    PapilioOS.out().println("\r\n=== DDR3 Tutorial ===");
    PapilioOS.out().println("This walks through the 128 MB DDR3 on your Papilio Retrocade.\r\n");

    PapilioOS.out().println("Step 1: Check that the DDR3 controller has started.");
    PapilioOS.out().println("  Try: ddr3 status");
    PapilioOS.out().println("  At power-up the FPGA starts the DDR3 and trains the read path, which takes a few tens of ms.");
    if (!d->isReady()) PapilioOS.out().println("  [WARNING] DDR3 is not ready. Check the FPGA bitstream and the DDR3 pins.");
    else               PapilioOS.out().println("  [OK] DDR3 is ready.");

    PapilioOS.out().println("\r\nStep 2: What training found.");
    PapilioOS.out().println("  Try: ddr3 train");

    PapilioOS.out().println("\r\nStep 3: Write and read a word.");
    PapilioOS.out().println("  Writing 0xBEEF to word address 0x000010...");
    d->writeWord(0x000010, 0xBEEF);
    uint16_t v = d->readWord(0x000010);
    PapilioOS.out().printf("  Read back: 0x%04X  %s\r\n", v, (v == 0xBEEF) ? "[PASS]" : "[FAIL - check FPGA]");

    PapilioOS.out().println("\r\nStep 4: Hardware verify of a small region (walking ones, 4096 words).");
    bool ok = d->verify(DDR3_PAT_WALKING, 0, 4096);
    PapilioOS.out().printf("  Result: %s\r\n", ok ? "PASS" : "FAIL");

    PapilioOS.out().println("\r\nStep 5: A full verify covers all 128 MB.");
    PapilioOS.out().println("  Try: ddr3 verify addr");

    PapilioOS.out().println("\r\n=== Tutorial complete ===");
    PapilioOS.out().println("More:");
    PapilioOS.out().println("  ddr3 dump 0 32          - look at the first 32 words");
    PapilioOS.out().println("  ddr3 fill 0 1000 DEAD   - fill a region");
    PapilioOS.out().println("  ddr3 verify random      - pseudo-random pattern test");
}

#endif // ENABLE_PAPILIO_OS
