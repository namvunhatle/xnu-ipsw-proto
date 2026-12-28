// SPDX-License-Identifier: GPL-2.0-only
/*
 * xnu-view: a window with the hosted macOS's display. The agent in the guest (xnu-view-agent.c) is the command given:
 *   xnu-view [--title T] [--fixed] [--fullscreen] [--vsock CID] -- ssh ... sudo xnu-view-agent PORT
 * --vsock: the guest's context id. The picture then comes over vsock, and "PORT" in the command becomes its port (else 0).
 * The display takes the window's size, at the screen's pixel density (--fixed: it keeps its own). The desktop keeps its
 * shortcuts, unless Ctrl+Alt+G gives them to macOS (Super is Command); the same keys, or leaving the window, take them back.
 * Ctrl+Alt+F: full screen, or back in a window. Ctrl+Alt+Q closes the window. macOS draws at 2x only when the window has room for it (about 1024x640 points).
 */
#define _GNU_SOURCE
#include <SDL3/SDL.h>
#include <lz4.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <errno.h>
#include <fcntl.h>
#include <string.h>
#include <poll.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <unistd.h>
#include <linux/vm_sockets.h>
#include "proto.h"

#define MODE_DELAY 600		/* ms without another resize before the display follows */

static int from, to; static bool to_socket;
static SDL_Mutex *lock;
static unsigned char *frame, *shown; static uint32_t fw, fh, sw, sh, y0, y1; static int fresh;
static Uint32 wake, gone;

static const struct { SDL_Scancode s; uint16_t e; } keymap[] = {
	{ SDL_SCANCODE_ESCAPE, 1 }, { SDL_SCANCODE_1, 2 }, { SDL_SCANCODE_2, 3 }, { SDL_SCANCODE_3, 4 }, { SDL_SCANCODE_4, 5 },
	{ SDL_SCANCODE_5, 6 }, { SDL_SCANCODE_6, 7 }, { SDL_SCANCODE_7, 8 }, { SDL_SCANCODE_8, 9 }, { SDL_SCANCODE_9, 10 },
	{ SDL_SCANCODE_0, 11 }, { SDL_SCANCODE_MINUS, 12 }, { SDL_SCANCODE_EQUALS, 13 }, { SDL_SCANCODE_BACKSPACE, 14 },
	{ SDL_SCANCODE_TAB, 15 }, { SDL_SCANCODE_Q, 16 }, { SDL_SCANCODE_W, 17 }, { SDL_SCANCODE_E, 18 }, { SDL_SCANCODE_R, 19 },
	{ SDL_SCANCODE_T, 20 }, { SDL_SCANCODE_Y, 21 }, { SDL_SCANCODE_U, 22 }, { SDL_SCANCODE_I, 23 }, { SDL_SCANCODE_O, 24 },
	{ SDL_SCANCODE_P, 25 }, { SDL_SCANCODE_LEFTBRACKET, 26 }, { SDL_SCANCODE_RIGHTBRACKET, 27 }, { SDL_SCANCODE_RETURN, 28 },
	{ SDL_SCANCODE_LCTRL, 29 }, { SDL_SCANCODE_A, 30 }, { SDL_SCANCODE_S, 31 }, { SDL_SCANCODE_D, 32 }, { SDL_SCANCODE_F, 33 },
	{ SDL_SCANCODE_G, 34 }, { SDL_SCANCODE_H, 35 }, { SDL_SCANCODE_J, 36 }, { SDL_SCANCODE_K, 37 }, { SDL_SCANCODE_L, 38 },
	{ SDL_SCANCODE_SEMICOLON, 39 }, { SDL_SCANCODE_APOSTROPHE, 40 }, { SDL_SCANCODE_GRAVE, 41 }, { SDL_SCANCODE_LSHIFT, 42 },
	{ SDL_SCANCODE_BACKSLASH, 43 }, { SDL_SCANCODE_Z, 44 }, { SDL_SCANCODE_X, 45 }, { SDL_SCANCODE_C, 46 }, { SDL_SCANCODE_V, 47 },
	{ SDL_SCANCODE_B, 48 }, { SDL_SCANCODE_N, 49 }, { SDL_SCANCODE_M, 50 }, { SDL_SCANCODE_COMMA, 51 }, { SDL_SCANCODE_PERIOD, 52 },
	{ SDL_SCANCODE_SLASH, 53 }, { SDL_SCANCODE_RSHIFT, 54 }, { SDL_SCANCODE_LALT, 56 }, { SDL_SCANCODE_SPACE, 57 },
	{ SDL_SCANCODE_CAPSLOCK, 58 }, { SDL_SCANCODE_F1, 59 }, { SDL_SCANCODE_F2, 60 }, { SDL_SCANCODE_F3, 61 }, { SDL_SCANCODE_F4, 62 },
	{ SDL_SCANCODE_F5, 63 }, { SDL_SCANCODE_F6, 64 }, { SDL_SCANCODE_F7, 65 }, { SDL_SCANCODE_F8, 66 }, { SDL_SCANCODE_F9, 67 },
	{ SDL_SCANCODE_F10, 68 }, { SDL_SCANCODE_F11, 87 }, { SDL_SCANCODE_F12, 88 }, { SDL_SCANCODE_KP_ENTER, 28 },
	{ SDL_SCANCODE_RCTRL, 97 }, { SDL_SCANCODE_RALT, 100 }, { SDL_SCANCODE_HOME, 102 }, { SDL_SCANCODE_UP, 103 },
	{ SDL_SCANCODE_PAGEUP, 104 }, { SDL_SCANCODE_LEFT, 105 }, { SDL_SCANCODE_RIGHT, 106 }, { SDL_SCANCODE_END, 107 },
	{ SDL_SCANCODE_DOWN, 108 }, { SDL_SCANCODE_PAGEDOWN, 109 }, { SDL_SCANCODE_DELETE, 111 }, { SDL_SCANCODE_LGUI, 125 },
	{ SDL_SCANCODE_RGUI, 126 },
};
static bool down[0x300];

