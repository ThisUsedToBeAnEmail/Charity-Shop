#ifndef CHARITY_SHOP_ITEM_H
#define CHARITY_SHOP_ITEM_H

#include <stddef.h>
#include <stdint.h>

/* The places. The numbers are written in the log and are never changed. */
enum {
    CS_NONE    = 0,
    CS_DONATED = 1,
    CS_SORTED  = 2,
    CS_STEAMED = 3,
    CS_PRICED  = 4,
    CS_FLOOR   = 5,
    CS_SOLD    = 6,
    CS_RAG     = 7,
    CS_PLACES  = 8
};

/* A scan names a place, or "reduced", which keeps an item on the floor. */
enum {
    CS_SCAN_REDUCED = 8,
    CS_SCANS        = 9
};

/* What an operation answers. Refusals count up from one, failures down. */
enum {
    CS_OK       = 0,
    CS_BAD_MOVE = 1,
    CS_NO_ITEM  = 2,
    CS_BAD_TAG  = 3,
    CS_FULL     = 4,
    CS_ERR_IO   = -1,
    CS_ERR_LOG  = -2,
    CS_ERR_ARG  = -3
};

#define CS_NAME_MAX 31

typedef struct {
    uint64_t id;
    uint64_t donated_at;
    uint64_t moved_at;
    uint32_t price;
    uint16_t bags;
    uint8_t  place;
    uint8_t  reduced;
    uint8_t  category_len;
    uint8_t  grade_len;
    char     category[CS_NAME_MAX];
    char     grade[CS_NAME_MAX];
} cs_item;

/* Where a move leaves an item. It is what a MOVE record holds. */
typedef struct {
    uint8_t  from;
    uint8_t  to;
    uint8_t  reduced;
    uint32_t price;
} cs_outcome;

const char *cs_code_name(int code);
const char *cs_place_name(int place);
const char *cs_scan_name(int scan);
int         cs_scan_by_name(const char *name, size_t len);

/* The move table. CS_OK and the outcome, or CS_BAD_MOVE. */
int  cs_item_outcome(const cs_item *item, int scan, cs_outcome *outcome);
void cs_item_apply(cs_item *item, const cs_outcome *outcome, uint64_t now);

#endif
