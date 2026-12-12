#ifndef CHARITY_SHOP_LOCK_H
#define CHARITY_SHOP_LOCK_H

#include <stdint.h>

/* The lock is one word: the owner's pid in the low half, a generation in the
 * high half. A free lock has pid 0. */

/* Takes the lock. *took_over is 1 when it was taken from an owner that has
 * died, and the generation has then gone up by one. */
void     cs_lock_take(uint64_t *word, int *took_over);
void     cs_lock_release(uint64_t *word);
uint32_t cs_lock_generation(uint64_t *word);

#endif
