#ifndef CHARITY_SHOP_CRC32_H
#define CHARITY_SHOP_CRC32_H

#include <stddef.h>
#include <stdint.h>

/* CRC-32 of IEEE 802.3, polynomial 0xEDB88320 reflected, as zlib gives it. */
uint32_t cs_crc32(const void *data, size_t len);

#endif
