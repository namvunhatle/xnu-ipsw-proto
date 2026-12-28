#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# In the hosted macOS (tests/surface-align-run.sh sends it there): can memory of an IOSurface of each cache mode be copied when a row is
# not a multiple of 16 bytes? Bus error: it is mapped as device memory (docs/findings.md).
cat > /tmp/sa.js <<'J'
function run(a) {
  ObjC.import('Foundation'); ObjC.import('IOSurface');
  ObjC.bindFunction('malloc', ['void *', ['unsigned long']]);
  ObjC.bindFunction('memcpy', ['void *', ['void *', 'void *', 'unsigned long']]);
  var p = {IOSurfaceWidth: 1085, IOSurfaceHeight: 16, IOSurfaceBytesPerElement: 4, IOSurfaceBytesPerRow: 4352,
           IOSurfaceAllocSize: 69632, IOSurfacePixelFormat: 1111970369};
  if (a[0] != 'none') p.IOSurfaceCacheMode = parseInt(a[0]);
  var s = $.IOSurface.alloc.initWithProperties($(p));
  if (s.isNil()) return 'no surface';
  s.lockWithOptionsSeed(0, null);
  $.memcpy($.malloc(8192), s.baseAddress, 4340);
  return 'ok';
}
J
for m in none 0 256 512 768 1024 1280 1536 1792; do
  { o=$(osascript -l JavaScript /tmp/sa.js $m 2>&1); echo "mode $m: exit $? $o" > /tmp/sa.$m; } &
done
wait
cat /tmp/sa.[0-9n]*
# the way of a program: a Metal layer's drawable, of a width that is a multiple of 4 pixels and of one that is not, for a layer
# that is only drawn to (the default) and one that is also read
cat > /tmp/sl.js <<'J'
function run(a) {
  ObjC.import('Metal'); ObjC.import('QuartzCore'); ObjC.import('IOSurface');
  ObjC.bindFunction('MTLCreateSystemDefaultDevice', ['id', []]);
  var l = $.CAMetalLayer.layer; l.device = $.MTLCreateSystemDefaultDevice(); l.framebufferOnly = a[1] == '1';
  l.drawableSize = {width: parseInt(a[0]), height: 718};
  var d = l.nextDrawable; if (d.isNil()) return 'no drawable';
  return 'ok ' + d.texture.width;
}
J
for w in "1088 0" "1085 0" "1088 1" "1085 1"; do
  { o=$(osascript -l JavaScript /tmp/sl.js $w 2>/dev/null); echo "layer $w: exit $? $o" > "/tmp/sl.$w"; } &
done
wait
cat /tmp/sl.[0-9]*
