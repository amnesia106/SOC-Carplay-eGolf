/* SPDX-License-Identifier: GPL-3.0-or-later
 * Tiny SHA-256 verifier for the EV-status installer (QNX and host builds).
 * Usage: evsoc_verify sha256 <file> <expected-lowercase-hex>
 * Exit: 0 match, 1 mismatch, 2 usage/read error.
 */
#include <stdio.h>
#include <string.h>

#include "sha256.h"

int main(int argc, char **argv) {
    uint8_t got[32];
    static const char hex[] = "0123456789abcdef";
    char hexbuf[65];
    int i;
    if (argc != 4 || strcmp(argv[1], "sha256") != 0) {
        fprintf(stderr, "usage: %s sha256 <file> <expected-hex>\n", argv[0]);
        return 2;
    }
    if (evsoc_sha256_file(argv[2], got) != 0) {
        fprintf(stderr, "verify: cannot read %s\n", argv[2]);
        return 2;
    }
    for (i = 0; i < 32; i++) {
        hexbuf[i * 2] = hex[got[i] >> 4];
        hexbuf[i * 2 + 1] = hex[got[i] & 15];
    }
    hexbuf[64] = '\0';
    if (strcmp(hexbuf, argv[3]) == 0) return 0;
    fprintf(stderr, "verify: %s sha256=%s expected=%s\n", argv[2], hexbuf, argv[3]);
    return 1;
}
