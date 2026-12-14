/**
 * AudioAgent i18n module — en/zh bilingual support.
 * Default language: English.
 */

const I18N_MESSAGES = {
    en: {
        // ---- generic ----
        'app.title': 'AudioAgent',
        'app.title.suffix': 'Recordings',
        'app.brand.note': 'Record, preview & analyze',
        'nav.recordings': 'Recordings',
        'nav.settings': 'Settings',

        // ---- hero / focus card ----
        'hero.title': 'Start recording anytime.',
        'hero.note': 'After recording, you can preview or analyze the same track.',
        'chip.save_location': 'Save to: {0}',
        'chip.save_location.empty': 'Save to: -',
        'chip.auto_analysis': 'Auto analysis: {0}',
        'chip.auto_analysis.off': 'Auto analysis: Off',
        'focus.title': 'Recording',
        'focus.live': ' Recording',
        'focus.live.saving': ' Saving M4A',
        'focus.live.mic': ' Recording (Microphone)',
        'focus.live.system': ' Recording (System + Mic)',
        'focus.live.systemonly': ' Recording (System Audio)',
        'focus.clock.ready': 'Ready',
        'focus.meta.recording': 'Pause keeps what was already captured',
        'focus.meta.saving': 'Capture stopped. Mixing and saving M4A; long recordings may take a while',
        'focus.meta.paused': 'Paused · click Resume or press ^P to continue',
        'focus.meta.idle': 'Finished files land in the list below, ready to preview or analyze',
        'flow.label': 'Main flow',
        'flow.step.record': 'Record',
        'flow.step.review': 'Review',
        'flow.step.analyze': 'Analyze',
        'flow.hint.unconfigured': 'Analysis is not configured.',
        'flow.hint.configure': 'Configure now',
        'flow.close': 'Close guide',
        'flow.hint.next': 'Next: ',
        'flow.hint.record': 'pick a mode, then start recording',
        'flow.hint.stop': 'stop when done, then preview or analyze',
        'flow.hint.saving': 'wait for the M4A to finish saving',
        'flow.hint.analyze': 'preview it or start analysis',
        'flow.hint.review': 'open the analysis result',
        'console.title': 'Recording console',
        'console.mode.mic': 'Microphone',
        'console.mode.meeting': 'Meeting (System + Mic)',
        'console.mode.system': 'System Audio Only',
        'console.hint.mic': 'Captures the microphone only.',
        'console.hint.meeting': 'Captures system audio and the microphone, mixed into one file.',
        'console.hint.system': 'Pick an app below. Each one is saved as its own file, and Stop ends only that one.',
        'listen.title': 'Sources',
        'listen.empty': 'No app has opened a playback stream yet.',
        'listen.stop_all': 'Stop all',
        'listen.listening': 'Listening',
        'listen.auto_paused': 'Auto-paused',
        'listen.idle': 'Silent',
        'listen.not_recording': 'Not recording',
        'listen.record': 'Record',
        'listen.stop': 'Stop',
        'listen.saving': 'Saving…',
        'listen.count': '{0} listening',
        'listen.blocked': 'Stop app listening before starting another recording.',
        'listen.busy': 'Stop the current recording before listening to an app.',
        'listen.no_audio': 'This app has no audio to record right now.',
        'console.hint.recording': 'Recording now. Pause keeps what was already captured.',
        'console.hint.saving': 'Please wait. Do not close the app until the M4A is ready.',
        'latest.tag': 'Latest',
        'btn.analyze_now': 'Analyze now',
        'btn.settings': 'Settings',
        'btn.back': '← Back',
        'list.col.actions': 'Actions',
        'btn.record': 'Record Now',
        'btn.record.title': 'Record Now (^R)',
        'btn.system': 'Record System Audio',
        'btn.system.title': 'Record system audio only, without the microphone',
        'btn.stop': 'Stop Recording',
        'btn.stop.title': 'Stop Recording (^S)',
        'btn.saving': 'Saving…',
        'btn.saving.title': 'Saving M4A. Please wait.',
        'btn.pause': 'Pause',
        'btn.pause.title': 'Pause Recording (^P)',
        'btn.resume': 'Resume',
        'btn.resume.title': 'Resume Recording (^P)',
        'btn.import': 'Import Audio',
        'btn.meeting': 'Meeting Recording',
        'btn.meeting.title': 'Record system audio + microphone together (Ctrl+Alt+M)',

        // ---- recording list ----
        'list.title': 'Recordings',
        'list.search_placeholder': 'Search recordings',
        'list.search.clear': 'Clear search',
        'list.col.recording': 'Recording',
        'list.col.duration': 'Duration',
        'list.col.analysis': 'Analysis Status',
        'list.count': '{0} recording(s)',
        'list.empty': 'No recordings',
        'list.page': 'Page {0} / {1}',
        'list.page.newer': 'Newer',
        'list.page.older': 'Older',
        'list.tag.latest': 'New',

        // ---- selection bar ----
        'sel.count': '{0} selected',
        'sel.title.empty': 'Select a recording',
        'sel.title.multi': 'Only delete is available for multiple selections',
        'sel.btn.preview': 'Preview',
        'sel.btn.analyze': 'Analyze',
        'sel.btn.more': 'More ▾',
        'sel.btn.delete': 'Delete',

        // ---- row menu ----
        'row.menu.preview': 'Preview',
        'row.menu.analyze': 'Analyze',
        'row.menu.rename': 'Rename',
        'row.menu.locate': 'Reveal in Finder',
        'row.menu.delete': 'Delete',
        'row.menu.more': '⋯',

        // ---- analysis menu ----
        'analysis.ima': 'IMA Analysis',
        'analysis.api': 'API Analysis',
        'analysis.model': 'Model Analysis',
        'analysis.claw': 'Claw Analysis',

        // ---- analysis states ----
        'state.pending': 'Pending',
        'state.submitted': 'Submitted',
        'state.placeholder': 'Awaiting connection',
        'state.unconfigured': 'Not configured',
        'state.failed': 'Failed',
        'state.completed': 'Completed',

        // ---- settings: storage ----
        'settings.storage': 'Storage',
        'settings.storage.note': 'Set where new recordings are saved.',
        'settings.storage.default_folder': 'Default recording folder',
        'settings.storage.default_folder.empty': 'Not set',
        'settings.storage.open': 'Open',
        'settings.storage.change': 'Change',
        'settings.storage.additional': 'Additional audio sources',
        'settings.storage.additional.desc': 'Add recordings from other local folders',
        'settings.storage.add_folder': 'Add Folder',
        'settings.storage.empty': 'No additional audio sources',
        'settings.storage.default_tag': 'Default',
        'settings.storage.remove': 'Remove',

        // ---- settings: display ----
        'settings.display': 'Display',
        'settings.display.note': 'Control light, dark, and system appearance. Changes save automatically.',
        'settings.display.language': 'Language',
        'settings.display.language.desc': 'Switch between English and Chinese. Takes effect immediately.',
        'settings.display.appearance': 'Appearance',
        'settings.display.appearance.desc': 'Light and dark apply instantly. System follows macOS.',
        'settings.display.flow_guide': 'Main flow guide',
        'settings.display.flow_guide.desc': 'Show the Record - Review - Analyze steps on top of the recordings page. Turn it back on here after closing it.',
        'settings.display.appearance.system': 'System',
        'settings.display.appearance.light': 'Light',
        'settings.display.appearance.dark': 'Dark',

        // ---- settings: desktop executor ----
        'settings.executor': 'Desktop Executor',
        'settings.executor.note': 'Used to connect local `macos-mcp`. AudioAgent spawns its own MCP subprocess; manually started stdio processes cannot be shared. If installed at `~/macmcp`, fill the actual executable path, not the directory. First use requires enabling "Accessibility" permissions for `AudioAgent` / `python3.11` / `macos-mcp`.',
        'settings.executor.command_path': 'Command path',
        'settings.executor.command_path.desc': 'Use an absolute path for `macos-mcp` to avoid incomplete PATH when launched from Finder.',
        'settings.executor.command_args': 'Launch arguments',
        'settings.executor.command_args.desc': 'First version defaults to `serve` via stdio transport, no extra port needed.',
        'settings.executor.connection_status': 'Connection status',
        'settings.executor.connection_status.default': 'Not tested',
        'settings.executor.test_connection': 'Test Connection',
        'settings.executor.server_info': 'Server info',
        'settings.executor.server_info.desc': 'Server name / version from last handshake',
        'settings.executor.server_info.default': 'Not connected',
        'settings.executor.tools_info': 'Tools overview',
        'settings.executor.tools_info.desc': 'Tool count and names from last `tools/list`',
        'settings.executor.tools_info.default': 'Not loaded',
        'settings.executor.connecting': 'Connecting to macos-mcp...',
        'settings.executor.connected': 'Connected',
        'settings.executor.connect_failed': 'Connection failed',
        'settings.executor.tools_summary': '{0} tools: {1}',
        'settings.executor.tools_read': 'Loaded',

        // ---- settings: analysis ----
        'settings.analysis': 'Analysis',
        'settings.analysis.note': 'Manage default analysis mode, auto-analysis, and provider config. Changes save automatically.',
        'settings.analysis.default_target': 'Default analysis mode',
        'settings.analysis.default_target.desc': 'Mode used when the Analyze button is clicked',
        'settings.analysis.auto_run': 'Auto-analyze after recording',
        'settings.analysis.auto_run.desc': 'Automatically launch analysis using the default target after recording',

        // ---- analysis: IMA ----
        'analysis.ima.url': 'IMA address / Deep Link (optional)',
        'analysis.ima.url.desc': 'Prefers launching local Tencent IMA directly; this address is only a fallback',
        'analysis.ima.url.placeholder': 'e.g. ima://analyze?file={file_path}',

        // ---- analysis: API ----
        'analysis.api.type': 'API type',
        'analysis.api.type.desc': 'For task-based speech recognition APIs, e.g. Volcengine file recognition',
        'analysis.api.app_key': 'App Key / App ID',
        'analysis.api.app_key.desc': 'Application identifier required by the provider',
        'analysis.api.app_key.placeholder': 'Enter App Key or App ID',
        'analysis.api.base_url': 'Base URL',
        'analysis.api.base_url.desc': 'Service endpoint for API mode',
        'analysis.api.key': 'Access Key / API Key',
        'analysis.api.key.desc': 'Credentials used to access the recognition API',
        'analysis.api.key.placeholder': 'Enter API Key',
        'analysis.api.resource_id': 'Resource ID',
        'analysis.api.resource_id.desc': 'e.g. volc.seedasr.auc',
        'analysis.api.resource_id.placeholder': 'Enter Resource ID',
        'analysis.api.language': 'Language',
        'analysis.api.language.desc': 'Leave empty for server default',
        'analysis.api.language.placeholder': 'e.g. zh-CN / en-US',
        'analysis.api.punctuation': 'Auto punctuation',
        'analysis.api.punctuation.desc': 'Automatically add punctuation to results',
        'analysis.api.itn': 'ITN normalization',
        'analysis.api.itn.desc': 'e.g. normalize spoken numbers to written form',
        'analysis.api.speaker': 'Speaker diarization',
        'analysis.api.speaker.desc': 'Best for multi-speaker meeting recordings',
        'analysis.api.upload_url': 'Signing service URL',
        'analysis.api.upload_url.desc': 'Returns pre-signed PUT URLs to upload audio to object storage',
        'analysis.api.upload_token': 'Signing service token (optional)',
        'analysis.api.upload_token.desc': 'If your signing service requires auth, enter a Bearer token',
        'analysis.api.upload_token.placeholder': 'Enter signing service token',

        // ---- analysis: model ----
        'analysis.model.provider': 'Model Provider',
        'analysis.model.provider.desc': 'For traditional provider + model invocation',
        'analysis.model.base_url': 'Base URL',
        'analysis.model.base_url.desc': 'For compatible gateways or custom endpoints',
        'analysis.model.api_key': 'API Key',
        'analysis.model.api_key.desc': 'Access credentials for model analysis',
        'analysis.model.api_key.placeholder': 'Enter API Key',
        'analysis.model.name': 'Model name',
        'analysis.model.name.desc': 'e.g. omni / audio / speech models',
        'analysis.model.name.placeholder': 'Enter model name',

        // ---- analysis: claw ----
        'analysis.claw.provider': 'Claw Provider',
        'analysis.claw.provider.desc': 'Connect to Hermes, OpenClaw, or custom agent gateways',
        'analysis.claw.ws_url': 'WebSocket URL',
        'analysis.claw.ws_url.desc': 'Claw long-connection endpoint, must use ws:// or wss://',
        'analysis.claw.protocol': 'Protocol type',
        'analysis.claw.protocol.desc': 'First version defaults to Hermes JSON-RPC; OpenClaw / Custom can be extended later',
        'analysis.claw.auth_mode': 'Authentication',
        'analysis.claw.auth_mode.desc': 'Supports none, pair code, and App ID / Secret',
        'analysis.claw.auth_mode.none': 'No auth',
        'analysis.claw.auth_mode.pair_code': 'Pair code',
        'analysis.claw.auth_mode.app_id_secret': 'App ID / Secret',
        'analysis.claw.pair_code': 'Pair code',
        'analysis.claw.pair_code.desc': 'For local or one-time binding, like QR or temp auth codes',
        'analysis.claw.pair_code.placeholder': 'Enter pair code',
        'analysis.claw.app_id': 'App ID',
        'analysis.claw.app_id.desc': 'Identifies this AudioAgent client',
        'analysis.claw.app_id.placeholder': 'Enter App ID',
        'analysis.claw.app_secret': 'App Secret',
        'analysis.claw.app_secret.desc': 'Used to exchange for access tokens; avoid exposing in logs',
        'analysis.claw.app_secret.placeholder': 'Enter App Secret',
        'analysis.claw.access_token': 'Access token (optional)',
        'analysis.claw.access_token.desc': 'Can be filled directly for debugging; normally obtained via pair code or App Secret',
        'analysis.claw.access_token.placeholder': 'Optional',
        'analysis.claw.prompt': 'Analysis prompt',
        'analysis.claw.prompt.desc': 'Controls whether the agent transcribes, summarizes, or extracts action items',
        'analysis.claw.prompt.placeholder': 'Transcribe this audio, then output summary, key conclusions, and action items.',
        'analysis.claw.connect_timeout': 'Connection timeout (seconds)',
        'analysis.claw.connect_timeout.desc': 'Time to wait for the gateway when establishing WebSocket',
        'analysis.claw.task_timeout': 'Task timeout (seconds)',
        'analysis.claw.task_timeout.desc': 'Maximum wait for the agent to complete transcription and analysis',

        // ---- target labels ----
        'target.ima': 'IMA',
        'target.api': 'API',
        'target.model': 'Model',
        'target.claw': 'Claw',

        // ---- date ----
        'date.unknown': 'Unknown date',

        // ---- alerts ----
        'alert.scan_failed': 'Failed to scan folder: {0}',
        'alert.delete_single_confirm': 'Are you sure you want to delete this recording? This cannot be undone.',
        'alert.delete_multi_confirm': 'Are you sure you want to delete {0} recording(s)? This cannot be undone.',
        'alert.delete_single_done': 'Recording deleted.',
        'alert.delete_multi_done': '{0} recording(s) deleted.',
        'alert.delete_failed': 'Delete failed',
        'alert.rename_prompt': 'Enter a new recording name',
        'alert.rename_done': 'Recording renamed.',
        'alert.rename_failed': 'Rename failed',
        'alert.folder_default_cannot_remove': 'The default recording folder cannot be removed.',
        'alert.folder_default_updated': 'Default recording folder updated.',
        'alert.folder_default_not_set': 'Default recording folder is not set.',
        'alert.folder_change_mac_only': 'Changing the default folder is only available in the Mac app.',
        'alert.import_mac_only': 'Import is only available in the Mac app.',
        'alert.record_mac_only': 'Recording is only available in the Mac app.',
        'alert.meeting_unavailable': 'Meeting recording (system audio + mic) is not available in this build.',
        'alert.import_done': 'Imported {0} file(s)',
        'alert.import_skipped': 'skipped {0}',
        'alert.dir_prompt': 'Enter a folder path:',
        'alert.analyze_failed': 'Analysis failed to start',
        'alert.display_saved': 'Display settings saved.',
        'alert.display_save_failed': 'Failed to save display settings',
        'alert.display_not_supported': 'Cannot save display settings in this environment.',
        'alert.executor_saved': 'Desktop executor settings saved.',
        'alert.executor_save_failed': 'Failed to save desktop executor settings',
        'alert.executor_not_supported': 'Cannot save desktop executor settings in this environment.',
        'alert.executor_connected': 'Desktop executor connected.',
        'alert.executor_connect_failed': 'Desktop executor connection failed',
        'alert.executor_test_not_supported': 'Cannot test desktop executor in this environment.',
        'alert.analysis_saved': 'Analysis settings saved.',
        'alert.analysis_save_failed': 'Failed to save analysis settings',
        'alert.analysis_not_supported': 'Cannot save analysis settings in this environment.',

        // ---- recording status ----
        'rec.stopping': 'Stopping...',
        'rec.starting': 'Starting...',
        'rec.pausing': 'Pausing...',
        'rec.resuming': 'Resuming...',
    },

    zh: {
        // ---- generic ----
        'app.title': 'AudioAgent',
        'app.title.suffix': '录音',
        'app.brand.note': '录音、试听与分析',
        'nav.recordings': '录音',
        'nav.settings': '设置',

        // ---- hero / focus card ----
        'hero.title': '随时开始录音。',
        'hero.note': '录音完成后可在同一条记录上继续试听或发起分析。',
        'chip.save_location': '保存位置: {0}',
        'chip.save_location.empty': '保存位置: -',
        'chip.auto_analysis': '自动分析: {0}',
        'chip.auto_analysis.off': '自动分析: 已关闭',
        'focus.title': '录音中',
        'focus.live': ' 正在录音',
        'focus.live.saving': ' 正在保存 M4A',
        'focus.live.mic': ' 正在录音 · 麦克风',
        'focus.live.system': ' 正在录音 · 系统声音+麦克风',
        'focus.live.systemonly': ' 正在录音 · 系统声音',
        'focus.clock.ready': '准备就绪',
        'focus.meta.recording': '暂停不会丢失已录内容',
        'focus.meta.saving': '采集已停止，正在混流并保存 M4A；长录音需要一些时间',
        'focus.meta.paused': '已暂停 · 点击“继续”或按 ^P 恢复',
        'focus.meta.idle': '录制完成后会自动加入下方列表，可直接试听或分析',
        'flow.label': '主流程',
        'flow.step.record': '录制',
        'flow.step.review': '查看',
        'flow.step.analyze': '分析',
        'flow.hint.unconfigured': '分析尚未配置。',
        'flow.hint.configure': '前往设置',
        'flow.close': '关闭指引',
        'flow.hint.next': '下一步：',
        'flow.hint.record': '选择模式后开始录制',
        'flow.hint.stop': '停止后即可试听或发起分析',
        'flow.hint.saving': '等待 M4A 保存完成',
        'flow.hint.analyze': '试听或直接发起分析',
        'flow.hint.review': '查看分析结果',
        'console.title': '录音控制台',
        'console.mode.mic': '麦克风',
        'console.mode.meeting': '会议（系统 + 麦克风）',
        'console.mode.system': '仅系统声音',
        'console.hint.mic': '仅采集本机麦克风。',
        'console.hint.meeting': '同时采集系统声音与麦克风，混音成单文件。',
        'console.hint.system': '从下面的列表选择程序。每套单独保存，停止只结束这一路。',
        'listen.title': '监听来源',
        'listen.empty': '还没有程序打开播放通道。',
        'listen.stop_all': '全部停止',
        'listen.listening': '正在监听',
        'listen.auto_paused': '已自动暂停',
        'listen.idle': '未播放',
        'listen.not_recording': '未录制',
        'listen.record': '录制',
        'listen.stop': '停止',
        'listen.saving': '正在保存…',
        'listen.count': '{0} 路正在监听',
        'listen.blocked': '请先停止正在监听的程序，再开始其他录音。',
        'listen.busy': '请先停止当前录音，再监听其他程序。',
        'listen.no_audio': '这个程序当前没有可录制的声音。',
        'console.hint.recording': '正在录制 · 暂停不会丢失已录内容。',
        'console.hint.saving': '请等待保存完成，期间不要关闭应用。',
        'latest.tag': '最新',
        'btn.analyze_now': '立即分析',
        'btn.settings': '设置',
        'btn.back': '← 返回',
        'list.col.actions': '操作',
        'btn.record': '开始录音',
        'btn.record.title': '开始录音 (^R)',
        'btn.system': '录制系统声音',
        'btn.system.title': '仅录制系统声音，不使用麦克风',
        'btn.stop': '停止录音',
        'btn.stop.title': '停止录音 (^S)',
        'btn.saving': '正在保存…',
        'btn.saving.title': '正在保存 M4A，请稍候',
        'btn.pause': '暂停',
        'btn.pause.title': '暂停录音 (^P)',
        'btn.resume': '继续',
        'btn.resume.title': '继续录音 (^P)',
        'btn.import': '导入音频',
        'btn.meeting': '会议录音',
        'btn.meeting.title': '同时录制系统声音与麦克风 (Ctrl+Alt+M)',

        // ---- recording list ----
        'list.title': '录音列表',
        'list.search_placeholder': '搜索录音',
        'list.search.clear': '清空搜索',
        'list.col.recording': '录音',
        'list.col.duration': '时长',
        'list.col.analysis': '分析状态',
        'list.count': '共 {0} 条录音',
        'list.empty': '暂无录音',
        'list.page': '第 {0} / {1} 页',
        'list.page.newer': '较新',
        'list.page.older': '较早',
        'list.tag.latest': '最新',

        // ---- selection bar ----
        'sel.count': '已选 {0} 项',
        'sel.title.empty': '请选择录音',
        'sel.title.multi': '多选时仅支持删除',
        'sel.btn.preview': '试听',
        'sel.btn.analyze': '分析',
        'sel.btn.more': '更多 ▾',
        'sel.btn.delete': '删除',

        // ---- row menu ----
        'row.menu.preview': '试听',
        'row.menu.analyze': '分析',
        'row.menu.rename': '重命名',
        'row.menu.locate': '打开位置',
        'row.menu.delete': '删除',
        'row.menu.more': '⋯',

        // ---- analysis menu ----
        'analysis.ima': 'IMA 分析',
        'analysis.api': 'API 分析',
        'analysis.model': '模型分析',
        'analysis.claw': 'Claw 分析',

        // ---- analysis states ----
        'state.pending': '待分析',
        'state.submitted': '已发送',
        'state.placeholder': '待接入',
        'state.unconfigured': '待配置',
        'state.failed': '失败',
        'state.completed': '已完成',

        // ---- settings: storage ----
        'settings.storage': '存储',
        'settings.storage.note': '设置新录音的保存位置。',
        'settings.storage.default_folder': '默认录音文件夹',
        'settings.storage.default_folder.empty': '未设置',
        'settings.storage.open': '打开',
        'settings.storage.change': '更改',
        'settings.storage.additional': '附加音频来源',
        'settings.storage.additional.desc': '可添加其他本地文件夹中的录音',
        'settings.storage.add_folder': '添加文件夹',
        'settings.storage.empty': '暂无附加音频来源',
        'settings.storage.default_tag': '默认',
        'settings.storage.remove': '移除',

        // ---- settings: display ----
        'settings.display': '显示',
        'settings.display.note': '控制界面的浅色、深色和跟随系统策略，选择后自动保存。',
        'settings.display.language': '语言',
        'settings.display.language.desc': '切换英文和中文，立即生效。',
        'settings.display.appearance': '外观模式',
        'settings.display.appearance.desc': '浅色与深色会立即生效，跟随系统会自动响应 macOS 外观切换。',
        'settings.display.flow_guide': '主流程指引',
        'settings.display.flow_guide.desc': '在录音页顶部显示「录制 → 查看 → 分析」三步提示。关掉后可以在这里重新打开。',
        'settings.display.appearance.system': '跟随系统',
        'settings.display.appearance.light': '浅色',
        'settings.display.appearance.dark': '深色',

        // ---- settings: desktop executor ----
        'settings.executor': '桌面执行器',
        'settings.executor.note': '用于连接本机的 `macos-mcp`。AudioAgent 会自行拉起一个新的 MCP 子进程，命令行里手动开的 stdio 进程不会被多个客户端复用。若安装目录是 `~/macmcp`，这里要填的是其中真正的可执行文件路径，而不是目录本身；首次使用还需要在系统里给 `AudioAgent` / `python3.11` / `macos-mcp` 相关进程开启"辅助功能"权限。',
        'settings.executor.command_path': '命令路径',
        'settings.executor.command_path.desc': '建议填写 `macos-mcp` 的绝对路径，避免 Finder 启动时 PATH 不完整。',
        'settings.executor.command_args': '启动参数',
        'settings.executor.command_args.desc': '第一版默认使用 `serve` 并走 stdio 传输，不额外占端口。',
        'settings.executor.connection_status': '连接状态',
        'settings.executor.connection_status.default': '尚未检测',
        'settings.executor.test_connection': '测试连接',
        'settings.executor.server_info': '服务信息',
        'settings.executor.server_info.desc': '最近一次握手返回的 server name / version',
        'settings.executor.server_info.default': '未连接',
        'settings.executor.tools_info': '工具概览',
        'settings.executor.tools_info.desc': '最近一次 `tools/list` 返回的工具数量和前几个工具名',
        'settings.executor.tools_info.default': '尚未读取',
        'settings.executor.connecting': '正在连接 macos-mcp...',
        'settings.executor.connected': '已连接',
        'settings.executor.connect_failed': '连接失败',
        'settings.executor.tools_summary': '{0} 个工具：{1}',
        'settings.executor.tools_read': '已读取',

        // ---- settings: analysis ----
        'settings.analysis': '分析',
        'settings.analysis.note': '管理默认分析模式、自动分析和对应的接入配置，修改后自动保存。',
        'settings.analysis.default_target': '默认分析模式',
        'settings.analysis.default_target.desc': '分析按钮默认执行的模式',
        'settings.analysis.auto_run': '录音后自动分析',
        'settings.analysis.auto_run.desc': '录音结束后自动按默认目标发起分析',

        // ---- analysis: IMA ----
        'analysis.ima.url': 'IMA 地址 / Deep Link（可选）',
        'analysis.ima.url.desc': '优先直接拉起本地腾讯 ima，只有兜底时才使用这里的地址',
        'analysis.ima.url.placeholder': '例如 ima://analyze?file={file_path}',

        // ---- analysis: API ----
        'analysis.api.type': 'API 类型',
        'analysis.api.type.desc': '用于任务式语音识别接口，例如火山引擎文件识别',
        'analysis.api.app_key': 'App Key / App ID',
        'analysis.api.app_key.desc': '火山大模型录音文件识别需要的应用标识',
        'analysis.api.app_key.placeholder': '请输入 App Key 或 App ID',
        'analysis.api.base_url': 'Base URL',
        'analysis.api.base_url.desc': 'API 模式的服务地址',
        'analysis.api.key': 'Access Key / API Key',
        'analysis.api.key.desc': '用于访问火山识别接口的访问凭证',
        'analysis.api.key.placeholder': '请输入 API Key',
        'analysis.api.resource_id': '资源 ID',
        'analysis.api.resource_id.desc': '例如 volc.seedasr.auc',
        'analysis.api.resource_id.placeholder': '请输入资源 ID',
        'analysis.api.language': '语言',
        'analysis.api.language.desc': '留空时走服务默认识别策略',
        'analysis.api.language.placeholder': '例如 zh-CN / en-US',
        'analysis.api.punctuation': '自动标点',
        'analysis.api.punctuation.desc': '识别结果自动补齐标点',
        'analysis.api.itn': 'ITN 规范化',
        'analysis.api.itn.desc': '例如将口语数字规范为书面数字',
        'analysis.api.speaker': '说话人分离',
        'analysis.api.speaker.desc': '适合多人会议录音的区分场景',
        'analysis.api.upload_url': '签名服务地址',
        'analysis.api.upload_url.desc': '返回预签名 PUT URL，用于把音频上传到对象存储',
        'analysis.api.upload_token': '签名服务 Token（可选）',
        'analysis.api.upload_token.desc': '如果你的签名服务需要鉴权，可在这里填写 Bearer Token',
        'analysis.api.upload_token.placeholder': '请输入签名服务 Token',

        // ---- analysis: model ----
        'analysis.model.provider': '模型 Provider',
        'analysis.model.provider.desc': '适用于传统 provider + model 的调用方式',
        'analysis.model.base_url': 'Base URL',
        'analysis.model.base_url.desc': '用于兼容网关或自定义地址',
        'analysis.model.api_key': 'API Key',
        'analysis.model.api_key.desc': '模型分析使用的访问凭证',
        'analysis.model.api_key.placeholder': '请输入 API Key',
        'analysis.model.name': '模型名',
        'analysis.model.name.desc': '例如 omni / audio / speech 类模型',
        'analysis.model.name.placeholder': '请输入模型名',

        // ---- analysis: claw ----
        'analysis.claw.provider': 'Claw Provider',
        'analysis.claw.provider.desc': '用于对接 Hermes、OpenClaw 或自定义智能体网关',
        'analysis.claw.ws_url': 'WebSocket 地址',
        'analysis.claw.ws_url.desc': 'Claw 长连接入口，需使用 ws:// 或 wss://',
        'analysis.claw.protocol': '协议类型',
        'analysis.claw.protocol.desc': '首版默认按 Hermes JSON-RPC 形态预留，可后续扩展 OpenClaw / Custom 协议',
        'analysis.claw.auth_mode': '认证方式',
        'analysis.claw.auth_mode.desc': '支持免认证、配对码以及 App ID / Secret 三种接入形态',
        'analysis.claw.auth_mode.none': '免认证',
        'analysis.claw.auth_mode.pair_code': '配对码',
        'analysis.claw.auth_mode.app_id_secret': 'App ID / Secret',
        'analysis.claw.pair_code': '配对码',
        'analysis.claw.pair_code.desc': '适合本地或一次性绑定场景，类似扫码或临时授权码',
        'analysis.claw.pair_code.placeholder': '请输入配对码',
        'analysis.claw.app_id': 'App ID',
        'analysis.claw.app_id.desc': '用于标识当前 AudioAgent 客户端身份',
        'analysis.claw.app_id.placeholder': '请输入 App ID',
        'analysis.claw.app_secret': 'App Secret',
        'analysis.claw.app_secret.desc': '用于向智能体网关换取访问票据，不建议在日志中明文暴露',
        'analysis.claw.app_secret.placeholder': '请输入 App Secret',
        'analysis.claw.access_token': '访问票据 / Token（可选）',
        'analysis.claw.access_token.desc': '调试时可直接填写，正式接入时通常由配对码或 App Secret 换取',
        'analysis.claw.access_token.placeholder': '可选',
        'analysis.claw.prompt': '分析提示词',
        'analysis.claw.prompt.desc': '用于控制智能体收到音频后要输出转写、摘要或待办等结果',
        'analysis.claw.prompt.placeholder': '请转写这段音频，并输出摘要、关键结论和待办事项。',
        'analysis.claw.connect_timeout': '连接超时（秒）',
        'analysis.claw.connect_timeout.desc': '建立 WebSocket 时等待网关就绪的时间',
        'analysis.claw.task_timeout': '任务超时（秒）',
        'analysis.claw.task_timeout.desc': '等待智能体完成转写和分析的最长时间',

        // ---- target labels ----
        'target.ima': 'IMA',
        'target.api': 'API',
        'target.model': '模型',
        'target.claw': 'Claw',

        // ---- date ----
        'date.unknown': '未知时间',

        // ---- alerts ----
        'alert.scan_failed': '扫描文件夹失败: {0}',
        'alert.delete_single_confirm': '确认删除这条录音吗？此操作不可撤销。',
        'alert.delete_multi_confirm': '确认删除选中的 {0} 条录音吗？此操作不可撤销。',
        'alert.delete_single_done': '录音已删除。',
        'alert.delete_multi_done': '已删除 {0} 条录音。',
        'alert.delete_failed': '删除失败',
        'alert.rename_prompt': '请输入新的录音名称',
        'alert.rename_done': '录音已重命名。',
        'alert.rename_failed': '重命名失败',
        'alert.folder_default_cannot_remove': '默认录音文件夹不能移除。',
        'alert.folder_default_updated': '默认录音文件夹已更新。',
        'alert.folder_default_not_set': '默认录音文件夹未设置。',
        'alert.folder_change_mac_only': '默认录音文件夹修改仅在 Mac 应用内可用。',
        'alert.import_mac_only': '导入仅在 Mac 应用内可用。',
        'alert.record_mac_only': '录音仅在 Mac 应用内可用。',
        'alert.meeting_unavailable': '当前版本不支持会议录音（系统声音+麦克风）。',
        'alert.import_done': '已导入 {0} 个文件',
        'alert.import_skipped': '跳过 {0} 个',
        'alert.dir_prompt': '请输入文件夹路径:',
        'alert.analyze_failed': '分析发起失败',
        'alert.display_saved': '显示设置已保存。',
        'alert.display_save_failed': '保存显示设置失败',
        'alert.display_not_supported': '当前环境不支持保存显示设置。',
        'alert.executor_saved': '桌面执行器设置已保存。',
        'alert.executor_save_failed': '保存桌面执行器设置失败',
        'alert.executor_not_supported': '当前环境不支持保存桌面执行器设置。',
        'alert.executor_connected': '桌面执行器连接成功。',
        'alert.executor_connect_failed': '桌面执行器连接失败',
        'alert.executor_test_not_supported': '当前环境不支持测试桌面执行器连接。',
        'alert.analysis_saved': '分析设置已保存。',
        'alert.analysis_save_failed': '保存分析设置失败',
        'alert.analysis_not_supported': '当前环境不支持保存分析设置。',

        // ---- recording status ----
        'rec.stopping': '停止中...',
        'rec.starting': '启动中...',
        'rec.pausing': '暂停中...',
        'rec.resuming': '继续中...',
    }
};

