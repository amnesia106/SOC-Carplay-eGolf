/* SPDX-License-Identifier: GPL-3.0-or-later
 * Host tests for the mm-ipod launcher config-token rewrite.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

extern char *evsoc_rewrite_arg(const char *arg);

static int checks;
static int fails;

static void expect(const char *in, const char *want) {
    char *got = evsoc_rewrite_arg(in);
    checks++;
    if (!got || strcmp(got, want) != 0) {
        fails++;
        fprintf(stderr, "FAIL rewrite(%s) -> %s (want %s)\n",
                in, got ? got : "(null)", want);
    }
    free(got);
}

int main(void) {
    /* Exact mm-ipod launch argument from the car diagnostics (sloginfo.txt). */
    expect("iap2,config=/etc/mm/iap2.cfg,probe,ppsdir=/ramdisk/pps/iap2",
           "iap2,config=/mnt/app/evsoc/iap2.cfg,probe,ppsdir=/ramdisk/pps/iap2");
    expect("config=/etc/mm/iap2.cfg", "config=/mnt/app/evsoc/iap2.cfg");
    expect("config=/mnt/system/etc/mm/iap2.cfg", "config=/mnt/app/evsoc/iap2.cfg");
    expect("a,config=/etc/mm/iap2.cfg,b,config=/mnt/system/etc/mm/iap2.cfg,c",
           "a,config=/mnt/app/evsoc/iap2.cfg,b,config=/mnt/app/evsoc/iap2.cfg,c");
    expect("-d", "-d");
    expect("-vvvvvv", "-vvvvvv");
    expect("ppsdir=/ramdisk/pps/iap2", "ppsdir=/ramdisk/pps/iap2");
    expect("", "");
    checks++;
    if (evsoc_rewrite_arg(NULL) != NULL) {
        fails++;
        fprintf(stderr, "FAIL rewrite(NULL) should return NULL\n");
    }
    printf("=== launcher rewrite: %d checks, %d failed ===\n", checks, fails);
    return fails ? 1 : 0;
}
