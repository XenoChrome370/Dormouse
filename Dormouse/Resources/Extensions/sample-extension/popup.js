(async function () {
  const note = document.getElementById("note");
  const status = document.getElementById("status");

  function setStatus(text) {
    status.textContent = text;
  }

  try {
    const stored = await chrome.storage.local.get(["note"]);
    if (stored && stored.note) note.value = stored.note;
  } catch (err) {
    setStatus(String(err));
  }

  document.getElementById("save").addEventListener("click", async () => {
    try {
      await chrome.storage.local.set({ note: note.value });
      setStatus("Saved to chrome.storage.local");
      chrome.runtime.sendMessage({ type: "note-saved", note: note.value });
    } catch (err) {
      setStatus(String(err));
    }
  });

  document.getElementById("tabs").addEventListener("click", async () => {
    try {
      const tabs = await chrome.tabs.query({});
      setStatus(`${tabs.length} tab(s) — active: ${(tabs.find((t) => t.active) || {}).title || "?"}`);
    } catch (err) {
      setStatus(String(err));
    }
  });

  document.getElementById("badge").addEventListener("click", async () => {
    try {
      await chrome.action.setBadgeText({ text: "1" });
      setStatus("Badge set");
    } catch (err) {
      setStatus(String(err));
    }
  });

  chrome.runtime.onMessage.addListener((message) => {
    if (message && message.type === "content-ping") {
      setStatus(`Content script says: ${message.href || "?"}`);
    }
  });
})();
