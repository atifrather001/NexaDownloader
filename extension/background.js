// background.js
// Connects a page's Nexa menu to the NexaDownloader native messaging host.
// One host process serves one menu and ends when the menu or the page closes.
// Every request gets exactly one answer, in order; problems such as a missing
// app are answered as { ok: false, message }.

const HOST = "com.nexadownloader.host";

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
  page.onDisconnect.addListener(() => native.disconnect());

  page.onMessage.addListener((request) => {
    const message = { ...request };
    if (message.action === "formats" || (message.action === "download" && !message.format)) {
      // The tab's title: an embedded player's own title is rarely useful.
      const tab = page.sender.tab;
      message.title = (tab && tab.title) || message.title;
    }
    if (message.action === "download") message.id = crypto.randomUUID();
    native.postMessage(message);
  });
});
