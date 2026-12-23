# 分阶段验证、性能对照与回滚

[六阶段方案](../maintenance-plan.zh-CN.md) · [审查证据](findings.md) · [兼容矩阵](compatibility.md) · [Web 交付](web-module.md)

## 1. 基线与证据等级

以下首张表来自 `60a2a0e` 的历史审查，第二张表为阶段一在 `31670e4` 及阶段一工程修复后的实测记录。

### 历史审查参照（`60a2a0e`）

| 项目 | 历史结果 | 使用限制 |
|---|---|---|
| 首方代码规模 | 核心 72,291 行，Play 33,044 行，Admin 10,988 行，Swift 宿主源码 5,039 行，测试 30,377 行 | 不含第三方；只看职责和维护范围变化，不设删行配额 |
| `make check` | 第一步旧同步锁失败 | 按最新决定该同步锁不再作为 Mac 门禁要求，已于阶段一移除 |
| Python | 13 项通过 | 包含打包门禁测试及已弃用的同步脚本单测 |
| `make typecheck` | 成功，Admin 42 个文件，Play 0 | 必须另核对文件范围 |
| Web | 181 项通过 | 不等于真实浏览器和 WebRTC 互通 |
| Swift | 25 项通过 | 未覆盖所有 macOS 设备与权限状态 |
| `make build-core` | 增量构建成功，版本字段仍为 `0.3.0-4ccc596` | 已在阶段一修复为构建期头文件刷新 |
| C++ | 按当时 CI 过滤执行 520 项，513 通过、7 跳过 | 过滤掉的鼠标和音频用例另计。跳过包含 3 项旧配置测试和 4 项需显式启用的硬件测试 |
| 独立打包、真实上游客户端、Windows 组合、性能 | 本轮基线无完整实测 | 必须分别建立证据 |

### 阶段一实测基线与验收记录（2026-12-23）

- **环境**：macOS 26.6.2 (25G83) arm64 · Apple clang 21.0.0 · Swift 6.4.4 · CMake 4.4.3 · Node v26.8.1 · npm 11.19.0 · Python 3.12.14 · 签名证书 `Mizar Local Development`。
- **修复前基线复现（`31670e4`）**：
  - `make build-core` 后 `./build/mizar-core --version` 输出过期版本 `0.3.0-0320bac-dirty commit: `（复现第 02 项）。
  - 产物体积：`build/mizar-core` 40M、`build/vd_helper` 80K、`build/assets/web` 1.9M、`build/Mizar.app` 53M。
  - 03/04 隔离复现：`src/config.cpp:486` 将 `abc1`、`10`、`enable` 解析为 `true`；`src/config.cpp:1073` 允许 `port = 1019`（映射 HTTPS 端口 `1014 < 1024`，正确下限应为 `1029`）；隔离 `mizar.conf` 下 `mizar-core` 读入原始值并按启动解析生效（待阶段四统一修复）。
- **阶段一修复后验收（`make check-all` 全量通过）**：
  - **静态门禁（`./scripts/check.sh --static-only`）**：`bash -n`、`shellcheck`、`VERSION.txt`/`package.json`/`Info.plist`/`Package.swift` SSOT、Python 10/10 通过（6 项 `test_packaging_gates.py` + 4 项 `test_build_and_gates.py`，覆盖 git 元数据切换/脏树/无改动不改 mtime、FFmpeg 旧缓存隔离/切版本/损坏归档拒收/显式路径、以及本地/CI/Release 公共入口与 `.swift-build` 一致性）。
  - **Web**：`vue-tsc --noEmit` 通过（当前范围仍为 `admin=42, play=0`，待阶段五纳入 Play）；`npm test` 182/182 通过。
  - **Swift**：`swift test --package-path macos/MizarApp --scratch-path build/.swift-build` 25/25 通过。
  - **C++（`./scripts/test.sh` 隔离 HOME，无过滤）**：532 项运行，**521 通过、11 跳过、0 失败**（跳过明细：3 项旧页面 `ConfigConsistencyTest.*`、4 项需 `MIZAR_RUN_BENCHMARKS=1` 的 `MacosPixelBufferLock.*`/`VtEncoderLive.*`、4 项 `MouseInputs/MouseHIDTest.*`）。
  - **增量元数据与缓存实测**：修复后 `mizar-core --version` 输出 `0.3.0-31670e4-dirty commit: 31670e4`；紧接着无改动二次 `make build-core` 重编 **0 个 `.o`**；`build/build.ninja` 实测链接至 `_deps/ffmpeg-v2026.1207.15500/Darwin-arm64-ffmpeg/ffmpeg/lib/libavcodec.a`。
  - **独立打包与冒烟**：`build/Mizar.app` 打包、12 个 dylib 重定位（零 `/opt/homebrew`）、`codesign --verify --deep --strict` 及 `smoke-test-app.sh` 3 阶段全通过（本地主机 Homebrew dylib minos 26.0 告警属预期，严格 `<= 15.0` 由 macOS 15 CI/Release `--strict-minos` 强制）。
  - **未覆盖 / 待测项**：真实客户端（Moonlight/VoidLink/Moonlight V+）实机互通、远端 macOS 15 CI runner 实跑、硬件基准 `MIZAR_RUN_BENCHMARKS=1` 仍为待测，留待后续对应阶段覆盖。