/* Never waits: a guest that has stopped must not stop this window, which may be the full screen and have the keyboard */
static unsigned char queue[256 << 10]; static size_t queued;
static void lost(const char *why)
{
	static bool said;
	if (said) return;
	said = true; fprintf(stderr, "xnu-view: %s\n", why);
	SDL_Event q = { .type = gone }; SDL_PushEvent(&q);
}
static void flush(void)
{
	while (queued) {
		ssize_t r = to_socket ? send(to, queue, queued, MSG_DONTWAIT | MSG_NOSIGNAL) : write(to, queue, queued);
		if (r < 0 && errno == EINTR) continue;
		if (r < 0 && errno == EAGAIN) return;
		if (r <= 0) { queued = 0; lost("cannot write to the agent"); return; }
		queued -= (size_t)r; memmove(queue, queue + r, queued);
	}
}
static void tell(uint16_t type, uint16_t code, int32_t value)
{
	struct view_event e = { type, code, value };
	if (queued + sizeof(e) > sizeof(queue)) { lost("macOS's side does not read any more"); return; }
	memcpy(queue + queued, &e, sizeof(e)); queued += sizeof(e);
	flush();
}
static void key(uint16_t code, bool on)
{
	if (down[code] == on) return;
	down[code] = on; tell(1, code, on); tell(0, 0, 0);
}
static void release_all(void) { for (uint16_t i = 0; i < 0x300; i++) key(i, false); }

static bool get(void *p, size_t n)
{
	char *c = p;
	while (n) { ssize_t r = read(from, c, n); if (r <= 0) return false; c += r; n -= (size_t)r; }
	return true;
}

