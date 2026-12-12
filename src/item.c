#include <string.h>

#include "charity_shop/item.h"

/* The moves of contracts/the-places.md, row for row. Its last row names four
 * places an item may leave for the rag merchant, and they are the last four
 * rows here. */
static const struct {
    uint8_t from;
    uint8_t to;
    uint8_t scan;
} cs_moves[] = {
    { CS_DONATED, CS_SORTED,  CS_SORTED       },
    { CS_SORTED,  CS_STEAMED, CS_STEAMED      },
    { CS_SORTED,  CS_PRICED,  CS_PRICED       },
    { CS_STEAMED, CS_PRICED,  CS_PRICED       },
    { CS_PRICED,  CS_FLOOR,   CS_FLOOR        },
    { CS_FLOOR,   CS_SOLD,    CS_SOLD         },
    { CS_FLOOR,   CS_FLOOR,   CS_SCAN_REDUCED },
    { CS_FLOOR,   CS_RAG,     CS_RAG          },
    { CS_DONATED, CS_RAG,     CS_RAG          },
    { CS_SORTED,  CS_RAG,     CS_RAG          },
    { CS_STEAMED, CS_RAG,     CS_RAG          },
    { CS_PRICED,  CS_RAG,     CS_RAG          }
};

static const char *const cs_scan_names[CS_SCANS] = {
    "none", "donated", "sorted", "steamed", "priced", "floor", "sold", "rag",
    "reduced"
};

const char *cs_code_name(int code) {
    switch (code) {
    case CS_OK:       return "ok";
    case CS_BAD_MOVE: return "bad_move";
    case CS_NO_ITEM:  return "no_item";
    case CS_BAD_TAG:  return "bad_tag";
    case CS_FULL:     return "full";
    default:          return "error";
    }
}

const char *cs_place_name(int place) {
    if (place < CS_NONE || place >= CS_PLACES) return "none";
    return cs_scan_names[place];
}

const char *cs_scan_name(int scan) {
    if (scan < CS_NONE || scan >= CS_SCANS) return "none";
    return cs_scan_names[scan];
}

int cs_scan_by_name(const char *name, size_t len) {
    int scan;
    for (scan = CS_DONATED; scan < CS_SCANS; scan++) {
        const char *known = cs_scan_names[scan];
        if (strlen(known) == len && memcmp(known, name, len) == 0) return scan;
    }
    return -1;
}

int cs_item_outcome(const cs_item *item, int scan, cs_outcome *outcome) {
    size_t row;
    for (row = 0; row < sizeof cs_moves / sizeof cs_moves[0]; row++) {
        if (cs_moves[row].from != item->place || cs_moves[row].scan != scan) continue;
        outcome->from    = item->place;
        outcome->to      = cs_moves[row].to;
        outcome->reduced = item->reduced;
        outcome->price   = item->price;
        if (scan == CS_SCAN_REDUCED) {
            if (item->reduced) return CS_BAD_MOVE;
            outcome->reduced = 1;
            outcome->price   = item->price / 2;
        }
        return CS_OK;
    }
    return CS_BAD_MOVE;
}

void cs_item_apply(cs_item *item, const cs_outcome *outcome, uint64_t now) {
    item->place    = outcome->to;
    item->reduced  = outcome->reduced;
    item->price    = outcome->price;
    item->moved_at = now;
}