### 阶段二清理与验收记录（2026-12-23）

- **配置与语言测试迁移（24、16）**：
  - `tests/integration/test_config_consistency.cpp` 迁至真实 `src/config.cpp`（72 项）↔ `config_schema`（63 项）↔ `admin/i18n/{en,zh}.ts` `settings.groups`/`settings.schema`（63 项）与 9 项合法内部路径/证书/状态例外，原 3 项跳过的旧页面测试全部转为有效通过测试；注入缺字段、缺中英文翻译、未知分组和断链 `depends_on` 均验证可准确失败。
  - `src_assets/common/assets/web/public/assets/locale/{en,zh}.json` 移除 12 个旧管理端死 section（共 908 条无消费者词条），仅保留活跃 `play.*`（各 591 项，32K）；`test_locale_consistency.cpp` 补齐双语键与 `{placeholder}` 占位符对称校验。
  - `tests/web/test_runtime_regressions.mjs` 移除已不存在的 `play.html` 死分支，直接断言 `index.html` 的 viewport meta。
- **依赖、资源与文档清理（13–15、28–29）**：
  - 删除 `src/round_robin.h`（含 CMake 登记）、`third-party/nv-codec-headers/`（9 个跟踪文件）、`src_assets/common/assets/desktop-alt.png`、`src_assets/common/assets/web/public/images/mizar-icon-256.png`。
  - `package.json` 移除 `date-fns`、`dompurify`、`marked`、`vue3-simple-icons`；`package-lock.json` 从 207 降至 193 个包（净删 14 个，含 `bootstrap` / `vite-plugin-ejs` 及传递依赖，0 新增、0 无关版本升级）；`NOTICE` 与实际分发依赖对齐（仅保留 `vue`、`vue-i18n`、`lucide-vue-next`）。
  - 修正 `README.md`、`README.zh-CN.md`、`docs/architecture.md`、`src/platform/macos/microphone.mm` 与 `CONTRIBUTING.md` 中过时的 AV1、ScreenCaptureKit 音频回退、TypeScript 覆盖范围、macOS 15+ 基线与本地/CI 差异描述。
- **全量验证结果（干净 `npm ci --ignore-scripts` + `make check-all` 全通过）**：
  - Python 静态/脚本单测 **10/10**、Web `vue-tsc` 通过、`npm test` **182/182**、Swift **25/25**、C++ **532 运行 / 524 通过 / 8 跳过 / 0 失败**（3 项旧配置跳过清零）、`build/Mizar.app` 打包签名与 3 阶段隔离冒烟全通过。
  - 产物体积对比：`build/assets/web` 由 1.9M 降至 1.8M；`build/mizar-core` 40M、`build/vd_helper` 80K、`build/Mizar.app` 53M。

### 阶段三平台收敛与实机编码基准（2026-12-23）

