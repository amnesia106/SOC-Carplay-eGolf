CC ?= cc
CFLAGS ?= -std=c99 -O2 -Wall -Wextra -Werror -pedantic
CPPFLAGS += -Isrc

SRC = src/evsoc_core.c src/evsoc_engine.c src/evsoc_live.c
TEST = tests/test_evsoc_core.c
LAUNCHER_TEST = tests/test_launcher.c
SMART_SRC = smartdongle/src/evident_core.c
SMART_TEST = smartdongle/tests/test_evident_core.c

.PHONY: all test host-audit clean

all: test

out/test_evsoc_core: $(SRC) $(TEST) src/evsoc_core.h src/evsoc_engine.h src/evsoc_live.h
	@mkdir -p out
	$(CC) $(CPPFLAGS) $(CFLAGS) -o $@ $(SRC) $(TEST)

out/test_launcher: $(LAUNCHER_TEST) src/evsoc_launcher.c src/sha256.c
	@mkdir -p out
	$(CC) $(CPPFLAGS) $(CFLAGS) -DEVSOC_LAUNCHER_TEST -o $@ $(LAUNCHER_TEST) src/evsoc_launcher.c

out/evsoc_verify: src/evsoc_verify.c src/sha256.c src/sha256.h
	@mkdir -p out
	$(CC) $(CPPFLAGS) $(CFLAGS) -o $@ src/evsoc_verify.c src/sha256.c

out/test_evident_core: $(SMART_SRC) $(SMART_TEST) smartdongle/src/evident_core.h
	@mkdir -p out
	$(CC) -Ismartdongle/src $(CFLAGS) -o $@ $(SMART_SRC) $(SMART_TEST)

test: out/test_evsoc_core out/test_launcher out/evsoc_verify out/test_evident_core
	./out/test_evsoc_core | tee out/test-output.txt
	./out/test_launcher | tee out/launcher-test-output.txt
	sh installer/test_installer_host.sh | tee out/installer-test-output.txt
	./out/test_evident_core | tee out/evident-test-output.txt

# Syntax sanity of the QNX preload sources with the host compiler (does not run them).
host-audit:
	@mkdir -p out
	$(CC) $(CPPFLAGS) -std=c99 -Wall -Wextra -Werror -DEVSOC_HOST_AUDIT -c src/evsoc_hook.c -o out/evsoc_hook.audit.o
	$(CC) $(CPPFLAGS) -std=c99 -Wall -Wextra -Werror -DEVSOC_HOST_AUDIT -c src/evsoc_launcher.c -o out/evsoc_launcher.audit.o

clean:
	rm -rf out
