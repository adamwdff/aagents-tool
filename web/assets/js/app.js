/**
 * AudioAgent unified recordings workspace.
 */

const PAGE_SIZE = 50;
const AUDIO_EXTENSIONS = new Set(['mp3', 'm4a', 'm4b', 'aac', 'ogg', 'flac', 'wav', 'wma', 'opus', 'aiff', 'aif', 'aifc', 'caf', 'mp4']);
const API_PROVIDER_META = {
    'volcengine-openspeech': {
        label: 'Volcengine OpenSpeech',
        description: '走 OpenSpeech 文件识别标准版接口，需要对象存储上传和 submit/query。',
        defaultBaseURL: 'https://openspeech.bytedance.com',
        appKeyLabel: 'App Key / App ID',
        appKeyDescription: 'OpenSpeech 鉴权所需的应用标识。',
        appKeyPlaceholder: '请输入 App Key 或 App ID',
        baseURLLabel: 'Base URL',
        baseURLDescription: 'OpenSpeech 文件识别服务地址。',
        baseURLPlaceholder: 'https://openspeech.bytedance.com',
        apiKeyLabel: 'Access Key',
        apiKeyDescription: 'OpenSpeech 的 Access Key / Access Token。',
        apiKeyPlaceholder: '请输入 Access Key',
        resourceIDLabel: '资源 ID',
        resourceIDDescription: '例如 volc.seedasr.auc。',
        resourceIDPlaceholder: '请输入资源 ID',
        showAppKey: true,
        showResourceID: true,
        showRecognitionOptions: true,
        showUploadService: true
    },
    'volcengine-ark': {
        label: 'Volcengine Ark',
        description: '使用方舟单 API Key 配置，当前版本先做独立入口，避免误走 OpenSpeech 头部协议。',
        defaultBaseURL: 'https://ark.cn-beijing.volces.com/api/v3',
        appKeyLabel: 'App Key',
        appKeyDescription: '',
        appKeyPlaceholder: '',
        baseURLLabel: 'Base URL',
        baseURLDescription: 'Ark 数据面 API 地址。',
        baseURLPlaceholder: 'https://ark.cn-beijing.volces.com/api/v3',
        apiKeyLabel: 'Ark API Key',
        apiKeyDescription: '通过 Authorization: Bearer 方式使用的方舟 API Key。',
        apiKeyPlaceholder: '请输入 Ark API Key',
        resourceIDLabel: 'Model ID',
        resourceIDDescription: '例如 seedasr-auc。',
        resourceIDPlaceholder: '请输入方舟模型 ID',
        showAppKey: false,
        showResourceID: true,
        showRecognitionOptions: false,
        showUploadService: false
    },
    custom: {
        label: 'Custom',
        description: '预留给自定义 API，当前版本仅保留配置结构，尚未执行真实调用。',
        defaultBaseURL: '',
        appKeyLabel: 'Client ID',
        appKeyDescription: '',
        appKeyPlaceholder: '',
        baseURLLabel: 'Base URL',
        baseURLDescription: '自定义 API 地址。',
        baseURLPlaceholder: 'https://api.example.com',
        apiKeyLabel: 'API Key',
        apiKeyDescription: '自定义 API 访问凭证。',
        apiKeyPlaceholder: '请输入 API Key',
        resourceIDLabel: '模型 / 路由标识',
        resourceIDDescription: '可选，用于预留模型或路由名称。',
        resourceIDPlaceholder: '可选',
        showAppKey: false,
        showResourceID: true,
        showRecognitionOptions: false,
        showUploadService: false
    }
};

const state = {
    recordings: {
        directories: JSON.parse(localStorage.getItem('recording_directories') || localStorage.getItem('qm_directories') || '[]'),
        files: [],
        filteredFiles: [],
        currentPage: 0,
        highlightPath: null,
        selectedPaths: new Set(),
        openRowMenuPath: null,
        openSelectionMoreMenu: false
    },
    analysis: {
        config: createDefaultAnalysisConfig(),
        openMenuPath: null
    },
    display: {
        config: createDefaultDisplayConfig()
    },
    desktopExecutor: {
        config: createDefaultDesktopExecutorConfig(),
        status: createDefaultDesktopExecutorStatus()
    },
    isRecording: false,
    recordingStartedAt: null,
    recordingTimerId: null,
    activePage: 'workspace',
    currentQuery: '',
    nextRequestId: 0,
    pendingNativeRequests: new Map(),
    saveTimers: {
        analysis: null,
        display: null
    }
};

document.addEventListener('DOMContentLoaded', async function () {
    console.log('AudioAgent unified workspace initialized');
    initSearch();
    syncOfficialDirectory();
    initAnalysisSettingsForm();
    initDisplaySettings();
    initDesktopExecutorSettings();
    await loadDisplayConfig();
    await loadDesktopExecutorConfig();
    await loadAnalysisConfig();
    applyThemePreference();
    renderSettingsInfo();
    renderDirectories();
    updateRecordingUI();
    window.switchPage('workspace');
    await loadAllFiles(true);
});

document.addEventListener('click', function (event) {
    let shouldRerender = false;

    if (!event.target.closest('.row-menu-wrap') && state.recordings.openRowMenuPath) {
        state.recordings.openRowMenuPath = null;
        shouldRerender = true;
    }

    if (!event.target.closest('.selection-more-wrap') && state.recordings.openSelectionMoreMenu) {
        state.recordings.openSelectionMoreMenu = false;
        shouldRerender = true;
    }

    if (!event.target.closest('.analysis-split') && state.analysis.openMenuPath) {
        state.analysis.openMenuPath = null;
        shouldRerender = true;
    }

    if (shouldRerender) {
        renderRecordings();
    }
});

function initSearch() {
    const searchInput = document.getElementById('global-search');
    if (!searchInput) return;

    searchInput.addEventListener('input', (event) => {
        window.handleSearchInput(event.target.value);
    });

    searchInput.addEventListener('keydown', (event) => {
        if (event.key === 'Enter') {
            event.preventDefault();
            window.handleSearch(searchInput.value);
        }
    });
}

function syncOfficialDirectory() {
    if (!window.recordPath) return;
    if (!state.recordings.directories.includes(window.recordPath)) {
        state.recordings.directories.unshift(window.recordPath);
        saveDirectories();
    }
}

function saveDirectories() {
    localStorage.setItem('recording_directories', JSON.stringify(state.recordings.directories));
}

function createDefaultDisplayConfig() {
    return {
        appearanceMode: 'system'
    };
}

function createDefaultDesktopExecutorConfig() {
    return {
        commandPath: '/opt/homebrew/bin/macos-mcp',
        commandArgs: 'serve'
    };
}

function createDefaultDesktopExecutorStatus() {
    return {
        state: 'idle',
        message: '尚未检测',
        serverName: '',
        serverVersion: '',
        toolCount: 0,
        toolNames: []
    };
}

function normalizeDisplayMode(mode = '') {
    const value = String(mode || '').trim().toLowerCase();
    if (['system', 'light', 'dark'].includes(value)) {
        return value;
    }
    return 'system';
}

function normalizeDisplayConfig(config = {}) {
    return {
        ...createDefaultDisplayConfig(),
        ...config,
        appearanceMode: normalizeDisplayMode(config.appearanceMode)
    };
}

function normalizeDesktopExecutorConfig(config = {}) {
    return {
        ...createDefaultDesktopExecutorConfig(),
        ...config,
        commandPath: String(config.commandPath || createDefaultDesktopExecutorConfig().commandPath).trim() || createDefaultDesktopExecutorConfig().commandPath,
        commandArgs: String(config.commandArgs || createDefaultDesktopExecutorConfig().commandArgs).trim() || createDefaultDesktopExecutorConfig().commandArgs
    };
}

function createDefaultAnalysisConfig() {
    return {
        defaultTarget: 'ima',
        autoAnalyzeAfterRecording: false,
        imaLaunchURL: '',
        apiProvider: 'volcengine-openspeech',
        apiAppKey: '',
        apiBaseURL: 'https://openspeech.bytedance.com',
        apiKey: '',
        apiResourceID: '',
        apiLanguage: '',
        apiEnablePunctuation: true,
        apiEnableITN: true,
        apiEnableSpeakerDiarization: false,
        apiUploadServiceURL: '',
        apiUploadServiceToken: '',
        modelProvider: 'Hermes',
        modelBaseURL: '',
        modelAPIKey: '',
        modelName: '',
        clawProvider: 'hermes',
        clawWebSocketURL: '',
        clawProtocol: 'hermes-jsonrpc',
        clawAuthMode: 'none',
        clawPairCode: '',
        clawAppID: '',
        clawAppSecret: '',
        clawAccessToken: '',
        clawPromptTemplate: '请转写这段音频，并输出摘要、关键结论和待办事项。',
        clawConnectTimeoutSeconds: 8,
        clawTaskTimeoutSeconds: 600
    };
}

