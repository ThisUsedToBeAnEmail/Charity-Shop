#ifndef CHARITY_SHOP_SEEN_H
#define CHARITY_SHOP_SEEN_H

#include <stddef.h>
#include <stdint.h>

#define CS_SEEN_DIGEST 16

/* 524,288 slots holding at most 393,216 scan ids: six moves for each of
 * 65,536 items, the most a full shop can make. */
#define CS_SEEN_SLOTS 524288u
#define CS_SEEN_LIMIT 393216u

/* A slot holds the first 16 bytes of the SHA-256 of a scan id and the time
 * it was seen. A slot of zeros is free. */
typedef struct {
    unsigned char digest[CS_SEEN_DIGEST];
    uint64_t      time;
} cs_seen_slot;

typedef struct {
    cs_seen_slot *slots;
    uint64_t     *count;
    uint64_t      slot_count;
    uint64_t      limit;
} cs_seen;

void cs_seen_digest(const char *scan_id, size_t len, unsigned char digest[CS_SEEN_DIGEST]);
int  cs_seen_has(const cs_seen *seen, const unsigned char digest[CS_SEEN_DIGEST]);
int  cs_seen_room(const cs_seen *seen);
void cs_seen_add(cs_seen *seen, const unsigned char digest[CS_SEEN_DIGEST], uint64_t time);

#endif
