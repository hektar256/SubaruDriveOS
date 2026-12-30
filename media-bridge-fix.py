#!/usr/bin/env python3
"""Apply the native now-playing delivery fix to the freshly extracted UI archive."""
from pathlib import Path
import sys

root = Path(sys.argv[1]).resolve()
main = root / "android/app/src/main/java/com/subaruimpreza/headunit/MainActivity.kt"
web = root / "src/engine/MediaPlaybackContext.tsx"

if not main.is_file() or not web.is_file():
    raise SystemExit("Media bridge source files were not found in the extracted project")

s = main.read_text()
replacements = [
    (
        'evaluateOnUi("if (window.__onAndroidNowPlaying) { window.__onAndroidNowPlaying($json); }")',
        'dispatchNowPlaying(json)',
        3,
    ),
    (
        'evaluateOnUi("if (window.__onAndroidNowPlaying) { window.__onAndroidNowPlaying({title:\'\',isPlaying:false,isVideo:false}); }")',
        'dispatchNowPlaying(null)',
        2,
    ),
    (
        'evaluateOnUi("if (window.__onAndroidNowPlaying) { window.__onAndroidNowPlaying($fallback); }")',
        'dispatchNowPlaying(fallback.toString())',
        1,
    ),
]
for old, new, expected in replacements:
    count = s.count(old)
    if count != expected:
        raise SystemExit(f"Expected {expected} occurrences of native callback, found {count}: {old}")
    s = s.replace(old, new)

anchor = '    private fun evaluateOnUi(script: String) {'
helper = '''    /**
     * Deliver native media metadata even when Android reports it before React has
     * mounted its callback. The latest payload is queued in the page and replayed
     * as soon as MediaPlaybackProvider registers its listener.
     */
    private fun dispatchNowPlaying(payloadJson: String?) {
        val safeJson = payloadJson ?: """{"title":"","isPlaying":false,"isVideo":false}"""
        evaluateOnUi(
            """(function(payload) {
                if (typeof window.__onAndroidNowPlaying === "function") {
                    window.__onAndroidNowPlaying(payload);
                } else {
                    window.__pendingAndroidNowPlaying = payload;
                }
            })($safeJson);"""
        )
    }

'''
if s.count(anchor) != 1:
    raise SystemExit("Could not find unique evaluateOnUi insertion point")
s = s.replace(anchor, helper + anchor)
main.write_text(s)

w = web.read_text()
old_empty = '''      if (!payload.title.trim() && !payload.isPlaying) {
        setNativePayload(null);
        return;
      }'''
new_empty = '''      if (!payload.title.trim() && !payload.isPlaying) {
        // Some Android 10 media providers briefly publish empty metadata while
        // audio continues. Keep the last real track until playback actually stops.
        if (isNativeMusicActive()) {
          setNativePayload((prev) => (prev ? { ...prev, isPlaying: true } : prev));
        } else {
          setNativePayload(null);
        }
        return;
      }'''
if w.count(old_empty) != 1:
    raise SystemExit("Could not find unique empty-metadata handler")
w = w.replace(old_empty, new_empty)

anchor = '''    };

    window.__onAndroidAudioData = (payload: AndroidAudioDataPayload) => {'''
replacement = '''    };

    // Replay metadata Android queued before React mounted this callback.
    const pendingWindow = window as Window & {
      __pendingAndroidNowPlaying?: NowPlayingPayload;
    };
    const pendingPayload = pendingWindow.__pendingAndroidNowPlaying;
    if (pendingPayload) {
      delete pendingWindow.__pendingAndroidNowPlaying;
      window.__onAndroidNowPlaying(pendingPayload);
    }

    window.__onAndroidAudioData = (payload: AndroidAudioDataPayload) => {'''
if w.count(anchor) != 1:
    raise SystemExit("Could not find unique callback registration point")
w = w.replace(anchor, replacement)
web.write_text(w)

print("Applied queued native media metadata delivery and transient-empty-state protection.")

# Temporary deep-inspection diagnostics: print the exact media bridge sources
# from the selected ZIP so service registration and React mapping can be checked.
for rel in [
    "android/app/src/main/AndroidManifest.xml",
    "android/app/src/main/java/com/subaruimpreza/headunit/MediaNotificationListener.kt",
    "android/app/src/main/java/com/subaruimpreza/headunit/MainActivity.kt",
    "src/engine/MediaPlaybackContext.tsx",
    "src/components/NowPlayingWidget.tsx",
]:
    p = root / rel
    print("\\n===== DEEP MEDIA INSPECTION: " + rel + " =====")
    print(p.read_text() if p.is_file() else "MISSING FILE")
