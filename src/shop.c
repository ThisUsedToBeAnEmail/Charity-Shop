#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "charity_shop/lock.h"
#include "charity_shop/log.h"
#include "charity_shop/region.h"
#include "charity_shop/seen.h"
#include "charity_shop/shop.h"
#include "charity_shop/store.h"
#include "charity_shop/tag.h"

struct cs_shop {
    char          *log_path;
    int            log_fd;
    cs_region      region;
    cs_store       store;
    unsigned char *key;
    size_t         key_len;
    uint64_t       syncs;
    int            stop_ready_fd;
    int            stop_wait_fd;
    char           error[CS_ERROR_SIZE];
};

const char *cs_version(void) {
    return CS_VERSION;
}

const char *cs_error(const cs_shop *shop) {
    return shop->error;
}

static char *cs_path(const char *dir, const char *name) {
    size_t len = strlen(dir) + 1 + strlen(name) + 1;
    char *path = (char *)malloc(len);
    if (path) snprintf(path, len, "%s/%s", dir, name);
    return path;
}

/* Replay hands each record of the log to the store, through the calls the
 * live path makes once its own record is on disk. */
static int cs_replay_record(void *context, const cs_log_record *record) {
    cs_store *store = (cs_store *)context;

    switch (record->type) {
    case CS_REC_DONATE:
        if (record->id != *store->item_count + 1) return CS_ERR_LOG;
        if (!cs_store_room(store, 1)) return CS_ERR_LOG;
        if (record->category_len < 1 || record->category_len > CS_NAME_MAX) return CS_ERR_LOG;
        if (record->grade_len < 1 || record->grade_len > CS_NAME_MAX) return CS_ERR_LOG;
        cs_store_donate(store, record->time, record->bags,
                        record->category, record->category_len,
                        record->grade, record->grade_len, record->price);
        return CS_OK;
    case CS_REC_MOVE: {
        cs_item *item = cs_store_item(store, record->id);
        cs_outcome outcome;
        if (!item || item->place != record->from) return CS_ERR_LOG;
        if (record->to < CS_DONATED || record->to >= CS_PLACES || record->reduced > 1) return CS_ERR_LOG;
        outcome.from    = record->from;
        outcome.to      = record->to;
        outcome.reduced = record->reduced;
        outcome.price   = record->price;
        cs_store_move(store, item, &outcome, record->time);
        return CS_OK;
    }
    case CS_REC_SCAN_SEEN: {
        unsigned char digest[CS_SEEN_DIGEST];
        if (record->scan_id_len < 1) return CS_ERR_LOG;
        cs_seen_digest(record->scan_id, record->scan_id_len, digest);
        if (!cs_seen_has(&store->seen, digest) && !cs_seen_room(&store->seen)) return CS_ERR_LOG;
        cs_seen_add(&store->seen, digest, record->time);
        return CS_OK;
    }
    default:
        return CS_ERR_LOG;
    }
}

/* The log is written before the store changes, so the log is never behind
 * it. Rebuilding empties the store and replays the log. A region just made
 * is empty as it is. The flag stays set if the replay fails, and the next
 * holder of the lock tries again. */
static int cs_rebuild(cs_shop *shop, int fresh) {
    int result;

    shop->region.header->rebuilding = 1;
    if (!fresh) cs_store_reset(&shop->store);
    result = cs_log_replay(shop->log_fd, shop->log_path, cs_replay_record, &shop->store,
                           shop->error, sizeof shop->error);
    if (result == CS_OK) shop->region.header->rebuilding = 0;
    return result;
}

static void cs_unlock(cs_shop *shop) {
    cs_lock_release(&shop->region.header->lock);
}

/* Takes the lock. A lock taken from a dead owner may guard a store that is
 * behind the log, so the store is rebuilt first. */
static int cs_lock(cs_shop *shop) {
    int took_over = 0;
    int result = CS_OK;

    cs_lock_take(&shop->region.header->lock, &took_over);
    if (took_over || shop->region.header->rebuilding) result = cs_rebuild(shop, 0);
    if (result != CS_OK) cs_unlock(shop);
    return result;
}

