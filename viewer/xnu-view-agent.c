// SPDX-License-Identifier: GPL-2.0-only
/*
 * xnu-view-agent: in the Linux guest, as root. Sends what changes of the hosted display (xnu.ko's fb_dump) to standard
 * output and appends the input records it reads from standard input to xnu.ko's input_in: proto.h, xnu-view.c.
 *   xnu-view-agent VSOCK_PORT [FB_DUMP [INPUT]]     (port 0: standard input and output, with LZ4)
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <lz4.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <unistd.h>
#include <linux/vm_sockets.h>
#include "proto.h"

#define BAND 32			/* rows compared and sent together */
#define IN_FLIGHT 2		/* frames sent and not acknowledged */
#define MODE "/sys/module/xnu/parameters/fb_mode"

struct tail { uint64_t count; uint32_t width, height; };
static unsigned char held[0x300];
static int input = -1, unacked, from = 0, to = 1;

static void ended(int s) { (void)s; exit(0); }

static void put(const void *p, size_t n)
{
	const char *c = p;
	while (n) {
		ssize_t r = write(to, c, n);
		if (r < 0 && errno == EINTR) continue;
		if (r <= 0) exit(0);
		c += r; n -= (size_t)r;
	}
}

static void event(uint16_t type, uint16_t code, int32_t value)
{
	struct view_event e = { type, code, value };
	if (type == 1 && code < sizeof(held)) held[code] = value != 0;
	if (write(input, &e, sizeof(e)) != sizeof(e)) perror("input");
}

static void release_all(void)	/* the viewer went away: nothing stays down */
{
	for (unsigned i = 0; i < sizeof(held); i++)
		if (held[i]) event(1, (uint16_t)i, 0);
	event(0, 0, 0);
}

static void take(const struct view_event *e)
{
	if (e->type == VIEW_ACK) { if (unacked) unacked--; return; }
	if (e->type == VIEW_MODE) {
		char s[32];
		int n = snprintf(s, sizeof(s), "%ux%u@%u", e->code, (unsigned)e->value & 0xffff, (unsigned)e->value >> 16);
		int f = open(MODE, O_WRONLY);
		if (f < 0 || write(f, s, (size_t)n) != n) perror(MODE);
		if (f >= 0) close(f);
		return;
	}
	if (e->type <= 3) event(e->type, e->code, e->value);
}

int main(int argc, char **argv)
{
	unsigned port = argc > 1 ? (unsigned)atoi(argv[1]) : 0;
	const char *dump = argc > 2 ? argv[2] : "/dev/shm/xnu-fb.raw";
	unsigned char *old = NULL; const unsigned char *map = NULL; char *lz = NULL;
	size_t cap = 0, len = 0; uint64_t shown = 1; uint32_t w = 0, h = 0; int torn = 0;
	static unsigned char dirty[16384 / BAND + 1];
	unsigned char in[4096]; size_t have = 0;
	int fd = -1;

	input = open(argc > 3 ? argv[3] : "/var/tmp/xnu-input", O_WRONLY | O_APPEND);
	if (input < 0) { perror("input"); return 1; }
	if (port) {
		struct sockaddr_vm a = { .svm_family = AF_VSOCK, .svm_cid = VMADDR_CID_HOST, .svm_port = port };
		from = to = socket(AF_VSOCK, SOCK_STREAM, 0);
		if (to < 0 || connect(to, (struct sockaddr *)&a, sizeof(a))) { perror("vsock"); return 1; }
	}
	atexit(release_all);
	signal(SIGPIPE, SIG_IGN);
	signal(SIGBUS, ended);		/* the dump was emptied: the hosted system starts again */
	signal(SIGTERM, ended); signal(SIGHUP, ended);
	for (;;) {
		struct pollfd p[2] = { { from, POLLIN, 0 }, { port ? 0 : -1, 0, 0 } };	/* (ssh's end: POLLHUP) */
		if (poll(p, 2, 2) > 0) {
			if (p[1].revents) return 0;
			ssize_t r = read(from, in + have, sizeof(in) - have);
			if (r <= 0) return 0;
			have += (size_t)r;
			size_t i = 0;
			for (; have - i >= sizeof(struct view_event); i += sizeof(struct view_event)) {
				struct view_event e; memcpy(&e, in + i, sizeof(e)); take(&e);
			}
			memmove(in, in + i, have - i); have -= i;
		}
		if (unacked >= IN_FLIGHT) continue;
		struct stat st; struct tail t, t2;
		if (fd < 0 && (fd = open(dump, O_RDONLY)) < 0) continue;
		if (!map) {
			if (fstat(fd, &st) || st.st_size < 16) continue;
			len = (size_t)st.st_size;
			map = mmap(NULL, len, PROT_READ, MAP_SHARED, fd, 0);
			if (map == MAP_FAILED) { perror("mmap"); return 1; }
		}
		memcpy(&t, map + len - 16, 16);
		if ((t.count & 1) || t.count == shown || !t.width || !t.height || t.width > 16384 || t.height > 16384) continue;
		size_t row = (size_t)t.width * 4, size = row * t.height;
		if (size > len - 16) continue;
		if (size > cap) { free(old); if (!(old = malloc(size))) return 1; cap = size; }
		int bound = LZ4_compressBound((int)(row * BAND)), any = 0;
		if (t.width != w || t.height != h) {
			w = t.width; h = t.height; memset(dirty, 1, sizeof(dirty));
			if (!(lz = realloc(lz, (size_t)bound))) return 1;
		}
		__sync_synchronize();
		for (uint32_t y = 0; y < h; y += BAND) {	/* first take it all, quickly, then send */
			size_t n = (h - y < BAND ? h - y : BAND) * row;
			if (dirty[y / BAND] || memcmp(map + y * row, old + y * row, n)) {
				memcpy(old + y * row, map + y * row, n); dirty[y / BAND] = 1; any = 1;
			}
		}
		__sync_synchronize();
		memcpy(&t2, map + len - 16, 16);
		if (t2.count != t.count && ++torn < 4) continue;	/* it changed meanwhile: what differs is taken again */
		torn = 0; shown = t.count;
		if (!any) continue;
		for (uint32_t y = 0; y < h; y += BAND) {
			if (!dirty[y / BAND]) continue;
			dirty[y / BAND] = 0;
			uint32_t n = h - y < BAND ? h - y : BAND;
			struct view_band b = { VIEW_MAGIC, w, h, y, n, (uint32_t)(n * row) };
			const void *d = old + y * row;
			if (!port) {
				int c = LZ4_compress_fast(d, lz, (int)(n * row), bound, 4);
				if (c > 0 && (uint32_t)c < b.size) { b.size = (uint32_t)c; d = lz; }
			}
			put(&b, sizeof(b)); put(d, b.size);
		}
		struct view_band b = { VIEW_MAGIC, w, h, 0, 0, 0 };
		put(&b, sizeof(b)); unacked++;
	}
}
