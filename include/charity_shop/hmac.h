#ifndef CHARITY_SHOP_HMAC_H
#define CHARITY_SHOP_HMAC_H

#include <stddef.h>

#include "charity_shop/sha256.h"

void cs_hmac_sha256(const unsigned char *key, size_t key_len,
                    const void *message, size_t message_len,
                    unsigned char mac[CS_SHA256_SIZE]);

#endif