static int SDLCALL reader(void *unused)
{
	(void)unused;
	struct view_band b; char *lz = NULL; size_t cap = 0; uint32_t a = UINT32_MAX, z = 0;
	SDL_Event e = { .type = wake };
	while (get(&b, sizeof(b)) && b.magic == VIEW_MAGIC && b.width && b.height && b.width <= 16384 && b.height <= 16384) {
		if (b.width != fw || b.height != fh) {
			SDL_LockMutex(lock);
			free(frame); frame = calloc(b.height, (size_t)b.width * 4); fw = b.width; fh = b.height;
			SDL_UnlockMutex(lock);
			if (!frame) break;
			a = 0; z = fh;
		}
		if (!b.rows) {
			SDL_LockMutex(lock);
			if (!fresh) { y0 = a; y1 = z; } else { y0 = SDL_min(y0, a); y1 = SDL_max(y1, z); }
			if (!shown || sw != fw || sh != fh) { free(shown); shown = malloc((size_t)fw * fh * 4); sw = fw; sh = fh; y0 = 0; y1 = fh; }
			if (shown && y0 < y1) memcpy(shown + (size_t)y0 * fw * 4, frame + (size_t)y0 * fw * 4, (size_t)(y1 - y0) * fw * 4);
			fresh = 1;
			SDL_UnlockMutex(lock);
			a = UINT32_MAX; z = 0;
			SDL_PushEvent(&e);
			continue;
		}
		size_t raw = (size_t)b.rows * fw * 4;
		if (b.y >= fh || b.rows > fh - b.y || b.size > (size_t)LZ4_compressBound((int)raw)) break;
		if (b.size == raw) {
			if (!get(frame + (size_t)b.y * fw * 4, raw)) break;
			a = SDL_min(a, b.y); z = SDL_max(z, b.y + b.rows);
			continue;
		}
		if (b.size > cap) { free(lz); lz = malloc(cap = b.size); if (!lz) break; }
		if (!get(lz, b.size)) break;
		if (LZ4_decompress_safe(lz, (char *)frame + (size_t)b.y * fw * 4, (int)b.size, (int)raw) != (int)raw) break;
		a = SDL_min(a, b.y); z = SDL_max(z, b.y + b.rows);
	}
	e.type = gone; SDL_PushEvent(&e);
	return 0;
}

