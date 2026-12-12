#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>

#include "charity_shop/crc32.h"
#include "charity_shop/item.h"
#include "charity_shop/log.h"

static const unsigned char cs_log_magic[CS_LOG_HEADER_SIZE] = { 'C', 'S', 'L', 'O', 'G', 0, 0, 1 };

void cs_log_buffer_init(cs_log_buffer *buffer) {
    buffer->data   = NULL;
    buffer->len    = 0;
    buffer->size   = 0;
    buffer->failed = 0;
}

void cs_log_buffer_free(cs_log_buffer *buffer) {
    free(buffer->data);
    cs_log_buffer_init(buffer);
}

static unsigned char *cs_log_grow(cs_log_buffer *buffer, size_t more) {
    if (buffer->failed) return NULL;
    if (buffer->len + more > buffer->size) {
        size_t size = buffer->size ? buffer->size * 2 : 256;
        unsigned char *data;
        while (size < buffer->len + more) size *= 2;
        data = (unsigned char *)realloc(buffer->data, size);
        if (!data) {
            buffer->failed = 1;
            return NULL;
        }
        buffer->data = data;
        buffer->size = size;
    }
    buffer->len += more;
    return buffer->data + buffer->len - more;
}

static void cs_put16(unsigned char *at, uint16_t value) {
    at[0] = (unsigned char)value;
    at[1] = (unsigned char)(value >> 8);
}

static void cs_put32(unsigned char *at, uint32_t value) {
    int byte;
    for (byte = 0; byte < 4; byte++) at[byte] = (unsigned char)(value >> (8 * byte));
}

static void cs_put64(unsigned char *at, uint64_t value) {
    int byte;
    for (byte = 0; byte < 8; byte++) at[byte] = (unsigned char)(value >> (8 * byte));
}

static uint16_t cs_get16(const unsigned char *at) {
    return (uint16_t)(at[0] | (at[1] << 8));
}

static uint32_t cs_get32(const unsigned char *at) {
    uint32_t value = 0;
    int byte;
    for (byte = 0; byte < 4; byte++) value |= (uint32_t)at[byte] << (8 * byte);
    return value;
}

static uint64_t cs_get64(const unsigned char *at) {
    uint64_t value = 0;
    int byte;
    for (byte = 0; byte < 8; byte++) value |= (uint64_t)at[byte] << (8 * byte);
    return value;
}

/* Room for one record of the given type and payload size. The caller fills
 * the payload and then seals the record. */
static unsigned char *cs_log_begin(cs_log_buffer *buffer, uint8_t type, size_t payload) {
    unsigned char *frame = cs_log_grow(buffer, CS_LOG_FRAME_SIZE + 1 + payload);
    if (!frame) return NULL;
    cs_put32(frame, (uint32_t)(1 + payload));
    frame[CS_LOG_FRAME_SIZE] = type;
    return frame + CS_LOG_FRAME_SIZE + 1;
}

static void cs_log_seal(unsigned char *payload, size_t payload_len) {
    unsigned char *frame = payload - 1 - CS_LOG_FRAME_SIZE;
    cs_put32(frame + 4, cs_crc32(frame + CS_LOG_FRAME_SIZE, 1 + payload_len));
}

void cs_log_put_group(cs_log_buffer *buffer, uint32_t count) {
    unsigned char *payload = cs_log_begin(buffer, CS_REC_GROUP, 4);
    if (!payload) return;
    cs_put32(payload, count);
    cs_log_seal(payload, 4);
}

void cs_log_put_donate(cs_log_buffer *buffer, uint64_t id, uint64_t time, uint16_t bags,
                       const char *category, size_t category_len,
                       const char *grade, size_t grade_len, uint32_t price) {
    size_t size = 8 + 8 + 2 + 1 + category_len + 1 + grade_len + 4;
    unsigned char *payload = cs_log_begin(buffer, CS_REC_DONATE, size);
    unsigned char *at = payload;
    if (!payload) return;
    cs_put64(at, id);   at += 8;
    cs_put64(at, time); at += 8;
    cs_put16(at, bags); at += 2;
    *at++ = (unsigned char)category_len;
    memcpy(at, category, category_len); at += category_len;
    *at++ = (unsigned char)grade_len;
    memcpy(at, grade, grade_len); at += grade_len;
    cs_put32(at, price);
    cs_log_seal(payload, size);
}

void cs_log_put_move(cs_log_buffer *buffer, uint64_t id, uint64_t time,
                     uint8_t from, uint8_t to, uint8_t reduced, uint32_t price) {
    size_t size = 8 + 8 + 1 + 1 + 1 + 4;
    unsigned char *payload = cs_log_begin(buffer, CS_REC_MOVE, size);
    if (!payload) return;
    cs_put64(payload, id);
    cs_put64(payload + 8, time);
    payload[16] = from;
    payload[17] = to;
    payload[18] = reduced;
    cs_put32(payload + 19, price);
    cs_log_seal(payload, size);
}

