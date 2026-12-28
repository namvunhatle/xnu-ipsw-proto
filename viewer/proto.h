/* SPDX-License-Identifier: GPL-2.0-only */
/* Between xnu-view (host) and xnu-view-agent (guest), over the standard input and output of an ssh command, or over
 * vsock: then the agent, started through ssh all the same, connects to the port of the host it is told. */
#include <stdint.h>
#define VIEW_MAGIC 0x57564e58u		/* "XNVW" */
struct view_band {			/* agent -> viewer; size bytes follow: the rows, in LZ4 when they are fewer */
	uint32_t magic, width, height;	/* of the display's mode */
	uint32_t y, rows, size;		/* rows == 0: the frame is whole, show it (and answer VIEW_ACK) */
};
struct view_event { uint16_t type, code; int32_t value; };	/* viewer -> agent: Linux evdev records, and these types: */
#define VIEW_ACK 0xff00			/* a frame was taken */
#define VIEW_MODE 0xff01		/* code: width, value: height | density << 16 */
