#include "charity_shop/crc32.h"

static uint32_t cs_crc32_table[256];
static int      cs_crc32_ready;

/* Two callers that build the table at once write the same values. */
static void cs_crc32_build(void) {
    uint32_t byte;
    for (byte = 0; byte < 256; byte++) {
        uint32_t value = byte;
        int bit;
        for (bit = 0; bit < 8; bit++)
            value = (value & 1) ? 0xEDB88320u ^ (value >> 1) : value >> 1;
        cs_crc32_table[byte] = value;
    }
    cs_crc32_ready = 1;
}

uint32_t cs_crc32(const void *data, size_t len) {
    const unsigned char *bytes = (const unsigned char *)data;
    uint32_t crc = 0xFFFFFFFFu;

    if (!cs_crc32_ready) cs_crc32_build();
    while (len--) crc = cs_crc32_table[(crc ^ *bytes++) & 0xFF] ^ (crc >> 8);
    return crc ^ 0xFFFFFFFFu;
}