void cs_log_put_scan_seen(cs_log_buffer *buffer, uint64_t time,
                          const char *scan_id, size_t scan_id_len) {
    size_t size = 8 + 1 + scan_id_len;
    unsigned char *payload = cs_log_begin(buffer, CS_REC_SCAN_SEEN, size);
    if (!payload) return;
    cs_put64(payload, time);
    payload[8] = (unsigned char)scan_id_len;
    memcpy(payload + 9, scan_id, scan_id_len);
    cs_log_seal(payload, size);
}

static int cs_log_fail(char *error, size_t error_size, const char *path, const char *what) {
    snprintf(error, error_size, "%s: %s: %s", path, what, strerror(errno));
    return CS_ERR_IO;
}

/* On macOS fsync leaves the bytes in the drive's cache. F_FULLFSYNC sends
 * them on, and a file system that has no such call falls back to fsync. */
int cs_log_sync(int fd) {
#ifdef F_FULLFSYNC
    if (fcntl(fd, F_FULLFSYNC) == 0) return 0;
#endif
    return fsync(fd);
}

static int cs_log_write_all(int fd, const unsigned char *data, size_t len) {
    while (len) {
        ssize_t wrote = write(fd, data, len);
        if (wrote < 0) {
            if (errno == EINTR) continue;
            return -1;
        }
        data += wrote;
        len  -= (size_t)wrote;
    }
    return 0;
}

static int cs_log_read_all(int fd, unsigned char *data, size_t len, off_t offset) {
    while (len) {
        ssize_t got = pread(fd, data, len, offset);
        if (got < 0) {
            if (errno == EINTR) continue;
            return -1;
        }
        if (got == 0) {
            errno = EIO;
            return -1;
        }
        data   += got;
        offset += got;
        len    -= (size_t)got;
    }
    return 0;
}

int cs_log_open(const char *path, int *fd, char *error, size_t error_size) {
    *fd = open(path, O_RDWR | O_APPEND | O_CREAT, 0600);
    if (*fd < 0) return cs_log_fail(error, error_size, path, "cannot open the log");
    return CS_OK;
}

int cs_log_header(int fd, const char *path, int may_write, char *error, size_t error_size) {
    unsigned char found[CS_LOG_HEADER_SIZE];
    struct stat info;

    if (fstat(fd, &info) != 0) return cs_log_fail(error, error_size, path, "cannot read the log");

    /* A header that was cut short while the log was being made is a log
     * with nothing in it. */
    if (info.st_size < CS_LOG_HEADER_SIZE && may_write) {
        if (info.st_size > 0) {
            if (cs_log_read_all(fd, found, (size_t)info.st_size, 0) != 0)
                return cs_log_fail(error, error_size, path, "cannot read the log");
            if (memcmp(found, cs_log_magic, (size_t)info.st_size) != 0) goto not_a_log;
            if (ftruncate(fd, 0) != 0)
                return cs_log_fail(error, error_size, path, "cannot cut the log");
        }
        if (cs_log_write_all(fd, cs_log_magic, sizeof cs_log_magic) != 0 || cs_log_sync(fd) != 0)
            return cs_log_fail(error, error_size, path, "cannot write the log");
        return CS_OK;
    }

    if (info.st_size < CS_LOG_HEADER_SIZE) goto not_a_log;
    if (cs_log_read_all(fd, found, sizeof found, 0) != 0)
        return cs_log_fail(error, error_size, path, "cannot read the log");
    if (memcmp(found, cs_log_magic, sizeof found) != 0) goto not_a_log;
    return CS_OK;

not_a_log:
    snprintf(error, error_size, "%s: is not a shop log of format 1", path);
    return CS_ERR_LOG;
}

int cs_log_append(int fd, const cs_log_buffer *buffer, char *error, size_t error_size) {
    off_t end;

    if (buffer->failed) {
        snprintf(error, error_size, "out of memory");
        return CS_ERR_IO;
    }
    end = lseek(fd, 0, SEEK_END);
    if (end < 0) {
        snprintf(error, error_size, "cannot find the end of the log: %s", strerror(errno));
        return CS_ERR_IO;
    }
    if (cs_log_write_all(fd, buffer->data, buffer->len) != 0 || cs_log_sync(fd) != 0) {
        int failure = errno;
        if (ftruncate(fd, end) != 0) { /* the next replay cuts it */ }
        snprintf(error, error_size, "cannot write the log: %s", strerror(failure));
        return CS_ERR_IO;
    }
    return CS_OK;
}

/* The length of the whole record at the offset, or 0 when it is cut short
 * or its CRC is wrong. */
