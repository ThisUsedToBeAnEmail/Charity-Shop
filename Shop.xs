#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

#include <time.h>

#include "charity_shop/crc32.h"
#include "charity_shop/hmac.h"
#include "charity_shop/sha256.h"
#include "charity_shop/shop.h"
#include "charity_shop/tag.h"

typedef struct {
    cs_shop *shop;
    SV      *clock;
    int      code;
} cs_handle;

static cs_handle *cs_handle_of(pTHX_ SV *self) {
    cs_handle *handle;

    if (!sv_isobject(self) || !sv_derived_from(self, "Charity::Shop"))
        croak("Charity::Shop: not a shop");
    handle = INT2PTR(cs_handle *, SvIV(SvRV(self)));
    if (!handle->shop) croak("Charity::Shop: the shop is closed");
    return handle;
}

static void cs_handle_close(pTHX_ cs_handle *handle) {
    if (handle->shop) cs_close(handle->shop);
    handle->shop = NULL;
    SvREFCNT_dec(handle->clock);
    handle->clock = NULL;
}

/* A whole number that is not below zero, or 0 with *ok cleared. */
static uint64_t cs_whole(pTHX_ SV *value, int *ok) {
    NV number;

    *ok = 0;
    if (!SvOK(value) || SvROK(value)) return 0;
    if (SvIOK(value)) {
        if (!SvIsUV(value) && SvIV(value) < 0) return 0;
        *ok = 1;
        return SvIsUV(value) ? (uint64_t)SvUV(value) : (uint64_t)SvIV(value);
    }
    if (SvPOK(value) && !SvNOK(value)) {
        STRLEN len;
        const char *text = SvPV(value, len);
        UV whole;
        if (grok_number(text, len, &whole) == IS_NUMBER_IN_UV) {
            *ok = 1;
            return (uint64_t)whole;
        }
    }
    if (!looks_like_number(value)) return 0;
    number = SvNV(value);
    if (!(number >= 0) || number != Perl_floor(number) || number >= 65536.0 * 65536.0 * 65536.0 * 65536.0) return 0;
    *ok = 1;
    return (uint64_t)number;
}

static SV *cs_u64_sv(pTHX_ uint64_t value) {
#if UVSIZE < 8
    if (value > (uint64_t)UV_MAX) return newSVnv((NV)value);
#endif
    return newSVuv((UV)value);
}

/* The clock is asked once for each operation, before any argument is read,
 * since it runs Perl code. */
static uint64_t cs_handle_now(pTHX_ cs_handle *handle) {
    dSP;
    uint64_t now;
    int ok;

    if (!handle->clock) return (uint64_t)time(NULL);

    ENTER;
    SAVETMPS;
    PUSHMARK(SP);
    PUTBACK;
    call_sv(handle->clock, G_SCALAR);
    SPAGAIN;
    now = cs_whole(aTHX_ POPs, &ok);
    PUTBACK;
    FREETMPS;
    LEAVE;
    if (!ok) croak("Charity::Shop: the clock must return a whole number of seconds");
    return now;
}

static SV *cs_name_sv(pTHX_ const char *name, size_t len) {
    SV *value = newSVpvn(name, len);
    size_t at;

    for (at = 0; at < len; at++) {
        if ((unsigned char)name[at] < 0x80) continue;
        if (is_utf8_string((const U8 *)name, len)) SvUTF8_on(value);
        break;
    }
    return value;
}

static HV *cs_item_hv(pTHX_ const cs_item *item) {
    HV *hash = newHV();

    (void)hv_stores(hash, "id", cs_u64_sv(aTHX_ item->id));
    (void)hv_stores(hash, "category", cs_name_sv(aTHX_ item->category, item->category_len));
    (void)hv_stores(hash, "grade", cs_name_sv(aTHX_ item->grade, item->grade_len));
    (void)hv_stores(hash, "price", newSVuv(item->price));
    (void)hv_stores(hash, "bags", newSVuv(item->bags));
    (void)hv_stores(hash, "place", newSVpv(cs_place_name(item->place), 0));
    (void)hv_stores(hash, "reduced", newSViv(item->reduced));
    (void)hv_stores(hash, "donated", cs_u64_sv(aTHX_ item->donated_at));
    (void)hv_stores(hash, "moved", cs_u64_sv(aTHX_ item->moved_at));
    return hash;
}

