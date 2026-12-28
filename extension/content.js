// content.js
// Injects a floating "Nexa" download button over video elements on any site.
// Clicking sends the page/video URL to the NexaDownloader Mac app (via the
// native-messaging host), which opens a format-picker window (resolutions
// high→low, audio, SRT subtitles) and starts the download.

(function () {
  const ADDED = "data-nexa-btn";
  const POLL_MS = 1500;

  function pageUrl() {
    try { return location.href; } catch { return ""; }
  }

  function createButton(onClick) {
    const btn = document.createElement("button");
    btn.textContent = "Nexa";
    btn.title = "Download this video with NexaDownloader";
    btn.style.cssText =
      "position:absolute;z-index:2147483647;background:#0078d4;color:#fff;border:none;" +
      "border-radius:6px;padding:6px 10px;font-size:12px;font-weight:600;" +
      "cursor:pointer;box-shadow:0 2px 8px rgba(0,0,0,0.3);" +
      "white-space:nowrap;line-height:1;";
    btn.onclick = (e) => {
      e.preventDefault();
      e.stopImmediatePropagation();
      onClick();
    };
    return btn;
  }

  function placeButton(btn, video) {
    const rect = video.getBoundingClientRect();
    if (rect.width < 80 || rect.height < 60) return; // too small to matter
    btn.style.top = (rect.top + window.scrollY + 8) + "px";
    btn.style.left = (rect.left + window.scrollX + rect.width - btn.offsetWidth - 8) + "px";
    btn.style.position = "absolute";
  }

  function attach(video) {
    if (video.dataset[ADDED]) return;
    const existing = video.closest(".nexa-video-wrapper")?.querySelector(".nexa-btn");
    if (existing) return;

    const wrapper = document.createElement("div");
    wrapper.className = "nexa-video-wrapper";
    wrapper.style.position = "relative";
    wrapper.style.display = "inline-block";

    // Wrap the video so we can absolutely position the button over it.
    const parent = video.parentNode;
    if (parent) {
      parent.insertBefore(wrapper, video);
      wrapper.appendChild(video);
    }

    const btn = createButton(() => {
      const url = video.currentSrc || video.src || pageUrl();
      chrome.runtime.sendMessage({
        action: "download",
        url: url,
        referrer: pageUrl(),
        title: document.title,
        segments: 8
      });
    });
    btn.className = "nexa-btn";
    btn.dataset[ADDED] = "1";
    wrapper.appendChild(btn);

    // Reposition on layout changes.
    const ro = new ResizeObserver(() => placeButton(btn, video));
    ro.observe(video);
    // Also re-place on scroll.
    window.addEventListener("scroll", () => placeButton(btn, video), { passive: true });

    placeButton(btn, video);
  }

  // Also add a small "Nexa" button next to direct downloadable file links.
  const FILE_EXT_RE = /\.(mp4|mov|mkv|avi|webm|mp3|wav|aac|flac|m4a|zip|dmg|pkg|pdf|epub|rar|7z|tar|gz|iso|docx|xlsx|pptx|apk)(\?|#|$)/i;

  function isDownloadableFileLink(a) {
    try {
      const u = new URL(a.href, location.href);
      if (u.protocol !== "http:" && u.protocol !== "https:") return false;
      return FILE_EXT_RE.test(decodeURIComponent(u.pathname));
    } catch {
      return false;
    }
  }

  function attachLinkButton(a) {
    if (a.dataset.nexaLinkBtn) return;
    if (!isDownloadableFileLink(a)) return;
    a.dataset.nexaLinkBtn = "1";
    const btn = createButton(() => {
      chrome.runtime.sendMessage({
        action: "download",
        url: a.href,
        referrer: pageUrl(),
        title: document.title,
        segments: 8
      });
    });
    btn.title = "Download this file with NexaDownloader";
    btn.style.position = "static";
    btn.style.marginLeft = "6px";
    btn.style.padding = "2px 6px";
    btn.style.fontSize = "11px";
    btn.style.verticalAlign = "middle";
    a.insertAdjacentElement("afterend", btn);
  }

  function scan() {
    document.querySelectorAll("video").forEach(attach);
    document.querySelectorAll("a[href]").forEach(attachLinkButton);
    // Also hook into common players that inject their own video tags dynamically.
  }

  scan();
  setInterval(scan, POLL_MS);
  new MutationObserver(scan).observe(document.documentElement, {
    childList: true,
    subtree: true
  });
})();
