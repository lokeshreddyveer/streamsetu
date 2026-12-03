// Prints the window number of the largest on-screen window owned by the process named in argv[0] (the isolated Debug app) whose title contains argv[1] (optional), or nothing when there is none.
ObjC.import('CoreGraphics'); ObjC.import('Foundation');
function run(a) {
  var owner = a[0] || 'REDDY', title = a[1] || '';
  var raw = ObjC.castRefToObject($.CGWindowListCopyWindowInfo($.kCGWindowListOptionOnScreenOnly | $.kCGWindowListExcludeDesktopElements, 0));
  var list = []; for (var k = 0; k < raw.count; k++) list.push(ObjC.deepUnwrap(raw.objectAtIndex(k)));
  var best = null, bestArea = 0;
  for (var i = 0; i < list.length; i++) {
    var w = list[i];
    if (w.kCGWindowOwnerName !== owner || w.kCGWindowLayer !== 0) continue;
    if (title && String(w.kCGWindowName || '').indexOf(title) < 0) continue;
    var area = w.kCGWindowBounds.Width * w.kCGWindowBounds.Height;
    if (area > bestArea) { bestArea = area; best = w; }
  }
  return best ? String(best.kCGWindowNumber) : '';
}
