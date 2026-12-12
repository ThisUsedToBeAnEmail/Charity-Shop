#include <string.h>

#include "charity_shop/seen.h"
#include "charity_shop/sha256.h"

static const unsigned char cs_seen_free[CS_SEEN_DIGEST];

void cs_seen_digest(const char *scan_id, size_t len, unsigned char digest[CS_SEEN_DIGEST]) {
    unsigned char full[CS_SHA256_SIZE];

    cs_sha256_once(scan_id, len, full);
    memcpy(digest, full, CS_SEEN_DIGEST);
    if (memcmp(digest, cs_seen_free, CS_SEEN_DIGEST) == 0) digest[CS_SEEN_DIGEST - 1] = 1;
}

static uint64_t cs_seen_start(const cs_seen *seen, const unsigned char *digest) {
    uint64_t hash = 0;
    int byte;
    for (byte = 0; byte < 8; byte++) hash |= (uint64_t)digest[byte] << (8 * byte);
    return hash % seen->slot_count;
}

/* The slot that holds the digest, or the free slot where it would go. The
 * table is never more than three quarters full, so the walk ends. */
static cs_seen_slot *cs_seen_find(const cs_seen *seen, const unsigned char *digest) {
    uint64_t at = cs_seen_start(seen, digest);
    for (;;) {
        cs_seen_slot *slot = &seen->slots[at];
        if (memcmp(slot->digest, digest, CS_SEEN_DIGEST) == 0) return slot;
        if (memcmp(slot->digest, cs_seen_free, CS_SEEN_DIGEST) == 0) return slot;
        if (++at == seen->slot_count) at = 0;
    }
}

int cs_seen_has(const cs_seen *seen, const unsigned char digest[CS_SEEN_DIGEST]) {
    return memcmp(cs_seen_find(seen, digest)->digest, digest, CS_SEEN_DIGEST) == 0;
}

int cs_seen_room(const cs_seen *seen) {
    return *seen->count < seen->limit;
}

void cs_seen_add(cs_seen *seen, const unsigned char digest[CS_SEEN_DIGEST], uint64_t time) {
    cs_seen_slot *slot = cs_seen_find(seen, digest);
    if (memcmp(slot->digest, digest, CS_SEEN_DIGEST) == 0) return;
    memcpy(slot->digest, digest, CS_SEEN_DIGEST);
    slot->time = time;
    (*seen->count)++;
}
