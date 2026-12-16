// Print the token ids the engine's tokenizer (metal_infer/tokenizer.h) gives for a text.
//   cc -O2 -I metal_infer tools/tests/bpe_encode.c -o bpe_encode
//   ./bpe_encode tokenizer.bin "text"          one text, ids on one line
//   ./bpe_encode tokenizer.bin --batch FILE    NUL-separated texts, one line of ids each
#define TOKENIZER_IMPL
#include "tokenizer.h"

static void encode_print(bpe_tokenizer *t, const char *text) {
    int cap = (int)strlen(text) * 4 + 16;
    uint32_t *ids = malloc((size_t)cap * sizeof(uint32_t));
    int n = bpe_encode(t, text, ids, cap);
    for (int i = 0; i < n; i++) printf(i ? " %u" : "%u", ids[i]);
    printf("\n");
    free(ids);
}

int main(int argc, char **argv) {
    if (argc < 3) { fprintf(stderr, "usage: %s tokenizer.bin TEXT | --batch FILE\n", argv[0]); return 2; }
    bpe_tokenizer t;
    if (bpe_load(&t, argv[1]) != 0) return 1;
    if (strcmp(argv[2], "--batch") == 0 && argc > 3) {
        FILE *f = fopen(argv[3], "rb");
        if (!f) { perror(argv[3]); return 1; }
        fseek(f, 0, SEEK_END); long sz = ftell(f); fseek(f, 0, SEEK_SET);
        char *buf = malloc((size_t)sz + 1);
        if (fread(buf, 1, (size_t)sz, f) != (size_t)sz) return 1;
        buf[sz] = 0;
        fclose(f);
        for (long p = 0; p < sz; p += (long)strlen(buf + p) + 1) encode_print(&t, buf + p);
        free(buf);
    } else {
        encode_print(&t, argv[2]);
    }
    bpe_free(&t);
    return 0;
}
