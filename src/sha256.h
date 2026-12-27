/* SPDX-License-Identifier: GPL-3.0-or-later */
#ifndef EVSOC_SHA256_H
#define EVSOC_SHA256_H

#include <stdint.h>

/* Returns 0 on success. */
int evsoc_sha256_file(const char *path, uint8_t out[32]);

#endif
