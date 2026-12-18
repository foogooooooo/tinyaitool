(function () {
  var state = {
    config: null,
    draft: null,
    permissions: { accessibility: false, screenCapture: false },
    vertexADC: { adcExists: false, adcType: null, detectedProject: null, adcPath: "" },
    history: [],
    isInstalledInApplications: false,
    activeTab: "overview",
    editingProfileId: null,
    showApiKey: false,
    recordingHotkeyField: null,
    testStatus: "",
    testOk: null,
    fetchedModelsMap: {}, // profileId -> [model]
    fetchStatus: "",
    fetchOk: null,
    modelFilter: "",
    historyQuery: "",
    servicesMsg: ""
  };

  var PROVIDER_PRESETS = [
    {
      id: "vertex",
      label: "Vertex AI",
      provider: "vertex",
      baseURL: "",
      vertexRegion: "global",
      vertexAuthMode: "adc",
      defaultModel: "gemini-2.5-flash",
      models: ["gemini-2.5-flash", "gemini-2.5-pro", "gemini-2.5-flash-lite", "gemini-3.8-flash", "gemini-3.5-flash-lite"],
      desc: "Google Cloud 直连：支持本机 ADC 免填 Key 或 Vertex API Key，支持看图与 Google 联网搜索。"
    },
    {
      id: "gemini",
      label: "Gemini",
      provider: "gemini",
      baseURL: "https://generativelanguage.googleapis.com/v1beta",
      defaultModel: "gemini-2.5-flash",
      models: ["gemini-2.5-flash", "gemini-2.5-pro", "gemini-2.5-flash-lite", "gemini-2.0-flash"],
      desc: "Google AI Studio 官方接口，填入 API Key 即可使用，支持看图与 Google 联网。"
    },
    {
      id: "deepseek",
      label: "DeepSeek",
      provider: "openai",
      baseURL: "https://api.deepseek.com/v1",
      defaultModel: "deepseek-chat",
      models: ["deepseek-chat", "deepseek-reasoner"],
      desc: "DeepSeek 官方接口：deepseek-chat 为 V3 对话模型，deepseek-reasoner 为 R1 推理模型。"
    },
    {
      id: "openai",
      label: "OpenAI",
      provider: "openai",
      baseURL: "https://api.openai.com/v1",
      defaultModel: "gpt-4o-mini",
      models: ["gpt-4o-mini", "gpt-4o", "gpt-4.1-mini", "gpt-4.1", "o4-mini"],
      desc: "OpenAI 官方接口，支持多模态看图。"
    },
    {
      id: "zhipu",
      label: "智谱 GLM",
      provider: "openai",
      baseURL: "https://open.bigmodel.cn/api/paas/v4",
      defaultModel: "glm-4-flash",
      models: ["glm-4-flash", "glm-4-plus", "glm-4v-flash"],
      desc: "智谱开放平台：glm-4-flash 轻量极速，glm-4v-flash 支持看图。"
    },
    {
      id: "qwen",
      label: "通义千问",
      provider: "openai",
      baseURL: "https://dashscope.aliyuncs.com/compatible-mode/v1",
      defaultModel: "qwen-plus",
      models: ["qwen-turbo", "qwen-plus", "qwen-max", "qwen-vl-max"],
      desc: "阿里云百炼 OpenAI 兼容接口（qwen-vl-max 支持看图）。"
    },
    {
      id: "kimi",
      label: "Kimi",
      provider: "openai",
      baseURL: "https://api.moonshot.cn/v1",
      defaultModel: "moonshot-v1-8k",
      models: ["moonshot-v1-8k", "moonshot-v1-32k", "kimi-latest"],
      desc: "月之暗面 Moonshot 官方 API。"
    },
    {
      id: "siliconflow",
      label: "硅基流动",
      provider: "openai",
      baseURL: "https://api.siliconflow.cn/v1",
      defaultModel: "deepseek-ai/DeepSeek-V3",
      models: ["deepseek-ai/DeepSeek-V3", "deepseek-ai/DeepSeek-R1", "Qwen/Qwen2.5-72B-Instruct"],
      desc: "硅基流动聚合接口，可点「获取可用模型」拉取完整列表。"
    },
    {
      id: "openrouter",
      label: "OpenRouter",
      provider: "openai",
      baseURL: "https://openrouter.ai/api/v1",
      defaultModel: "google/gemini-2.5-flash",
      models: ["google/gemini-2.5-flash", "anthropic/claude-sonnet-4", "openai/gpt-4o-mini", "deepseek/deepseek-chat"],
      desc: "聚合全球主流闭源/开源模型。"
    },
    {
      id: "ollama",
      label: "本地 Ollama",
      provider: "openai",
      baseURL: "http://127.0.0.1:11434/v1",
      defaultModel: "qwen2.5:7b",
      models: ["qwen2.5:7b", "llama3.2", "gemma3:4b"],
      desc: "本机离线运行，无需 API Key，点「获取可用模型」读取本机已安装模型。"
    },
    {
      id: "custom",
      label: "自定义兼容",
      provider: "openai",
      baseURL: "",
      defaultModel: "",
      models: [],
      desc: "任意 OpenAI 兼容中转站或自建接口。"
    }
  ];

  var VERTEX_REGIONS = ["global", "us-central1", "asia-northeast1", "europe-west4"];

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

  function inferPreset(prof) {
    if (!prof) return PROVIDER_PRESETS[PROVIDER_PRESETS.length - 1];
    if (prof.presetId) {
      var exact = PROVIDER_PRESETS.find(function (p) { return p.id === prof.presetId; });
      if (exact) return exact;
    }
    if (prof.provider === "vertex") return PROVIDER_PRESETS[0];
    if (prof.provider === "gemini") return PROVIDER_PRESETS[1];
    var base = (prof.baseURL || "").toLowerCase();
    var matched = PROVIDER_PRESETS.find(function (p) {
      return p.baseURL && base.indexOf(p.baseURL.toLowerCase().replace("/v1", "")) !== -1;
    });
    return matched || PROVIDER_PRESETS[PROVIDER_PRESETS.length - 1];
  }

  function applyPresetToProfile(prof, preset) {
    var oldPreset = inferPreset(prof);
    var isGenericName = !prof.name || prof.name === "自定义接口" || prof.name === "OpenAI 兼容" || prof.name === oldPreset.label;
    prof.presetId = preset.id;
    prof.provider = preset.provider;
    prof.baseURL = preset.baseURL;
    if (isGenericName) {
      prof.name = preset.label;
    }
    if (preset.defaultModel) {
      prof.model = preset.defaultModel;
    }
    if (preset.provider === "vertex") {
      prof.vertexAuthMode = prof.vertexAuthMode || preset.vertexAuthMode || "adc";
      prof.vertexRegion = prof.vertexRegion || preset.vertexRegion || "global";
      if (!prof.vertexProject && state.vertexADC && state.vertexADC.detectedProject) {
        prof.vertexProject = state.vertexADC.detectedProject;
      }
    }
  }

  function isLocalhostURL(url) {
    var low = String(url || "").toLowerCase();
    return low.indexOf("127.0.0.1") !== -1 || low.indexOf("localhost") !== -1;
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
    var ready = false;
    var statusText = "尚未配置";
    if (active) {
      if (active.provider === "vertex" && (active.vertexAuthMode || "adc") !== "apikey") {
        ready = !!(state.vertexADC && state.vertexADC.adcExists);
        statusText = ready ? "本机 Vertex ADC 就绪" : "未检测到本机 ADC";
      } else if (active.provider === "openai" && isLocalhostURL(active.baseURL)) {
        ready = true;
        statusText = "本地模型免 Key";
      } else {
        ready = !!(active.apiKey && active.apiKey.trim().length > 0);
        statusText = ready ? "API Key 已填写" : "尚未填写 API Key";
      }
    }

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
      '<div class="mw-row-between" style="padding-top:6px;border-top:1px solid var(--line)">' +
        '<span class="mw-card-desc">当前模型：<strong>' + escapeText(active ? (active.name + " · " + active.model) : "未配置") + '</strong></span>' +
        '<span class="mw-badge ' + (ready ? "is-ok" : "is-miss") + '">' + statusText + '</span>' +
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
    var activePreset = inferPreset(prof);

    // 1. Saved profiles bar
    var bar = document.createElement("div");
    bar.className = "mw-card";
    bar.innerHTML =
      '<div class="mw-row-between">' +
        '<div class="mw-card-title">我的配置</div>' +
        '<div style="display:flex;gap:8px">' +
          '<button type="button" class="glass-btn mw-pill-btn" id="apiAddBtn">+ 新增配置</button>' +
          '<button type="button" class="mw-danger-link" id="apiDelBtn">删除当前</button>' +
        '</div>' +
      '</div>' +
      '<div class="mw-profile-chips" id="apiChips"></div>';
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
        state.fetchStatus = "";
        state.modelFilter = "";
        renderContent();
      });
      chips.appendChild(btn);
    });

    $("apiAddBtn").addEventListener("click", function () {
      var newId = "custom-" + Date.now();
      cfg.profiles.push({
        id: newId,
        name: "DeepSeek",
        provider: "openai",
        baseURL: "https://api.deepseek.com/v1",
        apiKey: "",
        model: "deepseek-chat",
        enableWebSearchByDefault: false,
        presetId: "deepseek"
      });
      state.editingProfileId = newId;
      state.testStatus = "";
      state.fetchStatus = "";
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

    // 2. Main configuration card with Provider Presets
    var form = document.createElement("div");
    form.className = "mw-card";

    var html =
      '<div class="mw-field">' +
        '<label>快速套用服务商模板（自动填好协议、接口地址与推荐模型）</label>' +
        '<div class="mw-preset-grid" id="presetGrid"></div>' +
      '</div>' +
      '<div class="mw-inline-note">' + escapeText(activePreset.desc) + '</div>' +
      '<div class="mw-grid-2">' +
        '<div class="mw-field"><label>配置名称</label><input id="apiName" type="text"></div>' +
        '<div class="mw-field"><label>接口协议</label>' +
          '<select id="apiProvider">' +
            '<option value="vertex">Vertex AI (Google Cloud)</option>' +
            '<option value="gemini">Gemini 原生接口</option>' +
            '<option value="openai">OpenAI 兼容接口</option>' +
          '</select>' +
        '</div>' +
      '</div>';

    if (prof.provider === "vertex") {
      var authMode = prof.vertexAuthMode || "adc";
      var adcOk = !!(state.vertexADC && state.vertexADC.adcExists);
      html +=
        '<div class="mw-row-between">' +
          '<span style="font-size:12px;font-weight:500;color:var(--fg-2)">Vertex 认证方式</span>' +
          '<div style="display:flex;gap:6px">' +
            '<button type="button" class="glass-btn mw-chip-sm ' + (authMode === "adc" ? "is-active" : "") + '" id="vxModeAdc">本机 ADC（免填 Key）</button>' +
            '<button type="button" class="glass-btn mw-chip-sm ' + (authMode === "apikey" ? "is-active" : "") + '" id="vxModeKey">Vertex API Key</button>' +
          '</div>' +
        '</div>';

      if (authMode === "adc") {
        html +=
          '<div class="mw-row-between">' +
            '<span class="mw-card-desc">本机凭证状态：</span>' +
            '<div style="display:flex;gap:8px;align-items:center">' +
              '<span class="mw-badge ' + (adcOk ? "is-ok" : "is-miss") + '">' + (adcOk ? "已检测到 ADC 凭证" : "未检测到 ADC") + '</span>' +
              '<button type="button" class="glass-btn mw-chip-sm" id="vxDetectBtn">自动填入本机项目</button>' +
            '</div>' +
          '</div>' +
          '<div class="mw-grid-2">' +
            '<div class="mw-field"><label>Google Cloud Project ID</label><input id="vxProject" type="text" placeholder="如 my-gcp-project"></div>' +
            '<div class="mw-field"><label>Region</label><input id="vxRegion" type="text" placeholder="global"></div>' +
          '</div>' +
          '<div class="mw-preset-grid" id="vxRegionChips"></div>';
      } else {
        html +=
          '<div class="mw-field"><label>Vertex AI Express API Key</label>' +
            '<div style="display:flex;gap:6px"><input id="apiKey" type="' + (state.showApiKey ? "text" : "password") + '" placeholder="粘贴 Vertex Express API Key"><button type="button" class="glass-btn mw-pill-btn" id="apiToggleKey">' + (state.showApiKey ? "隐藏" : "显示") + '</button></div>' +
          '</div>';
      }
    } else {
      var keyPlaceholder = (prof.provider === "openai" && isLocalhostURL(prof.baseURL))
        ? "本地模型无需填写 Key"
        : "粘贴你的 API Key";
      html +=
        '<div class="mw-field"><label>Base URL</label><input id="apiBaseURL" type="text" placeholder="https://api.deepseek.com/v1"></div>' +
        '<div class="mw-field"><label>API Key（仅存于本机）</label>' +
          '<div style="display:flex;gap:6px"><input id="apiKey" type="' + (state.showApiKey ? "text" : "password") + '" placeholder="' + keyPlaceholder + '"><button type="button" class="glass-btn mw-pill-btn" id="apiToggleKey">' + (state.showApiKey ? "隐藏" : "显示") + '</button></div>' +
        '</div>';
    }

    // Model selector + live discovery
    html +=
      '<div class="mw-field">' +
        '<div class="mw-row-between"><label>模型名称</label><button type="button" class="glass-btn mw-chip-sm" id="fetchModelsBtn">获取可用模型</button></div>' +
        '<input id="apiModel" type="text" placeholder="点击下方推荐芯片或获取在线列表">' +
      '</div>' +
      '<div id="fetchModelsMsg" class="mw-status-msg hidden"></div>' +
      '<div id="modelFilterWrap" class="mw-field hidden"><input id="modelFilterInput" type="text" placeholder="筛选已获取的模型名称…"></div>' +
      '<div class="mw-model-chips" id="modelChips"></div>';

    if (prof.provider === "gemini" || prof.provider === "vertex") {
      html +=
        '<div class="mw-row-between">' +
          '<label style="font-size:12.5px;display:flex;align-items:center;gap:6px;cursor:pointer"><input id="apiWebSearch" type="checkbox"> 默认开启 Google 联网搜索</label>' +
          '<button type="button" class="glass-btn mw-pill-btn" id="apiSetActiveBtn">' + (cfg.activeProfileId === prof.id ? "已是当前默认" : "设为默认模型") + '</button>' +
        '</div>';
    } else {
      html +=
        '<div class="mw-row-between">' +
          '<span class="mw-card-desc"></span>' +
          '<button type="button" class="glass-btn mw-pill-btn" id="apiSetActiveBtn">' + (cfg.activeProfileId === prof.id ? "已是当前默认" : "设为默认模型") + '</button>' +
        '</div>';
    }

    html +=
      '<div class="mw-row-between" style="padding-top:6px;border-top:1px solid var(--line)">' +
        '<div style="display:flex;align-items:center;gap:10px">' +
          '<button type="button" class="glass-btn mw-pill-btn" id="apiTestBtn">测试连接</button>' +
          '<span id="apiTestMsg" class="mw-status-msg"></span>' +
        '</div>' +
        '<button type="button" class="mw-primary-btn" id="apiSaveBtn">保存配置</button>' +
      '</div>';

    form.innerHTML = html;
    root.appendChild(form);

    // Populate preset pills
    var presetGrid = $("presetGrid");
    PROVIDER_PRESETS.forEach(function (preset) {
      var pBtn = document.createElement("button");
      pBtn.type = "button";
      pBtn.className = "glass-btn mw-chip-sm" + (activePreset.id === preset.id ? " is-active" : "");
      pBtn.textContent = preset.label;
      pBtn.addEventListener("click", function () {
        applyPresetToProfile(prof, preset);
        state.testStatus = "";
        state.fetchStatus = "";
        state.modelFilter = "";
        renderContent();
      });
      presetGrid.appendChild(pBtn);
    });

    $("apiName").value = prof.name;
    $("apiProvider").value = prof.provider;
    $("apiModel").value = prof.model;

    $("apiName").addEventListener("input", function (e) { prof.name = e.target.value; });
    $("apiProvider").addEventListener("change", function (e) {
      prof.provider = e.target.value;
      if (prof.provider === "vertex") {
        prof.presetId = "vertex";
        prof.vertexAuthMode = prof.vertexAuthMode || "adc";
        prof.vertexRegion = prof.vertexRegion || "global";
        if (!prof.model) prof.model = "gemini-2.5-flash";
      } else if (prof.provider === "gemini") {
        prof.presetId = "gemini";
        if (!prof.baseURL || prof.baseURL.indexOf("openai") !== -1) {
          prof.baseURL = "https://generativelanguage.googleapis.com/v1beta";
        }
        if (!prof.model) prof.model = "gemini-2.5-flash";
      } else {
        if (prof.presetId === "vertex" || prof.presetId === "gemini") prof.presetId = "custom";
        if (!prof.baseURL || prof.baseURL.indexOf("googleapis") !== -1) {
          prof.baseURL = "https://api.openai.com/v1";
        }
      }
      renderContent();
    });
    $("apiModel").addEventListener("input", function (e) {
      prof.model = e.target.value;
      renderModelChips(prof, activePreset);
    });

    if (prof.provider === "vertex") {
      $("vxModeAdc").addEventListener("click", function () {
        prof.vertexAuthMode = "adc";
        renderContent();
      });
      $("vxModeKey").addEventListener("click", function () {
        prof.vertexAuthMode = "apikey";
        renderContent();
      });
      if ((prof.vertexAuthMode || "adc") === "adc") {
        $("vxProject").value = prof.vertexProject || "";
        $("vxRegion").value = prof.vertexRegion || "global";
        $("vxProject").addEventListener("input", function (e) { prof.vertexProject = e.target.value; });
        $("vxRegion").addEventListener("input", function (e) { prof.vertexRegion = e.target.value; });
        $("vxDetectBtn").addEventListener("click", function () {
          post("detectVertexADC");
          if (state.vertexADC && state.vertexADC.detectedProject) {
            prof.vertexProject = state.vertexADC.detectedProject;
            $("vxProject").value = prof.vertexProject;
            showToast("已填入本机项目");
          } else {
            showToast("未找到默认项目，请手动填写 Project ID");
          }
        });
        var rChips = $("vxRegionChips");
        VERTEX_REGIONS.forEach(function (reg) {
          var rb = document.createElement("button");
          rb.type = "button";
          rb.className = "glass-btn mw-chip-sm" + ((prof.vertexRegion || "global") === reg ? " is-active" : "");
          rb.textContent = reg;
          rb.addEventListener("click", function () {
            prof.vertexRegion = reg;
            $("vxRegion").value = reg;
            renderContent();
          });
          rChips.appendChild(rb);
        });
      } else {
        $("apiKey").value = prof.apiKey;
        $("apiKey").addEventListener("input", function (e) { prof.apiKey = e.target.value; });
        $("apiToggleKey").addEventListener("click", function () {
          state.showApiKey = !state.showApiKey;
          renderContent();
        });
      }
    } else {
      $("apiBaseURL").value = prof.baseURL;
      $("apiKey").value = prof.apiKey;
      $("apiBaseURL").addEventListener("input", function (e) { prof.baseURL = e.target.value; });
      $("apiKey").addEventListener("input", function (e) { prof.apiKey = e.target.value; });
      $("apiToggleKey").addEventListener("click", function () {
        state.showApiKey = !state.showApiKey;
        renderContent();
      });
    }

    if ($("apiWebSearch")) {
      $("apiWebSearch").checked = !!prof.enableWebSearchByDefault;
      $("apiWebSearch").addEventListener("change", function (e) { prof.enableWebSearchByDefault = e.target.checked; });
    }

    // Model chips + live fetch
    if (state.fetchStatus) {
      var fMsg = $("fetchModelsMsg");
      fMsg.textContent = state.fetchStatus;
      fMsg.className = "mw-status-msg " + (state.fetchOk ? "is-ok" : "is-err");
    }

    var fetchedList = state.fetchedModelsMap[prof.id] || [];
    if (fetchedList.length > 12) {
      $("modelFilterWrap").classList.remove("hidden");
      $("modelFilterInput").value = state.modelFilter;
      $("modelFilterInput").addEventListener("input", function (e) {
        state.modelFilter = e.target.value;
        renderModelChips(prof, activePreset);
      });
    }

    renderModelChips(prof, activePreset);

    $("fetchModelsBtn").addEventListener("click", function () {
      state.fetchStatus = "正在获取可用模型…";
      state.fetchOk = null;
      var fMsg = $("fetchModelsMsg");
      fMsg.textContent = state.fetchStatus;
      fMsg.className = "mw-status-msg";
      post("fetchModels", prof);
    });

    if (state.testStatus) {
      var tMsg = $("apiTestMsg");
      tMsg.textContent = state.testStatus;
      tMsg.className = "mw-status-msg " + (state.testOk ? "is-ok" : "is-err");
    }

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

    // 3. Secondary card for Global System Prompt
    var sysCard = document.createElement("div");
    sysCard.className = "mw-card";
    sysCard.innerHTML =
      '<div class="mw-row-between"><div class="mw-card-title">全局 System Prompt</div><button type="button" class="glass-btn mw-chip-sm" id="sysSaveBtn">保存提示词</button></div>' +
      '<div class="mw-field"><textarea id="apiSysPrompt" rows="2"></textarea></div>';
    root.appendChild(sysCard);
    $("apiSysPrompt").value = cfg.systemPrompt || "";
    $("apiSysPrompt").addEventListener("input", function (e) { cfg.systemPrompt = e.target.value; });
    $("sysSaveBtn").addEventListener("click", function () { saveDraft(); });
  }

  function renderModelChips(prof, activePreset) {
    var box = $("modelChips");
    if (!box) return;
    box.innerHTML = "";

    var fetched = state.fetchedModelsMap[prof.id] || [];
    var combined = [];
    var seen = {};
    (activePreset.models || []).forEach(function (m) {
      if (!seen[m]) { seen[m] = true; combined.push(m); }
    });
    fetched.forEach(function (m) {
      if (!seen[m]) { seen[m] = true; combined.push(m); }
    });

    var q = (state.modelFilter || "").trim().toLowerCase();
    var visible = q ? combined.filter(function (m) { return m.toLowerCase().indexOf(q) !== -1; }) : combined;

    visible.slice(0, 60).forEach(function (modelName) {
      var btn = document.createElement("button");
      btn.type = "button";
      btn.className = "glass-btn mw-model-chip" + (prof.model === modelName ? " is-active" : "");
      btn.textContent = modelName;
      btn.addEventListener("click", function () {
        prof.model = modelName;
        var inp = $("apiModel");
        if (inp) inp.value = modelName;
        renderModelChips(prof, activePreset);
      });
      box.appendChild(btn);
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
          state.vertexADC = payload.vertexADC || state.vertexADC;
          state.history = Array.isArray(payload.history) ? payload.history : [];
          state.isInstalledInApplications = !!payload.isInstalledInApplications;
          applyThemeAndArt(state.draft);
          renderContent();
          break;

        case "mainShown":
          if (payload.permissions) state.permissions = payload.permissions;
          if (payload.vertexADC) state.vertexADC = payload.vertexADC;
          if (Array.isArray(payload.history)) state.history = payload.history;
          if (typeof payload.isInstalledInApplications === "boolean") {
            state.isInstalledInApplications = payload.isInstalledInApplications;
          }
          if (payload.tab) switchTab(payload.tab);
          else renderContent();
          break;

        case "vertexADCStatus":
          state.vertexADC = payload || state.vertexADC;
          if (state.activeTab === "api" || state.activeTab === "overview") renderContent();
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

        case "modelsFetched":
          state.fetchOk = !!payload.ok;
          state.fetchStatus = payload.message || "";
          if (payload.profileId && Array.isArray(payload.models) && payload.models.length > 0) {
            state.fetchedModelsMap[payload.profileId] = payload.models;
          }
          if (state.activeTab === "api") {
            renderContent();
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
