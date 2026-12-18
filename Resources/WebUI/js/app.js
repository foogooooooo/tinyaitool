(function () {
  var state = {
    config: null,
    permissions: { accessibility: false, screenCapture: false },
    context: null,
    messages: [],
    sources: [],
    isStreaming: false,
    streamBuffer: "",
    streamStatus: "idle", // idle | streaming | done | error
    errorMessage: "",
    isPinned: false,
    webSearchOn: false,
    settingsOpen: false,
    settingsTab: "api",
    draftConfig: null,
    editingProfileId: null,
    recordingHotkeyField: null,
    testStatus: "",
    testOk: null,
    userScrolledUp: false,
    rafPending: false
  };

  var CARBON_KEY_MAP = {
    Space: 49, Return: 36, Tab: 48, Escape: 53,
    KeyA: 0, KeyS: 1, KeyD: 2, KeyF: 3, KeyH: 4, KeyG: 5, KeyZ: 6, KeyX: 7,
    KeyC: 8, KeyV: 9, KeyB: 11, KeyQ: 12, KeyW: 13, KeyE: 14, KeyR: 15,
    KeyY: 16, KeyT: 17, Digit1: 18, Digit2: 19, Digit3: 20, Digit4: 21,
    Digit6: 22, Digit5: 23, Equal: 24, Digit9: 25, Digit7: 26, Minus: 27,
    Digit8: 28, Digit0: 29, BracketRight: 30, KeyO: 31, KeyU: 32,
    BracketLeft: 33, KeyI: 34, KeyP: 35, KeyL: 37, KeyJ: 38, Quote: 39,
    KeyK: 40, Semicolon: 41, Backslash: 42, Comma: 43, Slash: 44,
    KeyN: 45, KeyM: 46, Period: 47
  };

  var KEY_LABEL_MAP = {
    Space: "Space", Return: "↩", Tab: "Tab",
    BracketLeft: "[", BracketRight: "]", Semicolon: ";", Quote: "'",
    Comma: ",", Period: ".", Slash: "/", Backslash: "\\", Minus: "-", Equal: "="
  };

  function post(type, payload) {
    if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.bridge) {
      window.webkit.messageHandlers.bridge.postMessage({ type: type, payload: payload || {} });
    }
  }

  function $(id) {
    return document.getElementById(id);
  }

  // Height sync to native NSPanel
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
        card.textContent = msg.displayLabel || msg.text;
      } else {
        var body = document.createElement("div");
        body.className = "msg-body";
        body.innerHTML = window.renderMarkdown(msg.text || (state.isStreaming ? "正在思考…" : ""));
        card.appendChild(body);

        // Bind code block copy buttons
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

        // Citation sources on last assistant message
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
    var promptText = cmd.prompt;
    var useWeb = state.webSearchOn || cmd.autoWebSearch;
    sendPrompt(promptText, cmd.label, useWeb);
  }

  function sendPrompt(userInstruction, displayLabel, forceWebSearch) {
    var instruction = (userInstruction || "").trim();
    if (!instruction && !state.context) return;
    if (!instruction) instruction = "请解释或分析以上内容。";

    if (!state.config || !state.config.profiles || state.config.profiles.length === 0) {
      state.errorMessage = "请先在设置中配置 API。";
      renderChat();
      return;
    }

    var isFirstTurn = state.messages.length === 0;
    var fullText = instruction;
    var imageBase64 = null;
    var imageMime = null;

    if (isFirstTurn && state.context) {
      if (state.context.text) {
        fullText = instruction + "\n\n---\n" + state.context.text;
      }
      if (state.context.imageBase64) {
        imageBase64 = state.context.imageBase64;
        imageMime = state.context.imageMimeType || "image/png";
      }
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
    if (input && !state.settingsOpen) {
      setTimeout(function () { input.focus(); }, 20);
    }
  }

  // Settings UI
  function openSettings(open) {
    state.settingsOpen = open;
    $("mainView").classList.toggle("hidden", open);
    $("settingsView").classList.toggle("hidden", !open);
    $("settingsBtn").classList.toggle("is-active", open);

    if (open && state.config) {
      state.draftConfig = JSON.parse(JSON.stringify(state.config));
      state.editingProfileId = state.draftConfig.activeProfileId;
      state.testStatus = "";
      state.testOk = null;
      post("checkPermissions");
      renderSettings();
    } else {
      focusInput();
    }
    syncHeight();
  }

  function renderSettings() {
    var body = $("settingsBody");
    var cfg = state.draftConfig;
    if (!body || !cfg) return;

    document.querySelectorAll(".tab-btn").forEach(function (btn) {
      btn.classList.toggle("is-active", btn.getAttribute("data-tab") === state.settingsTab);
    });

    body.innerHTML = "";

    if (state.settingsTab === "api") {
      var prof = cfg.profiles.find(function (p) { return p.id === state.editingProfileId; }) || cfg.profiles[0];
      if (!prof) return;
      state.editingProfileId = prof.id;

      var card = document.createElement("div");
      card.className = "settings-card";
      card.innerHTML =
        '<div class="row-between">' +
          '<div class="field" style="flex:1">' +
            '<label>选择或切换配置</label>' +
            '<select id="cfgProfSelect"></select>' +
          "</div>" +
          '<div style="display:flex;gap:6px;padding-top:16px">' +
            '<button type="button" class="glass-btn icon-pill" id="addProfBtn">+ 新增</button>' +
            '<button type="button" class="glass-btn icon-pill" id="delProfBtn">删除</button>' +
          "</div>" +
        "</div>" +
        '<div class="field-row">' +
          '<div class="field"><label>配置名称</label><input id="cfgName" type="text"></div>' +
          '<div class="field"><label>接口类型</label>' +
            '<select id="cfgProvider">' +
              '<option value="gemini">Gemini 原生接口</option>' +
              '<option value="openai">OpenAI 兼容接口</option>' +
            "</select>" +
          "</div>" +
        "</div>" +
        '<div class="field"><label>Base URL</label><input id="cfgBaseURL" type="text" placeholder="https://generativelanguage.googleapis.com/v1beta"></div>' +
        '<div class="field-row">' +
          '<div class="field"><label>API Key（仅存本机）</label><input id="cfgApiKey" type="password" placeholder="粘贴你的 API Key"></div>' +
          '<div class="field"><label>模型名称</label><input id="cfgModel" type="text" placeholder="gemini-2.5-flash"></div>' +
        "</div>" +
        '<div class="row-between">' +
          '<label style="font-size:11.5px;display:flex;align-items:center;gap:6px;cursor:pointer">' +
            '<input id="cfgDefaultSearch" type="checkbox"> 默认开启联网搜索（仅 Gemini）' +
          "</label>" +
          '<button type="button" class="glass-btn icon-pill" id="testConnBtn">测试连接</button>' +
        "</div>" +
        '<div id="testResultMsg" class="status-msg"></div>';
      body.appendChild(card);

      var sel = $("cfgProfSelect");
      cfg.profiles.forEach(function (p) {
        var opt = document.createElement("option");
        opt.value = p.id;
        opt.textContent = p.name;
        if (p.id === prof.id) opt.selected = true;
        sel.appendChild(opt);
      });

      $("cfgName").value = prof.name;
      $("cfgProvider").value = prof.provider;
      $("cfgBaseURL").value = prof.baseURL;
      $("cfgApiKey").value = prof.apiKey;
      $("cfgModel").value = prof.model;
      $("cfgDefaultSearch").checked = !!prof.enableWebSearchByDefault;

      var testMsg = $("testResultMsg");
      if (state.testStatus) {
        testMsg.textContent = state.testStatus;
        testMsg.className = "status-msg " + (state.testOk ? "is-ok" : "is-err");
      }

      sel.addEventListener("change", function () {
        state.editingProfileId = sel.value;
        cfg.activeProfileId = sel.value;
        state.testStatus = "";
        renderSettings();
      });

      $("addProfBtn").addEventListener("click", function () {
        var newId = "custom-" + Date.now();
        cfg.profiles.push({
          id: newId,
          name: "自定义接口",
          provider: "openai",
          baseURL: "https://api.openai.com/v1",
          apiKey: "",
          model: "gpt-4o-mini",
          enableWebSearchByDefault: false
        });
        state.editingProfileId = newId;
        cfg.activeProfileId = newId;
        renderSettings();
      });

      $("delProfBtn").addEventListener("click", function () {
        if (cfg.profiles.length <= 1) return;
        cfg.profiles = cfg.profiles.filter(function (p) { return p.id !== prof.id; });
        state.editingProfileId = cfg.profiles[0].id;
        cfg.activeProfileId = cfg.profiles[0].id;
        renderSettings();
      });

      $("cfgName").addEventListener("input", function (e) { prof.name = e.target.value; });
      $("cfgProvider").addEventListener("change", function (e) {
        prof.provider = e.target.value;
        if (prof.provider === "gemini" && prof.baseURL.indexOf("openai") !== -1) {
          prof.baseURL = "https://generativelanguage.googleapis.com/v1beta";
          prof.model = "gemini-2.5-flash";
          $("cfgBaseURL").value = prof.baseURL;
          $("cfgModel").value = prof.model;
        } else if (prof.provider === "openai" && prof.baseURL.indexOf("googleapis") !== -1) {
          prof.baseURL = "https://api.openai.com/v1";
          prof.model = "gpt-4o-mini";
          $("cfgBaseURL").value = prof.baseURL;
          $("cfgModel").value = prof.model;
        }
      });
      $("cfgBaseURL").addEventListener("input", function (e) { prof.baseURL = e.target.value; });
      $("cfgApiKey").addEventListener("input", function (e) { prof.apiKey = e.target.value; });
      $("cfgModel").addEventListener("input", function (e) { prof.model = e.target.value; });
      $("cfgDefaultSearch").addEventListener("change", function (e) { prof.enableWebSearchByDefault = e.target.checked; });

      $("testConnBtn").addEventListener("click", function () {
        state.testStatus = "正在测试连接…";
        state.testOk = null;
        $("testResultMsg").textContent = state.testStatus;
        $("testResultMsg").className = "status-msg";
        post("testProfile", prof);
      });
    } else if (state.settingsTab === "triggers") {
      var hkCard = document.createElement("div");
      hkCard.className = "settings-card";
      hkCard.innerHTML =
        '<div class="row-between"><span>划词 / 唤起提问</span><div style="display:flex;gap:6px;align-items:center"><button type="button" class="glass-btn hotkey-btn" data-hk="askHotkey"></button><button type="button" class="msg-action hotkey-clear" data-hk-clear="askHotkey">清除</button></div></div>' +
        '<div class="row-between"><span>框选截图提问</span><div style="display:flex;gap:6px;align-items:center"><button type="button" class="glass-btn hotkey-btn" data-hk="screenshotHotkey"></button><button type="button" class="msg-action hotkey-clear" data-hk-clear="screenshotHotkey">清除</button></div></div>' +
        '<div class="row-between"><span>纯开关浮窗</span><div style="display:flex;gap:6px;align-items:center"><button type="button" class="glass-btn hotkey-btn" data-hk="quickAskHotkey"></button><button type="button" class="msg-action hotkey-clear" data-hk-clear="quickAskHotkey">清除</button></div></div>';
      body.appendChild(hkCard);

      hkCard.querySelectorAll(".hotkey-btn").forEach(function (btn) {
        var field = btn.getAttribute("data-hk");
        var hk = cfg[field] || { keyCode: 0, modifiers: 0, display: "" };
        var assigned = !!(hk.modifiers && hk.display);
        btn.textContent = state.recordingHotkeyField === field
          ? "请按下组合键…"
          : (assigned ? hk.display : "点击录入");
        btn.classList.toggle("is-active", state.recordingHotkeyField === field);
        btn.addEventListener("click", function () {
          state.recordingHotkeyField = state.recordingHotkeyField === field ? null : field;
          renderSettings();
        });
      });

      hkCard.querySelectorAll(".hotkey-clear").forEach(function (clrBtn) {
        var field = clrBtn.getAttribute("data-hk-clear");
        var hk = cfg[field] || { keyCode: 0, modifiers: 0, display: "" };
        var assigned = !!(hk.modifiers && hk.display);
        clrBtn.classList.toggle("hidden", !assigned);
        clrBtn.addEventListener("click", function () {
          cfg[field] = { keyCode: 0, modifiers: 0, display: "" };
          if (state.recordingHotkeyField === field) state.recordingHotkeyField = null;
          renderSettings();
        });
      });

      var permCard = document.createElement("div");
      permCard.className = "settings-card";
      var axOk = state.permissions.accessibility;
      var scOk = state.permissions.screenCapture;
      permCard.innerHTML =
        '<div class="row-between">' +
          '<span>辅助功能（全局划词读取）</span>' +
          '<div style="display:flex;gap:6px;align-items:center">' +
            '<span class="perm-badge ' + (axOk ? "is-ok" : "is-miss") + '">' + (axOk ? "已授权" : "未授权") + "</span>" +
            '<button type="button" class="glass-btn icon-pill" id="openAxBtn">前往设置</button>' +
          "</div>" +
        "</div>" +
        '<div class="row-between">' +
          '<span>屏幕录制（框选截图）</span>' +
          '<div style="display:flex;gap:6px;align-items:center">' +
            '<span class="perm-badge ' + (scOk ? "is-ok" : "is-miss") + '">' + (scOk ? "已授权" : "未授权") + "</span>" +
            '<button type="button" class="glass-btn icon-pill" id="openScBtn">前往设置</button>' +
          "</div>" +
        "</div>" +
        '<div style="font-size:11px;color:var(--muted);line-height:1.45">' +
          "右键菜单使用 macOS 服务（Services）：选中文本后右键 →「服务」→「用 TinyAITool 提问 / 翻译」。如未出现，请先执行 <code>./build.sh --install</code> 将应用放入 /Applications。" +
        "</div>";
      body.appendChild(permCard);

      $("openAxBtn").addEventListener("click", function () { post("openPermission", { kind: "accessibility" }); });
      $("openScBtn").addEventListener("click", function () { post("openPermission", { kind: "screen" }); });
    } else if (state.settingsTab === "commands") {
      var cmdCard = document.createElement("div");
      cmdCard.className = "settings-card";
      cfg.commands.forEach(function (cmd, idx) {
        var row = document.createElement("div");
        row.className = "field";
        row.innerHTML =
          '<div class="row-between">' +
            '<input type="text" class="cmd-lbl" style="width:110px" value="' + cmd.label.replace(/"/g, "&quot;") + '">' +
            '<label style="font-size:11px;display:flex;align-items:center;gap:4px">' +
              '<input type="checkbox" class="cmd-web"> 自动联网' +
            "</label>" +
            '<button type="button" class="msg-action cmd-del">删除</button>' +
          "</div>" +
          '<input type="text" class="cmd-prm" value="' + cmd.prompt.replace(/"/g, "&quot;") + '">';
        row.querySelector(".cmd-web").checked = !!cmd.autoWebSearch;
        row.querySelector(".cmd-lbl").addEventListener("input", function (e) { cmd.label = e.target.value; });
        row.querySelector(".cmd-prm").addEventListener("input", function (e) { cmd.prompt = e.target.value; });
        row.querySelector(".cmd-web").addEventListener("change", function (e) { cmd.autoWebSearch = e.target.checked; });
        row.querySelector(".cmd-del").addEventListener("click", function () {
          cfg.commands.splice(idx, 1);
          renderSettings();
        });
        cmdCard.appendChild(row);
      });
      var addCmdBtn = document.createElement("button");
      addCmdBtn.type = "button";
      addCmdBtn.className = "glass-btn icon-pill";
      addCmdBtn.textContent = "+ 添加快捷指令";
      addCmdBtn.addEventListener("click", function () {
        cfg.commands.push({ id: "cmd-" + Date.now(), label: "新指令", prompt: "请分析以下内容：", autoWebSearch: false });
        renderSettings();
      });
      cmdCard.appendChild(addCmdBtn);
      body.appendChild(cmdCard);
    } else if (state.settingsTab === "appearance") {
      var appCard = document.createElement("div");
      appCard.className = "settings-card";
      appCard.innerHTML =
        '<div class="field"><label>外观主题</label>' +
          '<select id="cfgTheme">' +
            '<option value="system">跟随系统</option>' +
            '<option value="light">浅色液态玻璃</option>' +
            '<option value="dark">深色夜览玻璃</option>' +
          "</select>" +
        "</div>" +
        '<div class="field"><label>全局 System Prompt</label>' +
          '<textarea id="cfgSysPrompt" rows="3"></textarea>' +
        "</div>";
      body.appendChild(appCard);
      $("cfgTheme").value = cfg.theme || "system";
      $("cfgSysPrompt").value = cfg.systemPrompt || "";
      $("cfgTheme").addEventListener("change", function (e) {
        cfg.theme = e.target.value;
        applyTheme(cfg.theme);
      });
      $("cfgSysPrompt").addEventListener("input", function (e) { cfg.systemPrompt = e.target.value; });
    }

    syncHeight();
  }

  // Swift -> JS Event Receiver
  window.__tinyai = {
    receive: function (name, payload) {
      switch (name) {
        case "init":
          state.config = payload.config;
          state.permissions = payload.permissions || state.permissions;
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

        case "permissions":
          state.permissions = payload;
          if (state.settingsOpen && state.settingsTab === "triggers") {
            renderSettings();
          }
          break;

        case "setContext":
          // Start fresh turn on new capture
          resetConversation();
          state.context = (payload && (payload.text || payload.imageBase64)) ? payload : null;
          renderContext();
          if (state.context && state.context.autoCommandId && state.config) {
            var cmd = state.config.commands.find(function (c) { return c.id === state.context.autoCommandId; });
            if (cmd) runCommand(cmd);
          } else {
            focusInput();
          }
          break;

        case "openSettings":
          openSettings(true);
          break;

        case "panelShown":
          if (!payload.openSettings) {
            focusInput();
          }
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

        case "configSaved":
          state.config = JSON.parse(JSON.stringify(state.draftConfig));
          renderProfileSelect();
          renderCommands();
          openSettings(false);
          break;

        case "testResult":
          state.testOk = !!payload.ok;
          state.testStatus = payload.message || "";
          if (state.settingsOpen && state.settingsTab === "api") {
            var el = $("testResultMsg");
            if (el) {
              el.textContent = state.testStatus;
              el.className = "status-msg " + (state.testOk ? "is-ok" : "is-err");
            }
          }
          break;
      }
    }
  };

  // DOM Wireup
  document.addEventListener("DOMContentLoaded", function () {
    // Draggable header (ignore clicks on interactive controls)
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
      openSettings(!state.settingsOpen);
    });

    $("clearContextBtn").addEventListener("click", function () {
      state.context = null;
      renderContext();
    });

    var input = $("promptInput");
    input.addEventListener("input", function () {
      input.style.height = "auto";
      input.style.height = Math.min(input.scrollHeight, 92) + "px";
      syncHeight();
    });

    input.addEventListener("keydown", function (e) {
      if (e.key === "Enter" && !e.shiftKey && !e.isComposing) {
        e.preventDefault();
        if (!state.isStreaming) {
          var val = input.value;
          input.value = "";
          input.style.height = "auto";
          sendPrompt(val);
        }
      }
    });

    // Paste image directly into composer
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
        var val = input.value;
        input.value = "";
        input.style.height = "auto";
        sendPrompt(val);
      }
    });

    $("chatScroll").addEventListener("scroll", function () {
      var el = $("chatScroll");
      var distFromBottom = el.scrollHeight - el.scrollTop - el.clientHeight;
      state.userScrolledUp = distFromBottom > 60;
    });

    document.querySelectorAll(".tab-btn").forEach(function (btn) {
      btn.addEventListener("click", function () {
        state.settingsTab = btn.getAttribute("data-tab");
        renderSettings();
      });
    });

    $("saveSettingsBtn").addEventListener("click", function () {
      if (state.draftConfig) {
        post("saveConfig", state.draftConfig);
      }
    });

    $("cancelSettingsBtn").addEventListener("click", function () {
      applyTheme(state.config ? state.config.theme : "system");
      openSettings(false);
    });

    // Global keyboard shortcuts inside panel
    document.addEventListener("keydown", function (e) {
      // Hotkey recording mode
      if (state.recordingHotkeyField && state.draftConfig) {
        e.preventDefault();
        e.stopPropagation();
        if (e.key === "Escape") {
          state.recordingHotkeyField = null;
          renderSettings();
          return;
        }
        var keyCode = CARBON_KEY_MAP[e.code];
        if (keyCode === undefined) return;
        var mods = 0;
        var parts = [];
        if (e.ctrlKey) { mods |= 4096; parts.push("⌃"); }
        if (e.altKey) { mods |= 2048; parts.push("⌥"); }
        if (e.shiftKey) { mods |= 512; parts.push("⇧"); }
        if (e.metaKey) { mods |= 256; parts.push("⌘"); }
        if (mods === 0) return; // Require at least one modifier
        var label = KEY_LABEL_MAP[e.code] || e.code.replace("Key", "").replace("Digit", "");
        state.draftConfig[state.recordingHotkeyField] = {
          keyCode: keyCode,
          modifiers: mods,
          display: parts.join("") + label
        };
        state.recordingHotkeyField = null;
        renderSettings();
        return;
      }

      if (e.key === "Escape") {
        if (state.settingsOpen) {
          applyTheme(state.config ? state.config.theme : "system");
          openSettings(false);
        } else if (state.isStreaming) {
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
          openSettings(!state.settingsOpen);
          return;
        }
        if (e.key.toLowerCase() === "k") {
          e.preventDefault();
          resetConversation();
          return;
        }
        var num = Number(e.key);
        if (num >= 1 && num <= 5 && !state.settingsOpen && state.config && state.config.commands[num - 1]) {
          e.preventDefault();
          runCommand(state.config.commands[num - 1]);
        }
      }
    });

    post("ready");
  });
})();
