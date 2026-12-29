// background.js
// Connects a page's Nexa menu to the NexaDownloader native messaging host.
// One host process serves one menu and ends when the menu or the page closes.
// Every request gets exactly one answer, in order; problems such as a missing
// app are answered as { ok: false, message }.

const HOST = "com.nexadownloader.host";

// Adds what only the browser knows about the page.
function prepare(request, tab) {
  const message = { ...request };
  if (message.action === "formats" || (message.action === "download" && !message.format)) {
    // The tab's title: an embedded player's own title is rarely useful. A
    // preview is of another page than the tab's.
    if (!message.preview) message.title = (tab && tab.title) || message.title;
  }
  if (message.action === "download") message.id = crypto.randomUUID();
  return message;
}

chrome.runtime.onConnect.addListener((page) => {
  if (page.name !== "nexa") return;
  const native = chrome.runtime.connectNative(HOST);

  native.onMessage.addListener((response) => page.postMessage(response));
  native.onDisconnect.addListener(() => {
    const error = chrome.runtime.lastError;
    page.postMessage({
      ok: false,
      closed: true,
      message: (error && error.message) || "NexaDownloader stopped responding."
    });
    page.disconnect();
  });
  page.onDisconnect.addListener(() => {
    void chrome.runtime.lastError; // set when the page went into the back/forward cache; Chrome reports it if unread
    native.disconnect();
    useUpdatedFiles();
  });

  page.onMessage.addListener((request) => {
    native.postMessage(prepare(request, page.sender.tab));
  });
});

// Chrome keeps running the version it loaded, also after an update of the app has
// replaced the files. Compare with the files, and load them once they are newer.
async function useUpdatedFiles() {
  try {
    const file = await (await fetch(chrome.runtime.getURL("manifest.json"), { cache: "no-store" })).json();
    if (file.version !== chrome.runtime.getManifest().version) chrome.runtime.reload();
  } catch (_) {} // in the middle of being replaced: next time
}

// Safari has no native host process: each request goes to the extension part of
// NexaDownloader.app and gets one answer.
chrome.runtime.onMessage.addListener((request, sender, sendResponse) => {
  chrome.runtime.sendNativeMessage(HOST, prepare(request, sender.tab), (response) => {
    const error = chrome.runtime.lastError;
    sendResponse(response || { ok: false, message: (error && error.message) || "NexaDownloader stopped responding." });
  });
  return true; // answered later
});