- **macOS 15 基线收敛（11、12）**：
  - 清理 `av_audio.mm`、`microphone.mm`、`display.mm`、`metal_downscaler.mm`、`vt_encoder.mm`、`misc.mm`、`vd_helper.m`、`sc_capture.{h,m}` 中在 macOS 15.0 下恒真/不可达的低版本运行时分支与过时弱链接/告警屏蔽，完整保留 SDK 编译守卫、硬件能力探测、属性失败返回检查与 SCK 高刷管线（`sc_capture_pipeline.h`）。
  - 核实 `SCCapture` 唯一调用方为 `display.mm`（始终 `captureAudio:NO`、`audioCallback:nil`），移除 `SCCapture` 闲置 `audioQueue`、`audioCallback`、`captureAudio`、`SCStreamOutputTypeAudio` 注册与回调。
  - 移除失效的非 macOS CMake 选项与死分支（`FreeBSD`、`CUDA_INHERIT_COMPILE_OPTIONS`、`CMAKE_CUDA_STANDARD`、非 Apple `BOOST_USE_STATIC` 分支与 `WIN32` `nvhttp.cpp` debug 块），保留 `SUNSHINE_ENABLE_TRAY`、`SUNSHINE_BUILD_HOMEBREW`、`SUNSHINE_PACKAGE_MACOS`、`SUNSHINE_CONFIGURE_ONLY`。
- **音频路由选择顺序核实（`microphone.mm`）**：
  1. `audio_sink` 为空或 `system` → 优先 Core Audio System Tap（200 ms 环形缓冲 + 时钟漂移补偿 + 主机静音）。
  2. Tap 失败或指定了具名输入 → 请求麦克风权限 → 优先匹配具名输入设备。
  3. 未指定具名且请求系统音频 → 仅自动探测未被客户端麦克风重定向占用的 `BlackHole` 设备（排除 `active_mic_redirect_device_name_` 或 `stream_mic` 预留 `virtual_sink`），**绝不自动回退到物理麦克风**。
  4. 仍不可用 → 报错返回 `nullptr` 并输出可用输入列表与 System Audio Recording 权限提示。
- **全量验证与实机硬件基准**：
  - `make check-all`（`-DBUILD_WERROR=ON` 零警告）：Python **10/10**、Web `vue-tsc` & **182/182**、Swift **25/25**、C++ **532 运行 / 524 通过 / 8 跳过 / 0 失败**、`build/Mizar.app` 打包签名与 3 阶段隔离冒烟全通过。
  - `MIZAR_RUN_BENCHMARKS=1 ./scripts/test.sh --no-build '--gtest_filter=MacosPixelBufferLock.*:VtEncoderLive.*'`：**16/16 全部通过**（`MacosPixelBufferLock` 3/3 + `VtEncoderLive` 13/13）：
    - `ZeroLagRatchetUnderFpsTransitions`（1440p120）：`base_120fps avg=5.03ms p95=5.50ms`、`wake_120fps avg=5.49ms p95=5.98ms`；
    - `HevcMotion005HardSceneCutsPeakAndBitstreamAudit`：`1080p60_30M_C05` 140 帧 0 丢帧 0 非请求关键帧（avg 24.1 Mbps）；`4K120_150M_C10` 280 帧 0 丢帧 0 非请求关键帧（avg 128.1 Mbps）。
  - **未测项**：物理/虚拟显示器交互切换、长时系统音频静音恢复及外部客户端实机互通留待人工设备验收。

### 阶段四配置、能力与宿主边界验收（2026-12-23）

- **配置与布尔/端口统一（03、04、17）**：
  - `src/config.{h,cpp}` 新增权威 `config::parse_bool_strict`（仅接受精确合法集合 `true/yes/enable/enabled/on/1` 与 `false/no/disable/disabled/off/0`），拒绝 `abc1`、`10` 等含 `'1'` 误开启权限；`src/confighttp.cpp` 热更新（整数仅认 `0`/`1`）与 `admin/lib/configSchema.ts` `normalizeToggleValue` 同步对齐同一语义。
  - `src/config.cpp` 端口范围修正为偏移推导的 `1024 - nvhttp::PORT_HTTPS = 1029` 至 `65535 - rtsp_stream::RTSP_SETUP_PORT = 65514`（加 `static_assert` 守护），与 `config_schema.cpp` 对齐。
  - `src/config_schema.{h,cpp}` 新增 `normalize_schema_value`，使 `remember_startup_settings`、`startup_display_values` 与 `pending_restart_fields` 均基于规范化有效值比较（超界/非法输入回退默认，等价写法 `true` vs `enabled`、`1` vs `1.0` 不误判待重启）。
  - 历史非 Mac 忽略表 `kLegacyIgnoredConfigKeys`（17）：核实 `postConfig` 为全量写入且 `apply_config` 启动期会告警未识别键，保留该忽略表可防止迁移旧 `sunshine.conf` 产生告警噪声，未做破坏性删除。
