/*
 * Host test of the LED patterns (ledui.c): the colour of a stream.
 *
 * SPDX-License-Identifier: GPL-3.0-or-later
 */
#include <stdio.h>
#include "../../../src/ledui.c"

settings_t settings;
static uint32_t now_ms;
static uint8_t led[3];
static int failures;

uint32_t tick_ms(void) { return now_ms; }
bool fault_active(void) { return false; }
void led_set(uint8_t r, uint8_t g, uint8_t b)
{
    led[0] = r;
    led[1] = g;
    led[2] = b;
}
/* The task: requests go straight to apply(). */
QueueHandle_t xQueueCreateStatic(UBaseType_t len, UBaseType_t size, uint8_t *buf, StaticQueue_t *q)
{
    return (QueueHandle_t)q;
}
BaseType_t xQueueSend(QueueHandle_t q, const void *item, TickType_t t)
{
    apply((led_request_t) * (const uint8_t *)item);
    return pdTRUE;
}
BaseType_t xQueueReceive(QueueHandle_t q, void *item, TickType_t t) { return pdFALSE; }
TaskHandle_t xTaskCreateStatic(void (*f)(void *), const char *n, uint32_t d, void *p, UBaseType_t pr, StackType_t *s, StaticTask_t *t)
{
    return NULL;
}

static void pass(uint32_t ms)
{
    for (uint32_t end = now_ms + ms; now_ms != end; now_ms++)
    {
        run();
    }
}

static bool dark(void) { return !led[0] && !led[1] && !led[2]; }

static void check(const char *what, rgb_t c)
{
    bool ok = led[0] == level(c.r) && led[1] == level(c.g) && led[2] == level(c.b);
    printf("%s: %s (%u %u %u)\n", ok ? "ok" : "FAIL", what, led[0], led[1], led[2]);
    failures += !ok;
}

static void check_steady(const char *what, rgb_t c)
{
    bool went_dark = false;
    for (int i = 0; i < 100; i++)
    {
        pass(100);
        went_dark |= dark();
    }
    check(what, c);
    if (went_dark)
    {
        printf("FAIL: %s: it blinks\n", what);
        failures++;
    }
}

int main(void)
{
    settings.led = 0;
    ledui_start();
    ledui_request(LED_READY_IDLE);
    pass(100);
    check("ready is green", GREEN);
    ledui_request(LED_CONTENT_DOWNLOAD);
    pass(100);
    check("connecting blinks blue", BLUE);
    pass(500);
    check("and dark", OFF);
    ledui_request(LED_READY_IDLE);
    ledui_request(LED_FIRMWARE_DOWNLOAD);
    pass(100);
    check("a firmware update blinks lilac", LILAC);
    pass(500);
    check("and dark", OFF);
    pass(500);
    check("and lilac again", LILAC);
    ledui_request(LED_READY_IDLE);
    pass(100);
    check("abandoned: ready again", GREEN);
    ledui_request(LED_CONTENT_DOWNLOAD);
    ledui_request(LED_READY_STREAM);
    check_steady("a stream is lilac", LILAC);
    ledui_request(LED_ACTIVITY);
    check_steady("also after an action", LILAC);
    ledui_request(LED_EXT_ON);
    pass(100);
    check("a feedback shows", TURQUOISE);
    pass(5000);
    check_steady("and lilac again after it", LILAC);
    ledui_low_battery(true);
    check_steady("a low battery goes before it", ORANGE);
    ledui_low_battery(false);
    check_steady("lilac again when charged", LILAC);
    ledui_offline(true);
    check_steady("offline goes before it", WHITE);
    ledui_offline(false);
    settings.led = 2;
    ledui_request(LED_READY_IDLE);
    ledui_request(LED_READY_STREAM);
    ledui_request(LED_ACTIVITY);
    pass(10000);
    check("dimmed: faint lilac", dimmed(LILAC));
    settings.led = 1;
    ledui_request(LED_ACTIVITY);
    pass(1000);
    check("off: bright after an action", LILAC);
    pass(10000);
    check("off: then dark", OFF);
    settings.led = 6;
    ledui_request(LED_READY_IDLE);
    ledui_request(LED_READY_STREAM);
    check("dimmed permanently: faint at once", dimmed(LILAC));
    settings.led = 5;
    ledui_request(LED_READY_IDLE);
    ledui_request(LED_READY_STREAM);
    check("off permanently: dark", OFF);
    settings.led = 0;
    ledui_request(LED_READY_PLAYING);
    check_steady("content from the card is green", GREEN);
    printf("%s, %d failures\n", failures ? "FAILED" : "all ok", failures);
    return failures != 0;
}
