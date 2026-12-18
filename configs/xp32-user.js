// Recommended Firefox preferences for Windows XP x86.
// Copy to <profile>\user.js (or merge into existing user.js) before starting.
// Based on the REWORK 153.10.0 release notes for XP.

// --- Media ---
// Play MP3 through the bundled ffvpx decoder instead of WMF.
user_pref("media.ffvpx.mp3.enabled", true);
// Reduce H.264 stutter on slower machines (optional, uncomment if needed).
// user_pref("media.rdd-wmf.enabled", false);

// --- WebGL on XP (no GPU process) ---
// Software WebGL via SwiftShader; works in the parent process.
user_pref("webgl.force-enabled", true);
user_pref("webgl.force-swiftshader", true);
user_pref("webgl.allow-in-parent", true);
// If hardware WebGL is broken, you can also try:
// user_pref("webgl.disable-angle", true);

// --- UI ---
// Use non-native context menus if native ones render incorrectly with a theme.
user_pref("browser.display.windows.non_native_menus", 1);

// --- Background network loops on XP ---
// Remote Settings / CFR can keep retrying on XP because of certificate/time
// issues; point Remote Settings to localhost and disable CFR.
user_pref("services.settings.server", "http://127.0.0.1");
user_pref("messaging-system.cfr.enabled", false);
