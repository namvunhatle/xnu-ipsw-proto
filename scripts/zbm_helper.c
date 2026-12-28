// SPDX-License-Identifier: MIT
// Copyright (c) 2026 namvunhatle
/* Persistent LZBITMAP decompress helper.
 * Protocol (stdin/stdout, binary): repeated frames:
 *   request:  uint32le chunk_len, chunk bytes (one decmpfs chunk = one ZBM stream)
 *   response: uint32le out_len (0xFFFFFFFF on error), decompressed bytes
 */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "libzbitmap.h"

static int read_exact(void *buf, size_t n) {
    return fread(buf, 1, n, stdin) == n;
}

int main(void) {
    static unsigned char src[1 << 20];
    static unsigned char dst[1 << 20];
    for (;;) {
        uint32_t len;
        if (!read_exact(&len, 4)) return 0;
        if (len > sizeof(src)) return 1;
        if (!read_exact(src, len)) return 1;
        size_t out_len = 0;
        int rc = zbm_decompress(dst, sizeof(dst), src, len, &out_len);
        uint32_t resp = (rc == 0) ? (uint32_t)out_len : 0xFFFFFFFFu;
        fwrite(&resp, 4, 1, stdout);
        if (rc == 0) fwrite(dst, 1, out_len, stdout);
        fflush(stdout);
    }
}
