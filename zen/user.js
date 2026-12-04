// Windows-style middle-click omnidirectional auto-scroll
user_pref("general.autoScroll", true);
user_pref("middlemouse.paste", false);
user_pref("middlemouse.contentLoadURL", false);

// Ensure trackpad pinch-to-zoom and 2-finger horizontal back/forward swipes stay enabled
user_pref("apz.allow_zooming", true);
user_pref("widget.disable-swipe-tracker", false);

// Hardware-accelerated video decoding & compositing on AMD Radeon 780M iGPU (VA-API)
user_pref("gfx.webrender.all", true);
user_pref("media.ffmpeg.vaapi.enabled", true);
user_pref("media.rdd-ffmpeg.enabled", true);
user_pref("media.hardware-video-decoding.force-enabled", true);

// Enable & auto-activate local OS-baked Neko Multi-Link download extension
user_pref("xpinstall.signatures.required", false);
user_pref("extensions.autoDisableScopes", 0);
user_pref("extensions.enabledScopes", 15);
user_pref("extensions.sideloadScopes", 15);