function normalizeAPIProvider(provider = '') {
    const value = String(provider || '').trim().toLowerCase();
    if (!value || value === 'volcengine' || value === 'volcengine-openspeech') {
        return 'volcengine-openspeech';
    }
    if (value === 'volcengine-ark' || value === 'ark') {
        return 'volcengine-ark';
    }
    if (value === 'custom') {
        return 'custom';
    }
    return 'custom';
}

function getAPIProviderMeta(provider = state.analysis.config.apiProvider) {
    return API_PROVIDER_META[normalizeAPIProvider(provider)] || API_PROVIDER_META['volcengine-openspeech'];
}

function normalizeClawProvider(provider = '') {
    const value = String(provider || '').trim().toLowerCase();
    if (!value || value === 'hermes') {
        return 'hermes';
    }
    if (value === 'openclaw') {
        return 'openclaw';
    }
    if (value === 'custom') {
        return 'custom';
    }
    return 'custom';
}

function normalizeClawAuthMode(mode = '') {
    const value = String(mode || '').trim().toLowerCase();
    if (!value || value === 'none') {
        return 'none';
    }
    if (value === 'pair_code' || value === 'paircode') {
        return 'pair_code';
    }
    if (value === 'app_id_secret' || value === 'appid_secret' || value === 'app-id-secret') {
        return 'app_id_secret';
    }
    return 'none';
}

function normalizePositiveInteger(value, fallback) {
    const parsed = Number.parseInt(value, 10);
    return Number.isFinite(parsed) && parsed > 0 ? parsed : fallback;
}

function normalizeAnalysisConfig(config = {}) {
    const normalizedTarget = ['ima', 'api', 'model', 'claw'].includes(config.defaultTarget)
        ? config.defaultTarget
        : 'ima';
    const apiProvider = normalizeAPIProvider(config.apiProvider);
    const providerMeta = getAPIProviderMeta(apiProvider);
    return {
        ...createDefaultAnalysisConfig(),
        ...config,
        defaultTarget: normalizedTarget,
        apiProvider,
        clawProvider: normalizeClawProvider(config.clawProvider),
        clawAuthMode: normalizeClawAuthMode(config.clawAuthMode),
        apiBaseURL: String(config.apiBaseURL || '').trim() || providerMeta.defaultBaseURL,
        autoAnalyzeAfterRecording: Boolean(config.autoAnalyzeAfterRecording),
        apiEnablePunctuation: config.apiEnablePunctuation !== undefined ? Boolean(config.apiEnablePunctuation) : true,
        apiEnableITN: config.apiEnableITN !== undefined ? Boolean(config.apiEnableITN) : true,
        apiEnableSpeakerDiarization: Boolean(config.apiEnableSpeakerDiarization),
        clawConnectTimeoutSeconds: normalizePositiveInteger(config.clawConnectTimeoutSeconds, 8),
        clawTaskTimeoutSeconds: normalizePositiveInteger(config.clawTaskTimeoutSeconds, 600)
    };
}

function getAnalysisTargetLabel(target) {
    const labels = {
        ima: 'IMA',
        api: 'API',
        model: '模型',
        claw: 'Claw'
    };
    return labels[target] || 'IMA';
}

function initAnalysisSettingsForm() {
    const defaultTargetInput = document.getElementById('analysis-default-target');
    const apiProviderInput = document.getElementById('analysis-api-provider');
    const clawAuthModeInput = document.getElementById('analysis-claw-auth-mode');
    if (!defaultTargetInput) return;

    defaultTargetInput.addEventListener('change', (event) => {
        updateAnalysisModeVisibility(event.target.value);
    });

    if (apiProviderInput) {
        apiProviderInput.addEventListener('change', (event) => {
            const nextProvider = normalizeAPIProvider(event.target.value);
            const baseURLInput = document.getElementById('analysis-api-base-url');
            const previousProvider = normalizeAPIProvider(state.analysis.config.apiProvider);
            const previousMeta = getAPIProviderMeta(previousProvider);
            const nextMeta = getAPIProviderMeta(nextProvider);
            const currentBaseURL = baseURLInput?.value.trim() || '';

            if (baseURLInput && (!currentBaseURL || currentBaseURL === previousMeta.defaultBaseURL)) {
                baseURLInput.value = nextMeta.defaultBaseURL;
            }

            updateAPIProviderVisibility(nextProvider);
        });
    }

    if (clawAuthModeInput) {
        clawAuthModeInput.addEventListener('change', (event) => {
            updateClawAuthModeVisibility(event.target.value);
        });
    }

    bindSettingsAutosave('#page-settings #analysis-default-target, #page-settings #analysis-auto-run, #page-settings #analysis-ima-url, #page-settings #analysis-api-provider, #page-settings #analysis-api-app-key, #page-settings #analysis-api-base-url, #page-settings #analysis-api-key, #page-settings #analysis-api-resource-id, #page-settings #analysis-api-language, #page-settings #analysis-api-enable-punctuation, #page-settings #analysis-api-enable-itn, #page-settings #analysis-api-enable-speaker, #page-settings #analysis-api-upload-service-url, #page-settings #analysis-api-upload-service-token, #page-settings #analysis-model-provider, #page-settings #analysis-model-base-url, #page-settings #analysis-model-api-key, #page-settings #analysis-model-name, #page-settings #analysis-claw-provider, #page-settings #analysis-claw-websocket-url, #page-settings #analysis-claw-protocol, #page-settings #analysis-claw-auth-mode, #page-settings #analysis-claw-pair-code, #page-settings #analysis-claw-app-id, #page-settings #analysis-claw-app-secret, #page-settings #analysis-claw-access-token, #page-settings #analysis-claw-prompt-template, #page-settings #analysis-claw-connect-timeout-seconds, #page-settings #analysis-claw-task-timeout-seconds', {
        immediateTypes: ['select-one', 'checkbox'],
        onImmediateSave: () => window.saveAnalysisSettings({ showSuccess: false }),
        onDebouncedSave: () => window.saveAnalysisSettings({ showSuccess: false })
    });
}

function initDisplaySettings() {
    const mediaQuery = window.matchMedia ? window.matchMedia('(prefers-color-scheme: dark)') : null;
    bindSettingsAutosave('#page-settings #display-appearance-mode', {
        immediateTypes: ['select-one'],
        onImmediateSave: () => window.saveDisplaySettings({ showSuccess: false }),
        onDebouncedSave: () => window.saveDisplaySettings({ showSuccess: false })
    });
    if (!mediaQuery) return;

    const applySystemTheme = () => {
        if (state.display.config.appearanceMode === 'system') {
            applyThemePreference();
        }
    };

    if (typeof mediaQuery.addEventListener === 'function') {
        mediaQuery.addEventListener('change', applySystemTheme);
    }
}

function initDesktopExecutorSettings() {
    bindSettingsAutosave('#page-settings #desktop-executor-command-path, #page-settings #desktop-executor-command-args', {
        immediateTypes: [],
        onImmediateSave: () => saveDesktopExecutorSettings({ showSuccess: false }),
        onDebouncedSave: () => saveDesktopExecutorSettings({ showSuccess: false })
    });
}

function debounceSave(key, callback, delay = 320) {
    if (state.saveTimers[key]) {
        window.clearTimeout(state.saveTimers[key]);
    }
    state.saveTimers[key] = window.setTimeout(() => {
        state.saveTimers[key] = null;
        callback();
    }, delay);
}

function bindSettingsAutosave(selector, options) {
    const elements = document.querySelectorAll(selector);
    if (!elements.length) return;

    elements.forEach((element) => {
        element.addEventListener('change', () => {
            if (options.immediateTypes.includes(element.type)) {
                options.onImmediateSave();
                return;
            }
            options.onDebouncedSave();
        });

        if (element.tagName === 'INPUT' && !options.immediateTypes.includes(element.type)) {
            element.addEventListener('input', () => {
                debounceSave(
                    selector.includes('display-') ? 'display' : 'analysis',
                    options.onDebouncedSave
                );
            });
        }
    });
}

