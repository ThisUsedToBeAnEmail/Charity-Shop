#include <string.h>

#include "charity_shop/hmac.h"
#include "charity_shop/item.h"
#include "charity_shop/tag.h"

static const char cs_tag_version[] = "CS1";
static char cs_tag_hex(unsigned v) {
    return (char)(v < 10 ? '0' + v : 'a' + v - 10);
}

/* The mac of the text before the last dash, as 32 lowercase hex digits. */
static void cs_tag_mac(const unsigned char *key, size_t key_len,
                       const char *signed_text, size_t signed_len,
                       char hex[CS_TAG_MAC_HEX]) {
    unsigned char mac[CS_SHA256_SIZE];
    int byte;

    cs_hmac_sha256(key, key_len, signed_text, signed_len, mac);
    for (byte = 0; byte < CS_TAG_MAC_HEX / 2; byte++) {
        hex[byte * 2]     = cs_tag_hex(mac[byte] >> 4);
        hex[byte * 2 + 1] = cs_tag_hex(mac[byte] & 15);
    }
    memset(mac, 0, sizeof mac);
}

size_t cs_tag_make(const unsigned char *key, size_t key_len, uint64_t id,
                   char tag[CS_TAG_MAX]) {
    char digits[20];
    size_t count = 0, len = 0;

    do {
        digits[count++] = (char)('0' + id % 10);
        id /= 10;
    } while (id);

    memcpy(tag, cs_tag_version, sizeof cs_tag_version - 1);
    len = sizeof cs_tag_version - 1;
    tag[len++] = '-';
    while (count) tag[len++] = digits[--count];
    cs_tag_mac(key, key_len, tag, len, tag + len + 1);
    tag[len] = '-';
    return len + 1 + CS_TAG_MAC_HEX;
}

int cs_tag_read(const unsigned char *key, size_t key_len,
                const char *tag, size_t tag_len, uint64_t *id) {
    char   expected[CS_TAG_MAC_HEX];
    size_t at, dashes = 0, first = 0, second = 0, digits;
    uint64_t value = 0;
    unsigned char differs = 0;

    if (tag_len > CS_TAG_MAX) return CS_BAD_TAG;
    for (at = 0; at < tag_len; at++) {
        if (tag[at] != '-') continue;
        if (dashes == 0) first = at;
        if (dashes == 1) second = at;
        dashes++;
    }
    if (dashes != 2) return CS_BAD_TAG;

    if (first != sizeof cs_tag_version - 1
        || memcmp(tag, cs_tag_version, first) != 0) return CS_BAD_TAG;

    digits = second - first - 1;
    if (digits < 1 || digits > 20 || tag[first + 1] == '0') return CS_BAD_TAG;
    for (at = first + 1; at < second; at++) {
        unsigned digit;
        if (tag[at] < '0' || tag[at] > '9') return CS_BAD_TAG;
        digit = (unsigned)(tag[at] - '0');
        if (value > (UINT64_MAX - digit) / 10) return CS_BAD_TAG;
        value = value * 10 + digit;
    }

    if (tag_len - second - 1 != CS_TAG_MAC_HEX) return CS_BAD_TAG;
    for (at = second + 1; at < tag_len; at++) {
        char c = tag[at];
        if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))) return CS_BAD_TAG;
    }

    /* Every character is compared, so the time taken says nothing of where
     * the first difference is. */
    cs_tag_mac(key, key_len, tag, second, expected);
    for (at = 0; at < CS_TAG_MAC_HEX; at++)
        differs |= (unsigned char)(expected[at] ^ tag[second + 1 + at]);
    memset(expected, 0, sizeof expected);
    if (differs) return CS_BAD_TAG;

    *id = value;
    return CS_OK;
}
