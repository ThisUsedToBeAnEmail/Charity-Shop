#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/file.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>

#include "charity_shop/region.h"

static const unsigned char cs_region_magic[8] = { 'C', 'S', 'R', 'E', 'G', 'I', 'O', 'N' };

static size_t cs_region_size(void) {
    return CS_REGION_ITEMS
         + (size_t)CS_ITEM_CAPACITY * sizeof(cs_item)
         + (size_t)CS_SEEN_SLOTS * sizeof(cs_seen_slot);
}

static int cs_region_fail(char *error, size_t error_size, const char *path, const char *what) {
    snprintf(error, error_size, "%s: %s: %s", path, what, strerror(errno));
    return CS_ERR_IO;
}

static int cs_region_flock(int fd, int how) {
    int result;
    do {
        result = flock(fd, how);
    } while (result != 0 && errno == EINTR);
    return result;
}

int cs_region_gate(const char *path, int *gate, char *error, size_t error_size) {
    *gate = open(path, O_RDWR | O_CREAT, 0600);
    if (*gate < 0) return cs_region_fail(error, error_size, path, "cannot open");
    if (cs_region_flock(*gate, LOCK_EX) != 0) {
        int failure = errno;
        close(*gate);
        errno = failure;
        return cs_region_fail(error, error_size, path, "cannot lock");
    }
    return CS_OK;
}

void cs_region_gate_leave(int gate) {
    close(gate);
}

int cs_region_first(int log_fd) {
    return cs_region_flock(log_fd, LOCK_EX | LOCK_NB) == 0;
}

int cs_region_share(int log_fd) {
    return cs_region_flock(log_fd, LOCK_SH) == 0 ? CS_OK : CS_ERR_IO;
}

int cs_region_map(cs_region *region, const char *path, int fresh, char *error, size_t error_size) {
    size_t size = cs_region_size();
    struct stat info;

    region->base   = NULL;
    region->header = NULL;
    region->size   = size;
    region->fd     = open(path, fresh ? O_RDWR | O_CREAT : O_RDWR, 0600);
    if (region->fd < 0) return cs_region_fail(error, error_size, path, "cannot open the region");

    /* Cutting the file to nothing and growing it again gives zeros. */
    if (fresh && (ftruncate(region->fd, 0) != 0 || ftruncate(region->fd, (off_t)size) != 0)) {
        cs_region_fail(error, error_size, path, "cannot size the region");
        goto failed;
    }
    if (fstat(region->fd, &info) != 0) {
        cs_region_fail(error, error_size, path, "cannot read the region");
        goto failed;
    }
    if ((size_t)info.st_size != size) {
        snprintf(error, error_size, "%s: is not a region of this version", path);
        goto failed;
    }

    region->base = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_SHARED, region->fd, 0);
    if (region->base == MAP_FAILED) {
        region->base = NULL;
        cs_region_fail(error, error_size, path, "cannot map the region");
        goto failed;
    }
    region->header = (cs_region_header *)region->base;

    if (fresh) {
        region->header->version       = CS_REGION_VERSION;
        region->header->rebuilding    = 1;
        region->header->size          = size;
        region->header->lock          = (uint64_t)(uint32_t)getpid();
        region->header->item_capacity = CS_ITEM_CAPACITY;
        region->header->seen_slots    = CS_SEEN_SLOTS;
    }
    else if (memcmp(region->header->magic, cs_region_magic, sizeof cs_region_magic) != 0
             || region->header->version != CS_REGION_VERSION
             || region->header->size != size) {
        snprintf(error, error_size, "%s: is not a region of this version", path);
        goto failed;
    }
    return CS_OK;

failed:
    cs_region_unmap(region);
    return CS_ERR_IO;
}

void cs_region_publish(cs_region *region) {
    memcpy(region->header->magic, cs_region_magic, sizeof cs_region_magic);
}

void cs_region_unmap(cs_region *region) {
    if (region->base) munmap(region->base, region->size);
    if (region->fd >= 0) close(region->fd);
    region->base   = NULL;
    region->header = NULL;
    region->fd     = -1;
}

void cs_region_store(const cs_region *region, cs_store *store) {
    unsigned char *base = (unsigned char *)region->base;

    store->items      = (cs_item *)(base + CS_REGION_ITEMS);
    store->item_count = &region->header->item_count;
    store->counts     = region->header->counts;
    store->capacity   = CS_ITEM_CAPACITY;

    store->seen.slots      = (cs_seen_slot *)(base + CS_REGION_ITEMS
                                              + (size_t)CS_ITEM_CAPACITY * sizeof(cs_item));
    store->seen.count      = &region->header->seen_count;
    store->seen.slot_count = CS_SEEN_SLOTS;
    store->seen.limit      = CS_SEEN_LIMIT;
}
