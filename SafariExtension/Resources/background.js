/* SaneBar Safari Web Extension — MV3 background service worker.
 * Bridges the native Swift container app (App Group + iCloud KVS) and Safari tabs.
 * Zero remote network calls; fail-closed Kids Lock enforcement on every popup mutation.
 */
import "./lib/engine.js";

const ext = typeof browser !== "undefined" ? browser : chrome;
const Engine = globalThis.SaneBarEngine;
const STORAGE_KEY = "sanebarSettings";
const NATIVE_APP_ID = "com.sanebar.app";

async function loadCachedSettings() {
  const stored = await ext.storage.local.get(STORAGE_KEY);
  return Engine.normalizeSettings(stored ? stored[STORAGE_KEY] : null);
}

async function syncFromNativeApp() {
  try {
    if (ext.runtime && typeof ext.runtime.sendNativeMessage === "function") {
      const nativeReply = await ext.runtime.sendNativeMessage(NATIVE_APP_ID, { type: "getSettings" });
      if (nativeReply && nativeReply.settings) {
        const normalized = Engine.normalizeSettings(nativeReply.settings);
        await ext.storage.local.set({ [STORAGE_KEY]: normalized });
        return { settings: normalized, isPro: nativeReply.isPro === true };
      }
    }
  } catch {
    // Native app bridge unavailable in standalone test or before first launch; use cache
  }
  return { settings: await loadCachedSettings(), isPro: false };
}

async function pushToNativeApp(settings) {
  try {
    if (ext.runtime && typeof ext.runtime.sendNativeMessage === "function") {
      return await ext.runtime.sendNativeMessage(NATIVE_APP_ID, { type: "setSettings", settings });
    }
  } catch {
    // Bridge unavailable: nothing was saved
  }
  return null;
}

ext.runtime.onInstalled.addListener(() => {
  syncFromNativeApp();
});

// Each start of this worker (the extension switched on, Safari opened) messages the app,
// which is how the app's setup guide learns the extension is on.
syncFromNativeApp();

ext.runtime.onMessage.addListener((message, _sender, sendResponse) => {
  if (!message || typeof message !== "object") return false;

  if (message.type === "getSettings") {
    syncFromNativeApp()
      .then((current) => sendResponse({ ok: true, ...current }))
      .catch(() => sendResponse({ ok: false, settings: Engine.normalizeSettings(null) }));
    return true;
  }

  if (message.type === "updateSettings") {
    syncFromNativeApp()
      .then(async ({ settings: current, isPro }) => {
        const gate = Engine.canMutateSettings(current, { unlockedByNativeApp: false });
        if (!gate.allowed) {
          sendResponse({ ok: false, locked: true, error: gate.reason, settings: current, isPro });
          return;
        }
        const next = Engine.normalizeSettings(message.settings);
        // Popup can never toggle Kids Lock itself; only the native app with PIN can.
        next.kidsLock.enabled = current.kidsLock.enabled;
        const nativeReply = await pushToNativeApp(next);
        // The app holds the Pro and Kids Lock checks, so without its clear yes nothing changes here either.
        if (nativeReply?.ok !== true) {
          const refused = nativeReply?.ok === false && nativeReply.settings;
          const authoritative = Engine.normalizeSettings(refused || current);
          await ext.storage.local.set({ [STORAGE_KEY]: authoritative });
          sendResponse({
            ok: false,
            locked: Boolean(nativeReply?.locked),
            error: nativeReply?.error || (nativeReply?.locked ? "Kids Lock is active." : "Could not save settings."),
            settings: authoritative,
            isPro
          });
          return;
        }
        const persisted = Engine.normalizeSettings(nativeReply.settings || next);
        await ext.storage.local.set({ [STORAGE_KEY]: persisted });
        sendResponse({ ok: true, settings: persisted, isPro });
      })
      .catch((err) => sendResponse({ ok: false, error: String(err) }));
    return true;
  }

  return false;
});
