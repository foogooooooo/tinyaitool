(function () {
  var state = {
    config: null,
    context: null,
    messages: [],
    sources: [],
    isStreaming: false,
    streamBuffer: "",
    streamStatus: "idle", // idle | streaming | done | error
    errorMessage: "",
    isPinned: false,
    webSearchOn: false,
    userScrolledUp: false,
    rafPending: false,
    capturedText: "",
    hiddenAt: 0
  };

  // 浮窗因失焦被收起后，未发送的草稿在这段时间内仍算「同一个对话框」
  var DRAFT_KEEP_MS = 2 * 60 * 1000;

  var INPUT_MAX_HEIGHT = 160;

  function autosizeInput() {
    var input = $("promptInput");
    if (!input) return;
    input.style.height = "auto";
    input.style.height = Math.min(input.scrollHeight, INPUT_MAX_HEIGHT) + "px";
    syncHeight();
  }

  function takeInputValue() {
    var input = $("promptInput");
    if (!input) return "";
    var val = input.value;
    input.value = "";
    input.style.height = "auto";
    return val;
  }

  // 选中的文字像粘贴一样直接进输入框，可编辑、回车即发；追加时接在已有内容后面
  function fillInput(text, append) {
    var input = $("promptInput");
    if (!input) return;
    var existing = input.value.replace(/\s+$/, "");
    input.value = (append && existing) ? existing + "\n\n" + text : text;
    autosizeInput();
    input.scrollTop = append ? input.scrollHeight : 0;
  }

  function hasUnsentDraft() {
    var input = $("promptInput");
    var typed = input ? input.value.trim() : "";
    return !!typed || !!(state.context && state.context.imageBase64);
  }

  // 收起不久、还没开始对话、且有草稿 → 继续往这个对话框里加
  function shouldContinueDraft() {
    return state.messages.length === 0 &&
      hasUnsentDraft() &&
      state.hiddenAt > 0 &&
      Date.now() - state.hiddenAt < DRAFT_KEEP_MS;
  }

  function applyCapturedContext(payload) {
    payload = payload || {};
    var text = payload.text ? String(payload.text).trim() : "";
    var append = !!payload.append || shouldContinueDraft();

    if (!append) {
      resetConversation();
      takeInputValue();
      state.context = null;
    }
    if (text) {
      fillInput(text, append);
      state.capturedText = state.capturedText && append ? state.capturedText + "\n\n" + text : text;
    }
    // 只有图片留在附件卡片里（新截图替换旧截图），文字已进输入框
    if (payload.imageBase64) {
      state.context = {
        text: null,
        imageBase64: payload.imageBase64,
        imageMimeType: payload.imageMimeType,
        sourceApp: payload.sourceApp
      };
    }
    renderContext();

    var autoId = payload.autoCommandId;
    if (autoId && state.config) {
      var cmd = state.config.commands.find(function (c) { return c.id === autoId; });
      if (cmd) { runCommand(cmd); return; }
    }
    focusInput();
  }

  function post(type, payload) {
    if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.bridge) {
      window.webkit.messageHandlers.bridge.postMessage({ type: type, payload: payload || {} });
    }
  }

  function $(id) {
    return document.getElementById(id);
  }

  var heightTimer = null;
  function syncHeight() {
    clearTimeout(heightTimer);
    heightTimer = setTimeout(function () {
      var shell = $("shell");
      if (!shell) return;
      var h = Math.ceil(shell.getBoundingClientRect().height);
      post("resizeHeight", { height: h });
    }, 16);
  }

  function applyTheme(theme) {
    document.documentElement.setAttribute("data-theme", theme || "system");
  }

  function updateLamp() {
    var lamp = $("statusLamp");
    if (!lamp) return;
    lamp.className = "status-lamp";
    if (state.streamStatus === "streaming") lamp.classList.add("is-streaming");
    else if (state.streamStatus === "done") lamp.classList.add("is-done");
    else if (state.streamStatus === "error") lamp.classList.add("is-error");
  }

  function renderProfileSelect() {
    var sel = $("profileSelect");
    if (!sel || !state.config) return;
    sel.innerHTML = "";
    state.config.profiles.forEach(function (p) {
      var opt = document.createElement("option");
      opt.value = p.id;
      opt.textContent = p.name + " · " + p.model;
      if (p.id === state.config.activeProfileId) opt.selected = true;
      sel.appendChild(opt);
    });
  }

  function renderContext() {
    var card = $("contextCard");
    var badge = $("contextBadge");
    var textEl = $("contextText");
    var imgWrap = $("contextImageWrap");
    var thumb = $("contextThumb");

    if (!state.context || (!state.context.text && !state.context.imageBase64)) {
      card.classList.add("hidden");
      syncHeight();
      return;
    }

    card.classList.remove("hidden");
    var src = state.context.sourceApp ? " · " + state.context.sourceApp : "";
    if (state.context.imageBase64) {
      badge.textContent = "截图 / 图片上下文" + src;
      textEl.classList.add("hidden");
      imgWrap.classList.remove("hidden");
      thumb.src = "data:" + (state.context.imageMimeType || "image/png") + ";base64," + state.context.imageBase64;
    } else {
      badge.textContent = "已捕获文本" + src;
      imgWrap.classList.add("hidden");
      textEl.classList.remove("hidden");
      textEl.textContent = state.context.text || "";
    }
    syncHeight();
  }

  function renderCommands() {
    var row = $("commandsRow");
    if (!row || !state.config) return;
    row.innerHTML = "";
    state.config.commands.forEach(function (cmd, idx) {
      var btn = document.createElement("button");
      btn.type = "button";
      btn.className = "glass-btn cmd-pill";
      var labelSpan = document.createElement("span");
      labelSpan.textContent = cmd.label;
      btn.appendChild(labelSpan);
      if (idx < 5) {
        var hint = document.createElement("span");
        hint.className = "cmd-shortcut";
        hint.textContent = "⌘" + (idx + 1);
        btn.appendChild(hint);
      }
      btn.addEventListener("click", function () {
        runCommand(cmd);
      });
      row.appendChild(btn);
    });
  }

  function renderChat() {
    var scroll = $("chatScroll");
    var errEl = $("errorBanner");

    if (state.errorMessage) {
      errEl.textContent = state.errorMessage;
      errEl.classList.remove("hidden");
    } else {
      errEl.classList.add("hidden");
    }

    if (state.messages.length === 0) {
      scroll.classList.add("hidden");
      scroll.innerHTML = "";
      syncHeight();
      return;
    }

    scroll.classList.remove("hidden");
    scroll.innerHTML = "";

    state.messages.forEach(function (msg, idx) {
      var card = document.createElement("div");
      card.className = "msg-card" + (msg.role === "user" ? " is-user" : "");

      if (msg.role === "user") {
        if (msg.imageBase64) {
          var img = document.createElement("img");
          img.className = "msg-thumb";
          img.src = "data:" + (msg.imageMimeType || "image/png") + ";base64," + msg.imageBase64;
          card.appendChild(img);
        }
        var label = document.createElement("div");
        label.textContent = msg.displayLabel || msg.text;
        card.appendChild(label);
      } else {
        var body = document.createElement("div");
        body.className = "msg-body";
        body.innerHTML = window.renderMarkdown(msg.text || (state.isStreaming ? "正在思考…" : ""));
        card.appendChild(body);

        body.querySelectorAll(".code-copy").forEach(function (copyBtn) {
          copyBtn.addEventListener("click", function () {
            var codeEl = copyBtn.closest(".code-block").querySelector("pre code");
            if (codeEl) {
              post("copyText", { text: codeEl.textContent });
              copyBtn.textContent = "已复制";
              setTimeout(function () { copyBtn.textContent = "复制"; }, 1200);
            }
          });
        });

        if (idx === state.messages.length - 1 && state.sources.length > 0) {
          var sRow = document.createElement("div");
          sRow.className = "sources-row";
          state.sources.forEach(function (s) {
            var a = document.createElement("a");
            a.className = "source-chip";
            a.href = s.url;
            a.textContent = s.title || s.url;
            a.title = s.url;
            sRow.appendChild(a);
          });
          card.appendChild(sRow);
        }

        if (!state.isStreaming && msg.text) {
          var footer = document.createElement("div");
          footer.className = "msg-footer";

          var copyAll = document.createElement("button");
          copyAll.type = "button";
          copyAll.className = "msg-action";
          copyAll.textContent = "复制回答";
          copyAll.addEventListener("click", function () {
            post("copyText", { text: msg.text });
            copyAll.textContent = "已复制 ✓";
            setTimeout(function () { copyAll.textContent = "复制回答"; }, 1200);
          });
          footer.appendChild(copyAll);
          card.appendChild(footer);
        }
      }
      scroll.appendChild(card);
    });

    if (!state.userScrolledUp) {
      scroll.scrollTop = scroll.scrollHeight;
    }
    syncHeight();
  }

  function updateComposerButton() {
    var btn = $("sendBtn");
    if (!btn) return;
    if (state.isStreaming) {
      btn.textContent = "停止";
      btn.classList.add("is-stop");
    } else {
      btn.textContent = "发送";
      btn.classList.remove("is-stop");
    }
  }

  function runCommand(cmd) {
    if (state.isStreaming) return;
    var useWeb = state.webSearchOn || cmd.autoWebSearch;
    // 输入框里已有内容（比如带入的选中文字）时，指令作用在这段内容上
    var typed = takeInputValue().trim();
    var prompt = typed ? cmd.prompt + "\n\n---\n" + typed : cmd.prompt;
    sendPrompt(prompt, cmd.label, useWeb);
  }

  function sendPrompt(userInstruction, displayLabel, forceWebSearch) {
    var instruction = (userInstruction || "").trim();
    if (!instruction && !state.context) return;
    if (!instruction) instruction = "请解释或分析以上内容。";

    if (!state.config || !state.config.profiles || state.config.profiles.length === 0) {
      state.errorMessage = "请先在主界面「API 与模型」中配置接口。";
      renderChat();
      return;
    }

    var isFirstTurn = state.messages.length === 0;
    var fullText = instruction;
    var imageBase64 = null;
    var imageMime = null;

    if (state.context) {
      if (isFirstTurn && state.context.text) {
        fullText = instruction + "\n\n---\n" + state.context.text;
      }
      // 附件图片跟着下一条发出的消息走（追问时新截的图也能带上），发出后清掉附件卡片
      if (state.context.imageBase64) {
        imageBase64 = state.context.imageBase64;
        imageMime = state.context.imageMimeType || "image/png";
      }
      state.context = null;
      renderContext();
    }

    state.errorMessage = "";
    state.sources = [];
    state.userScrolledUp = false;

    state.messages.push({
      role: "user",
      text: fullText,
      displayLabel: displayLabel || instruction,
      imageBase64: imageBase64,
      imageMimeType: imageMime
    });
    state.messages.push({
      role: "assistant",
      text: ""
    });

    state.isStreaming = true;
    state.streamBuffer = "";
    state.streamStatus = "streaming";
    updateLamp();
    updateComposerButton();
    renderChat();

    var payloadMessages = state.messages.slice(0, -1).map(function (m) {
      return {
        role: m.role,
        text: m.text,
        imageBase64: m.imageBase64 || null,
        imageMimeType: m.imageMimeType || null
      };
    });

    post("ask", {
      profileId: state.config.activeProfileId,
      enableWebSearch: typeof forceWebSearch === "boolean" ? forceWebSearch : state.webSearchOn,
      messages: payloadMessages
    });
  }

  function resetConversation() {
    if (state.isStreaming) {
      post("stopGeneration");
    }
    state.messages = [];
    state.sources = [];
    state.capturedText = "";
    state.isStreaming = false;
    state.streamBuffer = "";
    state.streamStatus = "idle";
    state.errorMessage = "";
    updateLamp();
    updateComposerButton();
    renderChat();
    focusInput();
  }

  function focusInput() {
    var input = $("promptInput");
    if (input) {
      setTimeout(function () {
        input.focus();
        var len = input.value.length;
        input.setSelectionRange(len, len);
      }, 20);
    }
  }

  function saveCurrentTurnToHistory() {
    if (state.messages.length < 2) return;
    var userMsg = state.messages[state.messages.length - 2];
    var assistantMsg = state.messages[state.messages.length - 1];
    if (!assistantMsg || !assistantMsg.text) return;

    var activeProf = state.config && state.config.profiles.find(function (p) {
      return p.id === state.config.activeProfileId;
    });
    var ctxText = state.capturedText || ((state.context && state.context.text) ? state.context.text.trim() : "");
    var preview = ctxText ? (ctxText.length > 160 ? ctxText.slice(0, 160) + "…" : ctxText) : null;

    post("saveHistory", {
      id: "h-" + Date.now(),
      createdAt: Date.now() / 1000,
      question: userMsg.displayLabel || userMsg.text,
      answer: assistantMsg.text,
      contextPreview: preview,
      hasImage: !!userMsg.imageBase64,
      modelName: activeProf ? (activeProf.name + " · " + activeProf.model) : "Unknown"
    });
  }

  window.__tinyai = {
    receive: function (name, payload) {
      switch (name) {
        case "init":
          state.config = payload.config;
          if (state.config && state.config.activeProfileId) {
            var active = state.config.profiles.find(function (p) { return p.id === state.config.activeProfileId; });
            state.webSearchOn = !!(active && active.enableWebSearchByDefault);
          }
          $("webSearchBtn").classList.toggle("is-active", state.webSearchOn);
          applyTheme(state.config.theme);
          renderProfileSelect();
          renderCommands();
          renderContext();
          renderChat();
          syncHeight();
          break;

        case "configUpdated":
          state.config = payload;
          applyTheme(state.config.theme);
          renderProfileSelect();
          renderCommands();
          syncHeight();
          break;

        case "setContext":
          applyCapturedContext(payload);
          break;

        case "panelHidden":
          state.hiddenAt = Date.now();
          break;

        case "openSettings":
          post("openMainWindow", { tab: "api" });
          break;

        case "panelShown":
          focusInput();
          syncHeight();
          break;

        case "streamDelta":
          state.streamBuffer += (payload.delta || "");
          if (!state.rafPending) {
            state.rafPending = true;
            requestAnimationFrame(function () {
              state.rafPending = false;
              var last = state.messages[state.messages.length - 1];
              if (last && last.role === "assistant") {
                last.text = state.streamBuffer;
                renderChat();
              }
            });
          }
          break;

        case "streamSources":
          state.sources = Array.isArray(payload) ? payload : [];
          renderChat();
          break;

        case "streamDone":
          state.isStreaming = false;
          state.streamStatus = "done";
          var lastMsg = state.messages[state.messages.length - 1];
          if (lastMsg && lastMsg.role === "assistant") {
            lastMsg.text = state.streamBuffer;
          }
          updateLamp();
          updateComposerButton();
          renderChat();
          saveCurrentTurnToHistory();
          break;

        case "streamError":
          state.isStreaming = false;
          state.streamStatus = "error";
          state.errorMessage = payload.message || "请求出错";
          if (state.messages.length > 0 && state.messages[state.messages.length - 1].role === "assistant" && !state.messages[state.messages.length - 1].text) {
            state.messages.pop();
          }
          updateLamp();
          updateComposerButton();
          renderChat();
          break;
      }
    }
  };

  document.addEventListener("DOMContentLoaded", function () {
    $("headerBar").addEventListener("mousedown", function (e) {
      if (e.target.closest("button, select, input")) return;
      post("startWindowDrag");
    });

    $("profileSelect").addEventListener("change", function (e) {
      if (!state.config) return;
      state.config.activeProfileId = e.target.value;
      var active = state.config.profiles.find(function (p) { return p.id === e.target.value; });
      state.webSearchOn = !!(active && active.enableWebSearchByDefault);
      $("webSearchBtn").classList.toggle("is-active", state.webSearchOn);
      post("saveConfig", state.config);
    });

    $("webSearchBtn").addEventListener("click", function () {
      state.webSearchOn = !state.webSearchOn;
      $("webSearchBtn").classList.toggle("is-active", state.webSearchOn);
    });

    $("shotBtn").addEventListener("click", function () {
      post("captureScreenshot");
    });

    $("pinBtn").addEventListener("click", function () {
      state.isPinned = !state.isPinned;
      $("pinBtn").classList.toggle("is-active", state.isPinned);
      post("setPinned", { pinned: state.isPinned });
    });

    $("resetBtn").addEventListener("click", resetConversation);

    $("settingsBtn").addEventListener("click", function () {
      post("openMainWindow", { tab: "api" });
    });

    $("clearContextBtn").addEventListener("click", function () {
      state.context = null;
      renderContext();
    });

    var input = $("promptInput");
    input.addEventListener("input", autosizeInput);

    input.addEventListener("keydown", function (e) {
      if (e.key === "Enter" && !e.shiftKey && !e.isComposing) {
        e.preventDefault();
        if (!state.isStreaming) {
          sendPrompt(takeInputValue());
        }
      }
    });

    input.addEventListener("paste", function (e) {
      var items = (e.clipboardData && e.clipboardData.items) || [];
      for (var i = 0; i < items.length; i++) {
        if (items[i].type && items[i].type.indexOf("image/") === 0) {
          e.preventDefault();
          var file = items[i].getAsFile();
          var reader = new FileReader();
          reader.onload = function () {
            var res = String(reader.result || "");
            var parts = res.split(",");
            if (parts.length === 2) {
              state.context = {
                text: null,
                imageBase64: parts[1],
                imageMimeType: file.type || "image/png",
                sourceApp: "剪贴板粘贴"
              };
              renderContext();
            }
          };
          reader.readAsDataURL(file);
          break;
        }
      }
    });

    $("sendBtn").addEventListener("click", function () {
      if (state.isStreaming) {
        post("stopGeneration");
        state.isStreaming = false;
        state.streamStatus = "idle";
        updateLamp();
        updateComposerButton();
      } else {
        sendPrompt(takeInputValue());
      }
    });

    $("chatScroll").addEventListener("scroll", function () {
      var el = $("chatScroll");
      var distFromBottom = el.scrollHeight - el.scrollTop - el.clientHeight;
      state.userScrolledUp = distFromBottom > 60;
    });

    document.addEventListener("keydown", function (e) {
      if (e.key === "Escape") {
        if (state.isStreaming) {
          post("stopGeneration");
          state.isStreaming = false;
          state.streamStatus = "idle";
          updateLamp();
          updateComposerButton();
        } else {
          post("closePanel");
        }
        return;
      }

      if (e.metaKey && !e.shiftKey && !e.altKey && !e.ctrlKey) {
        if (e.key === ",") {
          e.preventDefault();
          post("openMainWindow", { tab: "api" });
          return;
        }
        if (e.key.toLowerCase() === "k") {
          e.preventDefault();
          resetConversation();
          return;
        }
        var num = Number(e.key);
        if (num >= 1 && num <= 5 && state.config && state.config.commands[num - 1]) {
          e.preventDefault();
          runCommand(state.config.commands[num - 1]);
        }
      }
    });

    post("ready");
  });
})();
