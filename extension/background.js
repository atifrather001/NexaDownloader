// background.js
// Receives download requests from content scripts and forwards them to the
// NexaDownloader native messaging host, which launches the Mac app via
// nexadownload://download?url=...
//
// Errors are always reported back to the content script so the page can show
// a toast explaining what went wrong (host not registered, app not installed,
// extension ID mismatch, etc.).

const HOST = "com.nexadownloader.host";

chrome.runtime.onMessage.addListener((msg, sender, sendResponse) => {
  if (!msg || msg.action !== "download") return;

  let responded = false;
  function finish(ok, message) {
    if (responded) return;
    responded = true;
    sendResponse({ ok: ok, message: message });
  }

  try {
    const port = chrome.runtime.connectNative(HOST);

    port.onMessage.addListener((resp) => {
      finish(
        !!(resp && resp.ok),
        (resp && resp.message) || "Sent to NexaDownloader"
      );
      try { port.disconnect(); } catch (_) {}
    });

    port.onDisconnect.addListener(() => {
      const err = chrome.runtime.lastError;
      finish(
        false,
        err
          ? err.message || "Native host disconnected"
          : "Native host disconnected without a response"
      );
    });

    // The tab's title: an embedded player's own title is rarely useful.
    const title = (sender.tab && sender.tab.title) || msg.title;
    port.postMessage({ ...msg, title });
  } catch (e) {
    finish(false, e && e.message ? e.message : String(e));
  }

  return true; // keep the message channel open for the async response
});
