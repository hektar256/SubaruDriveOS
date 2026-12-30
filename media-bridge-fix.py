#!/usr/bin/env python3
"""Patch the native media bridge and require Android's media-notification access."""
from pathlib import Path
import sys

root = Path(sys.argv[1]).resolve()
main = root / "android/app/src/main/java/com/subaruimpreza/headunit/MainActivity.kt"
web = root / "src/engine/MediaPlaybackContext.tsx"
manifest = root / "android/app/src/main/AndroidManifest.xml"

for p in (main, web, manifest):
    if not p.is_file():
        raise SystemExit(f"Required media bridge file is missing: {p}")

manifest_text = manifest.read_text()
if "android.permission.BIND_NOTIFICATION_LISTENER_SERVICE" not in manifest_text or '.MediaNotificationListener' not in manifest_text:
    raise SystemExit("AndroidManifest.xml does not register MediaNotificationListener with BIND_NOTIFICATION_LISTENER_SERVICE")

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
        raise SystemExit(f"Expected {expected} native media callback sites, found {count}")
    s = s.replace(old, new)

# Queue native updates when the WebView/React callback is not ready yet.
anchor = '    private fun evaluateOnUi(script: String) {'
helper = '''    /**
     * Deliver metadata reliably even if Android starts the media listener before
     * React mounts. Keep the newest event in the page until its callback exists.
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

# Notification access is a protected Android special permission, not a runtime
# permission. The app previously checked for it but never guided the user to grant it.
import_anchor = 'import androidx.appcompat.app.AppCompatActivity'
if s.count(import_anchor) != 1:
    raise SystemExit("Could not find AppCompatActivity import")
s = s.replace(import_anchor, 'import androidx.appcompat.app.AlertDialog\n' + import_anchor)

property_anchor = '    private var hasSessionMetadata: Boolean = false'
if s.count(property_anchor) != 1:
    raise SystemExit("Could not find media metadata state property")
s = s.replace(property_anchor, property_anchor + '\n    private var notificationAccessPromptShown: Boolean = false')

method_anchor = '    private fun ensureNotificationListenerBound() {'
method = '''    /**
     * Android does not grant NotificationListenerService access through the normal
     * runtime-permission dialog. Without this explicit user approval, Android hides
     * third-party MediaSessions and media notifications, so song metadata is blank.
     */
    private fun promptNotificationAccessIfNeeded() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.LOLLIPOP_MR1 ||
            systemHelper.hasNotificationListenerAccess() ||
            notificationAccessPromptShown ||
            isFinishing || isDestroyed
        ) return

        notificationAccessPromptShown = true
        AlertDialog.Builder(this)
            .setTitle("Enable song information")
            .setMessage(
                "To show the current song title, artist and album artwork, Android must allow " +
                    "SubaruDriveOS X to access media notifications and active playback sessions. " +
                    "Tap Open settings, select SubaruDriveOS X, and enable Allow notification access. " +
                    "SubaruDriveOS X uses this access for media playback information."
            )
            .setPositiveButton("Open settings") { _, _ ->
                systemHelper.openSystemSettings("notification_listener")
            }
            .setNegativeButton("Not now", null)
            .show()
    }

'''
if s.count(method_anchor) != 1:
    raise SystemExit("Could not find notification listener binding method")
s = s.replace(method_anchor, method + method_anchor)

# Prompt after the dashboard page is ready, and after runtime permission dialogs close.
page_anchor = '                ensureNotificationListenerBound()\n                MediaNotificationListener.instance?.refreshActiveSession()'
if s.count(page_anchor) != 1:
    raise SystemExit("Could not find WebView page-finished media refresh")
s = s.replace(page_anchor, page_anchor + '\n                promptNotificationAccessIfNeeded()')

callback_anchor = '''    private val permissionLauncher = registerForActivityResult(
        ActivityResultContracts.RequestMultiplePermissions()
    ) {
        pushConnectivityUpdate()
        startGpsUpdatesIfPermitted()
        if (systemHelper.hasRecordAudioPermission() && lastIsMusicActive) {
            startGlobalVisualizer()
        }
    }'''
callback_replacement = '''    private val permissionLauncher = registerForActivityResult(
        ActivityResultContracts.RequestMultiplePermissions()
    ) {
        pushConnectivityUpdate()
        startGpsUpdatesIfPermitted()
        if (systemHelper.hasRecordAudioPermission() && lastIsMusicActive) {
            startGlobalVisualizer()
        }
        promptNotificationAccessIfNeeded()
    }'''
if s.count(callback_anchor) != 1:
    raise SystemExit("Could not find runtime permission result callback")
s = s.replace(callback_anchor, callback_replacement)

# When all ordinary runtime permissions are already granted, still show the special
# notification-access prompt. This covers existing installations and later launches.
else_anchor = '''        } else {
            pushConnectivityUpdate()
            startGpsUpdatesIfPermitted()
            if (systemHelper.hasRecordAudioPermission() && lastIsMusicActive) {
                startGlobalVisualizer()
            }
        }
    }'''
else_replacement = '''        } else {
            pushConnectivityUpdate()
            startGpsUpdatesIfPermitted()
            if (systemHelper.hasRecordAudioPermission() && lastIsMusicActive) {
                startGlobalVisualizer()
            }
            promptNotificationAccessIfNeeded()
        }
    }'''
if s.count(else_anchor) != 1:
    raise SystemExit("Could not find completed runtime permission branch")
s = s.replace(else_anchor, else_replacement)

main.write_text(s)

w = web.read_text()
old_empty = '''      if (!payload.title.trim() && !payload.isPlaying) {
        setNativePayload(null);
        return;
      }'''
new_empty = '''      if (!payload.title.trim() && !payload.isPlaying) {
        // Android 10 media providers can briefly emit empty metadata during playback.
        // Retain the last real track while the system audio stream is still active.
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

callback_anchor = '''    };

    window.__onAndroidAudioData = (payload: AndroidAudioDataPayload) => {'''
callback_replacement = '''    };

    // Replay the newest native event if it arrived before React mounted.
    const pendingWindow = window as Window & {
      __pendingAndroidNowPlaying?: NowPlayingPayload;
    };
    const pendingPayload = pendingWindow.__pendingAndroidNowPlaying;
    if (pendingPayload) {
      delete pendingWindow.__pendingAndroidNowPlaying;
      window.__onAndroidNowPlaying(pendingPayload);
    }

    window.__onAndroidAudioData = (payload: AndroidAudioDataPayload) => {'''
if w.count(callback_anchor) != 1:
    raise SystemExit("Could not find unique React callback registration point")
w = w.replace(callback_anchor, callback_replacement)
web.write_text(w)

print("Applied notification-access onboarding, queued native metadata delivery, and transient-empty-state protection.")
