let shared;

function stop() {
  if (!shared) return;
  const { id, port } = shared;
  shared = undefined;
  port.disconnect();
  chrome.action.setBadgeText({ tabId: id, text: "" }).catch(() => {});
}

chrome.tabs.onRemoved.addListener(id => {
  if (id === shared?.id) stop();
});

chrome.tabs.onUpdated.addListener((id, change, tab) => {
  if (id !== shared?.id || (!change.url && change.status !== "complete")) return;
  if (!tab.url || new URL(tab.url).origin !== shared.origin) stop();
});

chrome.action.onClicked.addListener(tab => {
  const previous = shared?.id;
  stop();
  if (previous === tab.id || !/^https?:\/\//.test(tab.url)) return;
  const port = chrome.runtime.connectNative("dev.pi.local_chrome");
  const session = { id: tab.id, origin: new URL(tab.url).origin, port };
  shared = session;
  port.onDisconnect.addListener(() => {
    if (chrome.runtime.lastError) console.error(chrome.runtime.lastError.message);
    if (shared === session) stop();
  });
  chrome.action.setBadgeText({ tabId: tab.id, text: "ON" });
  port.onMessage.addListener(async request => {
    let reply;
    try {
      reply = await run(session, request);
    } catch (error) {
      reply = { error: error.message };
    }
    if (shared === session) port.postMessage(reply);
  });
});

async function run(session, request) {
  const { id, origin } = session;
  if (request.action === "screenshot") {
    const { windowId } = await chrome.tabs.get(id);
    async function checkTab() {
      const [tab] = await chrome.tabs.query({ windowId, active: true });
      if (tab?.id !== id || !tab.url || new URL(tab.url).origin !== origin) {
        throw new Error("Bring the shared tab to the front.");
      }
    }
    await checkTab();
    const image = await chrome.tabs.captureVisibleTab(windowId, { format: "jpeg", quality: 80 });
    await checkTab();
    return { image: image.split(",")[1] };
  }
  const [frame] = await chrome.scripting.executeScript({
    target: { tabId: id },
    func: interact,
    args: [origin, request],
  });
  return frame.result ?? { error: "Page changed. Read the tab again." };
}

function interact(origin, { action, selector, value }) {
  if (location.origin !== origin) return { error: "Share this origin first." };
  if (action === "read") {
    const controls = [];
    for (const element of document.querySelectorAll("a, button, input, textarea, [role=button], [contenteditable=true]")) {
      if (!element.getClientRects().length || !element.getBoundingClientRect().height) continue;
      const tag = element.localName;
      const path = [];
      for (let node = element; node; node = node.parentElement) {
        if (node.id) {
          path.unshift("#" + CSS.escape(node.id));
          break;
        }
        const position = Array.from(node.parentNode.children).indexOf(node) + 1;
        path.unshift(node.localName + ":nth-child(" + position + ")");
      }
      const label = element.ariaLabel || element.placeholder || element.innerText || element.name || tag;
      controls.push(path.join(">") + " " + label.slice(0, 100));
      if (controls.length === 100) break;
    }
    return { text: document.title + "\n" + document.body.innerText.slice(0, 24000) + "\n" + controls.join("\n") };
  }
  if (action === "scroll" && Number.isFinite(Number(value))) {
    window.scrollBy(0, Number(value));
    return { text: "Scrolled" };
  }
  if (!selector) return { error: "Provide a CSS selector." };
  const matches = document.querySelectorAll(selector);
  if (matches.length !== 1) return { error: "Select exactly one element." };
  const element = matches[0];
  if (!element.getClientRects().length || element.matches(":disabled")) return { error: "Control unavailable." };
  if (action === "click") {
    element.click();
    return { text: "Clicked" };
  }
  if (action !== "fill" || typeof value !== "string") return { error: "Expected fill with a value." };
  element.focus();
  if (element.isContentEditable) element.textContent = value;
  else if (element.matches("textarea, input:not([type=password], [type=file])") && !element.readOnly) element.value = value;
  else return { error: "Select an editable text field." };
  element.dispatchEvent(new Event("input", { bubbles: true }));
  element.dispatchEvent(new Event("change", { bubbles: true }));
  return { text: "Filled" };
}