- **默认值、上限与 Web 能力契约（20–23）**：
  - Swift 侧在 `Models.swift` 收敛单一常量 `MizarDefaults.defaultBasePort (47989)` / `MizarDefaults.defaultWebPort (47990)`，`EngineController.swift` 与 `ConsoleWebView.swift` 统一引用。
  - `src/webrtc_transport.{h,cpp}` 统一 `min_stream_fps`/`max_stream_fps`（15–500）与 `min_bitrate_kbps`/`max_bitrate_kbps`（1000–500000）及 `effective_max_bitrate_kbps(host_max_kbps)`；`/api/webrtc/config` `capabilities` 显式下发 `maxFps`、`minBitrateKbps`、`maxBitrateKbps`。
  - `play/webrtc_session.js` `normalizeServerCapabilities` 区分现代宿主（提供 `capabilities` 对象时未声明可选能力 fail-closed 为 `false`，不再默认开启 `fileTransfer` 或按空 `platform` 猜 Mac）与旧版无 `capabilities` 宿主兼容回退。
  - 核对 `webrtc_host.h` 现有宿主边界：`prepare_host_session`（返回 `pending_token` 追踪 `configured_display`/`launched_app`）→ `release_pending_host_session`（失败回滚仅释放本次获得的显示/应用，不误杀其他活跃会话）→ `release_stopped_host_session` 与 `host_cursor_override_t`（会话级光标与虚拟屏缩放覆盖），为阶段五最小测试宿主与独立打包奠定稳定契约。
- **全量验证结果（`make check-all` 全通过）**：
  - Python **10/10**、Web `vue-tsc` 通过、`npm test` **182/182**（含最小现代宿主 `capabilities: {}` 与动态上限断言）、Swift **25/25**；
  - C++ 隔离测试 **536 运行 / 528 通过 / 8 跳过 / 0 失败**（新增 `ConfigParsingSemantics.*` 3 项 + `WebRtcTransportLimits.*` 1 项全通过）；
  - `build/Mizar.app` 打包、重定位、严格签名与 3 阶段隔离冒烟全通过。

### 阶段五 Play 前端类型化与边界验收（2026-12-23）

- **Play 全面纳入 `vue-tsc` 与宿主边界收口（09、10、22）**：
  - 新增 `tsconfig.play.json`（`allowJs: true`、`checkJs: true`）与 `play/web-apis.d.ts`（`Navigator.keyboard` 声明），更新 `package.json` `typecheck` 为 `vue-tsc --noEmit && vue-tsc -p tsconfig.play.json --noEmit`；实测 `--listFilesOnly` 覆盖 **Admin 42 + Play 39**（20 `.vue` + 18 `.js` + 1 `.d.ts`）全部源文件。
  - 收紧 `admin/play-shims.d.ts` 为精确的 `PlayApp.vue` Props/Emits/Slots 契约（`streaming-change: (streaming: boolean) => void`、`navbar` slot），消除 `Record<string, unknown>` 宽泛声明；单测守护 `play/` 零反向依赖 `admin/`。
  - 修复类型检查暴露的 218 处告警，包括真实运行时缺陷：`CustomButtonsOverlay.vue` `clearSelection()` 调用已被 `27ba190` 删除的 `clearInspectorSession()`（会抛 `ReferenceError`），以及 `PlayApp.vue` `serverConfig` 遗漏 `clipboardAck` 初始响应式字段；补齐 `play_http.js`、`file_transfer.js`、`play_clipboard.js`、`play_settings.js`、`input_handler.js`、`moonlight_input.js`、`custom_buttons_runtime.js`、`webrtc_session.js`、`use_stage_viewport.js`、`use_stream_session.js` 及 10 个 `.vue` 组件的 JSDoc/PropType 与 DOM 事件目标处理。
  - **负向验证**：向 `play/` 临时注入非法选项字段 `postJson('/x', {}, { nonexistentFlag: true })`，实测 `vue-tsc -p tsconfig.play.json --noEmit` 以退出码 2 精确拦截（`TS2353`）。
- **全量验证结果（`make check-all` 全通过）**：
  - Python **10/10**、Web `vue-tsc`（Admin 42 + Play 39）零报错、`npm test` **184/184**（含 `play/` 零反向依赖 `admin/`、无残留 `clearInspectorSession` 与最小能力宿主 `capabilities: {}` 降级断言）、Swift **25/25**、C++ 隔离测试 **536 运行 / 528 通过 / 8 跳过 / 0 失败**；
  - `build/Mizar.app` 打包、重定位、严格签名与 3 阶段隔离冒烟全通过；产物体积保持 `build/assets/web` 1.8M、`build/Mizar.app` 53M（零膨胀）。

