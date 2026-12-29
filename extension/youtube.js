// youtube.js
// Runs among YouTube's own scripts, the only place that knows which video the
// miniplayer is playing. content.js asks with an event on the <video>, and the
// answer is left on the player before that event returns.
document.addEventListener("nexa-video-id", (event) => {
  const player = event.target.closest(".html5-video-player");
  if (!player || typeof player.getVideoData !== "function") return;
  player.dataset.nexaVideoId = (player.getVideoData() || {}).video_id || "";
});
