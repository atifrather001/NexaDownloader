// content.js
// Lightweight, non-invasive browser integration for NexaDownloader.
//
// Design notes (why this is safe on heavy sites like YouTube):
//  - We NEVER move or re-parent the page's <video> element. It stays exactly
//    where the site put it.
//  - The "Nexa" overlay button lives in a single fixed-position layer we own,
//    repositioned on scroll/resize with requestAnimationFrame throttling.
//  - No full-page scan on every DOM mutation. We use a light interval plus
//    scroll/resize, and detect downloadable links on hover only.

(function () {
  const FILE_EXT_RE =
    /\.(mp4|mov|mkv|avi|webm|mp3|wav|aac|flac|m4a|zip|dmg|pkg|pdf|epub|rar|7z|tar|gz|iso|docx|xlsx|pptx|apk)(\?|#|$)/i;

  function pageUrl() {
    try { return location.href; } catch (_) { return ""; }
  }

  // Players that feed the <video> from script (blob: sources) load a playlist
  // first. Remember those, so the app can use one when it doesn't know the site.
  const STREAM_RE = /\.(m3u8|mpd)(?![a-z0-9])/i;
  const streams = []; // { url, page }, in load order
  try {
    new PerformanceObserver((list) => {
      for (const entry of list.getEntries()) {
        if (!/^https?:/i.test(entry.name) || !STREAM_RE.test(entry.name)) continue;
        if (streams.some((s) => s.url === entry.name && s.page === pageUrl())) continue;
        streams.push({ url: entry.name, page: pageUrl() });
        if (streams.length > 100) streams.shift();
      }
    }).observe({ type: "resource", buffered: true });
  } catch (_) {}

  // The first playlist of a page is normally the one listing every quality.
  function currentStream() {
    const here = streams.find((s) => s.page === pageUrl());
    return (here || streams[streams.length - 1] || {}).url;
  }

  function showToast(text, isError) {
    let toast = document.getElementById("nexa-toast");
    if (!toast) {
      toast = document.createElement("div");
      toast.id = "nexa-toast";
      toast.style.cssText =
        "position:fixed;right:16px;bottom:16px;z-index:2147483647;" +
        "padding:10px 14px;border-radius:8px;color:#fff;font-size:13px;" +
        "font-family:-apple-system,BlinkMacSystemFont,sans-serif;" +
        "box-shadow:0 4px 16px rgba(0,0,0,0.35);max-width:420px;" +
        "transition:opacity .25s ease;pointer-events:none;";
      (document.body || document.documentElement).appendChild(toast);
    }
    toast.textContent = text;
    toast.style.background = isError ? "#b91c1c" : "#166534";
    toast.style.opacity = "1";
    clearTimeout(showToast._timer);
    showToast._timer = setTimeout(() => {
      toast.style.opacity = "0";
    }, 4000);
  }

  function send(url, kind, media) {
    try {
      chrome.runtime.sendMessage(
        {
          action: "download",
          url: url,
          kind: kind, // "link" (file), "video" (direct video file) or "page" (needs yt-dlp)
          media: media, // stream the page is playing, for sites yt-dlp doesn't know
          // Inside an embedded player, the page around it is what the site expects.
          referrer: kind === "page" && window !== window.top ? document.referrer : pageUrl(),
          title: document.title,
          segments: 8
        },
        (response) => {
          const runtimeError = chrome.runtime.lastError;
          if (runtimeError) {
            showToast("NexaDownloader: " + runtimeError.message, true);
            return;
          }
          if (response && response.ok) {
            showToast("Sent to NexaDownloader");
          } else {
            showToast(
              "NexaDownloader: " + ((response && response.message) || "no response"),
              true
            );
          }
        }
      );
    } catch (e) {
      showToast("NexaDownloader: " + (e && e.message ? e.message : String(e)), true);
    }
  }

  // One fixed overlay layer that never affects page layout.
  const overlayLayer = document.createElement("div");
  overlayLayer.id = "nexa-overlay-layer";
  overlayLayer.style.cssText =
    "position:fixed;inset:0;pointer-events:none;z-index:2147483647;";
  const mountTarget = document.body || document.documentElement;
  if (!mountTarget) return;

  function createFloatingButton(onClick) {
    const btn = document.createElement("button");
    btn.textContent = "Nexa";
    btn.title = "Download this video with NexaDownloader";
    btn.style.cssText =
      "position:fixed;pointer-events:auto;background:#0078d4;color:#fff;border:none;" +
      "border-radius:6px;padding:6px 10px;font-size:12px;font-weight:600;" +
      "cursor:pointer;box-shadow:0 2px 8px rgba(0,0,0,0.3);white-space:nowrap;line-height:1;";
    btn.addEventListener("click", (e) => {
      e.preventDefault();
      e.stopImmediatePropagation();
      onClick();
    });
    return btn;
  }

  const videoButtons = new Map(); // HTMLVideoElement -> HTMLButtonElement
  let rafScheduled = false;

  // Videos of the page, including those inside custom elements (shadow DOM).
  let videos = [];
  function collectVideos(root, found) {
    found.push(...root.querySelectorAll("video"));
    for (const el of root.querySelectorAll("*")) {
      if (!el.localName.includes("-")) continue;
      let shadow = el.shadowRoot;
      try { shadow = shadow || chrome.dom.openOrClosedShadowRoot(el); } catch (_) {}
      if (shadow) collectVideos(shadow, found);
    }
    return found;
  }

  function positionButtons() {
    rafScheduled = false;
    const vw = window.innerWidth;
    const vh = window.innerHeight;
    videos.forEach((video) => {
      const rect = video.getBoundingClientRect();
      const visible =
        rect.width >= 160 &&
        rect.height >= 90 &&
        rect.bottom > 0 &&
        rect.right > 0 &&
        rect.top < vh &&
        rect.left < vw;

      let btn = videoButtons.get(video);
      if (!visible) {
        if (btn) btn.style.display = "none";
        return;
      }
      if (!btn) {
        btn = createFloatingButton(() => {
          const src = video.currentSrc || video.src || "";
          // Blob/MSE sources (YouTube etc.) are not direct files: hand the
          // page URL to the app so yt-dlp can resolve the real formats.
          const direct = /^https?:/i.test(src) && !/\.(m3u8|mpd)(\?|#|$)/i.test(src);
          if (direct) send(src, "video");
          else send(pageUrl(), "page", /^https?:/i.test(src) ? src : currentStream());
        });
        overlayLayer.appendChild(btn);
        videoButtons.set(video, btn);
      }
      btn.style.display = "block";
      const bw = btn.offsetWidth || 64;
      btn.style.top = Math.max(rect.top + 8, 8) + "px";
      btn.style.left = Math.max(rect.left + rect.width - bw - 8, 8) + "px";
    });
  }

  function schedulePosition() {
    if (rafScheduled) return;
    rafScheduled = true;
    requestAnimationFrame(positionButtons);
  }

  // Remove buttons for videos that were removed from the page (SPA navigation).
  function cleanup() {
    videos = collectVideos(document, []);
    for (const [video, btn] of videoButtons) {
      if (!video.isConnected) {
        btn.remove();
        videoButtons.delete(video);
      }
    }
    schedulePosition();
  }

  // Detect downloadable file links lazily on hover — no full-page <a> scans.
  document.addEventListener(
    "mouseover",
    (e) => {
      const target = e.target;
      if (!target || !(target instanceof Element)) return;
      const a = target.closest("a[href]");
      if (!a || a.dataset.nexaLinkBtn) return;

      let pathname;
      try {
        const u = new URL(a.href, location.href);
        if (u.protocol !== "http:" && u.protocol !== "https:") return;
        pathname = decodeURIComponent(u.pathname);
      } catch (_) {
        return;
      }
      if (!FILE_EXT_RE.test(pathname)) return;

      a.dataset.nexaLinkBtn = "1";
      const btn = document.createElement("button");
      btn.textContent = "Nexa";
      btn.title = "Download this file with NexaDownloader";
      btn.style.cssText =
        "background:#0078d4;color:#fff;border:none;border-radius:4px;" +
        "padding:2px 6px;font-size:11px;font-weight:600;cursor:pointer;" +
        "margin-left:6px;vertical-align:middle;white-space:nowrap;";
      btn.addEventListener("click", (ev) => {
        ev.preventDefault();
        ev.stopPropagation();
        send(a.href, "link");
      });
      a.insertAdjacentElement("afterend", btn);
    },
    { passive: true }
  );

  // Throttled listeners; cheap on any site.
  window.addEventListener("scroll", schedulePosition, { passive: true, capture: true });
  window.addEventListener("resize", schedulePosition, { passive: true });
  window.addEventListener("pointerover", schedulePosition, { passive: true });

  mountTarget.appendChild(overlayLayer);

  // Light periodic sync (also catches dynamically inserted players/SPA nav).
  cleanup();
  setInterval(cleanup, 2000);
})();