### 阶段六 Mizar 扩展隔离、退出生命周期与综合回归验收（2026-12-23）

- **HTTP 非实时模块提取与退出生命周期治理（06、18、19）**：
  - 将 `src/confighttp.cpp` 中的 Mizar 专属非实时诊断、网络端点发现、日志/配置脱敏与 `build_doctor_report` 提取为独立模块 `src/mizar_diagnostics.{h,cpp}`（`src/confighttp.cpp` 从 5,771 行降至 5,170 行，净减 601 行），完整保留上游路由入口、鉴权守卫次序与 JSON 契约。
  - 消除 `confighttp.cpp` 中 `postShutdown` 与 `restart` 的硬编码 `150ms` 脱离等待线程，改为 `send_json_and_trigger`（`close_connection_after_response = true` + 2s 写超时兜底 + Simple-Web-Server `response->send(cb)` 写完成回调 + 单次原子保护），确保 HTTPS 200 响应真实写回后再触发退出/重启。
  - 统一 Swift `CoreProcessSupervisor.terminate` 为单一截止时间预算 `totalDeadline`（IPC 请求 + 宽限分片 + `SIGTERM` 等待共享同一总预算，不再叠加 `0.4s` + 完整 `timeout`），并新增 `testSupervisorTerminateRespectsUnifiedDeadlineBudget` 验证慢 IPC/顽固进程按期升级 `SIGKILL` 与正常 IPC 退出跳过 `SIGTERM/SIGKILL`。
  - 复核 `webrtc_transport.cpp` 线程停止逻辑，保留必要的防自 join 保护与无回归实时媒体路径。
- **全量回归与硬件基准实测**：
  - 静态门禁（`bash -n`、`shellcheck`、`VERSION` SSOT、Python **10/10**）、Web `vue-tsc`（Admin 42 + Play 39）与 `npm test` **184/184**、Swift **26/26**、C++ 隔离测试 **536 运行 / 528 通过 / 8 跳过 / 0 失败**（`-DBUILD_WERROR=ON` 零警告）。
  - 独立 `build/Mizar.app` 打包签名与 3 阶段隔离冒烟全通过，新增实机 HTTPS `POST /api/restart`（200 JSON + 退出码 85）与 `POST /api/shutdown`（200 JSON + 退出码 0）端到端验证。
  - `MIZAR_RUN_BENCHMARKS=1` 实机硬件基准 **16/16 全通过**：1440p120 `base_120fps avg=5.12ms p95=5.57ms`、`wake_120fps avg=5.46ms p95=5.79ms`；`1080p60_30M_C05` 140 帧 0 丢帧 0 非请求关键帧（avg 23.8 Mbps）；`4K120_150M_C10` 280 帧 0 丢帧 0 非请求关键帧（avg 126.7 Mbps）。
  - 产物体积对比：`build/mizar-core` 40M、`build/vd_helper` 80K、`build/assets/web` 1.8M、`build/Mizar.app` 53M（相较阶段一基线 Web 体积由 1.9M 降至 1.8M，其余持平）。
- **单列后续/待验项**：真实外部 Moonlight/VoidLink/Moonlight V+ 实机交互验收、远端 macOS 15 CI runner 严格 `--strict-minos` 实跑、以及后续在下游 Windows 基地版仓库按小侵入方式按需复用新版 `play/` 与纯协议模块。

每项使用明确状态。**通过**必须有执行结果。**失败**保留最小复现与影响。**跳过**记录运行器原因。**排除**记录过滤器。**待测**标明所缺环境或权限。**不适用**说明产品未提供的可选能力。源代码对照仅能确认实现存在。

## 2. 各阶段需要什么证据

