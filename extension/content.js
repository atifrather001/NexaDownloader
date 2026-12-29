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

  // The page as a playlist or channel, if it is one on YouTube. The app decides
  // the same way (Playlists.swift). "RD" lists are endless mixes.
  function playlistPage() {
    if (window !== window.top || !/(^|\.)youtube\.com$/.test(location.hostname)) return null;
    const list = new URLSearchParams(location.search).get("list");
    const hasList = list && (!list.startsWith("RD") || list.startsWith("RDCLAK"));
    if (hasList && location.pathname === "/playlist") return "playlist";
    if (hasList && location.pathname === "/watch") return "video";
    return /^\/(@[^/]+|(channel|c|user)\/[^/]+)/.test(location.pathname) ? "channel" : null;
  }

  // ---- The menu under a Nexa button -------------------------------------

  const MENU_CSS = `
    :host { all: initial; }
    .menu { position: fixed; width: min(290px, calc(100vw - 16px)); box-sizing: border-box; pointer-events: auto;
      display: flex; flex-direction: column; overflow: hidden; background: #fff; color: #1b1b1b;
      border: 1px solid #c8ccd1; border-radius: 8px; box-shadow: 0 6px 24px rgba(0,0,0,.35);
      font: 13px/1.35 -apple-system, BlinkMacSystemFont, sans-serif; }
    .head { display: flex; align-items: center; gap: 8px; padding: 8px 6px 8px 12px; border-bottom: 1px solid #e3e6e9; }
    .title { flex: 1; font-weight: 600; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
    button { font: inherit; color: inherit; background: none; border: 0; cursor: pointer; }
    button:focus-visible, select:focus-visible { outline: 2px solid #0078d4; outline-offset: -2px; }
    .close { width: 24px; height: 24px; border-radius: 4px; font-size: 16px; line-height: 1; }
    .close:hover { background: #e8ebee; }
    .list { overflow-y: auto; padding: 4px 0; }
    .row { display: flex; align-items: baseline; gap: 8px; width: 100%; padding: 7px 12px; text-align: left; }
    .row:hover, .row:focus-visible { background: #0078d4; color: #fff; }
    .label { font-weight: 600; }
    .detail { flex: 1; opacity: .7; font-size: 12px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
    .size { font-size: 12px; font-variant-numeric: tabular-nums; }
    .foot { display: flex; flex-wrap: wrap; align-items: center; gap: 8px; padding: 8px 12px; border-top: 1px solid #e3e6e9; }
    select { flex: 1; min-width: 0; font: inherit; color: inherit; background: #fff; border: 1px solid #c8ccd1; border-radius: 4px; padding: 2px; }
    .foot span { flex: none; }
    .foot input { flex: 1 0 100%; box-sizing: border-box; font: inherit; font-size: 12px; color: inherit; background: none; border: 1px solid #c8ccd1; border-radius: 4px; padding: 2px; }
    .foot .wide { flex: 1; }
    .note { padding: 8px 12px; font-size: 12px; opacity: .75; border-top: 1px solid #e3e6e9; }
    .warn { opacity: 1; color: #9a5b00; }
    .body { padding: 12px; overflow-y: auto; overflow-wrap: anywhere; }
    .error { color: #b3261e; }
    .track { height: 6px; margin: 8px 0; border-radius: 3px; overflow: hidden; background: #e3e6e9; }
    .bar { height: 100%; width: 0; background: #0078d4; transition: width .3s; }
    .wait .bar { width: 30%; animation: slide 1.2s infinite ease-in-out; }
    @keyframes slide { from { margin-left: -30%; } to { margin-left: 100%; } }
    .actions { display: flex; justify-content: flex-end; gap: 8px; margin-top: 8px; }
    .action { padding: 4px 10px; border: 1px solid #c8ccd1; border-radius: 5px; }
    .action:hover { background: #eef1f4; }
    @media (prefers-color-scheme: dark) {
      .menu { color-scheme: dark; background: #26282b; color: #eceef0; border-color: #4a4e53; }
      .head, .foot { border-color: #3a3d41; }
      .note { border-color: #3a3d41; }
      .warn { color: #ffb74d; }
      select, .foot input { background: #323539; border-color: #4a4e53; }
      .close:hover, .action:hover { background: #3a3d41; }
      .action { border-color: #5a5f65; }
      .track { background: #45494e; }
      .error { color: #ff8a80; }
    }
    @media (prefers-reduced-motion: reduce) { .wait .bar { animation: none; width: 100%; opacity: .5; } .bar { transition: none; } }
  `;

  // Built without innerHTML: sites such as YouTube forbid it.
  function el(tag, className, text) {
    const node = document.createElement(tag);
    if (className) node.className = className;
    if (text !== undefined) node.textContent = text;
    return node;
  }

  function formatBytes(bytes) {
    if (!bytes) return "";
    const units = ["B", "KB", "MB", "GB"];
    let i = 0;
    while (bytes >= 1000 && i < units.length - 1) { bytes /= 1000; i++; }
    return bytes.toFixed(bytes < 10 && i > 1 ? 1 : 0) + " " + units[i];
  }

  function selector(name, options) {
    const select = el("select");
    select.setAttribute("aria-label", name);
    for (const o of options) select.append(new Option(o.label, o.id));
    const row = el("div", "foot");
    row.append(el("span", "", name), select);
    return { row, select };
  }

  // Now, or at a set time. value() is in seconds since 1970, or undefined for now.
  function startSelector() {
    const { row, select } = selector("Start", [{ id: "", label: "Now" }, { id: "at", label: "At a set time" }]);
    const time = el("input");
    time.type = "datetime-local";
    time.setAttribute("aria-label", "Start time");
    const next = new Date();
    if (next.getHours() >= 2) next.setDate(next.getDate() + 1);
    next.setHours(2, 0, 0, 0);
    const two = (n) => String(n).padStart(2, "0");
    time.value = `${next.getFullYear()}-${two(next.getMonth() + 1)}-${two(next.getDate())}T02:00`;
    select.addEventListener("change", () => {
      if (select.value) row.append(time); else time.remove();
    });
    return { row, value: () => {
      const seconds = Math.floor(new Date(time.value).getTime() / 1000);
      return select.value && seconds * 1000 > Date.now() ? seconds : undefined;
    } };
  }

  function startText(seconds) {
    const date = new Date(seconds * 1000);
    const day = date.toDateString() === new Date().toDateString() ? "today"
      : date.toLocaleDateString(undefined, { weekday: "long", month: "short", day: "numeric" });
    return `Starts ${day} at ${date.toLocaleTimeString(undefined, { hour: "numeric", minute: "2-digit" })}. ` +
      "Keep NexaDownloader open and the Mac awake.";
  }

  // Safari stops the background script while a menu is open, so there every
  // request is a message of its own instead of part of one connection.
  const SAFARI = chrome.runtime.getURL("").startsWith("safari-web-extension:");

  async function requestInSafari(message, isClosed) {
    // Reading the formats takes a while: ask again until they are ready.
    if (message.action === "formats" || message.action === "list") message = { ...message, token: Date.now() + "-" + Math.random() };
    while (!isClosed()) {
      const response = await chrome.runtime.sendMessage(message);
      if (!response) return { ok: false, message: "NexaDownloader did not answer. Try again." };
      if (!response.pending) return response;
      await new Promise((resolve) => setTimeout(resolve, 500));
    }
  }

  let openMenu = null;

  class Menu {
    constructor(anchor) {
      if (openMenu) openMenu.giveWay();
      openMenu = this;
      this.anchor = anchor;
      this.anchorRect = anchor.getBoundingClientRect();
      this.waiting = []; // resolvers of unanswered requests, oldest first
      this.host = el("div");
      const root = this.host.attachShadow({ mode: "open" });
      const sheet = new CSSStyleSheet();
      sheet.replaceSync(MENU_CSS);
      root.adoptedStyleSheets = [sheet];
      this.box = el("div", "menu");
      this.box.setAttribute("role", "dialog");
      this.box.setAttribute("aria-label", "NexaDownloader");
      root.appendChild(this.box);
      // Keep clicks and shortcuts from reaching the page's player.
      for (const type of ["click", "dblclick", "mousedown", "mouseup", "pointerdown", "pointerup", "keyup"]) {
        this.host.addEventListener(type, (e) => e.stopPropagation());
      }
      this.host.addEventListener("keydown", (e) => {
        if (e.key === "Escape") this.close();
        e.stopPropagation();
      });
      overlayLayer.appendChild(this.host);
    }

    request(message) {
      const outdated = { ok: false, message: "Reload this page to use the updated NexaDownloader extension." };
      if (SAFARI) return requestInSafari(message, () => this.closed).catch(() => outdated);
      return new Promise((resolve) => {
        if (this.closed) return;
        try {
          if (!this.port) {
            this.port = chrome.runtime.connect({ name: "nexa" });
            this.port.onMessage.addListener((response) => {
              if (response.closed) {
                this.port = null;
                this.waiting.splice(0).forEach((done) => done(response));
              } else {
                const done = this.waiting.shift();
                if (done) done(response);
              }
            });
          }
          this.waiting.push(resolve);
          this.port.postMessage(message);
        } catch (_) {
          // The extension was updated after this page was opened.
          resolve(outdated);
        }
      });
    }

    close() {
      this.closed = true;
      clearTimeout(this.timer);
      if (this.port) this.port.disconnect();
      this.host.remove();
      if (openMenu === this) openMenu = null;
    }

    // Another menu opens. A one-click download that is still looking up the video
    // carries on out of sight; anything else ends here.
    giveWay() {
      if (!this.preparing) return this.close();
      this.host.remove();
      openMenu = null;
    }

    place() {
      // The preview of a video can end, and its button go, while its download goes on.
      const gone = !this.anchor.isConnected || this.anchor.style.display === "none";
      if (!this.anchor.isConnected && !this.oneClick) return this.close();
      if (!gone) this.anchorRect = this.anchor.getBoundingClientRect();
      const a = this.anchorRect;
      const below = window.innerHeight - a.bottom - 12;
      const above = a.top - 12;
      const up = below < 200 && above > below;
      this.box.style.maxHeight = Math.max(Math.min(up ? above : below, 460), 100) + "px";
      this.box.style.left = Math.max(Math.min(a.right, window.innerWidth - 8) - 290, 8) + "px";
      this.box.style.top = up ? "auto" : a.bottom + 4 + "px";
      this.box.style.bottom = up ? window.innerHeight - a.top + 4 + "px" : "auto";
    }

    show(title, ...parts) {
      const head = el("div", "head");
      const name = el("div", "title", title);
      name.title = title;
      const close = el("button", "close", "×");
      close.setAttribute("aria-label", "Close");
      close.addEventListener("click", () => this.close());
      head.append(name, close);
      this.box.replaceChildren(head, ...parts);
      this.place();
    }

    showError(message) {
      this.busy = this.preparing = false;
      if (openMenu !== this) {
        if (openMenu) return this.close();
        overlayLayer.appendChild(this.host);
        openMenu = this;
      }
      this.show(this.name || "NexaDownloader", el("div", "body error", message));
    }

    showWaiting(text, ...more) {
      const body = el("div", "body wait", text);
      const track = el("div", "track");
      track.appendChild(el("div", "bar"));
      body.append(track, ...more);
      this.show(this.name || document.title || "Video", body);
    }

    playlistButton() {
      const row = el("div", "foot");
      const button = el("button", "action wide", "Whole playlist…");
      button.addEventListener("click", () => {
        this.close(); // also stops reading this video's formats
        new Menu(this.anchor).choosePlaylist();
      });
      row.append(button);
      return row;
    }

    // Every video of the playlist or channel, up to the chosen quality.
    async choosePlaylist() {
      this.showWaiting("Reading the list of videos… A large channel can take a minute or two.");
      const info = await this.request({ action: "list", url: pageUrl() });
      if (this.closed) return;
      if (!info.ok) return this.showError(info.message);

      const parts = [], start = startSelector();
      let section = null;
      if (info.sections.length > 1) {
        section = selector("Videos", info.sections);
        parts.push(section.row);
      } else {
        parts.push(el("div", "foot", info.sections[0].label));
      }
      const list = el("div", "list");
      for (const quality of info.qualities) {
        const row = el("button", "row");
        row.append(el("span", "label", quality.label));
        row.addEventListener("click", async () => {
          const startAt = start.value();
          this.showWaiting("Adding the videos…");
          const added = await this.request({
            action: "playlist", list: info.list, quality: quality.id, startAt,
            section: (section && section.select.value) || undefined
          });
          if (this.closed) return;
          if (!added.ok) return this.showError(added.message);
          this.show(info.title, el("div", "body", startAt ? startText(startAt)
            : "Added to NexaDownloader. The videos download one after the other, in a folder named after this list."));
        });
        list.appendChild(row);
      }
      parts.push(start.row, list, el("div", "note", info.pace));
      if (info.warning) parts.push(el("div", "note warn", info.warning));
      this.show(info.title, ...parts);
    }

    async chooseFormat(page) {
      this.showWaiting("Finding available qualities…");
      if (playlistPage() === "video") this.box.append(this.playlistButton());

      const info = await this.request({ action: "formats", ...page });
      if (this.closed) return;
      if (!info.ok) return this.showError(info.message);

      const list = el("div", "list");
      const start = startSelector();
      const subtitles = el("select");
      for (const option of info.options) {
        const row = el("button", "row");
        row.append(el("span", "label", option.label), el("span", "detail", option.detail),
                   el("span", "size", formatBytes(option.size)));
        row.addEventListener("click", () => this.download({
          url: info.url, referrer: info.referrer, title: info.title, fixedTitle: info.fixedTitle,
          format: option.format, suffix: option.suffix, hasVideo: option.hasVideo, size: option.size,
          subtitle: subtitles.value || undefined, startAt: start.value()
        }, info.title));
        list.appendChild(row);
      }
      const parts = [list];
      if (info.subtitles.length) {
        subtitles.setAttribute("aria-label", "Subtitles");
        subtitles.append(new Option("No subtitles", ""));
        for (const s of info.subtitles) subtitles.append(new Option(s.label, s.id));
        const foot = el("div", "foot");
        foot.append(el("span", "", "Subtitles"), subtitles);
        parts.push(foot);
      }
      parts.push(start.row);
      if (playlistPage() === "video") parts.push(this.playlistButton());
      this.show(info.title, ...parts);
    }

    // Small players: no list to choose from, the best quality starts at once.
    async downloadBest(page) {
      this.oneClick = this.busy = this.preparing = true;
      this.name = page.title;
      this.showWaiting("Finding the best quality…");
      const info = await this.request({ action: "formats", ...page });
      if (this.closed) return;
      if (!info.ok) return this.showError(info.message);
      const best = info.options.find((o) => o.hasVideo) || info.options[0]; // listed best first
      await this.download({
        url: info.url, referrer: info.referrer, title: info.title, fixedTitle: info.fixedTitle,
        format: best.format, suffix: best.suffix, hasVideo: best.hasVideo, size: best.size
      }, info.title + " · " + best.label);
    }

    async download(message, name) {
      this.busy = true; // a click elsewhere no longer closes the menu
      const body = el("div", "body wait");
      const text = el("div", "", "Starting…");
      const track = el("div", "track");
      const bar = el("div", "bar");
      track.appendChild(bar);
      const actions = el("div", "actions");
      const cancel = el("button", "action", "Cancel");
      actions.appendChild(cancel);
      body.append(text, track, actions);
      this.show(name, body);

      const started = await this.request({ action: "download", ...message });
      if (this.closed) return;
      if (!started.ok) return this.showError(started.message);
      this.preparing = false;
      if (openMenu !== this) return this.close(); // the app has it now
      const id = started.id;
      cancel.addEventListener("click", async () => {
        cancel.disabled = true;
        await this.request({ action: "cancel", id });
        this.close();
      });

      let missing = 0, last = null;
      const poll = async () => {
        const s = await this.request({ action: "status", id });
        if (this.closed) return;
        if (!s.ok) return this.showError(s.message);
        if (s.status === "failed" && !message.format && /^This link is a web page/.test(s.error)) {
          this.busy = false;
          return this.chooseFormat({ url: message.url, referrer: message.referrer, title: document.title, media: currentStream() });
        }
        if (s.status === "failed") return this.showError(s.error || "The download failed.");
        if (s.status === "unknown" && ++missing > 20) {
          return this.showError("NexaDownloader did not start the download. Open the app and try again.");
        }
        if (s.status === "scheduled") {
          this.busy = false;
          return this.show(name, el("div", "body", startText(message.startAt)));
        }
        if (s.status === "completed") {
          this.busy = false;
          const done = el("div", "body", "Download complete · " + formatBytes(s.totalBytes));
          const row = el("div", "actions");
          const reveal = el("button", "action", "Show in Finder");
          reveal.addEventListener("click", async () => {
            const r = await this.request({ action: "reveal", id });
            if (r.ok) this.close(); else this.showError(r.message);
          });
          row.appendChild(reveal);
          done.appendChild(row);
          return this.show(s.filename || name, done);
        }

        const now = Date.now();
        const known = s.status === "downloading" && s.totalBytes > 0;
        body.classList.toggle("wait", !known && s.status !== "paused");
        bar.style.width = known ? Math.min(100, 100 * s.downloadedBytes / s.totalBytes) + "%" : "";
        if (s.status === "downloading") {
          const speed = last && s.downloadedBytes > last.bytes
            ? " · " + formatBytes((s.downloadedBytes - last.bytes) * 1000 / (now - last.time)) + "/s" : "";
          text.textContent = (formatBytes(s.downloadedBytes) || "0 B") +
            (known ? " of " + formatBytes(s.totalBytes) : "") + speed;
          last = { bytes: s.downloadedBytes, time: now };
        } else {
          text.textContent = { merging: "Finishing…", paused: "Paused in NexaDownloader" }[s.status] || "Connecting…";
        }
        this.timer = setTimeout(poll, 1000);
      };
      poll();
    }
  }

  // Clicking elsewhere closes the menu, unless it is showing a download.
  document.addEventListener("pointerdown", (e) => {
    if (!openMenu || openMenu.busy) return;
    const path = e.composedPath();
    if (!path.includes(openMenu.anchor) && !path.includes(openMenu.host)) openMenu.close();
  }, { passive: true, capture: true });

  // A file the browser can point to directly: start at once and show progress.
  function downloadFile(anchor, url, kind) {
    let name = new URL(url).pathname.split("/").pop();
    try { name = decodeURIComponent(name); } catch (_) {}
    name = name || document.title || "File";
    new Menu(anchor).download({ url, kind, referrer: pageUrl(), title: document.title, segments: 8 },
                              kind === "video" ? document.title || name : name);
  }

  // A page whose video comes in several qualities: let the user pick one.
  function downloadPage(anchor, media, url) {
    new Menu(anchor).chooseFormat({
      url,
      media: media, // stream the page is playing, for sites yt-dlp doesn't know
      referrer: pageReferrer(),
      title: document.title
    });
  }

  // Inside an embedded player, the page around it is what the site expects.
  function pageReferrer() {
    return window !== window.top ? document.referrer : pageUrl();
  }

  function toggleMenu(anchor, open) {
    if (openMenu && openMenu.anchor === anchor) openMenu.close();
    else open();
  }

  // ---- Which video a player shows ---------------------------------------

  const ON_YOUTUBE = /(^|\.)youtube\.com$/.test(location.hostname);

  function parentOf(node) {
    return node.parentElement || (node.getRootNode() instanceof ShadowRoot ? node.getRootNode().host : null);
  }

  // The link a preview belongs to: around the video, or a cover laid over it.
  function previewLink(video) {
    const here = pageUrl().split("#")[0];
    const site = (host) => host.split(".").slice(-2).join(".");
    const leadsElsewhere = (a) => /^https?:$/.test(a.protocol) && site(a.hostname) === site(location.hostname) &&
      a.href.split("#")[0] !== here;
    for (let node = parentOf(video); node; node = parentOf(node)) {
      if (node.localName === "a" && node.href && leadsElsewhere(node)) return node;
    }
    const r = video.getBoundingClientRect();
    for (const node of document.elementsFromPoint(r.x + r.width / 2, r.y + r.height / 2)) {
      if (node === video) break; // what follows lies behind the video
      const a = node.closest("a[href]");
      if (!a || !leadsElsewhere(a)) continue;
      const c = a.getBoundingClientRect();
      const covers = Math.min(c.right, r.right) - Math.max(c.left, r.left) >= r.width * 0.8 &&
        Math.min(c.bottom, r.bottom) - Math.max(c.top, r.top) >= r.height * 0.8;
      if (covers && c.width * c.height <= r.width * r.height * 2) return a;
    }
    return null;
  }

  // The address of a post in a feed, whose page shows many videos.
  function postUrl(video) {
    for (let node = parentOf(video); node; node = parentOf(node)) {
      if (node.localName === "shreddit-post" && node.getAttribute("permalink")) {
        return new URL(node.getAttribute("permalink"), location.href).href;
      }
      if (node.localName === "article" && /(^|\.)(x|twitter)\.com$/.test(location.hostname)) {
        const time = node.querySelector('a[href*="/status/"] time');
        if (time) return time.closest("a").href;
      }
    }
    return null;
  }

  // { url, title, oneClick }: the page of the video in this player, which on
  // previews, miniplayers and feeds is not the page being viewed.
  function describe(video) {
    const link = previewLink(video);
    if (link) {
      const title = (link.getAttribute("aria-label") || link.title || link.textContent || "").trim().slice(0, 150);
      return { url: link.href, title: title || document.title, oneClick: true, preview: true };
    }
    if (ON_YOUTUBE && window === window.top && !/^\/(watch|shorts|live|embed|clip)\b/.test(location.pathname)) {
      video.dispatchEvent(new CustomEvent("nexa-video-id", { bubbles: true })); // answered by youtube.js
      const player = video.closest(".html5-video-player");
      const id = player && player.dataset.nexaVideoId;
      return { url: id ? "https://www.youtube.com/watch?v=" + id : null, title: document.title, oneClick: true };
    }
    const r = video.getBoundingClientRect();
    return { url: postUrl(video) || pageUrl(), title: document.title, oneClick: r.width * r.height < 520 * 293 };
  }

  function downloadVideo(btn, about) {
    const src = about.src;
    // Blob/MSE sources (YouTube etc.) are not direct files: hand the
    // page URL to the app so yt-dlp can resolve the real formats.
    const web = /^https?:/i.test(src);
    const direct = web && !/\.(m3u8|mpd)(\?|#|$)/i.test(src);
    if (direct && !about.preview) return downloadFile(btn, src, "video");
    if (!about.url) {
      return new Menu(btn).showError("Could not tell which video this is. Open the video's page and try again.");
    }
    // Next to other videos, a stream the page loaded may not be this video's.
    const media = web ? src : about.url === pageUrl() ? currentStream() : undefined;
    if (!about.oneClick) return downloadPage(btn, media, about.url);
    new Menu(btn).downloadBest({ url: about.url, media, referrer: pageReferrer(), title: about.title, preview: about.preview });
  }

  // Sites end a preview as soon as the pointer leaves it, also when it moves onto
  // our button. So the button under the pointer stays, and remembers its video.
  let held = null; // { btn, about }

  function hold(btn, video) {
    const about = { ...describe(video), src: video.currentSrc || video.src || "" };
    btn.title = about.oneClick ? "Download this video in the best quality with NexaDownloader"
      : "Download this video with NexaDownloader";
    held = { btn, about };
  }

  // Runs before the site hears that the pointer has left the video.
  window.addEventListener("pointerout", (e) => {
    if (held && e.target === held.btn) {
      held = null;
      schedulePosition();
    }
    for (const [video, btn] of videoButtons) {
      if (btn === e.relatedTarget && btn !== e.target) hold(btn, video);
    }
  }, { passive: true, capture: true });

  // One fixed overlay layer that never affects page layout.
  const overlayLayer = document.createElement("div");
  overlayLayer.id = "nexa-overlay-layer";
  overlayLayer.style.cssText =
    "position:fixed;inset:0;pointer-events:none;z-index:2147483647;";
  const mountTarget = document.body || document.documentElement;
  if (!mountTarget) return;

  // Playlist and channel pages have no video to put a button on.
  let listButton = null;
  function updateListButton() {
    const page = playlistPage();
    const label = page === "playlist" ? "Nexa · Playlist" : page === "channel" ? "Nexa · Channel" : null;
    if (!label || document.fullscreenElement) {
      if (listButton) listButton.remove();
      listButton = null;
      return;
    }
    if (!listButton) {
      listButton = createFloatingButton(() => toggleMenu(listButton, () => new Menu(listButton).choosePlaylist()));
      listButton.style.top = "68px";
      listButton.style.right = "24px";
      overlayLayer.appendChild(listButton);
    }
    if (listButton.textContent !== label) {
      listButton.textContent = label;
      listButton.title = "Download this " + page + " with NexaDownloader";
    }
  }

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
        if (btn && !(held && held.btn === btn)) btn.style.display = "none";
        return;
      }
      if (!btn) {
        btn = createFloatingButton(() => {
          if (!held || held.btn !== btn) hold(btn, video); // reached without a pointer
          const about = held.about;
          const menu = openMenu && openMenu.anchor === btn ? openMenu : null;
          // One <video> can preview many videos in turn: only its own menu is toggled.
          if (menu && menu.source === about.url) {
            if (!menu.preparing) menu.close(); // a double click must not cancel
            return;
          }
          downloadVideo(btn, about);
          if (openMenu) openMenu.source = about.url;
        });
        overlayLayer.appendChild(btn);
        videoButtons.set(video, btn);
      }
      btn.style.display = "block";
      const bw = btn.offsetWidth || 64;
      btn.style.top = Math.max(rect.top + 8, 8) + "px";
      btn.style.left = Math.max(rect.left + rect.width - bw - 8, 8) + "px";
    });
    if (openMenu) openMenu.place();
  }

  function schedulePosition() {
    if (rafScheduled) return;
    rafScheduled = true;
    requestAnimationFrame(positionButtons);
  }

  // Remove buttons for videos that were removed from the page (SPA navigation).
  function cleanup() {
    videos = collectVideos(document, []);
    updateListButton();
    for (const [video, btn] of videoButtons) {
      if (!video.isConnected && !(held && held.btn === btn)) {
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
        toggleMenu(btn, () => downloadFile(btn, a.href, "link"));
      });
      a.insertAdjacentElement("afterend", btn);
    },
    { passive: true }
  );

  // Throttled listeners; cheap on any site.
  window.addEventListener("scroll", schedulePosition, { passive: true, capture: true });
  window.addEventListener("wheel", () => { held = null; }, { passive: true, capture: true });
  // Shown again with Back: the menu's connection ended when the page was left.
  window.addEventListener("pageshow", (e) => { if (e.persisted && openMenu) openMenu.close(); });
  window.addEventListener("resize", schedulePosition, { passive: true });
  window.addEventListener("pointerover", schedulePosition, { passive: true });

  mountTarget.appendChild(overlayLayer);

  // Light periodic sync (also catches dynamically inserted players/SPA nav).
  cleanup();
  setInterval(cleanup, 2000);
})();
