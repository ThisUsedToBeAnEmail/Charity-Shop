#include <string.h>

#include "charity_shop/store.h"

/* The items are left as they are: a donation writes the whole of its slot,
 * and no slot past the counter is read. */
void cs_store_reset(cs_store *store) {
    memset(store->seen.slots, 0, (size_t)store->seen.slot_count * sizeof(cs_seen_slot));
    memset(store->counts, 0, CS_PLACES * sizeof(uint64_t));
    *store->item_count = 0;
    *store->seen.count = 0;
}

int cs_store_room(const cs_store *store, uint64_t wanted) {
    return wanted <= store->capacity - *store->item_count;
}

/* The caller has checked that there is room and that both names fit. */
uint64_t cs_store_donate(cs_store *store, uint64_t now, uint16_t bags,
                         const char *category, size_t category_len,
                         const char *grade, size_t grade_len, uint32_t price) {
    uint64_t id   = *store->item_count + 1;
    cs_item *item = &store->items[id - 1];

    memset(item, 0, sizeof *item);
    item->id           = id;
    item->donated_at   = now;
    item->moved_at     = now;
    item->price        = price;
    item->bags         = bags;
    item->place        = CS_DONATED;
    item->category_len = (uint8_t)category_len;
    item->grade_len    = (uint8_t)grade_len;
    memcpy(item->category, category, category_len);
    memcpy(item->grade, grade, grade_len);

    store->counts[CS_DONATED]++;
    *store->item_count = id;
    return id;
}

cs_item *cs_store_item(const cs_store *store, uint64_t id) {
    if (id < 1 || id > *store->item_count) return NULL;
    return &store->items[id - 1];
}

void cs_store_move(cs_store *store, cs_item *item, const cs_outcome *outcome, uint64_t now) {
    store->counts[item->place]--;
    cs_item_apply(item, outcome, now);
    store->counts[item->place]++;
}
