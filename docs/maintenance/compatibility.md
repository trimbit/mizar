# 上游跟进、平台边界与客户端兼容矩阵

[六阶段方案](../maintenance-plan.zh-CN.md) · [29 项审查记录](findings.md) · [Web 模块](web-module.md) · [验证记录](verification.md)

## 版本与来源

以下版本锁定上一轮调查的比较点，后续上游更新不改变这次溯源结论所依据的版本。实施时重新记录拟跟进的提交，并审查两点之间的变化。

| 角色 | 固定参照 | 如何使用 |
|---|---|---|
| Sunshine | [93cf1bca](https://github.com/SunshineStream/Sunshine/tree/93cf1bca8637a174084aaa37c15d9f86b8722a66) | 对照串流主干、macOS 持续更新和通用缺陷 |
| 旧 Lumen | [main-pre-lumax 存档 59e7c46d](https://github.com/saxlamen/Lumax/tree/59e7c46d57888ccd961afa64f5cd07fd85d8d30d) | 对照旧平台设计。存档晚于本仓库导入，不能作为导入时的精确父提交 |
| 后续 Lumax | [75980fe0](https://github.com/saxlamen/Lumax/tree/75980fe0db31786a992cbfdca54d16547fdd9a95) | 对照后续独立选择，尤其音频与采集职责 |
| Mizar | `0579331` → `60a2a0e`（后续已合入至 `c751d44`） | 初始快照到审查基线共 373 个可达提交；基线后又合入虚拟显示 PID 池（`3398dd8`）、SCK 全屏直采（`aeadaa2`）、虚拟按键编辑器（`ccb1bb1`）、WebRTC 500 FPS（`0320bac`）与 SCK >300 Hz 高刷管线（`c751d44`） |

[NOTICE](../../NOTICE#L10) 记录衍生关系。旧 Lumen 在 [ed22d6a3](https://github.com/saxlamen/Lumax/commit/ed22d6a30fc503c81ea6e4f2533f773eb60d9e11) 重整过 Sunshine 基线。同一改动在不同仓库可能具有不同提交哈希。优先用原始内容、变更差异和调用关系判断。找不到精确来源时写“首次导入已存在”。

**上游跟进顺序**

1. 对照上次记录的 SHA 和新 SHA。优先筛选 macOS、协议、测试和构建文件；跨平台提交也要检查是否改变共用行为。
2. 读上游问题、补丁及配套测试。写下触发场景、修复机制、依赖和可观测结果。按行为寻找本地对应提交，不能只匹配标题。
3. 先在基线观察场景。已覆盖的补记录，部分覆盖的只移植缺失部分。没有可复现收益且高风险的改动暂缓。需要外部代码时保留归属，复核 GPL-3.0-only 兼容性。
4. 把上游修复与本地结构整理分开审阅。检查导入差异是否能在下次更新时定位。不要为了吸收一个修复批量替换平台文件、构建体系或第三方依赖。
5. 每轮维护更新以下表格，增加本地提交、测试证据和最终结论。重大客户端更新、宿主升级、发版前优先复核变化，不要求为每个无关提交补记录。

## 首批上游对照任务

| 上游变更 | 本地线索 | 要比较的行为和决定条件 |
|---|---|---|
| [#6291 设备菜单](https://github.com/SunshineStream/Sunshine/pull/6291) | `9ecd3cf`、Admin 设置页、音频设备枚举 | 重名、拔插、失效持久设备与虚拟设备列表。只补缺失交互 |
| [#6288 更新检查](https://github.com/SunshineStream/Sunshine/pull/6288) | 本地配置解析及宿主发布方式 | 仅借鉴严格布尔解析。自动更新和发布机制超出本轮范围 |
| [#6209 HDR10](https://github.com/SunshineStream/Sunshine/pull/6209) | `eaca647`、`b12dd70`、[HDR 实现说明](../macos-hdr.md) | **已覆盖（本地更完整）**：本地已实现 `captureDynamicRange` + Rec.2100 PQ/HLG + `vd_helper` 10x EDR + Metal 2-pass HDR10+/DV 8.4 RPU 与 ST.2086/CLLI SEI，`VtEncoderLive.HevcHdr10EncodeAndFfmpegDecodeRoundtrip` 实测通过 |
| [#6214 指针可见性](https://github.com/SunshineStream/Sunshine/pull/6214) | `e890800`、`60a2a0e` | **已覆盖**：本地已实现实时 `updateShowsCursor:` 并移除导致双次 SCK 重启的竞态事件 |
| [#6249 VT 4K60](https://github.com/SunshineStream/Sunshine/pull/6249) | `ba0c3f9`、`225809e`、实时 VT 测试 | **已覆盖（本地已超越至 1440p120 / 4K120）**：本地通过 `RealTime=false + MaximizePowerEfficiency=false + PrioritizeEncodingSpeedOverQuality=true + kMaxInFlight=2` 绕开 `rtvc`，`VtEncoderLive.*` 实测 1440p120 avg 5.03ms、4K120 280 帧 0 丢帧 |
| [#6160 隐私指示器](https://github.com/SunshineStream/Sunshine/pull/6160) | `0791377`、`aeadaa2`、`c751d44`、[SCK 管线说明](../macos-sck-capture.md) | **已按更优策略覆盖**：默认 `<=300 Hz` 走全屏直采（省 1.4–3.1 ms 4K120 GPU 合成），`>300 Hz` 走 `ignore_shadows`，并保留 `MIZAR_MACOS_SCK_PIPELINE=exclude_indicator` 开关；不倒回无条件窗口排除 |
| [#6213 音频丢失](https://github.com/SunshineStream/Sunshine/pull/6213) | `0791377`、`f7ce4ef`、`av_audio.mm:550` | **已覆盖**：`av_audio.mm` 环形缓冲已采用 200 ms（`platf::audio_ring_frames`）+ 无锁 `audio_consumer_gate` 唤醒，避免上游原 30 ms 静默丢音 |
| [#6159 启动重试](https://github.com/SunshineStream/Sunshine/pull/6159) | `sc_capture.m`、`capture_guard.mm` | **暂缓（架构不同）**：上游解决的是失败后永久翻回 AVFoundation 的 `backend_policy_t`；Mizar 已无 AVFoundation 画面回退，且已有 `findDisplayWithIDRetrying:` 与 `macos_wait_for_display_in_sck`，不盲目移植 `sc_capture_loop` |
| [原生 VT](https://github.com/SunshineStream/Sunshine/commit/207a4b6d3d7c8eb562f0169b9788b1732aa32c20) | `ba0c3f9`、现有 VT 编码器 | 对比能力探测、资源所有权和收尾，默认实现都不提供 AV1 编码 |
| [SCK 基础实现](https://github.com/SunshineStream/Sunshine/commit/d48326113000210a8e301261167a60f76583118d) | 本地旧 Lumen 衍生的 `sc_capture.m`、`sc_capture_pipeline.h` | 比较状态、停止顺序和错误处理。不要覆盖 HiDPI、HDR、空闲节流以及新落地的全屏直采与 >300 Hz 高刷管线 |
| [Core Audio Tap](https://github.com/SunshineStream/Sunshine/commit/0d3be0bb1ec2fc3d0bf3774dee834e98353e7e03) | `f7ce4ef`、`de5a965` | 比较静音、时钟漂移、聚合设备释放和显式设备选择 |
| [Lumax 麦克风](https://github.com/saxlamen/Lumax/commit/438188ce9f33611b7dc83b29f40f89c98b47e2d7) | `6a5e2d0`、`bbaa5d7` | 普通 UDP 与 WebRTC 共存时检查会话归属。只参考接收线程分工 |

构建和测试层的可移植提交另见[审查 03、05、14、20、24、25](findings.md)。表中写了本地提交仅代表有对照线索，不能据此标为已完整吸收。

## 哪些代码可以动

| 区域 | 允许的改动 | 需要避免的变化 |
|---|---|---|
| `stream.cpp`、`video.cpp`、`audio.cpp`、`input.cpp` | 明确错误、提取 Mizar 新增分支、补充协议和边界测试 | 迁移整个循环、改变帧顺序、为了统一接口引入额外队列 |
| `rtsp.cpp`、`nvhttp.cpp`、`network.cpp` | 协商、扩展和实际兼容缺陷的小改动 | 改动基础协议默认值、消息编号及未协商行为 |
| `confighttp.cpp`、`config.cpp` | 保留入口、提取 Mizar 新增业务、校正范围及解析 | 重建通用 HTTP 框架、全量替换上游配置模型 |
| `process.cpp`、`main.cpp`、`platform/common.h` | 局部修复资源释放及宿主边界 | 改写通用平台接口、整文件格式化和无收益重命名 |
| macOS 采集、编码、输入、音频 | 同场景对照后移植；删除确实失效的兼容逻辑 | 用上游整文件替换本地专有显示和性能实现 |
| Swift 宿主、Admin、IPC、会话历史 | 依据实际职责整理并维护跨语言契约 | 改动外部接口却没有兼容证据或迁移验证 |
| WebRTC、Play、Web Files | 沿现有宿主接口独立化；权限由宿主决定 | 把平台实现、上游完整主干和管理端塞进功能包 |

每次准备提交前查看这些区域的差异。若一处修复必须移动大段主干，记录为什么局部修改不可行，以及下次对齐上游时应如何比较。

## 平台与回退处置表

| 位置或用途 | 处理方式 | 必须验证 |
|---|---|---|
| [av_audio.mm](../../src/platform/macos/av_audio.mm#L243) 的 10.15、14.0 | 删除过时 AVFoundation 分支、旧系统提示和不再需要的警告屏蔽 | 枚举设备、系统音频、拒绝授权 |
| [microphone.mm](../../src/platform/macos/microphone.mm#L827) 的 14.2 | 版本分支与设备选择分开处理 | Tap 失败、BlackHole、重定向保留设备、无输入设备 |
| [display.mm](../../src/platform/macos/display.mm#L214)、[Metal](../../src/platform/macos/metal_downscaler.mm#L94) | 核实 10.15、12.3 判断。动态显示能力继续探测 | Retina、分数缩放、切屏、无 Metal 资源时的原有行为 |
| [sc_capture.m](../../src/platform/macos/sc_capture.m#L492) 及 `sc_capture_pipeline.h` | 分开处理编译 SDK 和运行系统；清理闲置音频注册；保护 `direct` / `ignore_shadows` / `exclude_indicator` 管线策略 | 无重复采集、帧交付、时间戳、退出及 >300 Hz 高刷不退回半帧锁步 |
| [vt_encoder.mm](../../src/platform/macos/vt_encoder.mm#L1888) 的 10.14、11、13 | 仅清除恒真条件。保留编码器属性支持和失败返回检查 | 软硬件选择、HEVC 10-bit、动态参数及性能 |
| [vd_helper.m](../../src/platform/macos/vd_helper.m) | 逐项核实私有显示接口和当前系统实际支持情况 | 设备身份、HDR、ColorSync、异常退出资源回收 |
| 历史非 Mac 配置 | 若通用未知键行为足够，删除专项忽略表 | 手工配置往返、日志噪声、其他有效配置不丢失 |
| 用户布局和备份 | 在读取入口做必要迁移，运行中只维护当前结构 | 用户修改的预设、备份导入、旧版回退 |
| Windows 路径与 CSRF 适配 | 保留宿主适配边界，不维护旧同步契约 | 未来基地版接入时再做 Windows 编译和身份权限验证 |
| 浏览器媒体、ICE 和输入回退 | 按实际能力分支，不凭 UA 名称删除 | 受限播放、失焦、断网、只允许中继、浏览器不支持某编码 |

## 客户端兼容矩阵

**当前证据范围**　本轮确认了 Mizar 主机代码与现有测试入口，尚未逐个审计下列产品最新版本。未填版本或实机证据的行均为待验。Sunshine 和基地版是宿主参照，不是需要连接 Mizar 的客户端。

| 对象 | 核对来源 | 最小验收链路 | 需记录的独有差异 |
|---|---|---|---|
| Sunshine 主干 | 本页上游提交及其配套测试 | 与 Mizar 使用同一组客户端和设置，对比基础行为 | 操作系统、编解码和已协商扩展 |
| Sunshine 基地版 | 后续外部接入对象；届时核实实际仓库、分支与适配代码（`lumen-main` 仅为历史线索） | 未来按需接入 Web 独立包时再验：原生回归 + Web 单独启用与回退 | 认证、路由、虚拟显示、剪贴板、扩展协议及包版本（当前不阻塞 Mac 端交付） |
| 官方 Moonlight | 客户端平台及发行版本、握手与主机测试 | 配对、应用列表、启动、输入、音视频、恢复、停止 | 不宣告扩展时仍然完整可用 |
| VoidLink | 客户端实现、实际请求和主机 VoidLink 测试 | 基础链路加显示枚举、显示选择与切换、退出恢复 | `useVdd`、`display_name` 与可用扩展，逐项确认 |
| Moonlight V+ | 先确认具体分发版本和支持的扩展，记录变更来源 | 基础链路加已声明的动态参数、麦克风、输入、剪贴板等场景 | 不能从同属 Moonlight 生态推断与 VoidLink 等价 |
| Artemis 等已有调用方 | 以现有实现和实际请求为准 | 活跃会话内的文本剪贴板读写，停止后拒绝 | 明确与 Blob 及文件通道的差异 |
| 浏览器 | Safari、Chromium 系浏览器、移动触摸设备的具体版本 | 连接、首帧、输入、重连、结束及下次连接 | 记录编解码、自动播放、WebGL、剪贴板、文件和中继能力 |

### 从协议字段到行为

| 检查项 | 本地证据 | 正常、缺失及失败用例 |
|---|---|---|
| 配对与基础会话 | [NVHTTP](../../src/nvhttp.cpp)、[RTSP](../../src/rtsp.cpp)、test_http_pairing、test_rtsp | 新测试身份配对，启动、恢复、停止；未知扩展不影响基础路径 |
| 视频和 HDR | [编码器选择](../../src/video.cpp#L2312)、[WebRTC 能力探测](../../src/webrtc_transport.cpp#L3003) | H.264 SDR、HEVC SDR、可用时 HEVC HDR；不支持时不宣传无法提供的编码 |
| 协商 FEC | [fecControlVersion](../../src/rtsp.cpp#L995)、[反馈处理](../../src/stream.cpp#L1863) | 分别覆盖无协商、版本 1、`0x5510` 反馈和 `0x5506` 动态偏好。记录丢包、恢复及码率，不将 Moonlight RS-FEC 成本扣到 WebRTC |
| 动态码率与显示 | [扩展编号](../../src/stream.cpp#L95)、[参数更新](../../src/stream.cpp#L1889) | 比较请求、确认、主机上限和实际编码参数。`0x5507` 等保留编号须核对真实收发，不能靠注释认定支持 |
| 显示列表与选择 | [参数](../../src/nvhttp.cpp#L595)、[路由](../../src/nvhttp.cpp#L2379)、[VoidLink 测试](../../tests/unit/test_nvhttp.cpp#L693) | `/displays`、`useVdd`、`display_name` 缺失、有效、失效及断开恢复 |
| 指针与输入 | [input.cpp](../../src/input.cpp#L1038)、test_touch_input、test_mouse_confinement | 本地与远端光标切换；多指、笔、键盘、手柄，切出、取消及撤权后无卡键 |
| 剪贴板 | `0x5508`、[/api/v1/clipboard/blob](../../src/nvhttp.cpp#L2358)、[/actions/clipboard](../../tests/unit/test_nvhttp.cpp#L742) | 按客户端确认文本、图片、文件、确认消息。分开验证无会话、无权限、关闭开关和传输中撤权 |
| 客户端麦克风 | [SETUP](../../src/rtsp.cpp#L1088)、[micRecvThread](../../src/stream.cpp#L2191)、test_mic_mixer | 关闭时不能因客户端请求而破坏正常串流；开启时验证实际音频到达和退出释放。保留编号不等于有效数据通道 |
| 并发与授权 | test_confighttp、test_nvhttp、test_webrtc_transport | 原生与 Web 同时连接，分别停止、撤权、重连；一个会话不能清掉另一个的显示及输入状态 |

每一项先判断对端是否声明能力，再比较主机是否提供、当前身份是否允许、行为是否符合预期。若客户端没有协商字段，记录已证实的协议版本、默认行为和对应样例，避免新增品牌判断。存在冲突时先保护基础串流和已授权范围。

## 后续跟进记录格式

每次涉及协议、宿主或上游改动，按受影响组合添加记录。不要保存配对密钥、浏览器令牌、原始用户数据或包含凭据的日志。

| 日期与基线 | 对端项目、平台及版本 | 上游变更或能力 | 本地入口与提交 | 默认及扩展预期 | 证据、实测结果与差异 | 决定及下次复核条件 |
|---|---|---|---|---|---|---|
| 2026-12-23 (`31670e4`) | Sunshine `master` (`93cf1bca`) | `93cf1bca...master` `ahead_by=0`（无新提交） | `31670e4`（含 `c751d44`） | 维持 12 项首批对照任务 | GitHub API 实测确认无新提交 | 阶段三移植前再次复核 |
| 2026-12-23 (`31670e4`) | 官方 Moonlight (`moonlight-qt` `v6.2.0`, 2026-10-04) | 标准配对/RTSP/视频/输入基线 | `nvhttp.cpp` / `rtsp.cpp` | 无扩展声明时基础串流完整可用 | 源码+发布版核对，实机互通待测 | 阶段四协议变动前复核实机 |
| 2026-12-23 (`31670e4`) | VoidLink (`The-Fried-Fish/VoidLink-previously-moonlight-zwm`, GitHub 最新 tag `9.0.2-ImprovedCustomSwipe`, App Store 持续更新) | `useVdd`、`display_name`、`customScreenMode` | `nvhttp.cpp` / `test_nvhttp.cpp` | 显示枚举、虚拟屏切换与退出恢复 | 发布源码/参数核对；App Store 最新版闭源分发差异待实机核实 | 阶段三/四显示与协议变动前复核 |
| 2026-12-23 (`31670e4`) | Moonlight V+ (`qiin2333/moonlight-vplus` `v12.18.19-rc.4`, 2026-12-20) | 高刷/高码率、实时调码率、麦克风重定向、空间音频/振动（高级扩展对接 Foundation Sunshine） | `stream.cpp` / `rtsp.cpp` / `nvhttp.cpp` | 基础串流兼容，仅按已协商字段启用扩展 | 发布说明与源码核对，实机互通待测 | 阶段四协议矩阵细化时复核 |

证据区分源码确认、自动测试、真实互通、未测、不适用。升级时保留上一已验证组合，使用同一组场景比较新版，遇到差异可定位到具体宿主、模块或客户端版本。
