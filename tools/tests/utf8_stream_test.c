// Unit test for FlashMoE-iOS/FlashMoEEngine/utf8_stream.h (runs anywhere: cc + run).
//   cc -Wall -Wextra -Werror -I FlashMoE-iOS/FlashMoEEngine tools/tests/utf8_stream_test.c -o t && ./t
#include <stdio.h>
#include <string.h>
#include "utf8_stream.h"

static int fails;

// Feed `text` split into pieces at the given byte offsets; every emitted chunk must be
// whole characters and the chunks must add up to the whole text.
static void check(const char *name, const char *text, const int *cuts, int ncuts) {
    Utf8Stream s;
    utf8_stream_reset(&s);
    char got[512] = "";
    int prev = 0, total = (int)strlen(text);
    for (int i = 0; i <= ncuts; i++) {
        int end = i < ncuts ? cuts[i] : total;
        char piece[128];
        memcpy(piece, text + prev, (size_t)(end - prev));
        piece[end - prev] = '\0';
        const char *out = utf8_stream_push(&s, piece);
        int ol = (int)strlen(out);
        if (ol && utf8_incomplete_tail((const unsigned char *)out, ol)) {
            printf("FAIL %s: chunk %d ends inside a character\n", name, i);
            fails++;
        }
        strcat(got, out);
        prev = end;
    }
    if (strcmp(got, text) != 0 || s.pending_len != 0) {
        printf("FAIL %s: got \"%s\" (pending %d)\n", name, got, s.pending_len);
        fails++;
    } else {
        printf("ok   %s\n", name);
    }
}

int main(void) {
    const char *emoji = "ok \xF0\x9F\x98\x80!";            // ok 😀!
    int c1[] = {3, 4, 5, 6};                                // split inside the 4-byte emoji
    check("emoji split byte by byte", emoji, c1, 4);
    const char *cjk = "\xE4\xBD\xA0\xE5\xA5\xBD";           // 你好
    int c2[] = {1, 4};
    check("CJK split mid-character", cjk, c2, 2);
    const char *acc = "caf\xC3\xA9 ok";                    // café ok
    int c3[] = {4};
    check("2-byte letter split", acc, c3, 1);
    int c4[] = {2, 5};
    check("ASCII untouched", "hello world", c4, 2);
    check("whole text at once", emoji, NULL, 0);

    // A stray continuation byte is not held back (it can never become valid).
    Utf8Stream s;
    utf8_stream_reset(&s);
    const char *o = utf8_stream_push(&s, "\x80x");
    if (strcmp(o, "\x80x") != 0 || s.pending_len) { printf("FAIL stray continuation byte\n"); fails++; }
    else printf("ok   stray continuation byte passed through\n");

    // An unfinished character at the very end stays pending (not shown as garbage).
    utf8_stream_reset(&s);
    o = utf8_stream_push(&s, "a\xE4\xBD");
    if (strcmp(o, "a") != 0 || s.pending_len != 2) { printf("FAIL trailing partial\n"); fails++; }
    else printf("ok   trailing partial character held back\n");

    printf(fails ? "UTF8 STREAM FAIL\n" : "UTF8 STREAM PASS\n");
    return fails != 0;
}