| 检查 | 1 工程 | 2 资产 | 3 平台 | 4 契约 | 5 Web | 6 综合 |
|---|---|---|---|---|---|---|
| 变更范围、文档、差异检查 | 必测 | 必测 | 必测 | 必测 | 必测 | 必测 |
| Python、Web、Swift、隔离 C++ | 基线及修复后 | 必测 | 必测 | 必测 | 必测 | 必测 |
| 类型检查和生产构建 | 列文件 | 核资源 | 回归 | 核协议 | 覆盖 Play | 复核 |
| 打包、签名校验和独立冒烟 | 基线 | 依赖与图标 | 最低系统 | 配置 | 页面资源 | 全量 |
| 干净与增量构建、版本、缓存 | 重点 | 重点 | 构建项 | 按影响 | 包外构建 | 复核 |
| 真实 VT、显示与音频 | 基线 | 按影响 | 重点 | 码率 | 影响媒体时 | 重点 |
| Moonlight 及扩展 | 基线 | 按影响 | 显示与输入 | 重点 | 原生共存 | 综合 |
| 浏览器与文件传输 | 基线 | 资源与语言 | 媒体 | 权限 | 重点 | 综合 |
| 生命周期和并发 | 基线 | 按影响 | 采集启停 | 运行时更新 | 连接取消 | 重点 |
| Web 独立打包与宿主适配 | 解除旧锁约束 | 不受旧清单约束 | 共享边界 | 最小响应 | Mizar 与测试宿主 | 升级与回退；基地版实测单列后续项 |

“按影响”要求在记录中说明为什么涉及或不涉及。阶段中多个高风险点分别验证，不能留到阶段末才第一次跑。每阶段独立提交前执行相应门禁。外部集成尚未具备条件时，明确将该项保持待验，只交付已有验证范围内的工作。

## 3. 可复用的验证入口

从仓库根目录执行。使用各 checkout 自己的 `build/`，优先复用本地缓存。禁用自动部署，不改真实配置、凭据和配对数据。对比旧版本时使用独立工作区，不能在含未提交变更的工作区切换或重置基线。

~~~bash
git status --short --branch
git rev-parse HEAD
git diff --check
git diff --cached --check
make check-all
~~~

`make check-all` 是阶段验收入口。调查单项失败时按需运行以下已有命令，避免在同一环境无变化时反复全量构建。

~~~bash
./scripts/check.sh --static-only
python3 -B -m unittest discover -s tests/scripts -p 'test_*.py'
make typecheck
make test-web
make build-web
swift test --package-path macos/MizarApp --scratch-path build/.swift-build
make build-core
./scripts/test.sh
~~~

- `./scripts/test.sh` 默认先触发一次增量 C++ 构建（`scripts/build.sh --no-web`）以防跑旧二进制；刚构建完紧接着测试时可传 `--no-build`。始终通过 `scripts/test.sh` 或 `make test-cpp` 提供隔离 HOME，不得直接运行测试二进制。
- 无硬件的 CI 对照可使用 `./scripts/test.sh '--gtest_filter=-MouseInputs/*:Configurations/AudioTest.*'`。这只复现历史过滤范围，不能代替未排除的结果。
- 旧同步脚本与同步锁已于阶段一移除，静态门禁统一收口在 `./scripts/check.sh --static-only`。
- 独立构建 App 验证使用仓库打包和冒烟脚本。遵循[发布记录](../release-verification-record.md)区分打包测试、硬件测试与真实分发。不要为跑测试安装应用、触发生产发布或改变真实 TCC 授权。

### 构建与缓存实验

| 实验 | 方法 | 应观察到的结果 |
|---|---|---|
| 第一次构建与重复构建 | 干净独立目录构建，再无改动构建 | 产物完整，第二次不重复下载或重编无关对象 |
| 仅 HEAD 改变 | 两个有可识别元数据差异的已知提交分别增量构建 | 区分产品版本与提交，检查编译数据库、二进制和运行状态 |
| 工作区状态改变 | 仅在隔离样例中验证有修改和恢复无修改的状态 | 元数据按定义更新，日常增量性能不明显下降 |
| FFmpeg 升级 | 分别准备旧解压目录、旧归档、新归档、显式依赖路径和校验失败样例 | 新归档不被旧目录阻止，校验失败停止，显式路径生效 |
| 测试源码改变 | 仅在隔离样例修改一条测试，运行直接测试入口 | 实际运行新测试且不会重建无关 Web 资源 |
| 依赖与 UI | 干净锁安装、增量安装、生产构建、独立应用打开 | 不产生无关锁变更；入口、懒加载 chunk、图片、语言均存在 |
| 流程差异 | 对照脚本、CI、Release 展开后的调用与参数 | 公共测试一致，硬件过滤、最低系统与签名差异明确 |

### 类型和配置实验