function resolveEffectiveTheme(mode = state.display.config.appearanceMode) {
    const normalizedMode = normalizeDisplayMode(mode);
    if (normalizedMode === 'light' || normalizedMode === 'dark') {
        return normalizedMode;
    }
    return window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light';
}

function applyThemePreference(mode = state.display.config.appearanceMode) {
    const normalizedMode = normalizeDisplayMode(mode);
    const effectiveTheme = resolveEffectiveTheme(normalizedMode);
    document.documentElement.dataset.theme = effectiveTheme;
    document.documentElement.dataset.themePreference = normalizedMode;
}

function updateAnalysisModeVisibility(target = state.analysis.config.defaultTarget) {
    const sections = {
        ima: document.getElementById('analysis-ima-settings'),
        api: document.getElementById('analysis-api-settings'),
        model: document.getElementById('analysis-model-settings'),
        claw: document.getElementById('analysis-claw-settings')
    };

    Object.entries(sections).forEach(([key, section]) => {
        if (!section) return;
        section.classList.toggle('hidden', key !== target);
    });

    if (target === 'api') {
        updateAPIProviderVisibility();
    } else if (target === 'claw') {
        updateClawAuthModeVisibility();
    }
}

function updateAPIProviderVisibility(provider = state.analysis.config.apiProvider) {
    const normalizedProvider = normalizeAPIProvider(provider);
    const meta = getAPIProviderMeta(normalizedProvider);

    const providerInput = document.getElementById('analysis-api-provider');
    const providerDesc = document.getElementById('analysis-api-provider-desc');
    const appKeyRow = document.getElementById('analysis-api-app-key-row');
    const appKeyLabel = document.getElementById('analysis-api-app-key-label');
    const appKeyDesc = document.getElementById('analysis-api-app-key-desc');
    const appKeyInput = document.getElementById('analysis-api-app-key');
    const baseURLLabel = document.getElementById('analysis-api-base-url-label');
    const baseURLDesc = document.getElementById('analysis-api-base-url-desc');
    const baseURLInput = document.getElementById('analysis-api-base-url');
    const apiKeyLabel = document.getElementById('analysis-api-key-label');
    const apiKeyDesc = document.getElementById('analysis-api-key-desc');
    const apiKeyInput = document.getElementById('analysis-api-key');
    const resourceIDRow = document.getElementById('analysis-api-resource-id-row');
    const resourceIDLabel = document.getElementById('analysis-api-resource-id-label');
    const resourceIDDesc = document.getElementById('analysis-api-resource-id-desc');
    const resourceIDInput = document.getElementById('analysis-api-resource-id');
    const languageRow = document.getElementById('analysis-api-language-row');
    const punctuationRow = document.getElementById('analysis-api-enable-punctuation-row');
    const itnRow = document.getElementById('analysis-api-enable-itn-row');
    const speakerRow = document.getElementById('analysis-api-enable-speaker-row');
    const uploadServiceURLRow = document.getElementById('analysis-api-upload-service-url-row');
    const uploadServiceTokenRow = document.getElementById('analysis-api-upload-service-token-row');

    if (providerInput) {
        providerInput.value = normalizedProvider;
    }
    if (providerDesc) {
        providerDesc.textContent = meta.description;
    }
    if (appKeyRow) {
        appKeyRow.classList.toggle('hidden', !meta.showAppKey);
    }
    if (appKeyLabel) {
        appKeyLabel.textContent = meta.appKeyLabel;
    }
    if (appKeyDesc) {
        appKeyDesc.textContent = meta.appKeyDescription;
    }
    if (appKeyInput) {
        appKeyInput.placeholder = meta.appKeyPlaceholder;
    }
    if (baseURLLabel) {
        baseURLLabel.textContent = meta.baseURLLabel;
    }
    if (baseURLDesc) {
        baseURLDesc.textContent = meta.baseURLDescription;
    }
    if (baseURLInput) {
        baseURLInput.placeholder = meta.baseURLPlaceholder;
    }
    if (apiKeyLabel) {
        apiKeyLabel.textContent = meta.apiKeyLabel;
    }
    if (apiKeyDesc) {
        apiKeyDesc.textContent = meta.apiKeyDescription;
    }
    if (apiKeyInput) {
        apiKeyInput.placeholder = meta.apiKeyPlaceholder;
    }
    if (resourceIDRow) {
        resourceIDRow.classList.toggle('hidden', !meta.showResourceID);
    }
    if (resourceIDLabel) {
        resourceIDLabel.textContent = meta.resourceIDLabel;
    }
    if (resourceIDDesc) {
        resourceIDDesc.textContent = meta.resourceIDDescription;
    }
    if (resourceIDInput) {
        resourceIDInput.placeholder = meta.resourceIDPlaceholder;
    }

    [languageRow, punctuationRow, itnRow, speakerRow].forEach((row) => {
        if (!row) return;
        row.classList.toggle('hidden', !meta.showRecognitionOptions);
    });

    [uploadServiceURLRow, uploadServiceTokenRow].forEach((row) => {
        if (!row) return;
        row.classList.toggle('hidden', !meta.showUploadService);
    });
}

function updateClawAuthModeVisibility(mode = state.analysis.config.clawAuthMode) {
    const normalizedMode = normalizeClawAuthMode(mode);
    const authModeInput = document.getElementById('analysis-claw-auth-mode');
    const pairCodeRow = document.getElementById('analysis-claw-pair-code-row');
    const appIDRow = document.getElementById('analysis-claw-app-id-row');
    const appSecretRow = document.getElementById('analysis-claw-app-secret-row');

    if (authModeInput) {
        authModeInput.value = normalizedMode;
    }
    if (pairCodeRow) {
        pairCodeRow.classList.toggle('hidden', normalizedMode !== 'pair_code');
    }
    if (appIDRow) {
        appIDRow.classList.toggle('hidden', normalizedMode !== 'app_id_secret');
    }
    if (appSecretRow) {
        appSecretRow.classList.toggle('hidden', normalizedMode !== 'app_id_secret');
    }
}

function hasNativeHandler(name) {
    return Boolean(window.webkit?.messageHandlers?.[name]);
}

function callNative(name, payload = {}) {
    return new Promise((resolve, reject) => {
        if (!hasNativeHandler(name)) {
            reject(new Error(`Native handler unavailable: ${name}`));
            return;
        }

        const requestId = `req_${Date.now()}_${++state.nextRequestId}`;
        state.pendingNativeRequests.set(requestId, { resolve, reject });
        window.webkit.messageHandlers[name].postMessage({ ...payload, requestId });
    });
}

window.__nativeBridgeResolve = function (requestId, payload) {
    const pending = state.pendingNativeRequests.get(requestId);
    if (!pending) return;
    state.pendingNativeRequests.delete(requestId);
    // #region debug-point A:bridge-resolve
    reportMacOSMCPDebug('A', 'app.js:__nativeBridgeResolve', 'native bridge resolved', {
        requestId,
        success: payload?.success,
        hasError: Boolean(payload?.error),
        keys: payload ? Object.keys(payload) : []
    });
    // #endregion
    pending.resolve(payload);
};

function showAlert(message, level = 'info') {
    const banner = document.getElementById('status-banner');
    if (!banner) {
        window.alert(message);
        return;
    }

    if (state.activePage !== 'workspace') {
        window.alert(message);
        return;
    }

    const styles = {
        success: { background: '#dcfce7', color: '#166534' },
        danger: { background: '#fee2e2', color: '#991b1b' },
        warning: { background: '#fef3c7', color: '#92400e' },
        info: { background: '#dbeafe', color: '#1d4ed8' }
    };
    const style = styles[level] || styles.info;

    banner.textContent = message;
    banner.style.background = style.background;
    banner.style.color = style.color;
    banner.classList.remove('hidden');

    clearTimeout(showAlert.timeoutId);
    showAlert.timeoutId = setTimeout(() => banner.classList.add('hidden'), 3000);
}

