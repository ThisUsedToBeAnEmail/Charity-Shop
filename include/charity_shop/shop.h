#ifndef CHARITY_SHOP_SHOP_H
#define CHARITY_SHOP_SHOP_H

#include <stddef.h>
#include <stdint.h>

#include "charity_shop/item.h"

#define CS_VERSION     "0.01"
#define CS_KEY_MIN     32
#define CS_SCAN_ID_MAX 255
#define CS_ERROR_SIZE  512

typedef struct cs_shop cs_shop;

typedef struct {
    const char *category;
    size_t      category_len;
    const char *grade;
    size_t      grade_len;
    uint32_t    price;
} cs_donation;

typedef struct {
    uint64_t id;
    int      place;
    int      duplicate;
} cs_scan_result;

const char *cs_version(void);

/* Opens the shop kept in a directory. On failure the message is in error. */
int  cs_open(cs_shop **shop, const char *dir, const unsigned char *key, size_t key_len,
             char *error, size_t error_size);
void cs_close(cs_shop *shop);

/* The message of the last failure (a code below zero) on this shop. */
const char *cs_error(const cs_shop *shop);

/* Donates count items in one append. *first_id is the id of the first, and
 * the rest follow it. CS_FULL when there is no room for all of them. */
int cs_donate(cs_shop *shop, uint64_t now, uint16_t bags,
              const cs_donation *items, size_t count, uint64_t *first_id);

/* One scan of a tag: the one door for a move. */
int cs_scan(cs_shop *shop, uint64_t now, const char *tag, size_t tag_len, int scan,
            const char *scan_id, size_t scan_id_len, cs_scan_result *result);

/* A move by item id, with no tag and no scan id. For tests. */
int cs_move(cs_shop *shop, uint64_t now, uint64_t id, int scan, cs_scan_result *result);

int    cs_item_read(cs_shop *shop, uint64_t id, cs_item *item);
int    cs_counts(cs_shop *shop, uint64_t counts[CS_PLACES]);
size_t cs_tag_of(const cs_shop *shop, uint64_t id, char *tag);

/* Doors for tests. */
const char *cs_log_path(const cs_shop *shop);
uint64_t    cs_sync_count(const cs_shop *shop);
int         cs_scan_seen(cs_shop *shop, const char *scan_id, size_t scan_id_len, int *seen);
int         cs_scan_seen_count(cs_shop *shop, uint64_t *count);
uint32_t    cs_generation(cs_shop *shop);
int         cs_hold_lock_and_wait(cs_shop *shop, int ready_fd, int wait_fd);
void        cs_stop_after_append(cs_shop *shop, int ready_fd, int wait_fd);

#endif
