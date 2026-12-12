#ifndef CHARITY_SHOP_TAG_H
#define CHARITY_SHOP_TAG_H

#include <stddef.h>
#include <stdint.h>

/* CS1-<item id>-<mac>: 3 + 1 + 20 + 1 + 32 characters at most. */
#define CS_TAG_MAX     57
#define CS_TAG_MAC_HEX 32

/* Writes the tag of an item and returns its length. No NUL is written. */
size_t cs_tag_make(const unsigned char *key, size_t key_len, uint64_t id,
                   char tag[CS_TAG_MAX]);

/* CS_OK and the item id, or CS_BAD_TAG. */
int cs_tag_read(const unsigned char *key, size_t key_len,
                const char *tag, size_t tag_len, uint64_t *id);

#endif