static SV *cs_result_sv(pTHX_ int code, const cs_scan_result *result) {
    HV *hash = newHV();

    (void)hv_stores(hash, "ok", newSViv(code == CS_OK));
    (void)hv_stores(hash, "code", newSVpv(cs_code_name(code), 0));
    (void)hv_stores(hash, "duplicate", newSViv(result->duplicate));
    if (result->id) (void)hv_stores(hash, "id", cs_u64_sv(aTHX_ result->id));
    if (result->place != CS_NONE)
        (void)hv_stores(hash, "place", newSVpv(cs_place_name(result->place), 0));
    return newRV_noinc((SV *)hash);
}

static int cs_scan_of(pTHX_ SV *to, const char *method) {
    STRLEN len;
    const char *name = SvPV(to, len);
    int scan = cs_scan_by_name(name, len);

    if (scan < 0) croak("Charity::Shop->%s: '%" SVf "' is not a place", method, SVfARG(to));
    return scan;
}

/* The bytes of one name of a donated item, 1 to CS_NAME_MAX of them. */
static const char *cs_donated_name(pTHX_ HV *item, const char *name, I32 name_len, size_t *len) {
    SV **found = hv_fetch(item, name, name_len, 0);
    const char *bytes;
    STRLEN got;

    if (!found || !SvOK(*found)) croak("Charity::Shop->donate: an item needs a %s", name);
    bytes = SvPVutf8(*found, got);
    if (got < 1 || got > CS_NAME_MAX)
        croak("Charity::Shop->donate: a %s is 1 to %d bytes", name, CS_NAME_MAX);
    *len = got;
    return bytes;
}

static char cs_hex_digit(unsigned v) {
    return (char)(v < 10 ? '0' + v : 'a' + v - 10);
}

static SV *cs_hex_sv(pTHX_ const unsigned char *bytes, size_t len) {
    SV *value = newSV(len * 2 + 1);
    char *out = SvPVX(value);
    size_t at;

    for (at = 0; at < len; at++) {
        out[at * 2]     = cs_hex_digit(bytes[at] >> 4);
        out[at * 2 + 1] = cs_hex_digit(bytes[at] & 15);
    }
    out[len * 2] = '\0';
    SvCUR_set(value, len * 2);
    SvPOK_on(value);
    return value;
}

MODULE = Charity::Shop    PACKAGE = Charity::Shop

PROTOTYPES: DISABLE

void
open(class, ...)
    const char *class
  PREINIT:
    SV *dir_sv = NULL, *key_sv = NULL, *clock_sv = NULL;
    const unsigned char *key;
    STRLEN key_len;
    cs_handle *handle;
    cs_shop *shop;
    char error[CS_ERROR_SIZE];
    int at;
  PPCODE:
    if ((items - 1) % 2) croak("Charity::Shop->open takes names and values");
    for (at = 1; at < items; at += 2) {
        const char *name = SvPV_nolen(ST(at));
        if      (strEQ(name, "dir"))   dir_sv   = ST(at + 1);
        else if (strEQ(name, "key"))   key_sv   = ST(at + 1);
        else if (strEQ(name, "clock")) clock_sv = ST(at + 1);
        else croak("Charity::Shop->open: '%s' is not an option", name);
    }
    if (!dir_sv || !SvOK(dir_sv)) croak("Charity::Shop->open: a dir is needed");
    if (!key_sv || !SvOK(key_sv)) croak("Charity::Shop->open: a key is needed");
    key = (const unsigned char *)SvPVbyte(key_sv, key_len);
    if (key_len < CS_KEY_MIN)
        croak("Charity::Shop->open: the key must be at least %d bytes", CS_KEY_MIN);
    if (clock_sv && !SvOK(clock_sv)) clock_sv = NULL;
    if (clock_sv && !(SvROK(clock_sv) && SvTYPE(SvRV(clock_sv)) == SVt_PVCV))
        croak("Charity::Shop->open: the clock must be a code reference");

    if (cs_open(&shop, SvPV_nolen(dir_sv), key, key_len, error, sizeof error) != CS_OK)
        croak("Charity::Shop->open: %s", error);
    Newxz(handle, 1, cs_handle);
    handle->shop  = shop;
    handle->clock = clock_sv ? newSVsv(clock_sv) : NULL;
    ST(0) = sv_setref_pv(sv_newmortal(), class, (void *)handle);
    XSRETURN(1);

