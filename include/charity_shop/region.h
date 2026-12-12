#ifndef CHARITY_SHOP_REGION_H
#define CHARITY_SHOP_REGION_H

#include <stddef.h>
#include <stdint.h>

#include "charity_shop/item.h"
#include "charity_shop/store.h"

#define CS_REGION_VERSION 1
#define CS_REGION_ITEMS   4096

/* The start of the shared file. Everything after it is found by offset, so
 * two processes may map the file at different addresses. Only magic,
 * version and size are read without the lock. */
typedef struct {
    unsigned char magic[8];
    uint32_t      version;
    uint32_t      rebuilding;
    uint64_t      size;
    uint64_t      lock;
    uint64_t      item_capacity;
    uint64_t      seen_slots;
    uint64_t      item_count;
    uint64_t      seen_count;
    uint64_t      counts[CS_PLACES];
} cs_region_header;

typedef struct {
    int               fd;
    void             *base;
    size_t            size;
    cs_region_header *header;
} cs_region;

/* The gate is an flock on <dir>/shop.open, held while a process opens. */
int  cs_region_gate(const char *path, int *gate, char *error, size_t error_size);
void cs_region_gate_leave(int gate);

/* Every open shop holds a shared flock on its log. A process that can take
 * it alone is the first, and builds the region. */
int cs_region_first(int log_fd);
int cs_region_share(int log_fd);

/* Maps the region. fresh makes it anew, zeroed, held by this process and
 * without its magic, which cs_region_publish writes once it is built. */
int  cs_region_map(cs_region *region, const char *path, int fresh, char *error, size_t error_size);
void cs_region_publish(cs_region *region);
void cs_region_unmap(cs_region *region);
void cs_region_store(const cs_region *region, cs_store *store);

#endif
