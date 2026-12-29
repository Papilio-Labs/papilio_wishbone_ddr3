#pragma once

#ifdef ENABLE_PAPILIO_OS

#include <PapilioOS.h>
#include "PapilioDdr3.h"

/**
 * @file PapilioDdr3OS.h
 * @brief papilio_os CLI plugin for the DDR3 controller
 *
 * Commands:
 *   ddr3 help                          - list the commands
 *   ddr3 status                        - init state, size, refresh counters
 *   ddr3 train [retrain]               - show what the read training found, or run it again
 *   ddr3 read <addr>                   - read one 16-bit word (hex word address)
 *   ddr3 write <addr> <data>           - write one word
 *   ddr3 fill <addr> <count> <value>   - fill a region
 *   ddr3 dump <addr> [count]           - hex dump
 *   ddr3 verify [walking|addr|random|fill] [start] [size]   - hardware verify
 *   ddr3 verifystart [pattern] [start] [size]  - Start a verify and return
 *   ddr3 verifyresult    - Running, PASS or FAIL
 *   ddr3 tutorial                      - guided walkthrough
 */
class PapilioDdr3OS {
public:
    explicit PapilioDdr3OS(PapilioDdr3* device);

private:
    PapilioDdr3* _device;
    static PapilioDdr3OS* _instance;

    void registerCommands();

    static void handleHelp    (int argc, char** argv);
    static void handleStatus  (int argc, char** argv);
    static void handleTrain   (int argc, char** argv);
    static void handleRead    (int argc, char** argv);
    static void handleWrite   (int argc, char** argv);
    static void handleFill    (int argc, char** argv);
    static void handleDump    (int argc, char** argv);
    static void handleVerify  (int argc, char** argv);
    static void handleVerifyStart(int argc, char** argv);
    static void handleVerifyResult(int argc, char** argv);
    static void handleTutorial(int argc, char** argv);

    static const char* patternName(Ddr3Pattern p);
    static Ddr3Pattern parsePattern(const char* s);
};

#endif // ENABLE_PAPILIO_OS
