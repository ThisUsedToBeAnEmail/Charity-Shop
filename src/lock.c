#include <errno.h>
#include <sched.h>
#include <signal.h>
#include <sys/types.h>
#include <time.h>
#include <unistd.h>

#include "charity_shop/lock.h"

#define CS_LOCK_SPINS  100
#define CS_LOCK_YIELDS 1000

/* Set while this process holds a lock, so that a lock word naming this pid
 * with the flag clear is known to be left by an earlier process of the same
 * pid. */
static volatile uint32_t cs_lock_held_here;

static uint64_t cs_lock_read(uint64_t *word) {
    return __sync_val_compare_and_swap(word, 0, 0);
}

static int cs_lock_swap(uint64_t *word, uint64_t from, uint64_t to) {
    return __sync_bool_compare_and_swap(word, from, to);
}

/* EPERM is a live process of another user. */
static int cs_lock_owner_gone(uint32_t owner, uint32_t me) {
    if (owner == me) return !cs_lock_held_here;
    return kill((pid_t)owner, 0) == -1 && errno == ESRCH;
}

void cs_lock_take(uint64_t *word, int *took_over) {
    uint32_t me = (uint32_t)getpid();
    unsigned waits = 0;

    for (;;) {
        uint64_t now        = cs_lock_read(word);
        uint32_t owner      = (uint32_t)now;
        uint64_t generation = now >> 32;

        if (owner == 0) {
            if (cs_lock_swap(word, now, (generation << 32) | me)) {
                *took_over = 0;
                break;
            }
            continue;
        }

        waits++;
        if (waits < CS_LOCK_SPINS) continue;
        if (waits == CS_LOCK_SPINS || (waits & 63) == 0 || waits > CS_LOCK_SPINS + CS_LOCK_YIELDS) {
            if (cs_lock_owner_gone(owner, me)) {
                uint64_t next = ((generation + 1) & 0xFFFFFFFFu) << 32;
                if (cs_lock_swap(word, now, next | me)) {
                    *took_over = 1;
                    break;
                }
                continue;
            }
        }
        if (waits <= CS_LOCK_SPINS + CS_LOCK_YIELDS) {
            sched_yield();
        }
        else {
            struct timespec nap;
            nap.tv_sec  = 0;
            nap.tv_nsec = 200000;
            nanosleep(&nap, NULL);
        }
    }
    __sync_lock_test_and_set(&cs_lock_held_here, 1);
}

void cs_lock_release(uint64_t *word) {
    uint64_t now = cs_lock_read(word);
    __sync_lock_release(&cs_lock_held_here);
    if ((uint32_t)now == (uint32_t)getpid())
        cs_lock_swap(word, now, now & ~(uint64_t)0xFFFFFFFFu);
}

uint32_t cs_lock_generation(uint64_t *word) {
    return (uint32_t)(cs_lock_read(word) >> 32);
}
