/*
 * Ddr3CLI.ino - papilio_wishbone_ddr3 example
 *
 * Starts PapilioOS with the DDR3 commands. Open a serial terminal at 115200 baud and type 'ddr3 help'.
 *
 * Hardware: Papilio Retrocade with a bitstream that has papilio_ddr3_wb at 0xA000 (see README.md).
 * Build with -DENABLE_PAPILIO_OS (the template's platformio.ini already does).
 */

#include <Arduino.h>
#include <SPI.h>
#include <WishboneSPI.h>
#include <PapilioOS.h>
#include <PapilioDdr3.h>
#include <PapilioDdr3OS.h>

static const int kSpiClock = 1;
static const int kSpiMiso = 4;
static const int kSpiMosi = 2;
static const int kSpiChipSelect = 3;

SPIClass fpgaSPI;
PapilioDdr3   ddr3(0xA000);
PapilioDdr3OS ddr3OS(&ddr3);      // registers the 'ddr3' commands

void setup() {
    Serial.begin(115200);
    delay(1000);
    fpgaSPI.begin(kSpiClock, kSpiMiso, kSpiMosi, kSpiChipSelect);
    wishboneInit(&fpgaSPI, kSpiChipSelect);
    PapilioOS.begin();

    Serial.print("Waiting for the DDR3...");
    if (ddr3.begin(2000)) Serial.println(" ready");
    else                  Serial.println(" TIMEOUT (check the FPGA bitstream)");

    Serial.println("Type 'ddr3 help' for the DDR3 commands, 'ddr3 tutorial' for a walkthrough.");
}

void loop() {
    PapilioOS.handle();
    delay(10);
}
