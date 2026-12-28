// background.js
// Receives download requests from the content script and forwards them to the
// NexaDownloader native messaging host, which launches the Mac app via
// nexadownload://download?url=...

const HOST = "com.nexadownloader.host";

chrome.runtime.onMessage.addListener((msg, sender, sendResponse) => {
  if (msg.action !== "download") return;

  try {
    const port = chrome.nativeMessaging.connect(HOST);
    let responded = false;

    port.onMessage.addListener((resp) => {
      if (responded) return;
      responded = true;
      sendResponse({ ok: resp.ok, message: resp.message });
      port.disconnect();
    });

    port.onDisconnect.addListener(() => {
      if (!responded) {
        responded = true;
        sendResponse({ ok: false, message: "Native host disconnected" });
      }
    });

    port.postMessage(msg);
  } catch (e) {
    sendResponse({ ok: false, message: e.message });
  }

  return true; // keep the message channel open for the async response
});
