/*
 * Host test of the figure polling (tag.c): a figure that is not read at
 * first is never made available without its token, tags of other makes are.
 *
 * SPDX-License-Identifier: GPL-3.0-or-later
 */
#include <setjmp.h>
#include <stdarg.h>
#include <stdio.h>
#include "FreeRTOS.h"
#include "task.h"
#define uxTaskGetStackHighWaterMark(task) 0u
#define xTaskCreateStatic(...) ((void)tag_task, (void)stack, (void)tcb)
#include "../../../src/tag.c"

static uint32_t now;
static jmp_buf end;
static uint32_t end_at;
static int failures;

/* what stands on the box */
static struct
{
    uint8_t uid[8];
    bool privacy;            /* INVENTORY goes unanswered until the password */
    bool no_random;          /* not an SLIX-L: knows no GET RANDOM */
    bool refuses;            /* neither password fits */
    bool block8;             /* more memory than a figure */
    uint32_t random_from;    /* GET RANDOM heard from then on */
    uint32_t password_from;  /* SET PASSWORD heard from then on */
    uint32_t block_from;     /* the blocks read from then on */
    uint32_t gone_at;
} t;

static unsigned placed, removed;
static bool last_zero;
static uint32_t placed_at;

uint32_t tick_ms(void) { return now; }
void tick_wait(uint32_t n)
{
    now += n;
    if (now >= end_at)
    {
        longjmp(end, 1);
    }
}
void debug_printf(const char *f, ...)
{
    (void)f;
}
void monitor_mark(activity_t a) { (void)a; }
void bootstate_report(boot_check_t c, bool ok) { (void)c, (void)ok; }
void log_arg_num(log_args_t *a, int32_t v) { (void)a, (void)v; }
void log_fn(uint8_t l, uint16_t g, uint16_t f, uint8_t v, const log_args_t *a) { (void)l, (void)g, (void)f, (void)v, (void)a; }
void nfc_lock(void) {}
void nfc_unlock(void) {}
bool nfc_reinit_pending(void) { return false; }
void nfc_reinit(void) {}
bool nfc_selftest(void) { return true; }
void nfc_field_on(uint8_t s) { (void)s; }
void nfc_field_off(void) {}
uint8_t nfc_rssi(void) { return 0; }
unsigned nfc_diag_irqs(const uint8_t **irqs)
{
    static const uint8_t none[6];
    *irqs = none;
    return 0;
}

static bool here(void) { return now < t.gone_at; }

nfc_result_t nfc_random(const uint8_t *uid, unsigned retries, uint16_t *random)
{
    (void)retries;
    *random = 0;
    return here() && !t.no_random && now >= t.random_from && (!uid || !memcmp(uid, t.uid, 8)) ? NFC_OK : NFC_NO_RESPONSE;
}
nfc_result_t nfc_inventory(uint8_t uid[8])
{
    if (!here() || t.privacy)
    {
        return NFC_NO_RESPONSE;
    }
    memcpy(uid, t.uid, 8);
    return NFC_OK;
}
nfc_result_t nfc_set_password(const uint8_t *uid, uint16_t random, uint32_t password)
{
    (void)uid, (void)random, (void)password;
    if (t.refuses || now < t.password_from)
    {
        return NFC_PASSWORD;
    }
    t.privacy = false;
    return NFC_OK;
}
nfc_result_t nfc_read_block(const uint8_t uid[8], uint8_t block, uint8_t data[4])
{
    (void)uid;
    if (now < t.block_from || (block == 8 && !t.block8))
    {
        return NFC_NO_RESPONSE;
    }
    memset(data, 0xA5, 4);
    return NFC_OK;
}

void player_placed(const uint8_t uid[8], const uint8_t *tok)
{
    static const uint8_t zero[32];
    (void)uid;
    placed++;
    placed_at = now;
    last_zero = !tok || !memcmp(tok, zero, 32);
}
void player_removed(void) { removed++; }

static void run(const char *name, uint32_t ms, unsigned want_placed, bool want_zero, uint32_t by)
{
    now = 0;
    end_at = ms;
    placed = removed = 0;
    placed_at = 0;
    last_zero = false;
    confirmed = foreign = foreign_candidate = rejected_last = false;
    memset(mem, 0, sizeof mem);
    if (!setjmp(end))
    {
        tag_task(NULL);
    }
    bool ok = placed == want_placed && last_zero == want_zero && placed_at <= by;
    printf("%s: placed %u at %u ms, %s token, removed %u %s\n", name, placed, (unsigned)placed_at,
           last_zero ? "no" : "with", removed, ok ? "ok" : "FAILED");
    failures += !ok;
}

static void tag(uint8_t type)
{
    static const uint8_t base[8] = {0x01, 0x02, 0x03, 0x04, 0x50, 0x03, 0x04, 0xE0};
    memset(&t, 0, sizeof t);
    memcpy(t.uid, base, 8);
    t.uid[5] = type;
    t.gone_at = UINT32_MAX;
}

int main(void)
{
    tag(3);
    t.privacy = true;
    run("figure", 20000, 1, false, 1000);
    tag(3);
    t.random_from = 3000;
    run("figure, first heard badly", 20000, 1, false, 4000);
    tag(3);
    t.password_from = 1200;
    run("figure, unlock fails at first", 20000, 1, false, 2500);
    tag(3);
    t.block_from = 3000;
    run("figure, blocks fail at first", 20000, 1, false, 4500);
    tag(3);
    t.random_from = UINT32_MAX;
    run("figure never heard properly", 20000, 0, false, 0);
    tag(3);
    t.refuses = true;
    run("figure UID, both passwords refused", 20000, 1, true, 10000);
    tag(3);
    t.block8 = true;
    run("figure UID, more memory", 20000, 1, true, 1500);
    tag(1);
    t.no_random = true;
    run("tag of another make", 20000, 1, true, 1000);
    tag(1);
    t.no_random = true;
    t.gone_at = 5000;
    run("tag of another make, taken away", 20000, 1, true, 1000);
    printf("%d failures\n", failures);
    return failures != 0;
}