// #region debug-point A:frontend-bridge
function reportMacOSMCPDebug(hypothesisId, location, msg, data = {}) {
    fetch('http://127.0.0.1:7777/event', {
        method: 'POST',
        body: JSON.stringify({
            sessionId: 'macos-mcp-loading',
            runId: 'pre-fix',
            hypothesisId,
            location,
            msg: `[DEBUG] ${msg}`,
            data,
            ts: Date.now()
        })
    }).catch(() => {});
}
// #endregion

function formatBytes(bytes) {
    if (!bytes || bytes <= 0) return '0 B';
    const units = ['B', 'KB', 'MB', 'GB'];
    const exponent = Math.min(Math.floor(Math.log(bytes) / Math.log(1024)), units.length - 1);
    const value = bytes / Math.pow(1024, exponent);
    return `${value.toFixed(value >= 10 || exponent === 0 ? 0 : 1)} ${units[exponent]}`;
}

function formatDate(timestamp) {
    if (!timestamp) return '未知时间';
    return new Date(timestamp * 1000).toLocaleString('zh-CN');
}

function formatSeconds(totalSeconds) {
    const seconds = Math.max(0, Math.floor(totalSeconds));
    const hours = Math.floor(seconds / 3600);
    const minutes = Math.floor((seconds % 3600) / 60);
    const secs = seconds % 60;
    if (hours > 0) {
        return `${String(hours).padStart(2, '0')}:${String(minutes).padStart(2, '0')}:${String(secs).padStart(2, '0')}`;
    }
    return `${String(minutes).padStart(2, '0')}:${String(secs).padStart(2, '0')}`;
}

