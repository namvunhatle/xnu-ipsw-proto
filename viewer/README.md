# The hosted macOS in a window

```sh
viewer/macos.sh Dia            # starts the guest, macOS and the application as needed, and opens the window
viewer/macos.sh stop           # shuts macOS and the guest down (closing the window does not)
viewer/macos.sh install Dia    # entries in the desktop's launcher: macOS, Dia
viewer/view.sh                 # only the window
```

- The display takes the window's size, in pixels. macOS draws at 2x only when there is room (full screen on a 14" MacBook Pro is).
- It opens as an ordinary window, and the desktop keeps its shortcuts. **Ctrl+Alt+G** gives them to macOS (Super is Command) until
  you press it again or leave the window; **Ctrl+Alt+F** is full screen and back; **Ctrl+Alt+Q** closes the window.
- If the guest stops reading, the window stays usable, and closes itself once too much input is waiting.
- No sound, no shared clipboard.

It needs SDL3 and lz4 with their headers, and a C compiler. `xnu-view-agent` runs in the guest as root, reads the display that
`xnu.ko` writes to `FB_DUMP`, and sends the rows that changed over vsock, or over ssh in LZ4 where `/dev/vhost-vsock` cannot be
used. Dragging a window at 3024x1964 gave 46-47 frames a second over vsock (the dump makes 48) and about 19 over ssh.
