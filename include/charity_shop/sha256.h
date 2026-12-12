#ifndef CHARITY_SHOP_SHA256_H
#define CHARITY_SHOP_SHA256_H

#include <stddef.h>
#include <stdint.h>

#define CS_SHA256_SIZE  32
#define CS_SHA256_BLOCK 64

typedef struct {
    uint32_t      state[8];
    uint64_t      length;
    unsigned char block[CS_SHA256_BLOCK];
    size_t        used;
} cs_sha256;

void cs_sha256_init(cs_sha256 *ctx);
void cs_sha256_update(cs_sha256 *ctx, const void *data, size_t len);
void cs_sha256_final(cs_sha256 *ctx, unsigned char digest[CS_SHA256_SIZE]);
void cs_sha256_once(const void *data, size_t len, unsigned char digest[CS_SHA256_SIZE]);

#endif
