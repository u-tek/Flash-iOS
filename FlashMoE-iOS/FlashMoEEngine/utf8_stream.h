// utf8_stream.h — hand out generated text in whole UTF-8 characters.
//
// Qwen's byte-level BPE tokens can end in the middle of a character (most emoji,
// rarer CJK characters, some accented letters). The app turns every token's text
// into a Swift String on its own, which would show each half as U+FFFD. This
// holds back an incomplete trailing sequence until the next token completes it.
// Bytes that can never become valid UTF-8 are passed through unchanged.

#ifndef FLASHMOE_UTF8_STREAM_H
#define FLASHMOE_UTF8_STREAM_H

#include <string.h>

typedef struct {
    char pending[4];
    int pending_len;
    char out[1024];
} Utf8Stream;

static inline void utf8_stream_reset(Utf8Stream *s) { s->pending_len = 0; s->out[0] = '\0'; }

// Number of bytes at the end of buf[0..n) that start a UTF-8 sequence not finished yet.
static inline int utf8_incomplete_tail(const unsigned char *buf, int n) {
    for (int back = 1; back <= 3 && back <= n; back++) {
        unsigned char c = buf[n - back];
        if ((c & 0xC0) == 0x80) continue;  // continuation byte: look further back
        int need = c >= 0xF8 ? 1 : c >= 0xF0 ? 4 : c >= 0xE0 ? 3 : c >= 0xC0 ? 2 : 1;
        return need > back ? back : 0;
    }
    return 0;  // no lead byte within reach: nothing to wait for
}

// Append one token's text; returns the text that is ready to show (possibly "").
// The returned pointer stays valid until the next call.
static inline const char *utf8_stream_push(Utf8Stream *s, const char *piece) {
    int len = piece ? (int)strlen(piece) : 0;
    int n = s->pending_len;
    if (n + len + 1 > (int)sizeof(s->out)) {  // huge token: give up on holding anything back
        s->pending_len = 0;
        return piece ? piece : "";
    }
    memcpy(s->out, s->pending, (size_t)n);
    if (len) memcpy(s->out + n, piece, (size_t)len);
    n += len;
    int keep = utf8_incomplete_tail((const unsigned char *)s->out, n);
    memcpy(s->pending, s->out + n - keep, (size_t)keep);
    s->pending_len = keep;
    s->out[n - keep] = '\0';
    return s->out;
}

#endif
