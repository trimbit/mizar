# Web 串流插件的集成与迁移设计

[六阶段方案](../maintenance-plan.zh-CN.md) · [协议验证](compatibility.md) · [验收方法](verification.md)

**目标**　让 Web 串流前端（`play/`）与跨平台协议核保持清晰、类型安全的宿主边界：当前服务 Mizar 自身质量演进（**Mac 端为自有服务端，不在 Mizar 内强拆 C++ 后端目录或做跨宿主源码包**）；未来在 Windows 基地版下游仓库（如 `lumen-main`）按需自行编译时，可沿用独立 `play/` 目录 + 薄宿主适配文件的最小侵入方式复用，不再使用旧逐文件同步锁约束 Mac 端开发。

## 1. 为什么选择编译期接入

| 路线 | 适用点 | 限制与决定 |
|---|---|---|
| 旧逐文件同步 | 曾用于核对历史双仓文件 | 路径改写、语言合并和同步锁会持续束缚 Mac 端正常开发，**已决定弃用**，不再作为过渡期门禁 |
| 版本化源码包和编译期模块 | 沿用 CMake、现有 C++ 和 Web 工具链，直接交接编码数据 | 首选。升级需要重新构建宿主；必须控制头文件、编译选项和依赖泄漏 |
| DLL / dylib 运行时加载 | 可以单独替换动态库 | 当前没有热装卸需求。ABI、回调生命周期和跨库释放成本高，暂缓 |
| 独立媒体服务 | 进程隔离 | 额外 IPC、内存交接和部署复杂度需要证据支持，暂缓 |

先在当前仓库内验证。拟议路径为 `modules/web-streaming/`，名称和目录可根据编译依赖调整。在证明可独立打包前不拆新仓库，不使用 Git 子模块，不引入插件管理器。用户所说的插件在此指**可选编译、独立版本、宿主提供适配**。若两端已有能够独立工作的 WebRTC 后端，优先证明同一播放器可分别接入，再决定哪些后端实现值得共享。

## 2. 宿主与模块分别负责什么

~~~text
浏览器 /play
  ├─ 播放器、HUD、输入、设置、媒体播放
  └─ 既有 HTTP 信令与 DataChannel
          │
宿主 HTTPS 入口 ─ 身份、会话范围、同源策略、权限
          │
Web 串流公共实现 ─ 协议、媒体发送、可选扩展
          │
       宿主适配
       ├─ Mizar → Swift 宿主、macOS 采集、VT、Core Audio
       └─ 基地版 → 既有管理端、Windows 显示、编码、输入与音频
~~~

| 内容 | Web 功能包 | Mizar 和基地版各自保留 |
|---|---|---|
| 页面 | 播放器根组件、控件、可选插槽、公共样式、语言和测试 | HTML 挂载、导航、主题、登录和失效会话处理 |
| HTTP | 参数模型、应答体、错误类别、可复用的业务处理 | 端口、TLS、路由注册、请求限制、身份、授权和响应发送 |
| WebRTC | 双方认可的信令、SDP、ICE、RTP、RTCP、RTX、发送调度和控制消息 | 现有服务配置、TURN 凭据来源、应用启动、资源仲裁 |
| 视频与音频 | 消费已编码帧和时间戳，报告反馈与能力请求 | 捕获、编码、设备选择、实际码率上限、显示及麦克风 |
| 输入 | 浏览器事件规范化、现有线格式、断开时释放请求 | 授权、会话归属、设备注入及系统映射 |
| 文件与剪贴板 | 传输状态、进度、分块和通用消息格式 | 可访问目录、路径规范、系统访问、上传目录配置、撤权与清理 |
| 数据 | Web 设置、备份格式、按键布局及必要的读入迁移 | 账户、配对、宿主配置、凭据、日志和升级策略 |

**明确不交付给 Windows**　Mizar Admin、SwiftUI、WKWebView 令牌、macOS 虚拟显示与 Metal、VideoToolbox、Core Audio、主机登录启动及 macOS 专用签名发布逻辑。Windows 原有登录、导航、NVENC、VDD、VRR 和管理端设置继续由基地版维护。

## 3. 先确认真实依赖，再确定接口

