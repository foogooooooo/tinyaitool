(function () {
  var state = {
    config: null,
    draft: null,
    permissions: { accessibility: false, screenCapture: false },
    history: [],
    isInstalledInApplications: false,
    activeTab: "overview",
    editingProfileId: null,
    showApiKey: false,
    recordingHotkeyField: null,
    testStatus: "",
    testOk: null,
    historyQuery: "",
    servicesMsg: ""
  };

  var TAB_TITLES = {
    overview: "概览",
    api: "API 与模型",
    triggers: "快捷键与右键",
    commands: "快捷指令",
    history: "最近记录",
    appearance: "外观与底图"
  };

  var ART_PRESETS = [
    { id: "mint", name: "薄荷", dot: "linear-gradient(135deg, #e5ece5, #c1d9c9)" },
    { id: "mist", name: "雾蓝", dot: "linear-gradient(135deg, #e5e9ee, #c2d1e0)" },
    { id: "dusk", name: "晚霞", dot: "linear-gradient(180deg, #d2dcea, #e8c8c3)" },
    { id: "dawn", name: "晨光", dot: "linear-gradient(180deg, #efe8d8, #c9ddcc)" },
    { id: "moon", name: "月白", dot: "linear-gradient(180deg, #c8d2de, #f1f2f2)" },
    { id: "none", name: "纯净", dot: "#f4f2ec" }
  ];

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
    if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.mainBridge) {
      window.webkit.messageHandlers.mainBridge.postMessage({ type: type, payload: payload || {} });
    }
  }

  function $(id) {
    return document.getElementById(id);
  }

  function showToast(text) {
    var toast = $("mwToast");
    if (!toast) return;
    toast.textContent = text || "已保存";
    toast.classList.remove("hidden");
    clearTimeout(toast._timer);
    toast._timer = setTimeout(function () {
      toast.classList.add("hidden");
    }, 1800);
  }

  function applyThemeAndArt(cfg) {
    if (!cfg) return;
    document.documentElement.setAttribute("data-theme", cfg.theme || "system");
    document.documentElement.setAttribute("data-art", cfg.canvasArt || "mint");
  }

  function saveDraft() {
    if (!state.draft) return;
    post("saveConfig", state.draft);
  }

  function switchTab(tab) {
    if (!TAB_TITLES[tab]) tab = "overview";
    state.activeTab = tab;
    state.recordingHotkeyField = null;
    $("mwPageTitle").textContent = TAB_TITLES[tab];
    document.querySelectorAll(".mw-nav-item").forEach(function (btn) {
      btn.classList.toggle("is-active", btn.getAttribute("data-tab") === tab);
    });
    renderContent();
  }

  function renderContent() {
    var root = $("mwContent");
    if (!root || !state.draft) return;
    root.innerHTML = "";

    if (state.activeTab === "overview") renderOverview(root);
    else if (state.activeTab === "api") renderAPI(root);
    else if (state.activeTab === "triggers") renderTriggers(root);
    else if (state.activeTab === "commands") renderCommands(root);
    else if (state.activeTab === "history") renderHistory(root);
    else if (state.activeTab === "appearance") renderAppearance(root);
  }

  function renderOverview(root) {
    var cfg = state.draft;
    var active = cfg.profiles.find(function (p) { return p.id === cfg.activeProfileId; }) || cfg.profiles[0];
    var hasKey = active && active.apiKey && active.apiKey.trim().length > 0;

    var quickCard = document.createElement("div");
    quickCard.className = "mw-card";
    quickCard.innerHTML =
      '<div class="mw-row-between">' +
        '<div>' +
          '<div class="mw-card-title">快速开始</div>' +
          '<div class="mw-card-desc">平时安静驻留在右上角菜单栏（✨），需要时通过快捷键、右键菜单或菜单栏图标唤起轻浮窗。</div>' +
        '</div>' +
        '<div style="display:flex;gap:8px;flex-shrink:0">' +
          '<button type="button" class="glass-btn mw-pill-btn" id="ovFloatBtn">打开轻浮窗</button>' +
          '<button type="button" class="glass-btn mw-pill-btn" id="ovShotBtn">框选截图提问</button>' +
        '</div>' +
      '</div>' +
      '<div class="mw-row-between" style="padding-top:4px;border-top:1px solid var(--line)">' +
        '<span class="mw-card-desc">当前模型：<strong>' + (active ? (active.name + " · " + active.model) : "未配置") + '</strong></span>' +
        '<span class="mw-badge ' + (hasKey ? "is-ok" : "is-miss") + '">' + (hasKey ? "API Key 已填写" : "尚未填写 API Key") + '</span>' +
      '</div>';
    root.appendChild(quickCard);

    $("ovFloatBtn").addEventListener("click", function () { post("triggerFloatingAsk"); });
    $("ovShotBtn").addEventListener("click", function () { post("triggerScreenshot"); });

    var permCard = document.createElement("div");
    permCard.className = "mw-card";
    var axOk = state.permissions.accessibility;
    var scOk = state.permissions.screenCapture;
    permCard.innerHTML =
      '<div class="mw-row-between">' +
        '<div class="mw-card-title">系统权限与右键服务</div>' +
        '<button type="button" class="glass-btn mw-pill-btn" id="ovRecheckBtn">重新检测</button>' +
      '</div>' +
      '<div class="mw-row-between">' +
        '<div><div style="font-size:13px;font-weight:500">辅助功能权限</div><div class="mw-card-desc">用于快捷键全局读取选中文本（无损还原剪贴板）</div></div>' +
        '<div style="display:flex;gap:8px;align-items:center">' +
          '<span class="mw-badge ' + (axOk ? "is-ok" : "is-miss") + '">' + (axOk ? "已授权" : "未授权") + '</span>' +
          '<button type="button" class="glass-btn mw-pill-btn" id="ovAxBtn">前往设置</button>' +
        '</div>' +
      '</div>' +
      '<div class="mw-row-between">' +
        '<div><div style="font-size:13px;font-weight:500">屏幕录制权限</div><div class="mw-card-desc">用于原生框选截图向 AI 提问</div></div>' +
        '<div style="display:flex;gap:8px;align-items:center">' +
          '<span class="mw-badge ' + (scOk ? "is-ok" : "is-miss") + '">' + (scOk ? "已授权" : "未授权") + '</span>' +
          '<button type="button" class="glass-btn mw-pill-btn" id="ovScBtn">前往设置</button>' +
        '</div>' +
      '</div>' +
      '<div class="mw-row-between" style="padding-top:6px;border-top:1px solid var(--line)">' +
        '<div><div style="font-size:13px;font-weight:500">右键「服务」菜单</div><div class="mw-card-desc">' +
          (state.isInstalledInApplications
            ? "已安装至 /Applications，选中文本后右键 →「服务」→「用 TinyAITool 提问 / 翻译」。"
            : "当前未从 /Applications 运行，建议执行 ./build.sh --install 以便系统注册右键菜单。") +
        '</div></div>' +
        '<button type="button" class="glass-btn mw-pill-btn" id="ovSvcBtn">刷新右键服务</button>' +
      '</div>';
    root.appendChild(permCard);

    $("ovRecheckBtn").addEventListener("click", function () { post("checkPermissions"); });
    $("ovAxBtn").addEventListener("click", function () { post("openPermission", { kind: "accessibility" }); });
    $("ovScBtn").addEventListener("click", function () { post("openPermission", { kind: "screen" }); });
    $("ovSvcBtn").addEventListener("click", function () { post("refreshServices"); });
  }

  function renderAPI(root) {
    var cfg = state.draft;
    var prof = cfg.profiles.find(function (p) { return p.id === state.editingProfileId; }) || cfg.profiles[0];
    if (!prof) return;
    state.editingProfileId = prof.id;

    var bar = document.createElement("div");
    bar.className = "mw-card";
    var chipsHtml = '<div class="mw-row-between"><div class="mw-card-title">配置列表</div><div style="display:flex;gap:8px"><button type="button" class="glass-btn mw-pill-btn" id="apiAddBtn">+ 新增配置</button><button type="button" class="mw-danger-link" id="apiDelBtn">删除当前</button></div></div><div class="mw-profile-chips" id="apiChips"></div>';
    bar.innerHTML = chipsHtml;
    root.appendChild(bar);

    var chips = $("apiChips");
    cfg.profiles.forEach(function (p) {
      var btn = document.createElement("button");
      btn.type = "button";
      btn.className = "glass-btn mw-pill-btn" + (p.id === prof.id ? " is-active" : "");
      btn.textContent = p.name + (p.id === cfg.activeProfileId ? "（默认）" : "");
      btn.addEventListener("click", function () {
        state.editingProfileId = p.id;
        state.testStatus = "";
        renderContent();
      });
      chips.appendChild(btn);
    });

    $("apiAddBtn").addEventListener("click", function () {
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
      state.testStatus = "";
      renderContent();
    });

    $("apiDelBtn").addEventListener("click", function () {
      if (cfg.profiles.length <= 1) return;
      cfg.profiles = cfg.profiles.filter(function (p) { return p.id !== prof.id; });
      if (cfg.activeProfileId === prof.id) cfg.activeProfileId = cfg.profiles[0].id;
      state.editingProfileId = cfg.profiles[0].id;
      saveDraft();
      renderContent();
    });

    var form = document.createElement("div");
    form.className = "mw-card";
    form.innerHTML =
      '<div class="mw-grid-2">' +
        '<div class="mw-field"><label>配置名称</label><input id="apiName" type="text"></div>' +
        '<div class="mw-field"><label>接口协议</label><select id="apiProvider"><option value="gemini">Gemini 原生接口</option><option value="openai">OpenAI 兼容接口</option></select></div>' +
      '</div>' +
      '<div class="mw-field"><label>Base URL</label><input id="apiBaseURL" type="text"></div>' +
      '<div class="mw-grid-2">' +
        '<div class="mw-field"><label>API Key（仅存于本机）</label>' +
          '<div style="display:flex;gap:6px"><input id="apiKey" type="' + (state.showApiKey ? "text" : "password") + '" placeholder="粘贴你的 API Key"><button type="button" class="glass-btn mw-pill-btn" id="apiToggleKey">' + (state.showApiKey ? "隐藏" : "显示") + '</button></div>' +
        '</div>' +
        '<div class="mw-field"><label>模型名称</label><input id="apiModel" type="text"></div>' +
      '</div>' +
      '<div class="mw-row-between">' +
        '<label style="font-size:12.5px;display:flex;align-items:center;gap:6px;cursor:pointer"><input id="apiWebSearch" type="checkbox"> 默认开启联网搜索（仅 Gemini 原生支持）</label>' +
        '<button type="button" class="glass-btn mw-pill-btn" id="apiSetActiveBtn">' + (cfg.activeProfileId === prof.id ? "已是当前默认" : "设为默认模型") + '</button>' +
      '</div>' +
      '<div class="mw-field"><label>全局 System Prompt</label><textarea id="apiSysPrompt" rows="3"></textarea></div>' +
      '<div class="mw-row-between">' +
        '<div style="display:flex;align-items:center;gap:10px">' +
          '<button type="button" class="glass-btn mw-pill-btn" id="apiTestBtn">测试连接</button>' +
          '<span id="apiTestMsg" class="mw-status-msg"></span>' +
        '</div>' +
        '<button type="button" class="mw-primary-btn" id="apiSaveBtn">保存配置</button>' +
      '</div>';
    root.appendChild(form);

    $("apiName").value = prof.name;
    $("apiProvider").value = prof.provider;
    $("apiBaseURL").value = prof.baseURL;
    $("apiKey").value = prof.apiKey;
    $("apiModel").value = prof.model;
    $("apiWebSearch").checked = !!prof.enableWebSearchByDefault;
    $("apiSysPrompt").value = cfg.systemPrompt || "";

    if (state.testStatus) {
      var tMsg = $("apiTestMsg");
      tMsg.textContent = state.testStatus;
      tMsg.className = "mw-status-msg " + (state.testOk ? "is-ok" : "is-err");
    }

    $("apiName").addEventListener("input", function (e) { prof.name = e.target.value; });
    $("apiProvider").addEventListener("change", function (e) {
      prof.provider = e.target.value;
      if (prof.provider === "gemini" && prof.baseURL.indexOf("openai") !== -1) {
        prof.baseURL = "https://generativelanguage.googleapis.com/v1beta";
        prof.model = "gemini-2.5-flash";
        $("apiBaseURL").value = prof.baseURL;
        $("apiModel").value = prof.model;
      } else if (prof.provider === "openai" && prof.baseURL.indexOf("googleapis") !== -1) {
        prof.baseURL = "https://api.openai.com/v1";
        prof.model = "gpt-4o-mini";
        $("apiBaseURL").value = prof.baseURL;
        $("apiModel").value = prof.model;
      }
    });
    $("apiBaseURL").addEventListener("input", function (e) { prof.baseURL = e.target.value; });
    $("apiKey").addEventListener("input", function (e) { prof.apiKey = e.target.value; });
    $("apiModel").addEventListener("input", function (e) { prof.model = e.target.value; });
    $("apiWebSearch").addEventListener("change", function (e) { prof.enableWebSearchByDefault = e.target.checked; });
    $("apiSysPrompt").addEventListener("input", function (e) { cfg.systemPrompt = e.target.value; });

    $("apiToggleKey").addEventListener("click", function () {
      state.showApiKey = !state.showApiKey;
      renderContent();
    });

    $("apiSetActiveBtn").addEventListener("click", function () {
      cfg.activeProfileId = prof.id;
      saveDraft();
      renderContent();
    });

    $("apiTestBtn").addEventListener("click", function () {
      state.testStatus = "正在测试连接…";
      state.testOk = null;
      $("apiTestMsg").textContent = state.testStatus;
      $("apiTestMsg").className = "mw-status-msg";
      post("testProfile", prof);
    });

    $("apiSaveBtn").addEventListener("click", function () {
      saveDraft();
    });
  }

  function renderTriggers(root) {
    var cfg = state.draft;
    var card = document.createElement("div");
    card.className = "mw-card";
    card.innerHTML =
      '<div class="mw-card-title">全局快捷键（默认不绑定，按需自行录入）</div>' +
      '<div class="mw-card-desc">点击按钮后按下任意组合键（需包含 ⌘ / ⌥ / ⌃ / ⇧ 中的至少一个）即可绑定，按 Esc 取消录入。</div>' +
      '<div class="mw-row-between"><span>划词 / 唤起提问</span><div style="display:flex;gap:8px;align-items:center"><button type="button" class="glass-btn mw-hotkey-btn" data-hk="askHotkey"></button><button type="button" class="mw-danger-link" data-hk-clear="askHotkey">清除</button></div></div>' +
      '<div class="mw-row-between"><span>框选截图提问</span><div style="display:flex;gap:8px;align-items:center"><button type="button" class="glass-btn mw-hotkey-btn" data-hk="screenshotHotkey"></button><button type="button" class="mw-danger-link" data-hk-clear="screenshotHotkey">清除</button></div></div>' +
      '<div class="mw-row-between"><span>纯开关浮窗</span><div style="display:flex;gap:8px;align-items:center"><button type="button" class="glass-btn mw-hotkey-btn" data-hk="quickAskHotkey"></button><button type="button" class="mw-danger-link" data-hk-clear="quickAskHotkey">清除</button></div></div>';
    root.appendChild(card);

    card.querySelectorAll(".mw-hotkey-btn").forEach(function (btn) {
      var field = btn.getAttribute("data-hk");
      var hk = cfg[field] || { keyCode: 0, modifiers: 0, display: "" };
      var assigned = !!(hk.modifiers && hk.display);
      btn.textContent = state.recordingHotkeyField === field
        ? "请按下组合键…"
        : (assigned ? hk.display : "点击录入");
      btn.classList.toggle("is-active", state.recordingHotkeyField === field);
      btn.addEventListener("click", function () {
        state.recordingHotkeyField = state.recordingHotkeyField === field ? null : field;
        renderContent();
      });
    });

    card.querySelectorAll("[data-hk-clear]").forEach(function (clr) {
      var field = clr.getAttribute("data-hk-clear");
      var hk = cfg[field] || { keyCode: 0, modifiers: 0, display: "" };
      var assigned = !!(hk.modifiers && hk.display);
      clr.classList.toggle("hidden", !assigned);
      clr.addEventListener("click", function () {
        cfg[field] = { keyCode: 0, modifiers: 0, display: "" };
        if (state.recordingHotkeyField === field) state.recordingHotkeyField = null;
        saveDraft();
        renderContent();
      });
    });

    var svcCard = document.createElement("div");
    svcCard.className = "mw-card";
    svcCard.innerHTML =
      '<div class="mw-row-between">' +
        '<div>' +
          '<div class="mw-card-title">鼠标右键菜单（macOS 服务）</div>' +
          '<div class="mw-card-desc">在浏览器、PDF、编辑器中选中文本或图片后右键 →「服务」→「用 TinyAITool 提问」或「用 TinyAITool 翻译」。如果菜单里还没看到，可先点右侧刷新，或在系统设置 → 键盘 → 键盘快捷键 → 服务中勾选启用。</div>' +
        '</div>' +
        '<button type="button" class="glass-btn mw-pill-btn" id="trRefreshSvcBtn">刷新服务</button>' +
      '</div>' +
      (state.servicesMsg ? '<div class="mw-status-msg is-ok">' + state.servicesMsg + '</div>' : "");
    root.appendChild(svcCard);

    $("trRefreshSvcBtn").addEventListener("click", function () {
      state.servicesMsg = "正在刷新系统服务列表…";
      renderContent();
      post("refreshServices");
    });
  }

  function renderCommands(root) {
    var cfg = state.draft;
    var top = document.createElement("div");
    top.className = "mw-row-between";
    top.innerHTML =
      '<span class="mw-card-desc">前 5 个指令在轻浮窗中对应快捷键 ⌘1 – ⌘5，点击即可一键发送。</span>' +
      '<div style="display:flex;gap:8px">' +
        '<button type="button" class="glass-btn mw-pill-btn" id="cmdAddBtn">+ 添加指令</button>' +
        '<button type="button" class="mw-primary-btn" id="cmdSaveBtn">保存修改</button>' +
      '</div>';
    root.appendChild(top);

    $("cmdAddBtn").addEventListener("click", function () {
      cfg.commands.push({ id: "cmd-" + Date.now(), label: "新指令", prompt: "请分析以下内容：", autoWebSearch: false });
      renderContent();
    });
    $("cmdSaveBtn").addEventListener("click", function () {
      saveDraft();
    });

    cfg.commands.forEach(function (cmd, idx) {
      var card = document.createElement("div");
      card.className = "mw-card";
      card.innerHTML =
        '<div class="mw-row-between">' +
          '<div style="display:flex;align-items:center;gap:10px">' +
            '<input type="text" class="cmd-lbl" style="width:140px;padding:6px 9px;border-radius:8px;border:1px solid var(--line);background:var(--slot);color:var(--fg);font-size:13px">' +
            (idx < 5 ? '<span class="mw-badge is-ok">⌘' + (idx + 1) + '</span>' : "") +
          '</div>' +
          '<div style="display:flex;align-items:center;gap:12px">' +
            '<label style="font-size:12px;display:flex;align-items:center;gap:5px;cursor:pointer"><input type="checkbox" class="cmd-web"> 自动开启联网</label>' +
            '<button type="button" class="mw-danger-link cmd-del">删除</button>' +
          '</div>' +
        '</div>' +
        '<div class="mw-field"><textarea class="cmd-prm" rows="2"></textarea></div>';
      card.querySelector(".cmd-lbl").value = cmd.label;
      card.querySelector(".cmd-prm").value = cmd.prompt;
      card.querySelector(".cmd-web").checked = !!cmd.autoWebSearch;

      card.querySelector(".cmd-lbl").addEventListener("input", function (e) { cmd.label = e.target.value; });
      card.querySelector(".cmd-prm").addEventListener("input", function (e) { cmd.prompt = e.target.value; });
      card.querySelector(".cmd-web").addEventListener("change", function (e) { cmd.autoWebSearch = e.target.checked; });
      card.querySelector(".cmd-del").addEventListener("click", function () {
        cfg.commands.splice(idx, 1);
        renderContent();
      });
      root.appendChild(card);
    });
  }

  function renderHistory(root) {
    var top = document.createElement("div");
    top.className = "mw-row-between";
    top.innerHTML =
      '<div class="mw-field" style="flex:1"><input id="histSearch" type="text" placeholder="搜索问题、回答或上下文…"></div>' +
      '<button type="button" class="mw-danger-link" id="histClearBtn">清空记录</button>';
    root.appendChild(top);

    var searchEl = $("histSearch");
    searchEl.value = state.historyQuery;
    searchEl.addEventListener("input", function (e) {
      state.historyQuery = e.target.value;
      renderHistoryList(listHost);
    });
    $("histClearBtn").addEventListener("click", function () {
      post("clearHistory");
    });

    var listHost = document.createElement("div");
    listHost.style.display = "flex";
    listHost.style.flexDirection = "column";
    listHost.style.gap = "12px";
    root.appendChild(listHost);
    renderHistoryList(listHost);
  }

  function renderHistoryList(host) {
    host.innerHTML = "";
    var q = state.historyQuery.trim().toLowerCase();
    var filtered = state.history.filter(function (item) {
      if (!q) return true;
      return (item.question || "").toLowerCase().indexOf(q) !== -1 ||
        (item.answer || "").toLowerCase().indexOf(q) !== -1 ||
        (item.contextPreview || "").toLowerCase().indexOf(q) !== -1;
    });

    if (filtered.length === 0) {
      var empty = document.createElement("div");
      empty.className = "mw-card";
      empty.innerHTML = '<div class="mw-card-desc">暂无提问记录。使用轻浮窗完成一次提问后，会自动保存在本机。</div>';
      host.appendChild(empty);
      return;
    }

    filtered.forEach(function (item) {
      var card = document.createElement("div");
      card.className = "mw-card";
      var dt = new Date((item.createdAt || 0) * 1000);
      var timeStr = isNaN(dt.getTime()) ? "" : dt.toLocaleString("zh-CN", { month: "2-digit", day: "2-digit", hour: "2-digit", minute: "2-digit" });

      var head = document.createElement("div");
      head.className = "mw-row-between";
      head.innerHTML =
        '<div style="font-size:13px;font-weight:600;color:var(--fg)">' + escapeText(item.question) + '</div>' +
        '<div style="display:flex;align-items:center;gap:8px;flex-shrink:0">' +
          '<span style="font-size:11px;color:var(--muted)">' + escapeText(item.modelName) + (timeStr ? " · " + timeStr : "") + '</span>' +
          '<button type="button" class="mw-danger-link hist-copy">复制回答</button>' +
          '<button type="button" class="mw-danger-link hist-del">删除</button>' +
        '</div>';
      card.appendChild(head);

      if (item.contextPreview) {
        var ctx = document.createElement("div");
        ctx.className = "mw-history-ctx";
        ctx.textContent = item.contextPreview;
        card.appendChild(ctx);
      } else if (item.hasImage) {
        var imgTag = document.createElement("div");
        imgTag.className = "mw-card-desc";
        imgTag.textContent = "[附带截图]";
        card.appendChild(imgTag);
      }

      var ans = document.createElement("div");
      ans.className = "mw-history-answer msg-body";
      ans.innerHTML = window.renderMarkdown(item.answer || "");
      card.appendChild(ans);

      head.querySelector(".hist-copy").addEventListener("click", function () {
        post("copyText", { text: item.answer });
        showToast("已复制回答");
      });
      head.querySelector(".hist-del").addEventListener("click", function () {
        post("deleteHistory", { id: item.id });
      });

      host.appendChild(card);
    });
  }

  function renderAppearance(root) {
    var cfg = state.draft;
    var themeCard = document.createElement("div");
    themeCard.className = "mw-card";
    themeCard.innerHTML =
      '<div class="mw-card-title">明暗外观</div>' +
      '<div class="mw-field"><select id="appThemeSelect">' +
        '<option value="system">跟随 macOS 系统</option>' +
        '<option value="light">浅色液态玻璃</option>' +
        '<option value="dark">深色夜览玻璃</option>' +
      '</select></div>';
    root.appendChild(themeCard);

    $("appThemeSelect").value = cfg.theme || "system";
    $("appThemeSelect").addEventListener("change", function (e) {
      cfg.theme = e.target.value;
      applyThemeAndArt(cfg);
      saveDraft();
    });

    var artCard = document.createElement("div");
    artCard.className = "mw-card";
    artCard.innerHTML =
      '<div class="mw-card-title">主界面底图（复用艾宾浩斯液态玻璃配色）</div>' +
      '<div class="mw-art-grid" id="artGrid"></div>';
    root.appendChild(artCard);

    var grid = $("artGrid");
    ART_PRESETS.forEach(function (preset) {
      var btn = document.createElement("button");
      btn.type = "button";
      btn.className = "mw-art-swatch" + ((cfg.canvasArt || "mint") === preset.id ? " is-active" : "");
      btn.innerHTML = '<span class="mw-art-dot" style="background:' + preset.dot + '"></span><span>' + preset.name + '</span>';
      btn.addEventListener("click", function () {
        cfg.canvasArt = preset.id;
        applyThemeAndArt(cfg);
        saveDraft();
        renderContent();
      });
      grid.appendChild(btn);
    });
  }

  function escapeText(str) {
    return String(str || "")
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;");
  }

  window.__tinyaiMain = {
    receive: function (name, payload) {
      switch (name) {
        case "init":
          state.config = payload.config;
          state.draft = JSON.parse(JSON.stringify(payload.config));
          state.editingProfileId = state.draft.activeProfileId;
          state.permissions = payload.permissions || state.permissions;
          state.history = Array.isArray(payload.history) ? payload.history : [];
          state.isInstalledInApplications = !!payload.isInstalledInApplications;
          applyThemeAndArt(state.draft);
          renderContent();
          break;

        case "mainShown":
          if (payload.permissions) state.permissions = payload.permissions;
          if (Array.isArray(payload.history)) state.history = payload.history;
          if (typeof payload.isInstalledInApplications === "boolean") {
            state.isInstalledInApplications = payload.isInstalledInApplications;
          }
          if (payload.tab) switchTab(payload.tab);
          else renderContent();
          break;

        case "configUpdated":
          state.config = payload;
          state.draft = JSON.parse(JSON.stringify(payload));
          applyThemeAndArt(state.draft);
          renderContent();
          break;

        case "configSaved":
          state.config = JSON.parse(JSON.stringify(state.draft));
          showToast("配置已保存");
          break;

        case "permissions":
          state.permissions = payload;
          if (state.activeTab === "overview") renderContent();
          break;

        case "historyUpdated":
          state.history = Array.isArray(payload) ? payload : [];
          if (state.activeTab === "history") renderContent();
          break;

        case "servicesRefreshed":
          state.servicesMsg = "系统右键服务已刷新，可在右键 →「服务」中查看。";
          showToast("服务已刷新");
          if (state.activeTab === "triggers") renderContent();
          break;

        case "testResult":
          state.testOk = !!payload.ok;
          state.testStatus = payload.message || "";
          if (state.activeTab === "api") {
            var el = $("apiTestMsg");
            if (el) {
              el.textContent = state.testStatus;
              el.className = "mw-status-msg " + (state.testOk ? "is-ok" : "is-err");
            }
          }
          break;
      }
    }
  };

  document.addEventListener("DOMContentLoaded", function () {
    document.querySelectorAll(".mw-nav-item").forEach(function (btn) {
      btn.addEventListener("click", function () {
        switchTab(btn.getAttribute("data-tab"));
      });
    });

    $("mwOpenFloatBtn").addEventListener("click", function () {
      post("triggerFloatingAsk");
    });

    document.addEventListener("keydown", function (e) {
      if (state.recordingHotkeyField && state.draft) {
        e.preventDefault();
        e.stopPropagation();
        if (e.key === "Escape") {
          state.recordingHotkeyField = null;
          renderContent();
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
        if (mods === 0) return;
        var label = KEY_LABEL_MAP[e.code] || e.code.replace("Key", "").replace("Digit", "");
        state.draft[state.recordingHotkeyField] = {
          keyCode: keyCode,
          modifiers: mods,
          display: parts.join("") + label
        };
        state.recordingHotkeyField = null;
        saveDraft();
        renderContent();
      }
    });

    post("ready");
  });
})();
