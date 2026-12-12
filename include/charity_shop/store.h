#ifndef CHARITY_SHOP_STORE_H
#define CHARITY_SHOP_STORE_H

#include <stddef.h>
#include <stdint.h>

#include "charity_shop/item.h"
#include "charity_shop/seen.h"

#define CS_ITEM_CAPACITY 65536u

/* The store is a view of memory it does not own. Item id N is slot N - 1,
 * and the id counter is the number of items donated so far. */
typedef struct {
    cs_item  *items;
    uint64_t *item_count;
    uint64_t *counts;
    uint64_t  capacity;
    cs_seen   seen;
} cs_store;

void     cs_store_reset(cs_store *store);
int      cs_store_room(const cs_store *store, uint64_t wanted);
uint64_t cs_store_donate(cs_store *store, uint64_t now, uint16_t bags,
                         const char *category, size_t category_len,
                         const char *grade, size_t grade_len, uint32_t price);
cs_item *cs_store_item(const cs_store *store, uint64_t id);
void     cs_store_move(cs_store *store, cs_item *item, const cs_outcome *outcome, uint64_t now);

#endif
