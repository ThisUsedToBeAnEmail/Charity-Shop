#include <string.h>

#include "charity_shop/hmac.h"

/* HMAC-SHA-256 as RFC 2104 gives it. */
void cs_hmac_sha256(const unsigned char *key, size_t key_len,
                    const void *message, size_t message_len,
                    unsigned char mac[CS_SHA256_SIZE]) {
    unsigned char pad[CS_SHA256_BLOCK];
    unsigned char block_key[CS_SHA256_BLOCK];
    unsigned char inner[CS_SHA256_SIZE];
    cs_sha256 ctx;
    size_t at;

    memset(block_key, 0, sizeof block_key);
    if (key_len > CS_SHA256_BLOCK) cs_sha256_once(key, key_len, block_key);
    else                           memcpy(block_key, key, key_len);

    for (at = 0; at < CS_SHA256_BLOCK; at++) pad[at] = block_key[at] ^ 0x36;
    cs_sha256_init(&ctx);
    cs_sha256_update(&ctx, pad, sizeof pad);
    cs_sha256_update(&ctx, message, message_len);
    cs_sha256_final(&ctx, inner);

    for (at = 0; at < CS_SHA256_BLOCK; at++) pad[at] = block_key[at] ^ 0x5c;
    cs_sha256_init(&ctx);
    cs_sha256_update(&ctx, pad, sizeof pad);
    cs_sha256_update(&ctx, inner, sizeof inner);
    cs_sha256_final(&ctx, mac);

    memset(pad, 0, sizeof pad);
    memset(block_key, 0, sizeof block_key);
    memset(inner, 0, sizeof inner);
}