static size_t cs_log_whole(const unsigned char *data, size_t size, size_t offset) {
    uint32_t length;

    if (size - offset < CS_LOG_FRAME_SIZE) return 0;
    length = cs_get32(data + offset);
    if (length < 1 || length > size - offset - CS_LOG_FRAME_SIZE) return 0;
    if (cs_crc32(data + offset + CS_LOG_FRAME_SIZE, length) != cs_get32(data + offset + 4)) return 0;
    return CS_LOG_FRAME_SIZE + length;
}

/* Reads the payload of a whole record. 0 when the payload is not what its
 * type holds. */
static int cs_log_decode(const unsigned char *data, size_t offset, size_t whole, cs_log_record *record) {
    const unsigned char *payload = data + offset + CS_LOG_FRAME_SIZE + 1;
    size_t len = whole - CS_LOG_FRAME_SIZE - 1;

    memset(record, 0, sizeof *record);
    record->offset = offset;
    record->type   = data[offset + CS_LOG_FRAME_SIZE];

    switch (record->type) {
    case CS_REC_DONATE: {
        size_t at = 18;
        if (len < 18 + 1 + 1 + 4) return 0;
        record->id   = cs_get64(payload);
        record->time = cs_get64(payload + 8);
        record->bags = cs_get16(payload + 16);
        record->category_len = payload[at++];
        if (len < at + record->category_len + 1 + 4) return 0;
        record->category = (const char *)payload + at;
        at += record->category_len;
        record->grade_len = payload[at++];
        if (len != at + record->grade_len + 4) return 0;
        record->grade = (const char *)payload + at;
        at += record->grade_len;
        record->price = cs_get32(payload + at);
        return 1;
    }
    case CS_REC_MOVE:
        if (len != 23) return 0;
        record->id      = cs_get64(payload);
        record->time    = cs_get64(payload + 8);
        record->from    = payload[16];
        record->to      = payload[17];
        record->reduced = payload[18];
        record->price   = cs_get32(payload + 19);
        return 1;
    case CS_REC_SCAN_SEEN:
        if (len < 9 || len != (size_t)9 + payload[8]) return 0;
        record->time        = cs_get64(payload);
        record->scan_id_len = payload[8];
        record->scan_id     = (const char *)payload + 9;
        return 1;
    default:
        return 0;
    }
}

static int cs_log_no_replay(char *error, size_t error_size, const char *path, size_t offset) {
    snprintf(error, error_size, "%s: the record at offset %lu does not replay",
             path, (unsigned long)offset);
    return CS_ERR_LOG;
}

int cs_log_replay(int fd, const char *path, cs_log_apply apply, void *context,
                  char *error, size_t error_size) {
    struct stat info;
    unsigned char *data;
    size_t size, offset, good;
    int result = CS_OK;

    if (fstat(fd, &info) != 0) return cs_log_fail(error, error_size, path, "cannot read the log");
    size = (size_t)info.st_size;
    data = (unsigned char *)malloc(size ? size : 1);
    if (!data) {
        snprintf(error, error_size, "out of memory");
        return CS_ERR_IO;
    }
    if (cs_log_read_all(fd, data, size, 0) != 0) {
        free(data);
        return cs_log_fail(error, error_size, path, "cannot read the log");
    }

    offset = good = CS_LOG_HEADER_SIZE;
    while (offset < size) {
        cs_log_record record;
        size_t whole = cs_log_whole(data, size, offset);
        size_t members = 1, member, at;

        if (!whole) break;

        /* A group is applied when every record in it is whole. */
        at = offset;
        if (data[offset + CS_LOG_FRAME_SIZE] == CS_REC_GROUP) {
            size_t end = offset + whole;
            if (whole != CS_LOG_FRAME_SIZE + 5) {
                result = cs_log_no_replay(error, error_size, path, offset);
                break;
            }
            members = cs_get32(data + offset + CS_LOG_FRAME_SIZE + 1);
            for (member = 0; member < members; member++) {
                size_t next = cs_log_whole(data, size, end);
                if (!next) break;
                end += next;
            }
            if (member < members) break;
            at = offset + whole;
        }

        for (member = 0; member < members; member++) {
            size_t length = cs_log_whole(data, size, at);
            if (!cs_log_decode(data, at, length, &record)) {
                result = cs_log_no_replay(error, error_size, path, at);
                break;
            }
            result = apply(context, &record);
            if (result != CS_OK) {
                cs_log_no_replay(error, error_size, path, at);
                break;
            }
            at += length;
        }
        if (result != CS_OK) break;
        offset = good = at;
    }
    free(data);

    if (result == CS_OK && good < size) {
        if (ftruncate(fd, (off_t)good) != 0 || cs_log_sync(fd) != 0)
            return cs_log_fail(error, error_size, path, "cannot cut the log");
    }
    return result;
}
