#include <Arduino.h>
#include <SPI.h>
#include <unity.h>
#include <WishboneSPI.h>
#include <PapilioDdr3.h>

#ifndef TEST_DDR3_BASE_ADDR
#define TEST_DDR3_BASE_ADDR 0xA000
#endif

static SPIClass fpgaSPI;
static PapilioDdr3 ddr3(TEST_DDR3_BASE_ADDR);

void setUp(void) {}
void tearDown(void) {}

void test_ddr3_present_and_ready(void) {
    TEST_ASSERT_TRUE_MESSAGE(ddr3.present(), "ID register is not 0xDD300001: wrong bitstream or base address");
    TEST_ASSERT_TRUE_MESSAGE(ddr3.begin(2000), "init_done not asserted within 2 s");
    uint32_t csr = ddr3.status();
    TEST_ASSERT_FALSE_MESSAGE(csr & DDR3_CSR_TIMEOUT, "training timed out");
    TEST_ASSERT_FALSE_MESSAGE(csr & DDR3_CSR_SELFTEST_FAIL, "start-up self test failed");
}

void test_ddr3_training_sane(void) {
    Ddr3Training t = ddr3.training();
    TEST_ASSERT_TRUE(t.slot0 < 8 && t.slot1 < 8 && t.readLatency < 4);
    TEST_ASSERT_TRUE_MESSAGE(t.eye > 0, "read gate window has no width");
}

void test_ddr3_write_read(void) {
    ddr3.writeWord(0x001234, 0xBEEF);
    ddr3.writeWord(0x3FFFFFF, 0x1234);       // last word
    TEST_ASSERT_EQUAL_HEX16(0xBEEF, ddr3.readWord(0x001234));
    TEST_ASSERT_EQUAL_HEX16(0x1234, ddr3.readWord(0x3FFFFFF));
}

void test_ddr3_fill(void) {
    ddr3.fill(0x002000, 16, 0xA5A5);
    TEST_ASSERT_EQUAL_HEX16(0xA5A5, ddr3.readWord(0x002000));
    TEST_ASSERT_EQUAL_HEX16(0xA5A5, ddr3.readWord(0x002008));
    TEST_ASSERT_EQUAL_HEX16(0xA5A5, ddr3.readWord(0x00200F));
}

void test_ddr3_block_across_pages(void) {
    const uint32_t base = 0x0003F0, count = 2100;       // crosses two page borders
    static uint16_t tx[2100], rx[2100];
    for (uint32_t i = 0; i < count; i++) tx[i] = (uint16_t)(i * 0x9E37 + 1);
    ddr3.writeBlock(base, tx, count);
    ddr3.readBlock(base, rx, count);
    for (uint32_t i = 0; i < count; i++) TEST_ASSERT_EQUAL_HEX16(tx[i], rx[i]);
}

void test_ddr3_banks_and_rows(void) {
    // one word in each of the 8 banks (bits 5:3) and some far rows (bits 25:13)
    const uint32_t a[] = {0x000000, 0x000008, 0x000010, 0x000018, 0x000020, 0x000028, 0x000030, 0x000038, 0x2000000, 0x2AAAAA8, 0x1555550};
    for (uint32_t i = 0; i < sizeof(a) / sizeof(a[0]); i++) ddr3.writeWord(a[i], (uint16_t)(0x4000 + i));
    for (uint32_t i = 0; i < sizeof(a) / sizeof(a[0]); i++) TEST_ASSERT_EQUAL_HEX16((uint16_t)(0x4000 + i), ddr3.readWord(a[i]));
}

void test_ddr3_hw_verify_small(void) {
    TEST_ASSERT_TRUE(ddr3.verify(DDR3_PAT_WALKING, 0, 65536));
    TEST_ASSERT_TRUE(ddr3.verify(DDR3_PAT_ADDR, 0x100000, 65536));
    TEST_ASSERT_TRUE(ddr3.verify(DDR3_PAT_RANDOM, 0x2000000, 65536));
    TEST_ASSERT_TRUE(ddr3.verify(DDR3_PAT_FILL, 0x3FF0000, 65536));
}

void test_ddr3_hw_verify_full(void) {
    TEST_ASSERT_TRUE_MESSAGE(ddr3.verify(DDR3_PAT_ADDR, 0, DDR3_TOTAL_WORDS), "full 128 MB verify failed");
}

void test_ddr3_refresh_never_behind(void) {
    uint8_t mx = 0;
    ddr3.refreshOwed(&mx);
    TEST_ASSERT_TRUE_MESSAGE(mx <= 8, "refresh fell behind");
    TEST_ASSERT_FALSE(ddr3.status() & DDR3_CSR_REF_OVERRUN);
}

void test_ddr3_retrain_keeps_working(void) {
    TEST_ASSERT_TRUE(ddr3.retrain(2000));
    ddr3.writeWord(0x0005AA, 0xC0DE);
    TEST_ASSERT_EQUAL_HEX16(0xC0DE, ddr3.readWord(0x0005AA));
}

void setup() {
    delay(2000);
    fpgaSPI.begin(1, 4, 2, 3);
    wishboneInit(&fpgaSPI, 3);
    UNITY_BEGIN();
    RUN_TEST(test_ddr3_present_and_ready);
    RUN_TEST(test_ddr3_training_sane);
    RUN_TEST(test_ddr3_write_read);
    RUN_TEST(test_ddr3_fill);
    RUN_TEST(test_ddr3_block_across_pages);
    RUN_TEST(test_ddr3_banks_and_rows);
    RUN_TEST(test_ddr3_hw_verify_small);
    RUN_TEST(test_ddr3_hw_verify_full);
    RUN_TEST(test_ddr3_refresh_never_behind);
    RUN_TEST(test_ddr3_retrain_keeps_working);
    UNITY_END();
}

void loop() {}