const i18n = {
    currentLang: 'en',

    init(lang) {
        this.currentLang = (lang === 'zh') ? 'zh' : 'en';
    },

    t(key, ...args) {
        const dict = I18N_MESSAGES[this.currentLang] || I18N_MESSAGES.en;
        let str = dict[key];
        if (str === undefined) {
            str = (I18N_MESSAGES.en[key] !== undefined) ? I18N_MESSAGES.en[key] : key;
        }
        if (args.length > 0) {
            return str.replace(/\{(\d+)\}/g, (match, index) => {
                const i = parseInt(index, 10);
                return (i < args.length && args[i] !== undefined && args[i] !== null) ? String(args[i]) : match;
            });
        }
        return str;
    },

    formatDate(timestamp) {
        if (!timestamp) return this.t('date.unknown');
        const locale = this.currentLang === 'zh' ? 'zh-CN' : 'en-US';
        return new Date(timestamp * 1000).toLocaleString(locale);
    },

    applyToDOM() {
        const lang = this.currentLang;
        document.documentElement.lang = (lang === 'zh') ? 'zh-CN' : 'en';

        document.querySelectorAll('[data-i18n]').forEach((el) => {
            const key = el.getAttribute('data-i18n');
            el.textContent = this.t(key);
        });

        document.querySelectorAll('[data-i18n-html]').forEach((el) => {
            const key = el.getAttribute('data-i18n-html');
            el.innerHTML = this.t(key);
        });

        document.querySelectorAll('[data-i18n-title]').forEach((el) => {
            const key = el.getAttribute('data-i18n-title');
            el.title = this.t(key);
        });

        document.querySelectorAll('[data-i18n-placeholder]').forEach((el) => {
            const key = el.getAttribute('data-i18n-placeholder');
            el.placeholder = this.t(key);
        });

        document.querySelectorAll('[data-i18n-aria-label]').forEach((el) => {
            const key = el.getAttribute('data-i18n-aria-label');
            el.setAttribute('aria-label', this.t(key));
        });
    }
};

window.i18n = i18n;