- 使用仓库安装的 `node_modules/.bin/vue-tsc --noEmit --listFilesOnly` 按真实路径统计 Admin 与 Play。将结果与预期源文件逐项比对，排除依赖和生成物。检查 `.vue` 的脚本、JS 检查选项以及跨组件声明。临时样例分别引入错误的字段和回调签名，确认检查能失败。
- 通过隔离配置和现有单测构造以下样例。每个样例记录文件输入、解析结果、API 返回、管理端显示、热更新值、重启后值和诊断消息。

| 维度 | 样例与要求 |
|---|---|
| 端口 | 1019、1028、1029、47989、65514、65515。区间外不生效；边界对应 HTTPS 1024 和 RTSP 65535 |
| 布尔值 | 合法开关、大小写和空白；`enable`、`abc1`、`10`、`0`、空、null、缺字段。区分字符串和 JSON 数字。非法内容不能默默扩大权限 |
| 默认与生效 | 省略、等价写法、超范围值和相依字段。比较实际值、启动值和待重启列表，不把仅格式变化误判为变更 |
| 全量与局部保存 | 管理端构造的完整载荷、单项热更新、目录单独保存、受保护值占位、无权限及模拟写入失败。检查落盘和运行时一致性 |
| 码率与分辨率 | 最小、最大、超限、宿主上限变化和客户端动态更新。对比 Mbps 与 Kbps、协商值与实际发送值 |
| 数据升级 | 旧坐标、横竖屏布局、修改过的内置按键、自定义配置、重复导入、未知版本和损坏样例。不能覆盖用户唯一数据 |

## 4. 真实交互和生命周期

实际测试要在授权的隔离环境中进行。不能把宿主侧 HTTP 断言替代触摸、音频、网络或客户端实测。

| 场景 | 操作与观测 |
|---|---|
| 采集与缩放 | 从物理屏切换到虚拟屏，切换整数与分数 HiDPI，改变尺寸和刷新率。核对实际像素、比例、输入坐标、色彩与关闭恢复 |
| HDR / SDR | 支持的 HEVC HDR 会话与 SDR 切换，检查位深、色彩元数据、显示恢复；不支持时检查真实协商结果 |
| 系统音频 | 正常播放、静音、恢复、长时运行、Tap 不可用、显式设备和重定向占用。记录静音恢复时间、丢音及同步 |
| 麦克风与混音 | Mac、原生客户端和 Web 各自启停。在会话互相退出、权限关闭时检查设备与缓冲释放 |
| 浏览器 | 登录、直达 /play、首帧、全屏、锁定指针、自动播放受限、WebGL 失败、后台恢复、断网与中继。旧回调不能覆盖新会话 |
| 输入 | 多指、笔、快捷键、游戏手柄、滚轮与输入法。失焦、页面离开、断开和撤权后不得遗留按下状态 |
| 文件和剪贴板 | 文本、图片、文件分开授权；测试只读、普通用户、管理员。上传中取消或撤权，检查部分文件与任务是否清理 |
| 并发 | Web 与原生客户端同时运行。分别断开并重新连接，检查应用、显示、光标、码率和权限是否串会话 |
| HTTP / IPC | 关机、重启、慢响应、断开、重复动作、超时。记录响应、核心退出码、拉起次数、总耗时及线程是否回收 |
| Swift 进程 | 正常退出、主动重启、重复崩溃、旧进程回调、宿主意外退出。仅对测试拥有的 mock 进程做故障注入，不终止其他任务 |

Web 独立打包验证按 [Web 模块设计](web-module.md) 执行：当前阶段在 Mizar 与包外最小测试宿主上验证启用、升级、禁用与回退；未来启动 Windows 基地版接入时再补充基地版侧的四种组合实测与原生客户端回归。

## 5. 性能实验

### 固定实验条件

记录芯片、内存、macOS 版本、构建类型、工具链、供电与热状态、显示器、分辨率、刷新率、编解码、目标码率、音频、内容、客户端和网络条件。前后用同一负载、预热和采样窗口。建议至少三轮交错测量，保存各轮结果和中位数；方差大时先查热降频、后台任务及网络波动。硬件不支持的组合说明原因，不以降分辨率替代。

### 现有硬件测试入口

~~~bash
make build-core
MIZAR_RUN_BENCHMARKS=1 ./scripts/test.sh '--gtest_filter=MacosPixelBufferLock.*:VtEncoderLive.*'
~~~