int main(int argc, char **argv)
{
	const char *title = "macOS"; bool fixed = false, full = false; int i = 1, listener = -1; unsigned cid = 0;
	for (; i < argc && strcmp(argv[i], "--"); i++) {
		if (!strcmp(argv[i], "--title") && i + 1 < argc) title = argv[++i];
		else if (!strcmp(argv[i], "--fixed")) fixed = true;
		else if (!strcmp(argv[i], "--fullscreen")) full = true;
		else if (!strcmp(argv[i], "--vsock") && i + 1 < argc) cid = (unsigned)atoi(argv[++i]);
		else { fprintf(stderr, "xnu-view: %s?\n", argv[i]); return 2; }
	}
	if (++i >= argc) { fprintf(stderr, "usage: xnu-view [--title T] [--fixed] [--fullscreen] [--vsock CID] -- AGENT_COMMAND...\n"); return 2; }
	char port[16] = "0";
	if (cid) {
		struct sockaddr_vm a = { .svm_family = AF_VSOCK, .svm_cid = VMADDR_CID_ANY, .svm_port = VMADDR_PORT_ANY };
		socklen_t n = sizeof(a); uint64_t room = 64 << 20;
		listener = socket(AF_VSOCK, SOCK_STREAM, 0);
		if (listener < 0 || bind(listener, (struct sockaddr *)&a, n) || listen(listener, 1) || getsockname(listener, (struct sockaddr *)&a, &n)) {
			perror("vsock"); return 1;
		}
		setsockopt(listener, AF_VSOCK, SO_VM_SOCKETS_BUFFER_MAX_SIZE, &room, sizeof(room));
		setsockopt(listener, AF_VSOCK, SO_VM_SOCKETS_BUFFER_SIZE, &room, sizeof(room));
		snprintf(port, sizeof(port), "%u", a.svm_port);
	}
	for (int k = i; k < argc; k++) {	/* PORT in the command */
		char *at = strstr(argv[k], "PORT"), *s;
		if (at && asprintf(&s, "%.*s%s%s", (int)(at - argv[k]), argv[k], port, at + 4) > 0) argv[k] = s;
	}
	int in[2], out[2];
	if (pipe(in) || pipe(out)) { perror("pipe"); return 1; }
	pid_t child = fork();
	if (!child) {
		dup2(in[0], 0); dup2(out[1], 1); close(in[0]); close(in[1]); close(out[0]); close(out[1]);
		execvp(argv[i], argv + i); perror(argv[i]); _exit(127);
	}
	close(in[0]); close(out[1]); to = in[1]; from = out[0];
	signal(SIGPIPE, SIG_IGN);
	int alive = to;		/* the agent's standard input: it ends when this closes */
	if (cid) {
		struct pollfd p[2] = { { listener, POLLIN, 0 }, { from, POLLIN, 0 } };
		struct sockaddr_vm a; int c = -1;
		while (c < 0) {
			socklen_t n = sizeof(a);
			if (poll(p, 2, 15000) <= 0 || p[1].revents) { fprintf(stderr, "xnu-view: the agent did not connect\n"); return 1; }
			c = accept(listener, (struct sockaddr *)&a, &n);
			if (c >= 0 && a.svm_cid != cid) { close(c); c = -1; }	/* not the guest */
		}
		close(listener); from = to = c; to_socket = true;
	}
	if (!to_socket) fcntl(to, F_SETFL, fcntl(to, F_GETFL) | O_NONBLOCK);
	SDL_SetAppMetadata("macOS", NULL, "xnu-view");
	SDL_SetHint(SDL_HINT_MOUSE_FOCUS_CLICKTHROUGH, "1");
	if (!SDL_Init(SDL_INIT_VIDEO)) { fprintf(stderr, "SDL: %s\n", SDL_GetError()); return 1; }
	wake = SDL_RegisterEvents(2); gone = wake + 1; lock = SDL_CreateMutex();
	SDL_Window *win; SDL_Renderer *ren;
	if (!SDL_CreateWindowAndRenderer(title, 1280, 800, SDL_WINDOW_RESIZABLE | SDL_WINDOW_HIGH_PIXEL_DENSITY | (full ? SDL_WINDOW_FULLSCREEN : 0), &win, &ren)) {
		fprintf(stderr, "SDL: %s\n", SDL_GetError()); return 1;
	}
	SDL_SetWindowMinimumSize(win, 640, 480);
	SDL_SetRenderVSync(ren, 1);
	SDL_DetachThread(SDL_CreateThread(reader, "reader", NULL));
	SDL_Texture *tex = NULL; int tw = 0, th = 0, frames = 0; bool grab = false, quit = false;
	Uint64 resized = SDL_GetTicks(), last = resized; int asked_w = 0, asked_h = 0; float rx = 0, ry = 0;
	const bool stats = getenv("XNU_VIEW_STATS") != NULL;
	SDL_FRect at = { 0 };
	while (!quit) {
		SDL_Event e; bool draw = false; int n = 0;
		if (!SDL_WaitEventTimeout(&e, 100)) e.type = SDL_EVENT_FIRST;
		do {
			if (e.type == wake) { draw = true; n++; }
			else if (e.type == gone) { fprintf(stderr, "xnu-view: the connection ended\n"); quit = true; }
			else switch (e.type) {
			case SDL_EVENT_QUIT: quit = true; break;
			case SDL_EVENT_WINDOW_EXPOSED: draw = true; break;
			case SDL_EVENT_WINDOW_PIXEL_SIZE_CHANGED: resized = SDL_GetTicks(); draw = true; break;
			case SDL_EVENT_WINDOW_FOCUS_LOST:
				release_all(); grab = false; SDL_SetWindowKeyboardGrab(win, false); break;
			case SDL_EVENT_KEY_DOWN: case SDL_EVENT_KEY_UP:
				if (e.key.repeat) break;	/* macOS repeats them itself */
				if (e.key.down && e.key.scancode == SDL_SCANCODE_G && (e.key.mod & SDL_KMOD_CTRL) && (e.key.mod & SDL_KMOD_ALT)) {
					release_all(); grab = !grab; SDL_SetWindowKeyboardGrab(win, grab); break;
				}
				if (e.key.down && e.key.scancode == SDL_SCANCODE_Q && (e.key.mod & SDL_KMOD_CTRL) && (e.key.mod & SDL_KMOD_ALT)) {
					quit = true; break;
				}
				if (e.key.down && e.key.scancode == SDL_SCANCODE_F && (e.key.mod & SDL_KMOD_CTRL) && (e.key.mod & SDL_KMOD_ALT)) {
					release_all(); SDL_SetWindowFullscreen(win, !(SDL_GetWindowFlags(win) & SDL_WINDOW_FULLSCREEN)); break;
				}
				for (size_t k = 0; k < SDL_arraysize(keymap); k++)
					if (keymap[k].s == e.key.scancode) { key(keymap[k].e, e.key.down); break; }
				break;
			case SDL_EVENT_MOUSE_MOTION:
				if (at.w <= 0) break;
				{
					float d = SDL_GetWindowPixelDensity(win);
					float x = SDL_clamp((e.motion.x * d - at.x) / at.w, 0, 1), y = SDL_clamp((e.motion.y * d - at.y) / at.h, 0, 1);
					tell(3, 0, (int32_t)(x * 32767)); tell(3, 1, (int32_t)(y * 32767)); tell(0, 0, 0);
				}
				break;
			case SDL_EVENT_MOUSE_BUTTON_DOWN: case SDL_EVENT_MOUSE_BUTTON_UP:
				if (e.button.button <= 3) key(e.button.button == 1 ? 0x110 : e.button.button == 3 ? 0x111 : 0x112, e.button.down);
				break;
			case SDL_EVENT_MOUSE_WHEEL:		/* 40 pixels a notch, 3 units a pixel; down and right are positive */
				rx += e.wheel.x * 120; ry -= e.wheel.y * 120;
				{
					int x = (int)rx, y = (int)ry; rx -= (float)x; ry -= (float)y;
					if (x) tell(2, 0x0c, x);
					if (y) tell(2, 0x0b, y);
					if (x || y) tell(0, 0, 0);
				}
				break;
			}
		} while (SDL_PollEvent(&e));
		flush();
		int pw, ph; SDL_GetWindowSizeInPixels(win, &pw, &ph);
		pw &= ~1; ph &= ~1;
		if (!fixed && sw && SDL_GetTicks() - resized > MODE_DELAY && (pw != asked_w || ph != asked_h)) {
			int density = SDL_GetWindowPixelDensity(win) >= 1.5f ? 2 : 1;
			asked_w = pw; asked_h = ph;
			tell(VIEW_MODE, (uint16_t)pw, ph | density << 16);
		}
		if (draw) {
			SDL_LockMutex(lock);
			if (shown && fresh) {
				if (!tex || tw != (int)sw || th != (int)sh) {
					if (tex) SDL_DestroyTexture(tex);
					tw = (int)sw; th = (int)sh; y0 = 0; y1 = sh;
					tex = SDL_CreateTexture(ren, SDL_PIXELFORMAT_XRGB8888, SDL_TEXTUREACCESS_STREAMING, tw, th);
				}
				if (y0 < y1) {
					SDL_Rect r = { 0, (int)y0, tw, (int)(y1 - y0) };
					SDL_UpdateTexture(tex, &r, shown + (size_t)y0 * sw * 4, tw * 4);
				}
				fresh = 0;
			}
			SDL_UnlockMutex(lock);
			for (; n; n--) { tell(VIEW_ACK, 0, 0); frames++; }
			SDL_SetRenderDrawColor(ren, 0, 0, 0, 255); SDL_RenderClear(ren);
			if (tex) {
				int ow, oh; SDL_GetRenderOutputSize(ren, &ow, &oh);
				float s = SDL_min((float)ow / (float)tw, (float)oh / (float)th);
				if (s > 0.99f && s < 1.01f) s = 1;
				at.w = (float)tw * s; at.h = (float)th * s; at.x = SDL_floorf(((float)ow - at.w) / 2); at.y = SDL_floorf(((float)oh - at.h) / 2);
				SDL_RenderTexture(ren, tex, NULL, &at);
			}
			SDL_RenderPresent(ren);
		}
		if (stats && SDL_GetTicks() - last >= 1000) {
			if (frames) fprintf(stderr, "%d frames/s, %dx%d in %dx%d\n", frames, tw, th, pw, ph);
			frames = 0; last = SDL_GetTicks();
		}
	}
	release_all();
	close(to);
	if (alive != to) close(alive);
	SDL_Quit();
	kill(child, SIGTERM); waitpid(child, NULL, 0);
	return 0;
}