void
close(self)
    SV *self
  PPCODE:
    cs_handle_close(aTHX_ cs_handle_of(aTHX_ self));
    XSRETURN_EMPTY;

void
DESTROY(self)
    SV *self
  PREINIT:
    cs_handle *handle;
  PPCODE:
    handle = INT2PTR(cs_handle *, SvIV(SvRV(self)));
    cs_handle_close(aTHX_ handle);
    Safefree(handle);
    XSRETURN_EMPTY;

int
CLONE_SKIP(...)
  CODE:
    PERL_UNUSED_VAR(items);
    RETVAL = 1;
  OUTPUT:
    RETVAL

void
donate(self, ...)
    SV *self
  PREINIT:
    cs_handle *handle;
    cs_donation *donations;
    SV *bags_sv = NULL, *items_sv = NULL;
    AV *list;
    uint64_t now, bags = 1, first = 0;
    size_t count, at;
    char tag[CS_TAG_MAX];
    int ok, result;
  PPCODE:
    handle = cs_handle_of(aTHX_ self);
    now    = cs_handle_now(aTHX_ handle);

    if ((items - 1) % 2) croak("Charity::Shop->donate takes names and values");
    for (at = 1; at < (size_t)items; at += 2) {
        const char *name = SvPV_nolen(ST(at));
        if      (strEQ(name, "bags"))  bags_sv  = ST(at + 1);
        else if (strEQ(name, "items")) items_sv = ST(at + 1);
        else croak("Charity::Shop->donate: '%s' is not an option", name);
    }
    if (bags_sv) {
        bags = cs_whole(aTHX_ bags_sv, &ok);
        if (!ok || bags > 65535) croak("Charity::Shop->donate: bags is a whole number, 0 to 65535");
    }
    if (!items_sv || !SvROK(items_sv) || SvTYPE(SvRV(items_sv)) != SVt_PVAV)
        croak("Charity::Shop->donate: items is a reference to an array");
    list  = (AV *)SvRV(items_sv);
    count = (size_t)(av_len(list) + 1);
    if (count < 1) croak("Charity::Shop->donate: a donation holds at least one item");

    Newx(donations, count, cs_donation);
    SAVEFREEPV(donations);
    for (at = 0; at < count; at++) {
        SV **entry = av_fetch(list, (I32)at, 0);
        SV **price;
        uint64_t pence;
        HV *item;

        if (!entry || !SvROK(*entry) || SvTYPE(SvRV(*entry)) != SVt_PVHV)
            croak("Charity::Shop->donate: each item is a reference to a hash");
        item = (HV *)SvRV(*entry);
        donations[at].category = cs_donated_name(aTHX_ item, "category", 8, &donations[at].category_len);
        donations[at].grade    = cs_donated_name(aTHX_ item, "grade", 5, &donations[at].grade_len);
        price = hv_fetchs(item, "price", 0);
        pence = price ? cs_whole(aTHX_ *price, &ok) : (ok = 0);
        if (!ok || pence > 0xffffffffu)
            croak("Charity::Shop->donate: a price is whole pence, 0 to 4,294,967,295");
        donations[at].price = (uint32_t)pence;
    }

    result = cs_donate(handle->shop, now, (uint16_t)bags, donations, count, &first);
    if (result < 0) croak("Charity::Shop->donate: %s", cs_error(handle->shop));
    handle->code = result;
    if (result != CS_OK) XSRETURN_EMPTY;

    SP = PL_stack_base + ax - 1;
    EXTEND(SP, (SSize_t)count);
    for (at = 0; at < count; at++) {
        cs_item item;
        HV *hash;
        size_t tag_len;

        Zero(&item, 1, cs_item);
        item.id           = first + at;
        item.donated_at   = now;
        item.moved_at     = now;
        item.price        = donations[at].price;
        item.bags         = (uint16_t)bags;
        item.place        = CS_DONATED;
        item.category_len = (uint8_t)donations[at].category_len;
        item.grade_len    = (uint8_t)donations[at].grade_len;
        Copy(donations[at].category, item.category, donations[at].category_len, char);
        Copy(donations[at].grade, item.grade, donations[at].grade_len, char);

        hash    = cs_item_hv(aTHX_ &item);
        tag_len = cs_tag_of(handle->shop, item.id, tag);
        (void)hv_stores(hash, "tag", newSVpvn(tag, tag_len));
        PUSHs(sv_2mortal(newRV_noinc((SV *)hash)));
    }

