#ifndef CHARITY_SHOP_LOG_H
#define CHARITY_SHOP_LOG_H

#include <stddef.h>
#include <stdint.h>

#define CS_LOG_HEADER_SIZE 8
#define CS_LOG_FRAME_SIZE  8

/* The record types. The numbers are written in the log and never changed. */
enum {
    CS_REC_DONATE    = 1,
    CS_REC_MOVE      = 2,
    CS_REC_SCAN_SEEN = 3,
    CS_REC_GROUP     = 4
};

/* Records gathered for one append. */
typedef struct {
    unsigned char *data;
    size_t         len;
    size_t         size;
    int            failed;
} cs_log_buffer;

/* One record as replay reads it. The names point into the log's bytes. */
typedef struct {
    uint64_t    offset;
    uint8_t     type;
    uint64_t    id;
    uint64_t    time;
    uint16_t    bags;
    uint32_t    price;
    uint8_t     from;
    uint8_t     to;
    uint8_t     reduced;
    const char *category;
    size_t      category_len;
    const char *grade;
    size_t      grade_len;
    const char *scan_id;
    size_t      scan_id_len;
} cs_log_record;

/* CS_OK, or a failure that stops the replay. */
typedef int (*cs_log_apply)(void *context, const cs_log_record *record);

void cs_log_buffer_init(cs_log_buffer *buffer);
void cs_log_buffer_free(cs_log_buffer *buffer);
void cs_log_put_group(cs_log_buffer *buffer, uint32_t count);
void cs_log_put_donate(cs_log_buffer *buffer, uint64_t id, uint64_t time, uint16_t bags,
                       const char *category, size_t category_len,
                       const char *grade, size_t grade_len, uint32_t price);
void cs_log_put_move(cs_log_buffer *buffer, uint64_t id, uint64_t time,
                     uint8_t from, uint8_t to, uint8_t reduced, uint32_t price);
void cs_log_put_scan_seen(cs_log_buffer *buffer, uint64_t time,
                          const char *scan_id, size_t scan_id_len);

/* Opens the log for appending, making it when it is not there. */
int cs_log_open(const char *path, int *fd, char *error, size_t error_size);

/* Writes the header of an empty log and checks the header of any other. */
int cs_log_header(int fd, const char *path, int may_write, char *error, size_t error_size);

/* Appends the buffer as one write and syncs it. When either fails the log is
 * cut back to where it was. */
int cs_log_append(int fd, const cs_log_buffer *buffer, char *error, size_t error_size);

/* Reads every whole record, hands each to apply, and cuts the log at the end
 * of the last good one. */
int cs_log_replay(int fd, const char *path, cs_log_apply apply, void *context,
                  char *error, size_t error_size);

int cs_log_sync(int fd);

#endif
