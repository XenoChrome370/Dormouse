// Injected when host-rule activation is enabled in Settings.
(function () {
  if (window.__dormouseSampleExt) return;
  window.__dormouseSampleExt = true;
  console.info("[Dormouse sample-extension] content script with chrome.* polyfill");

  try {
    chrome.runtime.onMessage.addListener((message) => {
      if (message && message.type === "note-saved") {
        console.info("[Dormouse sample-extension] note from popup:", message.note);
      }
    });
    chrome.runtime.sendMessage({
      type: "content-ping",
      href: location.href
    });
  } catch (err) {
    console.warn("[Dormouse sample-extension]", err);
  }
})();
