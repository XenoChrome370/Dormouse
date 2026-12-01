// Only injected when the user enables host-rule activation in Settings.
(function () {
  if (window.__dormouseSampleExt) return;
  window.__dormouseSampleExt = true;
  console.info("[Dormouse sample-extension] content script activated on demand");
})();