现有 [webrtc_host.h](../../src/webrtc/webrtc_host.h) 已提供应用列表、应用选择、`prepare_host_session`、`release_pending_host_session`、`release_stopped_host_session`、缩放和光标覆盖。先复用这些能力。[webrtc_transport.cpp](../../src/webrtc_transport.cpp#L37) 仍直接读取多种宿主头文件。旧同步清单**不含整个传输实现**，复制 66 项不能得到完整的独立后端。

| 待核查的直接依赖 | 迁移办法 | 通过依据 |
|---|---|---|
| config、globals、logging | 创建会话时传必要值，热更新按现有事件通知。宿主提供日志出口 | 包外构建不依赖全局单例，敏感字段不出宿主 |
| platform/macos、HDR、虚拟显示 | 宿主返回有效显示模式、可用颜色和实际尺寸 | 不包含 Apple 专用头文件的最小宿主可编译 |
| stream、video、audio、abr | 沿现有媒体交接点传帧、反馈和结束原因。保留宿主对码率、分辨率和输出资源的决定权 | 没有新增逐帧拷贝和两套并行调节器 |
| input、clipboard、web_files | 宿主检查设备与会话权限后执行系统动作，包只使用允许的操作 | 拒绝或撤权后输入、上传、剪贴板不继续 |
| libdatachannel、OpenSSL 及已有依赖 | 消费约定的 CMake target 或包内已验证依赖清单，核查版本、构建开关、授权和符号 | 不重复链接两份库，不污染宿主其他目标的全局选项 |

第一步用一个最小测试宿主确认边界。只给真实用到的操作定义接口，避免一次引入一系列继承层。能用已有函数和结构体表达的直接复用。先测公共实现能否在源目录之外构建，再移动文件。

### 一次会话的所有权

| 时点 | 宿主动作 | 公共模块动作 | 失败或取消时 |
|---|---|---|---|
| 读取能力 | 确认当前身份、设备、配置和占用状态 | 生成当前用户可见选项 | 登录失效交回宿主，不把失败当成全部能力开启 |
| 提交 Offer | 检查请求并申请应用、显示和编码资源 | 校验请求、协商格式、创建连接 | 释放本次取得的资源，不关闭已运行的其他应用或会话 |
| 首帧 | 交付编码数据、时间戳和实际参数 | 按既有时序发送，处理启动 IDR | 超时或取消须使迟到的启动回调失效 |
| 运行 | 跨会话仲裁、注入输入、处理设备变化 | 转发控制消息、反馈和统计；队列有界 | 先执行撤权，再报告 UI；只影响对应会话 |
| 断开 | 回收输入、光标及显示覆盖，最后一个持有者释放共享资源 | 停止接收新工作、结束发送并回收连接 | 主动停止、网络断开和宿主退出同时发生时仍只清理一次 |

媒体缓冲沿用原来的所有权与时间戳语义。同步消费时明确借用期限；异步排队时沿用现有可持有对象。提交设计时写明每个回调的执行线程、是否可能重入、取消后是否仍能到达、哪个线程负责收尾。不要为了“插件化”每帧复制成 JSON、引入新线程或额外往返。

## 4. 路由和能力兼容

[现有入口](../../src/confighttp.cpp#L5594)由各宿主注册。下表是迁移对照，新增端点或变更字段之前要用两端的真实请求样例验证。

| 路由 | 要求 |
|---|---|
| `GET /play`、`/play/` | 保持现有入口和尾斜杠行为，页面不依赖 Mac 管理端启动完成 |
| `GET /api/webrtc/config` | 保留应用、显示、可用编码、会话状态和能力语义；未授权返回由宿主处理 |
| `POST /api/webrtc/offer` | 对照请求字段、Answer、会话标识、协商参数和原有错误映射 |
| `POST /api/webrtc/stop`、`disconnect-all` | 分开普通会话与更高权限操作，重复停止不影响其他用户 |
| `/api/webrtc/clipboard/blob`、`clipboard/file-transfer/*` | 按身份和能力启用文本、二进制、分块和确认，不能借用原生配对身份 |
| `/api/files/list`、`download`、`upload/{init,chunk,finish,abort}` | 保留授权范围、文件路径政策、取消与失败后清理 |
| `/api/files/config` | 单独验证目录管理权限，不因允许传输就允许改目录 |

### 必须先解决的一个现实差异

[现有 normalizeServerCapabilities](../../src_assets/common/assets/web/play/webrtc_session.js#L210) 在平台为空时按 Mac 推断部分显示能力；缺少 `fileTransfer` 时默认开启。[Mizar 响应](../../src/confighttp.cpp#L1891)则明确提供开关和 `canConfigureUploadDir`。把当前播放器直接嵌到只支持基础串流的宿主，可能显示无法使用的功能。

- 新适配层明确声明可选能力。`false` 始终生效；未知字段忽略；新宿主未声明可选能力时不提供对应操作。不得凭平台名推断访问权限。
- 旧宿主如已提供 `micEnabled`、`clipboardEnabled`、`fileTransferEnabled`，只在已验证的兼容入口映射。过渡前记录旧响应样例，避免升级后静默丢功能。新旧字段冲突时优先明确的能力声明，实际请求仍由服务端授权。
- 区分“可调整虚拟显示”“当前正在使用虚拟显示（`hasVirtualDisplay`）”和“宿主支持虚拟显示能力（`capabilities.virtualDisplay`）”。Mac 宿主现已声明 `virtualDisplay: true` 并支持按会话选择与串流中热切/销毁虚拟显示。
- 编码能力取宿主探测、浏览器支持与本次会话约束的交集。10 位、HDR、4:4:4 分开判断。不要因存在 AV1 协商常量就显示 AV1。
- Web 插件登录沿用宿主入口。复用 [play_http.js](../../src_assets/common/assets/web/play/play_http.js) 的请求头提供能力。明确配置读取、上传、停止和页面离开时的行为，避免要求两个宿主共享 Cookie 名或令牌。

| 能力场景 | Mizar 参照 | 基地版只接基础版时 | 可选扩展验证 |
|---|---|---|---|
| 播放和输入 | 当前鉴权后的首帧和互动 | 必测 | 编码协商、重连、全屏 |
| 自定义按键和 HUD | 现有布局及备份 | 播放器自带，按可用输入显示 | 多点触控、横竖屏、失焦释放 |
| HiDPI、动态分辨率、指针 | 由 Mac 实际能力决定 | 可不提供 | 声明后调整，恢复实际状态 |
| 虚拟显示 | Mac 宿主内部创建与覆盖 | 由 Windows VDD 决定 | 不复制 Mac 显示管理 |
| 麦克风、剪贴板、文件 | 按用户、设备和开关 | 默认不要求接入 | 三类分别启用、拒绝、撤权 |
| 目录管理 | 独立权限 | 允许上传也可隐藏目录设置 | 普通用户与管理员分开验证 |

## 5. 模块范围与资产去向

以下基于 `60a2a0e` 时点盘点的 66 项核心 Web 资产作为**范围参考**（而非继续维护的同步路径清单）。当前 Mac 端可按正常演进增删改文件名与目录；阶段五拆包时按实际职责归属处理即可。

### 11 个 C++ 文件与 2 个 C++ 测试

| 原路径 | 去向 | 验收 |
|---|---|---|
| `src/audio_silence_gate.h` | `src/audio.h` 仍引用，默认归宿主。若包确实依赖该行为，定义输入语义而非覆盖音频主干 | 无 Web 时原生音频正常 |
| `src/web_files/web_files.h`、`src/web_files/web_files.cpp` | 可选文件功能。仅将公共传输放入包，保留宿主平台和根目录策略 | Mac 与 Windows 路径、取消、撤权和清理 |
| `src/webrtc/webrtc_protocol.h`、`src/webrtc/webrtc_protocol.cpp` | 公共信令与协商 | 协商成功、缺少编码、无效参数、TURN 选项 |
| `src/webrtc/webrtc_rtp.h`、`src/webrtc/webrtc_rtp.cpp` | 公共媒体协议 | 序号、时间戳、丢包与重传 |
| `src/webrtc_pacer.h`、`src/webrtc_pacer.cpp` | 只供 WebRTC 使用的发送调度 | 队列延迟、突发与丢包反馈 |
| `src/webrtc_startup_idr.h`、`src/webrtc_startup_idr.cpp` | 公共启动逻辑 | 首帧与重连无连续 IDR 风暴 |
| `tests/unit/test_web_files.cpp`、`tests/unit/test_webrtc_protocol.cpp` | 测试随模块；平台特有断言留给宿主 | 功能关闭时可构建，开启时验证有效行为 |

补查 `src/webrtc_transport.*`、`tests/unit/test_webrtc_transport.cpp`、[构建目标](../../cmake/compile_definitions/common.cmake#L109)和依赖选项。它们不在上述清单里。传输拆分按调用关系逐步进行。基地版已有可用后端时，可先接入播放器和兼容接口，无需强制换后端。

### 69 个播放器文件

源目录为 [play/](../../src_assets/common/assets/web/play)。当前 40 个 Vue 组件、29 个 JS 文件、1 个 TS 文件和 2 个 CSS 文件按下表移入播放器，保留宿主可注入的登录、导航、请求头和主题。

| 组 | 文件 | 迁移时重点 |
|---|---|---|
| 入口及连接 9 | `play_sections.ts`、`PlayApp.vue`、`PlayConfirmButton.vue`、`PlayConnectForm.vue`、`PlayDrawer.vue`、`PlayFormRow.vue`、`PlayFormSelect.vue`、`PlayFormSwitch.vue`、`PlayStatusOverlays.vue` | 独立挂载、入口和卸载。保留 Mac SPA 懒加载。连接页的设置行、标签页和开关使用宿主 `app.css` 的 `mz-*` 样式，与管理端设置页一致。顶部标签栏是与 `play/` 同级的 `PageTabs.vue`，管理端各页共用，拆包时一并带走。`play_sections.ts` 列出每个标签页的设置，标签名同时是卡片标题，也供管理端顶栏搜索定位 |
| 按键编辑与执行 9 | `CustomButtonsEditor.vue`、`CustomButtonsInspector.vue`、`CustomButtonsKeyPicker.vue`、`CustomButtonsOverlay.vue`、`CustomButtonsPaletteDrawer.vue`、`CustomButtonsProfilePanel.vue`、`CustomButtonsSelectionBar.vue`、`CustomButtonsTransferModal.vue`、`CustomEditDiscardPrompt.vue` | 编辑与运行分开，导入不能覆盖用户布局 |
| HUD 与参数 22 | `HudCustomizerBody.vue`、`HudCustomizerDrawer.vue`、`PlayBitrateControl.vue`、`PlayChoice.vue`、`PlayCollapseCard.vue`、`PlayDangerRow.vue`、`PlayHudAction.vue`、`PlayHudBar.vue`、`PlayHudPopovers.vue`、`PlayHudPreview.vue`、`PlayHudStats.vue`、`PlayIdleSettings.vue`、`PlayOptionList.vue`、`PlayPerfOverlay.vue`、`PlayQuickSettingsDrawer.vue`、`PlayRange.vue`、`PlayResolutionPicker.vue`、`PlayRow.vue`、`PlaySliderRow.vue`、`PlaySoundRow.vue`、`PlaySwitchRow.vue`、`PlayTouchModePicker.vue` | 能力控制和单位转换，降低高频状态刷新范围 |
| 文件视图 1 | `FileTransferDrawer.vue` | 可独立关闭，后台任务有明确所有者 |
| 会话与通信 5 | `stream_quality.js`、`webrtc_session.js`、`use_stream_session.js`、`reconnect_controller.js`、`play_http.js` | 接口类型化、取消、旧连接迟到回调、宿主 HTTP |
| 输入和显示 8 | `cursor_controller.js`、`input_handler.js`、`moonlight_input.js`、`ui_keyboard_nav.js`、`use_escape_stack.js`、`use_host_displays.js`、`use_stage_viewport.js`、`webgl_renderer.js` | 视口、输入格式、恢复及资源回收 |
| 设置与按钮 14 | `custom_buttons.js`、`custom_buttons_binding.js`、`custom_buttons_layout.js`、`custom_buttons_runtime.js`、`custom_buttons_text.js`、`drawer_position.js`、`hud_action_icons.js`、`hud_actions.js`、`hud_config.js`、`play_options.js`、`play_settings.js`、`sound_state.js`、`use_confirm_step.js`、`use_hud_tooltip.js` | 读入迁移、默认值、备份、存储受限 |
| 传输 2 | `file_transfer.js`、`play_clipboard.js` | 任务取消、授权失效和异步进度 |
| 样式 2 | `custom_buttons_ui.css`、`play_ui.css` | 限定作用域，避免覆盖基地版管理端或依赖其全局选择器 |

### 18 个 Web 测试和 2 个语言子树

- [tests/web](../../tests/web) 的输入与自定义按键测试共 7 个。`test_cursor_controller.mjs`、`test_custom_buttons.mjs`、`test_custom_buttons_binding.mjs`、`test_custom_buttons_layout.mjs`、`test_custom_buttons_runtime.mjs`、`test_moonlight_input.mjs`、`test_ui_keyboard_nav.mjs`。
- 设置与会话测试共 9 个。`test_drawer_position.mjs`、`test_hud_config.mjs`、`test_hud_render.mjs`、`test_play_settings.mjs`、`test_play_sound.mjs`、`test_play_ui_rules.mjs`、`test_reconnect_controller.mjs`、`test_runtime_regressions.mjs`、`test_stream_quality.mjs`。`test_hud_render.mjs` 与 `test_play_ui_rules.mjs` 借助 `helpers/render.mjs` 渲染真实组件，后者还约束字号、字重、危险操作和中英文案。
- 传输测试共 2 个。`test_file_transfer.mjs`、`test_play_clipboard.mjs`。
- 以上测试改用包内稳定路径。宿主专有的页面和桥接断言迁回宿主，避免继续替换 import 字符串。
- 从 [en.json](../../src_assets/common/assets/web/public/assets/locale/en.json) 与 [zh.json](../../src_assets/common/assets/web/public/assets/locale/zh.json) 分离 `play` 子树。保留键与插值约定。由各宿主挂载语言资源，不再覆盖或深合并其整个管理端 JSON。

核对总数为 11 + 2 + 40 + 11 + 2 = 66。原清单路径一旦移动，更新此表的去向和测试证据。

### 未来 Windows 接入时的保留区参考

未来若启动 Sunshine 基地版接入，需核对并保护 Windows 侧自有外壳与宿主实现（历史清单中曾记录 `main.js`、`PlayNavbar.vue`、`play_base.css`、`play_i18n.js`、`play_session_guard.js`、`test_play_shell.mjs` 及 `webrtc_host.*`、`clipboard_wire.*`、`src/confighttp/{webrtc,web_files,play}.*`）。该清单仅作届时只读核对的线索，**不构成当前 Mac 端的改动约束**。

## 6. 版本、交付和回退

建议源包包含独立版本、接口要求、可选能力说明、源文件、可复现的构建入口、测试、依赖版本与授权、摘要、变更说明及升级示例。Mizar 产品版本仍由根 `VERSION.txt` 管理。不要把两个宿主的产品版本当成模块协议版本。

| 变化 | 集成决定 |
|---|---|
| 不改变宿主要求的修复 | 由各宿主自行选版，通过旧接口组合测试 |
| 增加可选能力 | 旧宿主不实现时隐藏对应功能，基础播放继续工作 |
| 必需接口、字段或所有权变化 | 明确新的接口要求。编译或集成阶段给出可操作错误，先更新适配器或保留旧包 |
| 持久化格式变化 | 旧样例可读，保留导出和回退路径，不在加载时破坏唯一副本 |

以示意版本为例，Mizar 从 A 升 B 时，基地版可以继续固定 A。下一次基地版直接选 C 时，只检查 A 到 C 之间的宿主接口、数据格式和能力变化。记录“宿主提交、包版本、适配提交、选用能力、实测组合、上一可用组合”。不要求中间所有版本曾经同步。

### 分步推进与接入检查

1. [x] **Mac 端 Play 前端边界收口与类型化（阶段五主线）**　确保 `play/` 零反向依赖 `admin/`，收紧 `PlayApp.vue` 宿主契约声明，将全部 Play `.vue`/`.js`（39 文件）纳入 `vue-tsc` 静态检查，并验证完整宿主与基础能力宿主下的降级行为。
2. [x] **后端保持现位清晰边界（不强拆 Mac 后端）**　Mizar 维持现有 `src/webrtc/*` 与 `webrtc_host.h` 结构，阶段六已完成 `confighttp` 非实时诊断模块提取（`mizar_diagnostics.{h,cpp}`）与退出生命周期治理，不为外部宿主做无收益的物理目录搬家。
3. [ ] **Windows 基地版按需小侵入复用（后续外部项）**　后续在下游 Windows 基地版仓库自编译时，按需复用新版 `play/`（挂载在独立 `src_assets/common/play/`）与纯协议文件（`webrtc_protocol/rtp/pacer/startup_idr`、`web_files`），保留 Windows 侧独立路由与薄宿主适配层，不阻塞当前 Mac 端交付。

回退时恢复上一可用包与适配组合，重新构建，检查入口、首帧、输入、释放和旧设置。若新旧两种路由有冲突，先撤回新入口注册，禁止并行写同一会话和资源。