void
scan(self, tag, to, scan_id)
    SV *self
    SV *tag
    SV *to
    SV *scan_id
  PREINIT:
    cs_handle *handle;
    cs_scan_result scanned;
    const char *tag_bytes = "", *scan_bytes;
    STRLEN tag_len = 0, scan_len;
    uint64_t now;
    int scan, result;
  PPCODE:
    handle = cs_handle_of(aTHX_ self);
    now    = cs_handle_now(aTHX_ handle);
    scan   = cs_scan_of(aTHX_ to, "scan");
    if (SvOK(tag)) tag_bytes = SvPVutf8(tag, tag_len);
    if (!SvOK(scan_id)) croak("Charity::Shop->scan: a scan id is needed");
    scan_bytes = SvPVutf8(scan_id, scan_len);
    if (scan_len < 1 || scan_len > CS_SCAN_ID_MAX)
        croak("Charity::Shop->scan: a scan id is 1 to %d bytes", CS_SCAN_ID_MAX);

    result = cs_scan(handle->shop, now, tag_bytes, tag_len, scan, scan_bytes, scan_len, &scanned);
    if (result < 0) croak("Charity::Shop->scan: %s", cs_error(handle->shop));
    handle->code = result;
    ST(0) = sv_2mortal(cs_result_sv(aTHX_ result, &scanned));
    XSRETURN(1);

void
_move(self, id, to)
    SV *self
    SV *id
    SV *to
  PREINIT:
    cs_handle *handle;
    cs_scan_result moved;
    uint64_t now, item_id;
    int scan, ok, result;
  PPCODE:
    handle  = cs_handle_of(aTHX_ self);
    now     = cs_handle_now(aTHX_ handle);
    scan    = cs_scan_of(aTHX_ to, "_move");
    item_id = cs_whole(aTHX_ id, &ok);

    result = cs_move(handle->shop, now, ok ? item_id : 0, scan, &moved);
    if (result < 0) croak("Charity::Shop->_move: %s", cs_error(handle->shop));
    handle->code = result;
    ST(0) = sv_2mortal(cs_result_sv(aTHX_ result, &moved));
    XSRETURN(1);

void
item(self, id)
    SV *self
    SV *id
  PREINIT:
    cs_handle *handle;
    cs_item item;
    uint64_t item_id;
    int ok, result;
  PPCODE:
    handle  = cs_handle_of(aTHX_ self);
    item_id = cs_whole(aTHX_ id, &ok);
    result  = cs_item_read(handle->shop, ok ? item_id : 0, &item);
    if (result < 0) croak("Charity::Shop->item: %s", cs_error(handle->shop));
    if (result != CS_OK) XSRETURN_UNDEF;
    ST(0) = sv_2mortal(newRV_noinc((SV *)cs_item_hv(aTHX_ &item)));
    XSRETURN(1);

void
counts(self)
    SV *self
  PREINIT:
    cs_handle *handle;
    uint64_t counts[CS_PLACES];
    HV *hash;
    int place;
  PPCODE:
    handle = cs_handle_of(aTHX_ self);
    if (cs_counts(handle->shop, counts) != CS_OK)
        croak("Charity::Shop->counts: %s", cs_error(handle->shop));
    hash = newHV();
    for (place = CS_DONATED; place < CS_PLACES; place++) {
        const char *name = cs_place_name(place);
        (void)hv_store(hash, name, (I32)strlen(name), cs_u64_sv(aTHX_ counts[place]), 0);
    }
    ST(0) = sv_2mortal(newRV_noinc((SV *)hash));
    XSRETURN(1);

const char *
code(self)
    SV *self
  CODE:
    RETVAL = cs_code_name(cs_handle_of(aTHX_ self)->code);
  OUTPUT:
    RETVAL

void
_tag(self, id)
    SV *self
    SV *id
  PREINIT:
    cs_handle *handle;
    char tag[CS_TAG_MAX];
    uint64_t item_id;
    size_t tag_len;
    int ok;
  PPCODE:
    handle  = cs_handle_of(aTHX_ self);
    item_id = cs_whole(aTHX_ id, &ok);
    if (!ok) croak("Charity::Shop->_tag: an item id is a whole number");
    tag_len = cs_tag_of(handle->shop, item_id, tag);
    ST(0) = sv_2mortal(newSVpvn(tag, tag_len));
    XSRETURN(1);