function escapeHtml(value) {
    return String(value)
        .replace(/&/g, '&amp;')
        .replace(/</g, '&lt;')
        .replace(/>/g, '&gt;')
        .replace(/"/g, '&quot;')
        .replace(/'/g, '&#39;');
}

function isAudioFile(file) {
    const extension = (file.name.split('.').pop() || '').toLowerCase();
    return AUDIO_EXTENSIONS.has(extension);
}

function getAnalysisState(file) {
    const status = file?.analysis?.status || 'pending';
    const mappings = {
        pending: { key: 'pending', label: '待分析', className: 'pending' },
        submitted: { key: 'submitted', label: '已发送', className: 'submitted' },
        placeholder: { key: 'placeholder', label: '待接入', className: 'placeholder' },
        unconfigured: { key: 'unconfigured', label: '待配置', className: 'unconfigured' },
        failed: { key: 'failed', label: '失败', className: 'failed' },
        completed: { key: 'completed', label: '已完成', className: 'completed' }
    };
    return mappings[status] || mappings.pending;
}

function getSelectedFiles() {
    return state.recordings.filteredFiles.filter((file) => state.recordings.selectedPaths.has(file.path));
}

function syncSelectionState() {
    const visiblePaths = new Set(state.recordings.filteredFiles.map((file) => file.path));
    state.recordings.selectedPaths = new Set(
        [...state.recordings.selectedPaths].filter((path) => visiblePaths.has(path))
    );

    if (state.recordings.selectedPaths.size !== 1) {
        state.recordings.openSelectionMoreMenu = false;
    }

    if (state.recordings.openRowMenuPath && !visiblePaths.has(state.recordings.openRowMenuPath)) {
        state.recordings.openRowMenuPath = null;
    }
}

function renderSettingsInfo() {
    const defaultFolder = window.recordPath || '未设置';
    const folderChip = document.getElementById('default-folder-chip');
    const folderLabel = document.getElementById('default-recording-folder');
    const autoAnalysisChip = document.getElementById('auto-analysis-chip');
    const displayAppearanceInput = document.getElementById('display-appearance-mode');
    const desktopExecutorCommandPathInput = document.getElementById('desktop-executor-command-path');
    const desktopExecutorCommandArgsInput = document.getElementById('desktop-executor-command-args');
    if (folderChip) {
        folderChip.textContent = `保存位置: ${defaultFolder}`;
    }
    if (folderLabel) {
        folderLabel.textContent = defaultFolder;
    }
    if (autoAnalysisChip) {
        const config = state.analysis.config;
        autoAnalysisChip.textContent = config.autoAnalyzeAfterRecording
            ? `自动分析: ${getAnalysisTargetLabel(config.defaultTarget)}`
            : '自动分析: 已关闭';
    }

    const defaultTargetInput = document.getElementById('analysis-default-target');
    const autoRunInput = document.getElementById('analysis-auto-run');
    const imaURLInput = document.getElementById('analysis-ima-url');
    const apiProviderInput = document.getElementById('analysis-api-provider');
    const apiAppKeyInput = document.getElementById('analysis-api-app-key');
    const apiBaseURLInput = document.getElementById('analysis-api-base-url');
    const apiKeyInput = document.getElementById('analysis-api-key');
    const apiResourceIDInput = document.getElementById('analysis-api-resource-id');
    const apiLanguageInput = document.getElementById('analysis-api-language');
    const apiEnablePunctuationInput = document.getElementById('analysis-api-enable-punctuation');
    const apiEnableITNInput = document.getElementById('analysis-api-enable-itn');
    const apiEnableSpeakerInput = document.getElementById('analysis-api-enable-speaker');
    const apiUploadServiceURLInput = document.getElementById('analysis-api-upload-service-url');
    const apiUploadServiceTokenInput = document.getElementById('analysis-api-upload-service-token');
    const modelProviderInput = document.getElementById('analysis-model-provider');
    const modelBaseURLInput = document.getElementById('analysis-model-base-url');
    const modelAPIKeyInput = document.getElementById('analysis-model-api-key');
    const modelNameInput = document.getElementById('analysis-model-name');
    const clawProviderInput = document.getElementById('analysis-claw-provider');
    const clawWebSocketURLInput = document.getElementById('analysis-claw-websocket-url');
    const clawProtocolInput = document.getElementById('analysis-claw-protocol');
    const clawAuthModeInput = document.getElementById('analysis-claw-auth-mode');
    const clawPairCodeInput = document.getElementById('analysis-claw-pair-code');
    const clawAppIDInput = document.getElementById('analysis-claw-app-id');
    const clawAppSecretInput = document.getElementById('analysis-claw-app-secret');
    const clawAccessTokenInput = document.getElementById('analysis-claw-access-token');
    const clawPromptTemplateInput = document.getElementById('analysis-claw-prompt-template');
    const clawConnectTimeoutInput = document.getElementById('analysis-claw-connect-timeout-seconds');
    const clawTaskTimeoutInput = document.getElementById('analysis-claw-task-timeout-seconds');
    const config = state.analysis.config;

    if (defaultTargetInput) defaultTargetInput.value = config.defaultTarget;
    if (autoRunInput) autoRunInput.checked = config.autoAnalyzeAfterRecording;
    if (imaURLInput) imaURLInput.value = config.imaLaunchURL || '';
    if (apiProviderInput) apiProviderInput.value = normalizeAPIProvider(config.apiProvider);
    if (apiAppKeyInput) apiAppKeyInput.value = config.apiAppKey || '';
    if (apiBaseURLInput) apiBaseURLInput.value = config.apiBaseURL || '';
    if (apiKeyInput) apiKeyInput.value = config.apiKey || '';
    if (apiResourceIDInput) apiResourceIDInput.value = config.apiResourceID || '';
    if (apiLanguageInput) apiLanguageInput.value = config.apiLanguage || '';
    if (apiEnablePunctuationInput) apiEnablePunctuationInput.checked = Boolean(config.apiEnablePunctuation);
    if (apiEnableITNInput) apiEnableITNInput.checked = Boolean(config.apiEnableITN);
    if (apiEnableSpeakerInput) apiEnableSpeakerInput.checked = Boolean(config.apiEnableSpeakerDiarization);
    if (apiUploadServiceURLInput) apiUploadServiceURLInput.value = config.apiUploadServiceURL || '';
    if (apiUploadServiceTokenInput) apiUploadServiceTokenInput.value = config.apiUploadServiceToken || '';
    if (modelProviderInput) modelProviderInput.value = config.modelProvider || 'Hermes';
    if (modelBaseURLInput) modelBaseURLInput.value = config.modelBaseURL || '';
    if (modelAPIKeyInput) modelAPIKeyInput.value = config.modelAPIKey || '';
    if (modelNameInput) modelNameInput.value = config.modelName || '';
    if (clawProviderInput) clawProviderInput.value = normalizeClawProvider(config.clawProvider);
    if (clawWebSocketURLInput) clawWebSocketURLInput.value = config.clawWebSocketURL || '';
    if (clawProtocolInput) clawProtocolInput.value = config.clawProtocol || 'hermes-jsonrpc';
    if (clawAuthModeInput) clawAuthModeInput.value = normalizeClawAuthMode(config.clawAuthMode);
    if (clawPairCodeInput) clawPairCodeInput.value = config.clawPairCode || '';
    if (clawAppIDInput) clawAppIDInput.value = config.clawAppID || '';
    if (clawAppSecretInput) clawAppSecretInput.value = config.clawAppSecret || '';
    if (clawAccessTokenInput) clawAccessTokenInput.value = config.clawAccessToken || '';
    if (clawPromptTemplateInput) clawPromptTemplateInput.value = config.clawPromptTemplate || '';
    if (clawConnectTimeoutInput) clawConnectTimeoutInput.value = String(config.clawConnectTimeoutSeconds || 8);
    if (clawTaskTimeoutInput) clawTaskTimeoutInput.value = String(config.clawTaskTimeoutSeconds || 600);
    if (displayAppearanceInput) displayAppearanceInput.value = state.display.config.appearanceMode;
    if (desktopExecutorCommandPathInput) desktopExecutorCommandPathInput.value = state.desktopExecutor.config.commandPath || '';
    if (desktopExecutorCommandArgsInput) desktopExecutorCommandArgsInput.value = state.desktopExecutor.config.commandArgs || '';
    updateAnalysisModeVisibility(config.defaultTarget);
    updateAPIProviderVisibility(config.apiProvider);
    updateClawAuthModeVisibility(config.clawAuthMode);
    renderDesktopExecutorStatus();
}

async function loadDisplayConfig() {
    if (!hasNativeHandler('getDisplayConfig')) {
        state.display.config = normalizeDisplayConfig();
        return;
    }

    try {
        const result = await callNative('getDisplayConfig');
        if (result.success && result.config) {
            state.display.config = normalizeDisplayConfig(result.config);
        }
    } catch (error) {
        console.error('Failed to load display config:', error);
        state.display.config = normalizeDisplayConfig();
    }
}

function renderDesktopExecutorStatus() {
    const statusText = document.getElementById('desktop-executor-status-text');
    const serverInfo = document.getElementById('desktop-executor-server-info');
    const toolsInfo = document.getElementById('desktop-executor-tools-info');
    const status = state.desktopExecutor.status;

    if (statusText) {
        statusText.textContent = status.message || '尚未检测';
    }
    if (serverInfo) {
        serverInfo.textContent = status.serverName
            ? `${status.serverName}${status.serverVersion ? ` ${status.serverVersion}` : ''}`
            : '未连接';
    }
    if (toolsInfo) {
        toolsInfo.textContent = status.toolCount > 0
            ? `${status.toolCount} 个工具：${status.toolNames.join('、') || '已读取'}`
            : '尚未读取';
    }
}

async function loadDesktopExecutorConfig() {
    if (!hasNativeHandler('getDesktopExecutorConfig')) {
        state.desktopExecutor.config = normalizeDesktopExecutorConfig();
        return;
    }

    try {
        const result = await callNative('getDesktopExecutorConfig');
        if (result.success && result.config) {
            state.desktopExecutor.config = normalizeDesktopExecutorConfig(result.config);
        }
    } catch (error) {
        console.error('Failed to load desktop executor config:', error);
        state.desktopExecutor.config = normalizeDesktopExecutorConfig();
    }
}

async function loadAnalysisConfig() {
    if (!hasNativeHandler('getAnalysisConfig')) {
        state.analysis.config = normalizeAnalysisConfig();
        return;
    }

    try {
        const result = await callNative('getAnalysisConfig');
        if (result.success && result.config) {
            state.analysis.config = normalizeAnalysisConfig(result.config);
        }
    } catch (error) {
        console.error('Failed to load analysis config:', error);
        state.analysis.config = normalizeAnalysisConfig();
    }
}

function updateCount() {
    const countLabel = document.getElementById('recordings-count');
    if (!countLabel) return;
    countLabel.textContent = `共 ${state.recordings.filteredFiles.length} 条录音`;
}

function applyFilter() {
    const query = state.currentQuery.trim().toLowerCase();

    state.recordings.filteredFiles = state.recordings.files.filter((file) => {
        if (!isAudioFile(file)) return false;
        return !query || file.name.toLowerCase().includes(query);
    });

    state.recordings.currentPage = 0;
    syncSelectionState();
    renderRecordings();
}

async function loadAllFiles(force = false) {
    void force;

    if (state.recordings.directories.length === 0) {
        state.recordings.files = [];
        applyFilter();
        return;
    }

    const requests = state.recordings.directories.map(async (path) => {
        try {
            const data = await callNative('listRecordings', { path });
            if (!data.success) {
                throw new Error(data.error || `Failed to scan ${path}`);
            }
            return data.files || [];
        } catch (error) {
            console.error('Directory load failed:', path, error);
            showAlert(`扫描文件夹失败: ${path}`, 'warning');
            return [];
        }
    });

    const results = await Promise.all(requests);
    state.recordings.files = results.flat().filter(isAudioFile);
    state.recordings.files.sort((left, right) => (right.mtime || 0) - (left.mtime || 0));
    applyFilter();
}

function renderDirectories() {
    const container = document.getElementById('recording-directories');
    if (!container) return;

    if (state.recordings.directories.length === 0) {
        container.innerHTML = '<div class="empty-state">暂无附加音频来源</div>';
        return;
    }

    container.innerHTML = state.recordings.directories.map((directory, index) => {
        const isOfficial = window.recordPath && directory === window.recordPath;
        return `
            <div class="directory-item">
                <div class="directory-main">
                    <div class="directory-path">${escapeHtml(directory)}</div>
                    ${isOfficial ? '<div class="directory-tag">默认</div>' : ''}
                </div>
                <div class="directory-actions">
                    ${isOfficial ? '' : `<button class="directory-remove" onclick="removeDirectory(${index})">移除</button>`}
                </div>
            </div>
        `;
    }).join('');
}

function getAnalysisMenuMarkup(file) {
    const encodedPath = encodeURIComponent(file.path);
    const isOpen = state.analysis.openMenuPath === file.path;
    return `
        <div class="analysis-split">
            <button class="mini-btn analysis-main-btn" onclick="window.runDefaultAnalysis('${encodedPath}')">分析</button>
            <button class="mini-btn analysis-toggle-btn" onclick="window.toggleAnalysisMenu('${encodedPath}', event)" aria-label="选择分析目标">▾</button>
            <div class="analysis-menu ${isOpen ? 'open' : ''}">
                <button class="analysis-menu-item" onclick="window.runAnalysisForRecording('${encodedPath}', 'ima', event)">IMA 分析</button>
                <button class="analysis-menu-item" onclick="window.runAnalysisForRecording('${encodedPath}', 'api', event)">API 分析</button>
                <button class="analysis-menu-item" onclick="window.runAnalysisForRecording('${encodedPath}', 'model', event)">模型分析</button>
                <button class="analysis-menu-item" onclick="window.runAnalysisForRecording('${encodedPath}', 'claw', event)">Claw 分析</button>
            </div>
        </div>
    `;
}

function buildSelectionMoreMenu(file) {
    if (!file) return '';
    const encodedPath = encodeURIComponent(file.path);
    return `
        <button class="floating-menu-item" onclick="window.runAnalysisForRecording('${encodedPath}', 'ima', event)">IMA 分析</button>
        <button class="floating-menu-item" onclick="window.runAnalysisForRecording('${encodedPath}', 'api', event)">API 分析</button>
        <button class="floating-menu-item" onclick="window.runAnalysisForRecording('${encodedPath}', 'model', event)">模型分析</button>
        <button class="floating-menu-item" onclick="window.runAnalysisForRecording('${encodedPath}', 'claw', event)">Claw 分析</button>
        <button class="floating-menu-item" onclick="window.renameRecording('${encodedPath}')">重命名</button>
        <button class="floating-menu-item" onclick="window.locateRecording('${encodedPath}')">打开位置</button>
    `;
}

function buildRowMenuMarkup(file) {
    const encodedPath = encodeURIComponent(file.path);
    const isOpen = state.recordings.openRowMenuPath === file.path;
    return `
        <div class="row-menu-wrap">
            <button class="row-menu-trigger" onclick="window.toggleRowMenu('${encodedPath}', event)" aria-label="更多操作">⋯</button>
            <div class="floating-menu ${isOpen ? 'open' : ''}">
                <button class="floating-menu-item" onclick="window.previewRecording('${encodedPath}')">试听</button>
                <button class="floating-menu-item" onclick="window.runDefaultAnalysis('${encodedPath}')">分析</button>
                <button class="floating-menu-item" onclick="window.renameRecording('${encodedPath}')">重命名</button>
                <button class="floating-menu-item" onclick="window.locateRecording('${encodedPath}')">打开位置</button>
                <button class="floating-menu-item danger" onclick="window.deleteRecording('${encodedPath}')">删除</button>
            </div>
        </div>
    `;
}

function renderSelectionBar() {
    const selectionBar = document.getElementById('selection-bar');
    const selectionLabel = document.getElementById('selection-label');
    const selectionTitle = document.getElementById('selection-title');
    const previewButton = document.getElementById('selection-preview-btn');
    const analysisButton = document.getElementById('selection-analysis-btn');
    const moreButton = document.getElementById('selection-more-btn');
    const deleteButton = document.getElementById('selection-delete-btn');
    const moreMenu = document.getElementById('selection-more-menu');

    if (!selectionBar || !selectionLabel || !selectionTitle || !previewButton || !analysisButton || !moreButton || !deleteButton || !moreMenu) {
        return;
    }

    const selectedFiles = getSelectedFiles();
    const selectedCount = selectedFiles.length;
    const singleSelected = selectedCount === 1 ? selectedFiles[0] : null;
    const singleSelectionEnabled = selectedCount === 1;

    selectionLabel.textContent = `已选 ${selectedCount} 项`;
    selectionTitle.textContent = selectedCount === 0
        ? '请选择录音'
        : (singleSelected ? singleSelected.name : '多选时仅支持删除');

    previewButton.disabled = !singleSelectionEnabled;
    analysisButton.disabled = !singleSelectionEnabled;
    moreButton.disabled = !singleSelectionEnabled;
    deleteButton.disabled = selectedCount === 0;

    moreMenu.innerHTML = singleSelected ? buildSelectionMoreMenu(singleSelected) : '';
    const showMoreMenu = Boolean(singleSelected && state.recordings.openSelectionMoreMenu);
    moreMenu.classList.toggle('hidden', !showMoreMenu);
    moreMenu.classList.toggle('open', showMoreMenu);
}

function renderRecordings() {
    const container = document.getElementById('recordings-file-list');
    const pagination = document.getElementById('recordings-pagination');
    const pageInfo = document.getElementById('recordings-page-info');

    if (!container || !pagination || !pageInfo) return;

    updateCount();
    renderSelectionBar();

    if (state.recordings.filteredFiles.length === 0) {
        pagination.classList.add('hidden');
        container.innerHTML = '<div class="empty-state">暂无录音</div>';
        return;
    }

    const totalPages = Math.max(1, Math.ceil(state.recordings.filteredFiles.length / PAGE_SIZE));
    state.recordings.currentPage = Math.min(state.recordings.currentPage, totalPages - 1);

    const start = state.recordings.currentPage * PAGE_SIZE;
    const pageFiles = state.recordings.filteredFiles.slice(start, start + PAGE_SIZE);

    container.innerHTML = pageFiles.map((file) => {
        const highlighted = state.recordings.highlightPath === file.path ? 'highlight' : '';
        const selected = state.recordings.selectedPaths.has(file.path) ? 'selected' : '';
        const analysisState = getAnalysisState(file);
        return `
            <div class="record-row ${highlighted} ${selected}" data-path="${escapeHtml(file.path)}">
                <div class="checkbox-cell">
                    <input class="record-checkbox" type="checkbox" ${selected ? 'checked' : ''} onchange="window.toggleRecordingSelection('${encodeURIComponent(file.path)}', this.checked, event)" aria-label="选择录音">
                </div>
                <div class="row-main">
                    <div class="row-title-line">
                        <div class="item-title">${escapeHtml(file.name)}</div>
                        ${highlighted ? '<div class="title-inline-tag">最新</div>' : ''}
                        ${buildRowMenuMarkup(file)}
                    </div>
                    <div class="item-meta">${escapeHtml(formatDate(file.mtime))} · ${escapeHtml(formatBytes(file.size))}</div>
                </div>
                <div class="col-block">
                    <div class="item-title">${escapeHtml(file.durationStr || '0:00')}</div>
                    <div class="col-muted">${escapeHtml(file.analysis?.provider || '')}</div>
                </div>
                <div class="col-block status-cell">
                    <div class="status-pill ${analysisState.className}"><span class="status-dot ${analysisState.className}"></span>${analysisState.label}</div>
                </div>
            </div>
        `;
    }).join('');

    pageInfo.textContent = `第 ${state.recordings.currentPage + 1} / ${totalPages} 页`;
    pagination.classList.toggle('hidden', totalPages <= 1);
    pagination.querySelector('button:first-child').disabled = state.recordings.currentPage === 0;
    pagination.querySelector('button:last-child').disabled = state.recordings.currentPage >= totalPages - 1;
}

function updateRecordingUI() {
    const livePill = document.getElementById('recording-live-pill');
    const recordButton = document.getElementById('btn-record-now');
    const recordClock = document.getElementById('recording-clock');
    const recordMeta = document.getElementById('recording-meta');

    if (livePill) {
        livePill.classList.toggle('hidden', !state.isRecording);
    }

    if (recordButton) {
        recordButton.textContent = state.isRecording ? '停止录音' : '开始录音';
        recordButton.title = state.isRecording ? '停止录音 (^S)' : '开始录音 (^R)';
    }

    if (recordMeta) {
        recordMeta.innerHTML = state.isRecording
            ? '系统音频采集中<br>将保存到默认文件夹'
            : '系统音频待命中<br>录音完成后会自动刷新列表';
    }

    if (!state.isRecording && recordClock) {
        recordClock.textContent = '准备就绪';
    }
}

function startRecordingTimer() {
    stopRecordingTimer();
    if (!state.recordingStartedAt) {
        state.recordingStartedAt = Date.now();
    }
    const recordClock = document.getElementById('recording-clock');
    const tick = () => {
        if (!recordClock || !state.recordingStartedAt) return;
        const elapsedSeconds = Math.floor((Date.now() - state.recordingStartedAt) / 1000);
        recordClock.textContent = formatSeconds(elapsedSeconds);
    };
    tick();
    state.recordingTimerId = window.setInterval(tick, 1000);
}

function stopRecordingTimer() {
    if (state.recordingTimerId) {
        window.clearInterval(state.recordingTimerId);
        state.recordingTimerId = null;
    }
    state.recordingStartedAt = null;
}

window.switchPage = function (page) {
    state.activePage = page;
    document.querySelectorAll('.segment').forEach((button) => {
        button.classList.toggle('active', button.dataset.target === page);
    });
    document.querySelectorAll('.page').forEach((section) => {
        section.classList.toggle('active', section.id === `page-${page}`);
    });
};

window.changePage = function (delta) {
    state.recordings.currentPage += delta;
    state.recordings.selectedPaths = new Set();
    state.recordings.openRowMenuPath = null;
    state.recordings.openSelectionMoreMenu = false;
    renderRecordings();
};

window.toggleRecordingSelection = function (encodedPath, checked, event) {
    if (event) event.stopPropagation();
    const path = decodeURIComponent(encodedPath);

    if (checked) {
        state.recordings.selectedPaths.add(path);
    } else {
        state.recordings.selectedPaths.delete(path);
    }

    state.recordings.openRowMenuPath = null;
    if (state.recordings.selectedPaths.size !== 1) {
        state.recordings.openSelectionMoreMenu = false;
    }
    renderRecordings();
};

window.toggleRowMenu = function (encodedPath, event) {
    if (event) event.stopPropagation();
    const path = decodeURIComponent(encodedPath);
    state.recordings.openSelectionMoreMenu = false;
    state.recordings.openRowMenuPath = state.recordings.openRowMenuPath === path ? null : path;
    renderRecordings();
};

window['toggleSelectionMoreMenu'] = function (event) {
    if (event) event.stopPropagation();
    if (getSelectedFiles().length !== 1) return;
    state.recordings.openRowMenuPath = null;
    state.recordings.openSelectionMoreMenu = !state.recordings.openSelectionMoreMenu;
    renderRecordings();
};

window.handleSearchInput = function (value) {
    const clearButton = document.getElementById('search-clear');
    if (clearButton) {
        clearButton.classList.toggle('hidden', !value);
    }
    state.currentQuery = value;
    applyFilter();
};

window.handleSearch = function (value) {
    state.currentQuery = value;
    applyFilter();
};

window.closeSearch = function () {
    const input = document.getElementById('global-search');
    if (input) input.value = '';
    state.currentQuery = '';
    applyFilter();
    const clearButton = document.getElementById('search-clear');
    if (clearButton) clearButton.classList.add('hidden');
};

window.triggerAddDirectory = function () {
    if (hasNativeHandler('directoryPicker')) {
        window.webkit.messageHandlers.directoryPicker.postMessage({});
        return;
    }

    const path = prompt('请输入文件夹路径:');
    if (path) {
        window.onDirectorySelected(path);
    }
};

window.onDirectorySelected = function (path) {
    if (!path || state.recordings.directories.includes(path)) return;
    state.recordings.directories.push(path);
    saveDirectories();
    renderDirectories();
    loadAllFiles(true);
};

window.onGoogleDriveDetected = function (path) {
    if (!path || state.recordings.directories.includes(path)) return;
    state.recordings.directories.push(path);
    saveDirectories();
    renderDirectories();
    loadAllFiles(true);
};

window.removeDirectory = function (index) {
    const path = state.recordings.directories[index];
    if (!path) return;
    if (window.recordPath && path === window.recordPath) {
        showAlert('默认录音文件夹不能移除。', 'warning');
        return;
    }
    state.recordings.directories.splice(index, 1);
    saveDirectories();
    renderDirectories();
    loadAllFiles(true);
};

window.onDefaultRecordDirectoryChanged = function (path) {
    const previousRecordPath = window.recordPath;
    window.recordPath = path;

    state.recordings.directories = state.recordings.directories.filter((directory) => directory !== previousRecordPath);
    if (!state.recordings.directories.includes(path)) {
        state.recordings.directories.unshift(path);
    }

    saveDirectories();
    renderSettingsInfo();
    renderDirectories();
    loadAllFiles(true);
    showAlert('默认录音文件夹已更新。', 'success');
};

window.previewRecording = function (encodedPath) {
    const path = decodeURIComponent(encodedPath);
    if (hasNativeHandler('previewFile')) {
        window.webkit.messageHandlers.previewFile.postMessage({ path });
        return;
    }
    console.log('Preview file:', path);
};

window.previewSelectedRecordings = function () {
    const [file] = getSelectedFiles();
    if (!file) return;
    window.previewRecording(encodeURIComponent(file.path));
};

window.locateRecording = function (encodedPath) {
    const path = decodeURIComponent(encodedPath);
    if (hasNativeHandler('openDirectory')) {
        window.webkit.messageHandlers.openDirectory.postMessage({ path });
        return;
    }
    console.log('Reveal in Finder:', path);
};

window.locateSelectedRecording = function () {
    const [file] = getSelectedFiles();
    if (!file) return;
    window.locateRecording(encodeURIComponent(file.path));
};

window.openDefaultFolder = function () {
    if (!window.recordPath) {
        showAlert('默认录音文件夹未设置。', 'warning');
        return;
    }
    window.locateRecording(encodeURIComponent(window.recordPath));
};

window.changeDefaultFolder = function () {
    if (hasNativeHandler('changeRecordDirectory')) {
        window.webkit.messageHandlers.changeRecordDirectory.postMessage({});
        return;
    }
    showAlert('默认录音文件夹修改仅在 Mac 应用内可用。', 'info');
};

window.saveDisplaySettings = async function (options = {}) {
    const { showSuccess = true } = options;
    const config = normalizeDisplayConfig({
        appearanceMode: document.getElementById('display-appearance-mode')?.value
    });

    if (!hasNativeHandler('saveDisplayConfig')) {
        state.display.config = config;
        applyThemePreference();
        renderSettingsInfo();
        showAlert('当前环境不支持保存显示设置。', 'warning');
        return;
    }

    try {
        const result = await callNative('saveDisplayConfig', { config });
        if (!result.success) {
            throw new Error(result.error || '保存失败');
        }
        state.display.config = normalizeDisplayConfig(result.config || config);
        applyThemePreference();
        renderSettingsInfo();
        if (showSuccess) {
            showAlert('显示设置已保存。', 'success');
        }
    } catch (error) {
        console.error(error);
        showAlert(error.message || '保存显示设置失败', 'danger');
    }
};

async function saveDesktopExecutorSettings(options = {}) {
    const { showSuccess = true } = options;
    const config = normalizeDesktopExecutorConfig({
        commandPath: document.getElementById('desktop-executor-command-path')?.value || '',
        commandArgs: document.getElementById('desktop-executor-command-args')?.value || ''
    });

    if (!hasNativeHandler('saveDesktopExecutorConfig')) {
        state.desktopExecutor.config = config;
        renderSettingsInfo();
        showAlert('当前环境不支持保存桌面执行器设置。', 'warning');
        return;
    }

    try {
        const result = await callNative('saveDesktopExecutorConfig', { config });
        if (!result.success) {
            throw new Error(result.error || '保存失败');
        }
        state.desktopExecutor.config = normalizeDesktopExecutorConfig(result.config || config);
        renderSettingsInfo();
        if (showSuccess) {
            showAlert('桌面执行器设置已保存。', 'success');
        }
    } catch (error) {
        console.error(error);
        showAlert(error.message || '保存桌面执行器设置失败', 'danger');
    }
}

async function testDesktopExecutorConnection() {
    if (!hasNativeHandler('testDesktopExecutorConnection')) {
        showAlert('当前环境不支持测试桌面执行器连接。', 'warning');
        return;
    }

    state.desktopExecutor.status = {
        ...createDefaultDesktopExecutorStatus(),
        state: 'testing',
        message: '正在连接 macos-mcp...'
    };
    renderDesktopExecutorStatus();

    try {
        // #region debug-point A:test-start
        reportMacOSMCPDebug('A', 'app.js:testDesktopExecutorConnection:start', 'test desktop executor requested', {
            commandPath: document.getElementById('desktop-executor-command-path')?.value || '',
            commandArgs: document.getElementById('desktop-executor-command-args')?.value || ''
        });
        // #endregion
        await saveDesktopExecutorSettings({ showSuccess: false });
        const result = await callNative('testDesktopExecutorConnection');
        // #region debug-point A:test-result
        reportMacOSMCPDebug('A', 'app.js:testDesktopExecutorConnection:result', 'test desktop executor returned', {
            success: result?.success,
            hasError: Boolean(result?.error),
            toolCount: result?.toolCount || 0
        });
        // #endregion
        if (!result.success) {
            throw new Error(result.error || '连接失败');
        }
        state.desktopExecutor.status = {
            state: 'connected',
            message: result.message || '已连接',
            serverName: result.serverName || '',
            serverVersion: result.serverVersion || '',
            toolCount: Number(result.toolCount || 0),
            toolNames: Array.isArray(result.toolNames) ? result.toolNames : []
        };
        renderDesktopExecutorStatus();
        showAlert(result.message || '桌面执行器连接成功。', 'success');
    } catch (error) {
        console.error(error);
        // #region debug-point A:test-error
        reportMacOSMCPDebug('A', 'app.js:testDesktopExecutorConnection:error', 'test desktop executor threw error', {
            message: error?.message || String(error)
        });
        // #endregion
        state.desktopExecutor.status = {
            ...createDefaultDesktopExecutorStatus(),
            state: 'failed',
            message: error.message || '连接失败'
        };
        renderDesktopExecutorStatus();
        showAlert(error.message || '桌面执行器连接失败', 'danger');
    }
}

window.saveDesktopExecutorSettings = saveDesktopExecutorSettings;
window.testDesktopExecutorConnection = testDesktopExecutorConnection;

window.saveAnalysisSettings = async function (options = {}) {
    const { showSuccess = true } = options;
    const config = normalizeAnalysisConfig({
        defaultTarget: document.getElementById('analysis-default-target')?.value,
        autoAnalyzeAfterRecording: document.getElementById('analysis-auto-run')?.checked,
        imaLaunchURL: document.getElementById('analysis-ima-url')?.value || '',
        apiProvider: document.getElementById('analysis-api-provider')?.value || '',
        apiAppKey: document.getElementById('analysis-api-app-key')?.value || '',
        apiBaseURL: document.getElementById('analysis-api-base-url')?.value || '',
        apiKey: document.getElementById('analysis-api-key')?.value || '',
        apiResourceID: document.getElementById('analysis-api-resource-id')?.value || '',
        apiLanguage: document.getElementById('analysis-api-language')?.value || '',
        apiEnablePunctuation: document.getElementById('analysis-api-enable-punctuation')?.checked,
        apiEnableITN: document.getElementById('analysis-api-enable-itn')?.checked,
        apiEnableSpeakerDiarization: document.getElementById('analysis-api-enable-speaker')?.checked,
        apiUploadServiceURL: document.getElementById('analysis-api-upload-service-url')?.value || '',
        apiUploadServiceToken: document.getElementById('analysis-api-upload-service-token')?.value || '',
        modelProvider: document.getElementById('analysis-model-provider')?.value || '',
        modelBaseURL: document.getElementById('analysis-model-base-url')?.value || '',
        modelAPIKey: document.getElementById('analysis-model-api-key')?.value || '',
        modelName: document.getElementById('analysis-model-name')?.value || '',
        clawProvider: document.getElementById('analysis-claw-provider')?.value || '',
        clawWebSocketURL: document.getElementById('analysis-claw-websocket-url')?.value || '',
        clawProtocol: document.getElementById('analysis-claw-protocol')?.value || '',
        clawAuthMode: document.getElementById('analysis-claw-auth-mode')?.value || '',
        clawPairCode: document.getElementById('analysis-claw-pair-code')?.value || '',
        clawAppID: document.getElementById('analysis-claw-app-id')?.value || '',
        clawAppSecret: document.getElementById('analysis-claw-app-secret')?.value || '',
        clawAccessToken: document.getElementById('analysis-claw-access-token')?.value || '',
        clawPromptTemplate: document.getElementById('analysis-claw-prompt-template')?.value || '',
        clawConnectTimeoutSeconds: normalizePositiveInteger(document.getElementById('analysis-claw-connect-timeout-seconds')?.value, 8),
        clawTaskTimeoutSeconds: normalizePositiveInteger(document.getElementById('analysis-claw-task-timeout-seconds')?.value, 600)
    });

    if (!hasNativeHandler('saveAnalysisConfig')) {
        state.analysis.config = config;
        renderSettingsInfo();
        showAlert('当前环境不支持保存分析设置。', 'warning');
        return;
    }

    try {
        const result = await callNative('saveAnalysisConfig', { config });
        if (!result.success) {
            throw new Error(result.error || '保存失败');
        }
        state.analysis.config = normalizeAnalysisConfig(result.config || config);
        renderSettingsInfo();
        renderRecordings();
        if (showSuccess) {
            showAlert('分析设置已保存。', 'success');
        }
    } catch (error) {
        console.error(error);
        showAlert(error.message || '保存分析设置失败', 'danger');
    }
};

window.toggleAnalysisMenu = function (encodedPath, event) {
    if (event) event.stopPropagation();
    const path = decodeURIComponent(encodedPath);
    state.analysis.openMenuPath = state.analysis.openMenuPath === path ? null : path;
    renderRecordings();
};

window.runDefaultAnalysis = function (encodedPath) {
    const target = state.analysis.config.defaultTarget || 'ima';
    window.runAnalysisForRecording(encodedPath, target);
};

window.runDefaultAnalysisForSelection = function () {
    const [file] = getSelectedFiles();
    if (!file) return;
    window.runDefaultAnalysis(encodeURIComponent(file.path));
};

window.runAnalysisForRecording = async function (encodedPath, target, event) {
    if (event) event.stopPropagation();
    state.recordings.openSelectionMoreMenu = false;
    state.recordings.openRowMenuPath = null;
    state.analysis.openMenuPath = null;
    const path = decodeURIComponent(encodedPath);

    try {
        const result = await callNative('runAnalysis', { path, target });
        if (!result.success) {
            throw new Error(result.error || '分析发起失败');
        }
        if (result.message) {
            showAlert(result.message, target === 'ima' ? 'success' : 'info');
        }
        await loadAllFiles(true);
    } catch (error) {
        console.error(error);
        showAlert(error.message || '分析发起失败', 'danger');
        await loadAllFiles(true);
    }
};

window.onAnalysisRecordUpdated = async function () {
    await loadAllFiles(true);
};

async function deleteRecordingsByPaths(paths) {
    if (!paths.length) return;

    try {
        const result = await callNative('deleteRecordings', { paths });
        if (!result.success) {
            throw new Error(result.error || 'Delete failed');
        }
        state.recordings.selectedPaths = new Set();
        state.recordings.openRowMenuPath = null;
        state.recordings.openSelectionMoreMenu = false;
        showAlert(paths.length > 1 ? `已删除 ${paths.length} 条录音。` : '录音已删除。', 'success');
        await loadAllFiles(true);
    } catch (error) {
        console.error(error);
        showAlert(error.message || '删除失败', 'danger');
    }
}

window.deleteRecording = async function (encodedPath) {
    const path = decodeURIComponent(encodedPath);
    if (!confirm('确认删除这条录音吗？此操作不可撤销。')) return;
    await deleteRecordingsByPaths([path]);
};

window.deleteSelectedRecordings = async function () {
    const selectedFiles = getSelectedFiles();
    if (selectedFiles.length === 0) return;

    const message = selectedFiles.length === 1
        ? '确认删除这条录音吗？此操作不可撤销。'
        : `确认删除选中的 ${selectedFiles.length} 条录音吗？此操作不可撤销。`;

    if (!confirm(message)) return;
    await deleteRecordingsByPaths(selectedFiles.map((file) => file.path));
};

window['renameRecording'] = async function (encodedPath) {
    const path = decodeURIComponent(encodedPath);
    const current = state.recordings.files.find((file) => file.path === path);
    if (!current) return;

    const nextName = prompt('请输入新的录音名称', current.name);
    if (!nextName || nextName.trim() === '' || nextName === current.name) return;

    try {
        state.recordings.openSelectionMoreMenu = false;
        state.recordings.openRowMenuPath = null;
        const result = await callNative('renameRecording', { oldPath: path, newName: nextName.trim() });
        if (!result.success) {
            throw new Error(result.error || '重命名失败');
        }
        showAlert('录音已重命名。', 'success');
        await loadAllFiles(true);
    } catch (error) {
        console.error(error);
        showAlert(error.message || '重命名失败', 'danger');
    }
};

window.renameSelectedRecording = function () {
    const [file] = getSelectedFiles();
    if (!file) return;
    window['renameRecording'](encodeURIComponent(file.path));
};

window.triggerImport = function () {
    if (hasNativeHandler('importFiles')) {
        window.webkit.messageHandlers.importFiles.postMessage({
            directories: state.recordings.directories
        });
        return;
    }

    showAlert('导入仅在 Mac 应用内可用。', 'info');
};

window.onImportFinished = function (importedCount, skippedCount) {
    const parts = [`已导入 ${importedCount} 个文件`];
    if (skippedCount > 0) {
        parts.push(`跳过 ${skippedCount} 个`);
    }
    showAlert(parts.join('，') + '。', 'success');
    loadAllFiles(true);
};

window.triggerRecordNow = function () {
    const button = document.getElementById('btn-record-now');
    if (!window.webkit?.messageHandlers) {
        showAlert('录音仅在 Mac 应用内可用。', 'info');
        return;
    }

    if (state.isRecording) {
        if (button) button.textContent = '停止中...';
        window.webkit.messageHandlers.stopRecording.postMessage({});
    } else {
        if (button) button.textContent = '启动中...';
        window.webkit.messageHandlers.startRecording.postMessage({});
    }
};

window.onRecordingStatus = function (isRecording, finalPath) {
    state.isRecording = isRecording;

    if (isRecording) {
        state.recordingStartedAt = Date.now();
        startRecordingTimer();
    } else {
        stopRecordingTimer();
    }

    updateRecordingUI();

    if (!isRecording && finalPath) {
        state.recordings.highlightPath = finalPath;
        loadAllFiles(true).then(() => {
            setTimeout(() => {
                state.recordings.highlightPath = null;
                renderRecordings();
            }, 5000);
        });
    }
};
