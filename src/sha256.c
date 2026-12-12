#include <string.h>

#include "charity_shop/sha256.h"

/* SHA-256 as FIPS 180-4 gives it. */

static const uint32_t cs_sha256_k[64] = {
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
};

#define CS_ROTR(x, n) (((x) >> (n)) | ((x) << (32 - (n))))

static void cs_sha256_block(cs_sha256 *ctx, const unsigned char *block) {
    uint32_t w[64];
    uint32_t a, b, c, d, e, f, g, h;
    int round;

    for (round = 0; round < 16; round++) {
        w[round] = ((uint32_t)block[round * 4] << 24)
                 | ((uint32_t)block[round * 4 + 1] << 16)
                 | ((uint32_t)block[round * 4 + 2] << 8)
                 |  (uint32_t)block[round * 4 + 3];
    }
    for (round = 16; round < 64; round++) {
        uint32_t s0 = CS_ROTR(w[round - 15], 7) ^ CS_ROTR(w[round - 15], 18) ^ (w[round - 15] >> 3);
        uint32_t s1 = CS_ROTR(w[round - 2], 17) ^ CS_ROTR(w[round - 2], 19) ^ (w[round - 2] >> 10);
        w[round] = w[round - 16] + s0 + w[round - 7] + s1;
    }

    a = ctx->state[0]; b = ctx->state[1]; c = ctx->state[2]; d = ctx->state[3];
    e = ctx->state[4]; f = ctx->state[5]; g = ctx->state[6]; h = ctx->state[7];

    for (round = 0; round < 64; round++) {
        uint32_t s1  = CS_ROTR(e, 6) ^ CS_ROTR(e, 11) ^ CS_ROTR(e, 25);
        uint32_t ch  = (e & f) ^ (~e & g);
        uint32_t t1  = h + s1 + ch + cs_sha256_k[round] + w[round];
        uint32_t s0  = CS_ROTR(a, 2) ^ CS_ROTR(a, 13) ^ CS_ROTR(a, 22);
        uint32_t maj = (a & b) ^ (a & c) ^ (b & c);
        uint32_t t2  = s0 + maj;
        h = g; g = f; f = e; e = d + t1;
        d = c; c = b; b = a; a = t1 + t2;
    }

    ctx->state[0] += a; ctx->state[1] += b; ctx->state[2] += c; ctx->state[3] += d;
    ctx->state[4] += e; ctx->state[5] += f; ctx->state[6] += g; ctx->state[7] += h;
}

void cs_sha256_init(cs_sha256 *ctx) {
    ctx->state[0] = 0x6a09e667; ctx->state[1] = 0xbb67ae85;
    ctx->state[2] = 0x3c6ef372; ctx->state[3] = 0xa54ff53a;
    ctx->state[4] = 0x510e527f; ctx->state[5] = 0x9b05688c;
    ctx->state[6] = 0x1f83d9ab; ctx->state[7] = 0x5be0cd19;
    ctx->length = 0;
    ctx->used   = 0;
}

void cs_sha256_update(cs_sha256 *ctx, const void *data, size_t len) {
    const unsigned char *bytes = (const unsigned char *)data;

    ctx->length += len;
    if (ctx->used) {
        size_t take = CS_SHA256_BLOCK - ctx->used;
        if (take > len) take = len;
        memcpy(ctx->block + ctx->used, bytes, take);
        ctx->used += take;
        bytes += take;
        len   -= take;
        if (ctx->used < CS_SHA256_BLOCK) return;
        cs_sha256_block(ctx, ctx->block);
        ctx->used = 0;
    }
    while (len >= CS_SHA256_BLOCK) {
        cs_sha256_block(ctx, bytes);
        bytes += CS_SHA256_BLOCK;
        len   -= CS_SHA256_BLOCK;
    }
    if (len) {
        memcpy(ctx->block, bytes, len);
        ctx->used = len;
    }
}

void cs_sha256_final(cs_sha256 *ctx, unsigned char digest[CS_SHA256_SIZE]) {
    uint64_t bits = ctx->length * 8;
    int word;

    ctx->block[ctx->used++] = 0x80;
    if (ctx->used > 56) {
        memset(ctx->block + ctx->used, 0, CS_SHA256_BLOCK - ctx->used);
        cs_sha256_block(ctx, ctx->block);
        ctx->used = 0;
    }
    memset(ctx->block + ctx->used, 0, 56 - ctx->used);
    for (word = 0; word < 8; word++)
        ctx->block[56 + word] = (unsigned char)(bits >> (56 - 8 * word));
    cs_sha256_block(ctx, ctx->block);

    for (word = 0; word < 8; word++) {
        digest[word * 4]     = (unsigned char)(ctx->state[word] >> 24);
        digest[word * 4 + 1] = (unsigned char)(ctx->state[word] >> 16);
        digest[word * 4 + 2] = (unsigned char)(ctx->state[word] >> 8);
        digest[word * 4 + 3] = (unsigned char)(ctx->state[word]);
    }
    memset(ctx, 0, sizeof *ctx);
}

void cs_sha256_once(const void *data, size_t len, unsigned char digest[CS_SHA256_SIZE]) {
    cs_sha256 ctx;
    cs_sha256_init(&ctx);
    cs_sha256_update(&ctx, data, len);
    cs_sha256_final(&ctx, digest);
}