const char *
_log_path(self)
    SV *self
  CODE:
    RETVAL = cs_log_path(cs_handle_of(aTHX_ self)->shop);
  OUTPUT:
    RETVAL

void
_sync_count(self)
    SV *self
  PPCODE:
    ST(0) = sv_2mortal(cs_u64_sv(aTHX_ cs_sync_count(cs_handle_of(aTHX_ self)->shop)));
    XSRETURN(1);

void
_seen(self, scan_id)
    SV *self
    SV *scan_id
  PREINIT:
    cs_handle *handle;
    const char *bytes;
    STRLEN len;
    int seen = 0;
  PPCODE:
    handle = cs_handle_of(aTHX_ self);
    bytes  = SvPVutf8(scan_id, len);
    if (cs_scan_seen(handle->shop, bytes, len, &seen) != CS_OK)
        croak("Charity::Shop->_seen: %s", cs_error(handle->shop));
    ST(0) = sv_2mortal(newSViv(seen));
    XSRETURN(1);

void
_seen_count(self)
    SV *self
  PREINIT:
    cs_handle *handle;
    uint64_t count = 0;
  PPCODE:
    handle = cs_handle_of(aTHX_ self);
    if (cs_scan_seen_count(handle->shop, &count) != CS_OK)
        croak("Charity::Shop->_seen_count: %s", cs_error(handle->shop));
    ST(0) = sv_2mortal(cs_u64_sv(aTHX_ count));
    XSRETURN(1);

UV
_generation(self)
    SV *self
  CODE:
    RETVAL = cs_generation(cs_handle_of(aTHX_ self)->shop);
  OUTPUT:
    RETVAL

void
_hold_lock_and_wait(self, ready_fd, wait_fd)
    SV *self
    int ready_fd
    int wait_fd
  PREINIT:
    cs_handle *handle;
  PPCODE:
    handle = cs_handle_of(aTHX_ self);
    if (cs_hold_lock_and_wait(handle->shop, ready_fd, wait_fd) != CS_OK)
        croak("Charity::Shop->_hold_lock_and_wait: %s", cs_error(handle->shop));
    XSRETURN_EMPTY;

void
_stop_after_append(self, ready_fd, wait_fd)
    SV *self
    int ready_fd
    int wait_fd
  PPCODE:
    cs_stop_after_append(cs_handle_of(aTHX_ self)->shop, ready_fd, wait_fd);
    XSRETURN_EMPTY;

void
places(...)
  PREINIT:
    int place;
  PPCODE:
    PERL_UNUSED_VAR(items);
    EXTEND(SP, CS_PLACES);
    for (place = CS_DONATED; place < CS_PLACES; place++)
        PUSHs(sv_2mortal(newSVpv(cs_place_name(place), 0)));

void
scans(...)
  PREINIT:
    int scan;
  PPCODE:
    PERL_UNUSED_VAR(items);
    EXTEND(SP, CS_SCANS);
    for (scan = CS_DONATED; scan < CS_SCANS; scan++)
        PUSHs(sv_2mortal(newSVpv(cs_scan_name(scan), 0)));

const char *
_version()
  CODE:
    RETVAL = cs_version();
  OUTPUT:
    RETVAL

void
_sha256(data)
    SV *data
  PREINIT:
    unsigned char digest[CS_SHA256_SIZE];
    const char *bytes;
    STRLEN len;
  PPCODE:
    bytes = SvPVbyte(data, len);
    cs_sha256_once(bytes, len, digest);
    ST(0) = sv_2mortal(cs_hex_sv(aTHX_ digest, sizeof digest));
    XSRETURN(1);

void
_hmac_sha256(key, message)
    SV *key
    SV *message
  PREINIT:
    unsigned char mac[CS_SHA256_SIZE];
    const char *key_bytes, *bytes;
    STRLEN key_len, len;
  PPCODE:
    key_bytes = SvPVbyte(key, key_len);
    bytes     = SvPVbyte(message, len);
    cs_hmac_sha256((const unsigned char *)key_bytes, key_len, bytes, len, mac);
    ST(0) = sv_2mortal(cs_hex_sv(aTHX_ mac, sizeof mac));
    XSRETURN(1);

UV
_crc32(data)
    SV *data
  PREINIT:
    const char *bytes;
    STRLEN len;
  CODE:
    bytes  = SvPVbyte(data, len);
    RETVAL = cs_crc32(bytes, len);
  OUTPUT:
    RETVAL