该命令会同时选择相关常规用例。核对实际执行清单、环境变量和跳过原因。可按失败项缩小过滤范围。

| 现有用例 | 要观察什么 |
|---|---|
| [CpuAccessCostsNoLessThanZeroCopyHandoff](../../tests/unit/platform/macos/test_pixel_buffer_lock.cpp) | 对比 CVPixelBuffer 交付和 CPU 访问成本，防止热路径意外锁帧 |
| [ZeroLagRatchetUnderFpsTransitions](../../tests/unit/platform/macos/test_vt_encoder.cpp#L1077) | 1440p120 及帧率切换时的排队与时延变化 |
| [NoUnsolicitedPeriodicIdrsForH264AndHevc](../../tests/unit/platform/macos/test_vt_encoder.cpp#L1273) | H.264 / HEVC 周期关键帧及按需关键帧行为 |
| [HevcMotion005HardSceneCutsPeakAndBitstreamAudit](../../tests/unit/platform/macos/test_vt_encoder.cpp#L1804) | 1080p60 / 4K120 硬切、高运动、突发码率及码流检查 |

另做 4K60 对照以验证 Sunshine 新优化；涉及 SCK 采集路径或高刷逻辑的改动须同时对照[SCK 采集管线说明](../macos-sck-capture.md)，保护 4K120 全屏直采与 1080p 300/500 Hz 管线不退回半帧锁步。编码测试不覆盖完整链路。端到端场景应单独报告采集、编码、发送、客户端解码和显示；没有测量手段的环节写“未测”，不能用编码时延代替交互延迟。区分包大小分位数与时延分位数。

### 调查阈值

以下是计划中的调查触发值，尚无新基线数据。正值表示成本增加。用 `(新值 - 基线) / 基线` 计算相对变化；基线为零时记录绝对变化，CPU 同时记录百分点。

| 指标 | 触发调查 | 对照方式 |
|---|---:|---|
| 平均编码延迟 | +3% | 同一输入、时间戳定义及统计窗口 |
| 编码 P95 / P99 | +5% | 同一分位算法和样本量，保留原始单位 |
| CPU 或稳态内存 | +5% | 核心、宿主及浏览器进程分别统计，并检查重复断开后的残留 |
| Web 主要入口 | +3% | 相同构建模式和压缩口径。分别计入 Admin 与 Play 首次加载、延迟加载及合计 |
| FPS、掉帧、音频连续性 | 可重复的新增回退 | 分开记录采集、编码、网络丢弃、渲染和音频缺口 |
| 发送调度 | 持续新增排队或突发 | 记录 IDR 峰值、pacing 队列、重传和丢包恢复 |
| 数据路径 | 新增无理由的复制、分配或锁 | 审查实际交接点，用采样结果说明是否增加成本 |

超过阈值先暂停涉及的阶段提交，复核实验条件，缩小到单个改动。低于阈值但稳定可复现的回退同样调查。新功能导致的体积增长应列明来源和可延迟加载的部分，不能把其从统计中移除。

## 6. 每阶段记录与提交

将结果放入阶段交付记录或 PR 说明，保留必要摘要，避免粘贴包含个人路径、登录令牌或配对数据的日志。真实发行还需遵守[发布验证记录](../release-verification-record.md)。

~~~text
阶段、审查编号、基线提交、候选提交或差异摘要
涉及上游版本、宿主版本、模块版本、客户端和设备
行为变动、明确保持不变的契约、上游差异及原因
执行入口、环境、通过 / 失败 / 跳过 / 排除 / 待测、失败复现
指标、单位、基线各轮、候选各轮、相对变化、判断
兼容矩阵结果、Web 独立打包验证与外部宿主待验项
未覆盖风险、回退方式、回退验证、相关文档
最终提交号与工作区状态
~~~

- [ ] 检查阶段范围和未提交修改。使用小范围验证定位问题，再做阶段全量检查。
- [ ] 核对硬件、真实对端、性能和包外构建结果。必要项未通过不得将阶段标为通过。
- [ ] 检查实际文件清单、授权声明、文档、构建输出及敏感信息。只暂存本阶段文件。
- [ ] 使用 Conventional Commit 本地提交，记录通过的验证范围和提交号。不擅自推送、部署或发布。
- [ ] 发现回归时先隔离具体改动。需要撤回已提交阶段时在独立验证环境用可审查的逆向变更复测，保留用户工作区和数据；不使用破坏性重置。