int cs_open(cs_shop **out, const char *dir, const unsigned char *key, size_t key_len,
            char *error, size_t error_size) {
    cs_shop *shop;
    char *gate_path = NULL, *region_path = NULL;
    int gate = -1, result = CS_ERR_IO, first;

    *out = NULL;
    if (key_len < CS_KEY_MIN) {
        snprintf(error, error_size, "the key must be at least %d bytes", CS_KEY_MIN);
        return CS_ERR_ARG;
    }

    shop = (cs_shop *)calloc(1, sizeof *shop);
    if (!shop) goto no_memory;
    shop->log_fd        = -1;
    shop->region.fd     = -1;
    shop->stop_ready_fd = -1;
    shop->stop_wait_fd  = -1;
    shop->key_len       = key_len;
    shop->key           = (unsigned char *)malloc(key_len);
    shop->log_path      = cs_path(dir, "shop.log");
    gate_path           = cs_path(dir, "shop.open");
    region_path         = cs_path(dir, "shop.region");
    if (!shop->key || !shop->log_path || !gate_path || !region_path) goto no_memory;
    memcpy(shop->key, key, key_len);

    result = cs_region_gate(gate_path, &gate, error, error_size);
    if (result != CS_OK) goto failed;
    result = cs_log_open(shop->log_path, &shop->log_fd, error, error_size);
    if (result != CS_OK) goto failed;

    first  = cs_region_first(shop->log_fd);
    result = cs_log_header(shop->log_fd, shop->log_path, first, error, error_size);
    if (result != CS_OK) goto failed;

    if (!first && cs_region_share(shop->log_fd) != CS_OK) {
        snprintf(error, error_size, "%s: cannot lock: %s", shop->log_path, strerror(errno));
        result = CS_ERR_IO;
        goto failed;
    }
    result = cs_region_map(&shop->region, region_path, first, error, error_size);
    if (result != CS_OK) goto failed;
    cs_region_store(&shop->region, &shop->store);

    /* The first process holds the lock of the region it has just made. It
     * fills the region from the log, then lets the others in. */
    if (first) {
        result = cs_rebuild(shop, 1);
        if (result != CS_OK) {
            snprintf(error, error_size, "%s", shop->error);
            goto failed;
        }
        cs_region_publish(&shop->region);
        shop->region.header->lock = 0;
        if (cs_region_share(shop->log_fd) != CS_OK) {
            snprintf(error, error_size, "%s: cannot lock: %s", shop->log_path, strerror(errno));
            result = CS_ERR_IO;
            goto failed;
        }
    }

    cs_region_gate_leave(gate);
    free(gate_path);
    free(region_path);
    *out = shop;
    return CS_OK;

no_memory:
    snprintf(error, error_size, "out of memory");
    result = CS_ERR_IO;
failed:
    if (shop) cs_close(shop);
    if (gate >= 0) cs_region_gate_leave(gate);
    free(gate_path);
    free(region_path);
    return result;
}

void cs_close(cs_shop *shop) {
    cs_region_unmap(&shop->region);
    if (shop->log_fd >= 0) close(shop->log_fd);
    if (shop->key) {
        memset(shop->key, 0, shop->key_len);
        free(shop->key);
    }
    free(shop->log_path);
    free(shop);
}

/* A test may ask the next append to wait here, with its record on disk and
 * the store not yet changed. */
static void cs_stop_point(cs_shop *shop) {
    char byte = 1;

    if (shop->stop_ready_fd < 0) return;
    while (write(shop->stop_ready_fd, &byte, 1) < 0 && errno == EINTR) { }
    while (read(shop->stop_wait_fd, &byte, 1) < 0 && errno == EINTR) { }
}

/* The yes: the records are on disk before the store is touched. */
static int cs_append(cs_shop *shop, const cs_log_buffer *buffer) {
    int result = cs_log_append(shop->log_fd, buffer, shop->error, sizeof shop->error);
    if (result != CS_OK) return result;
    shop->syncs++;
    cs_stop_point(shop);
    return CS_OK;
}

int cs_donate(cs_shop *shop, uint64_t now, uint16_t bags,
              const cs_donation *items, size_t count, uint64_t *first_id) {
    cs_log_buffer buffer;
    uint64_t first;
    size_t at;
    int result;

    if (count < 1) {
        snprintf(shop->error, sizeof shop->error, "a donation holds at least one item");
        return CS_ERR_ARG;
    }
    for (at = 0; at < count; at++) {
        if (items[at].category_len < 1 || items[at].category_len > CS_NAME_MAX
            || items[at].grade_len < 1 || items[at].grade_len > CS_NAME_MAX) {
            snprintf(shop->error, sizeof shop->error,
                     "a category and a grade are 1 to %d bytes", CS_NAME_MAX);
            return CS_ERR_ARG;
        }
    }

    result = cs_lock(shop);
    if (result != CS_OK) return result;
    if (!cs_store_room(&shop->store, count)) {
        cs_unlock(shop);
        return CS_FULL;
    }

    first = *shop->store.item_count + 1;
    cs_log_buffer_init(&buffer);
    if (count > 1) cs_log_put_group(&buffer, (uint32_t)count);
    for (at = 0; at < count; at++)
        cs_log_put_donate(&buffer, first + at, now, bags,
                          items[at].category, items[at].category_len,
                          items[at].grade, items[at].grade_len, items[at].price);
    result = cs_append(shop, &buffer);
    cs_log_buffer_free(&buffer);

    if (result == CS_OK) {
        for (at = 0; at < count; at++)
            cs_store_donate(&shop->store, now, bags,
                            items[at].category, items[at].category_len,
                            items[at].grade, items[at].grade_len, items[at].price);
        *first_id = first;
    }
    cs_unlock(shop);
    return result;
}

/* The shared end of a scan and a move. The caller holds the lock, and
 * digest is NULL for a move that carries no scan id. */
static int cs_move_locked(cs_shop *shop, uint64_t now, cs_item *item, int scan,
                          const unsigned char *digest,
                          const char *scan_id, size_t scan_id_len) {
    cs_log_buffer buffer;
    cs_outcome outcome;
    int result = cs_item_outcome(item, scan, &outcome);

    if (result != CS_OK) return result;
    if (digest && !cs_seen_room(&shop->store.seen)) return CS_FULL;

    cs_log_buffer_init(&buffer);
    if (digest) {
        cs_log_put_group(&buffer, 2);
        cs_log_put_scan_seen(&buffer, now, scan_id, scan_id_len);
    }
    cs_log_put_move(&buffer, item->id, now, outcome.from, outcome.to, outcome.reduced, outcome.price);
    result = cs_append(shop, &buffer);
    cs_log_buffer_free(&buffer);
    if (result != CS_OK) return result;

    if (digest) cs_seen_add(&shop->store.seen, digest, now);
    cs_store_move(&shop->store, item, &outcome, now);
    return CS_OK;
}

int cs_scan(cs_shop *shop, uint64_t now, const char *tag, size_t tag_len, int scan,
            const char *scan_id, size_t scan_id_len, cs_scan_result *scanned) {
    unsigned char digest[CS_SEEN_DIGEST];
    cs_item *item;
    int result;

    scanned->id        = 0;
    scanned->place     = CS_NONE;
    scanned->duplicate = 0;

    if (scan < CS_DONATED || scan >= CS_SCANS || scan_id_len < 1 || scan_id_len > CS_SCAN_ID_MAX) {
        snprintf(shop->error, sizeof shop->error, "a scan names a place and carries a scan id of 1 to %d bytes",
                 CS_SCAN_ID_MAX);
        return CS_ERR_ARG;
    }
    if (cs_tag_read(shop->key, shop->key_len, tag, tag_len, &scanned->id) != CS_OK) {
        scanned->id = 0;
        return CS_BAD_TAG;
    }
    cs_seen_digest(scan_id, scan_id_len, digest);

    result = cs_lock(shop);
    if (result != CS_OK) return result;

    item = cs_store_item(&shop->store, scanned->id);
    if (!item) {
        result = CS_NO_ITEM;
    }
    else if (cs_seen_has(&shop->store.seen, digest)) {
        scanned->duplicate = 1;
        scanned->place     = item->place;
    }
    else {
        result = cs_move_locked(shop, now, item, scan, digest, scan_id, scan_id_len);
        scanned->place = item->place;
    }
    cs_unlock(shop);
    return result;
}

int cs_move(cs_shop *shop, uint64_t now, uint64_t id, int scan, cs_scan_result *moved) {
    cs_item *item;
    int result;

    moved->id        = id;
    moved->place     = CS_NONE;
    moved->duplicate = 0;
    if (scan < CS_DONATED || scan >= CS_SCANS) {
        snprintf(shop->error, sizeof shop->error, "a move names a place");
        return CS_ERR_ARG;
    }

    result = cs_lock(shop);
    if (result != CS_OK) return result;
    item = cs_store_item(&shop->store, id);
    if (!item) {
        result = CS_NO_ITEM;
    }
    else {
        result = cs_move_locked(shop, now, item, scan, NULL, NULL, 0);
        moved->place = item->place;
    }
    cs_unlock(shop);
    return result;
}

int cs_item_read(cs_shop *shop, uint64_t id, cs_item *item) {
    cs_item *found;
    int result = cs_lock(shop);

    if (result != CS_OK) return result;
    found = cs_store_item(&shop->store, id);
    if (found) *item = *found;
    else       result = CS_NO_ITEM;
    cs_unlock(shop);
    return result;
}

int cs_counts(cs_shop *shop, uint64_t counts[CS_PLACES]) {
    int result = cs_lock(shop);

    if (result != CS_OK) return result;
    memcpy(counts, shop->store.counts, CS_PLACES * sizeof(uint64_t));
    cs_unlock(shop);
    return CS_OK;
}

size_t cs_tag_of(const cs_shop *shop, uint64_t id, char *tag) {
    return cs_tag_make(shop->key, shop->key_len, id, tag);
}

const char *cs_log_path(const cs_shop *shop) {
    return shop->log_path;
}

uint64_t cs_sync_count(const cs_shop *shop) {
    return shop->syncs;
}

int cs_scan_seen(cs_shop *shop, const char *scan_id, size_t scan_id_len, int *seen) {
    unsigned char digest[CS_SEEN_DIGEST];
    int result = cs_lock(shop);

    if (result != CS_OK) return result;
    cs_seen_digest(scan_id, scan_id_len, digest);
    *seen = cs_seen_has(&shop->store.seen, digest);
    cs_unlock(shop);
    return CS_OK;
}

int cs_scan_seen_count(cs_shop *shop, uint64_t *count) {
    int result = cs_lock(shop);

    if (result != CS_OK) return result;
    *count = *shop->store.seen.count;
    cs_unlock(shop);
    return CS_OK;
}

uint32_t cs_generation(cs_shop *shop) {
    return cs_lock_generation(&shop->region.header->lock);
}

int cs_hold_lock_and_wait(cs_shop *shop, int ready_fd, int wait_fd) {
    char byte = 1;
    int result = cs_lock(shop);

    if (result != CS_OK) return result;
    while (write(ready_fd, &byte, 1) < 0 && errno == EINTR) { }
    while (read(wait_fd, &byte, 1) < 0 && errno == EINTR) { }
    cs_unlock(shop);
    return CS_OK;
}

void cs_stop_after_append(cs_shop *shop, int ready_fd, int wait_fd) {
    shop->stop_ready_fd = ready_fd;
    shop->stop_wait_fd  = wait_fd;
}
