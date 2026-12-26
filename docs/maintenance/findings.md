# 29 项审查记录与处置依据

[返回六阶段方案](../maintenance-plan.zh-CN.md) · [上游和客户端对照](compatibility.md) · [验证方法](verification.md)

## 证据怎么读

- 本地路径和行号以原始审查基线 `60a2a0e` 为准。文件重排后用 `git show 60a2a0e:路径` 和函数名对照。基线之后已合入 `3398dd8`（虚拟显示 32-slot PID 池）、`aeadaa2`（SCK 全屏直采）、`ccb1bb1`（移动虚拟按键编辑器）、`0320bac`（WebRTC 500 FPS 上限）与 `c751d44`（SCK >300 Hz 高刷管线与 `sc_capture_pipeline.h`）；涉及这些路径的条目须按最新代码复核行号与现状。短提交号属于 Mizar 仓库，远端提交带链接。
- **复现**指基线审查曾实际观察到的结果。**源码**指路径或逻辑差异，影响范围须进一步验证。**候选**指仍需编译、运行或检查消费者的处置建议。历史结果不代表新版本已经验收。
- **低**通常需要静态检查、编译或局部单测。**中**涉及持久化、跨语言、浏览器或打包。**高**涉及真实客户端、并发、设备或性能。
- 本地根提交 `0579331` 只证明导入时的内容。先对照 Sunshine 历史和旧 Lumen 存档，再看本地新增差异。当前 Lumax 与原始导入没有逐文件一一对应关系。未确认来源处不推定作者。
- 初始导入、Sunshine 和 Lumax 中同名文件的行数均不能说明功能等价。比较的是具体行为和调用路径；某个上游没有对应功能时，无法从其缺少相同代码推断问题已经修复。

### 文件演进对照

下表为溯源时记录的源码行数。初始导入列和当前 Mizar 列分别对应 `0579331`、`60a2a0e`。两个上游使用[固定比较点](compatibility.md)。破折号表示该路径没有同名实现，不代表不存在其他实现。

| 文件 | 初始导入 | Sunshine | Lumax | Mizar | 决策依据 |
|---|---:|---:|---:|---:|---|
| confighttp.cpp | 1,493 | 2,756 | 3,027 | 5,763 | 定制设备、诊断与 Web API 优先迁出 |
| stream.cpp | 2,078 | 2,534 | 3,240 | 4,703 | 分析新增线程和反馈处理，保留主循环 |
| rtsp.cpp | 1,209 | 1,411 | 1,558 | 1,569 | 保持可与上游逐项对照 |
| video.cpp | 3,076 | 4,187 | 4,193 | 2,885 | 已有平台收敛，不恢复多平台后端 |
| config.cpp | 1,531 | 2,265 | 2,267 | 1,247 | 优先纠正规则和实际值差异 |
| input.cpp | 1,719 | 2,730 | 3,397 | 1,956 | 保护不同客户端的输入语义 |
| microphone.mm | 227 | 183 | 181 | 963 | 区分系统采集、指定设备和重定向 |
| vt_encoder.mm | — | 1,220 | 1,220 | 2,114 | 以真实编码指标决定优化取舍 |
| webrtc_transport.cpp | — | — | — | 3,765 | 先验证跨宿主接口，再迁移公共职责 |

## 构建与配置

### 01　旧同步锁持续阻塞 Mac 端门禁（决策弃用）

**复现 · 阶段 1（门禁调整时移除） · 低**　`make check` 在 [check.sh](../../scripts/check.sh#L50) 的 Mac 锁检查停止。Mizar 在 `99fd690` 引入同步工具，`6b1a6ef` 更新锁后，`f4e8071`、`27ba190`、`9c9b9ee` 及基线之后的 Play 改动继续修改共享内容（基线 `60a2a0e` 为 14 项漂移，后续已进一步扩大）。两个上游没有这套下游同步流程。

- 基线时漂移的 9 个实现文件为 `CustomButtonsEditor.vue`、`CustomButtonsInspector.vue`、`CustomButtonsOverlay.vue`、`CustomButtonsTransferModal.vue`、`PlayApp.vue`、`custom_buttons.js`、`play_settings.js`、`use_stream_session.js`、`webrtc_session.js`。
- 3 个测试为 `test_custom_buttons.mjs`、`test_play_settings.mjs`、`test_runtime_regressions.mjs`。另外 2 项是英、中语言 JSON 的 `play` 子树。

**处置决定**：当前明确聚焦 Mac 端，不再维护旧逐文件同步锁，也不要求为兼容旧同步流程拆分双仓锁检查或保留过渡通道。后续在阶段一调整门禁时，直接从 `check.sh` 和 CI 移除同步锁检查并清理旧同步脚本与锁文件（历史记录保留在 Git 中）。Web 独立打包仍按阶段五独立推进，见[模块方案](web-module.md)。

### 02　增量构建报告旧提交

**复现 · 阶段 1 · 低**　`make build-core` 成功后，编译数据库和核心二进制均包含 `0.3.0-4ccc596`，当时 HEAD 为 `60a2a0e`。[版本脚本](../../cmake/prep/build_version.cmake#L45)在配置阶段读 Git，[增量指纹](../../scripts/build.sh#L128)不含 Git 状态。前者初始导入已有，后者由本地 `2f7f0aa` 放大。当前两上游仍在配置期读 Git，未找到可直接解决本地指纹问题的提交。

保留增量缓存，在构建期生成变更时才更新的元数据。核实主分支、非主分支、脏工作区、无变化重建、CI 明确提供版本及 App 渠道。区分产品版本、构建号和提交信息，既核对宏也核对最终运行报告。

### 03　同一布尔值有三套语义

**源码 · 阶段 1、4 · 中**　[启动解析](../../src/config.cpp#L486)的包含字符 `1` 判断在导入时已经存在。`f791aa6` 增加[运行时解析](../../src/confighttp.cpp#L3541)，`aa90da9` 增加 [Admin 规则](../../src_assets/common/assets/web/admin/lib/configSchema.ts#L80)。

| 输入 | 启动 | 热更新字符串分支 | 管理端 |
|---|---|---|---|
| `enabled`、`true` | 开 | 开 | 开 |
| `enable` | 开 | 保留原值 | 关 |
| `abc1` | 开 | 保留原值 | 关 |

Sunshine [2ad5224a](https://github.com/SunshineStream/Sunshine/commit/2ad5224a79f5c89a9ca064d0c4a75efe81474338) 引入严格函数，但[普通字段](https://github.com/SunshineStream/Sunshine/blob/93cf1bca8637a174084aaa37c15d9f86b8722a66/src/config.cpp#L1361)仍走 `tmp.contains('1')`。Lumax 也保留旧规则。借鉴严格匹配，统一合法别名。分别验证字符串、数字、缺失、空值及无效输入，尤其检查剪贴板和文件权限不会在重启后意外扩大。

### 04　端口范围和生效值记录不一致

**源码 · 阶段 1、4 · 中**　Sunshine [f76879eb](https://github.com/SunshineStream/Sunshine/commit/f76879eb0dc287f09ae3810bd61b191f21344f78) 的端口计算仍见于 [Sunshine](https://github.com/SunshineStream/Sunshine/blob/93cf1bca8637a174084aaa37c15d9f86b8722a66/src/config.cpp#L2019) 和 [Lumax](https://github.com/saxlamen/Lumax/blob/75980fe0db31786a992cbfdca54d16547fdd9a95/src/config.cpp#L1971)。本地 [config.cpp](../../src/config.cpp#L1073) 用 `1024 + (-5)` 得 1019。要让最低映射端口达到 1024，应取 `1024 - (-5) = 1029`。最高偏移 21 对应上限 65514。当前 [Schema](../../src/config_schema.cpp#L653) 和诊断已使用正确下限。

另一个问题来自 `771630b`、`720103f`。应用配置前调用 `remember_startup_settings`，读取[原始显示值](../../src/config_schema.cpp#L28)可能与解析后采用的值不同。普通管理页已有 `validValue` 检查，风险集中在手工文件、其他调用入口及旧配置。测试默认值、无效值、等价写法、热更新、重启往返和失败写入。

### 05　升级 FFmpeg 时沿用旧解压缓存

**源码 · 阶段 1 · 低**　[ffmpeg.cmake](../../cmake/dependencies/ffmpeg.cmake#L15) 将压缩包按版本存放，解压目录固定，已有 `libavcodec.a` 即绕过新版本检查。旧 Sunshine 下载方式在初始导入已存在。`82fcc65` 固定依赖和摘要时保留此路径。本轮未制造真实旧库替换。

Sunshine [522ee73c](https://github.com/SunshineStream/Sunshine/commit/522ee73c3caba74bef6ea7a7658e907034567f2b) 按版本解压，[d51a9643](https://github.com/SunshineStream/Sunshine/commit/d51a9643a9636c40455e32fa6231db1d037a1ab1) 再按归档隔离。Lumax [0b6693b7](https://github.com/saxlamen/Lumax/commit/0b6693b72659bf3eea3ae0d6afe029157e15f28e) 已按版本处理。移植目录规则，保留本地摘要校验和显式路径。验证链接和打包实际使用的库，不能只看下载日志。

## 核心与播放器结构

### 06　HTTP 服务职责过度集中

**源码 · 阶段 6 · 高**　[confighttp.cpp](../../src/confighttp.cpp) 从导入时 1,493 行增至 5,763 行。两个上游各约 2,756、3,027 行，均保留集中式入口。`4c51bb8` 加入本地认证与管理接口，`33c1609` 等进一步增加浏览器设备和会话管理。

优先提取 `build_doctor_report`、设备存储、Web 专属请求处理。保留路由入口、请求守卫次序和证书职责。对同一请求比较状态码、响应字段、Cookie、访问范围及失败副作用。没有大拆整个上游服务的必要。

### 07　传统串流线程和超长函数

**源码 · 阶段 6 · 高**　按基线函数体估算，行数用于定位，不作为拆分目标。

| 函数 | 本地约行数 | 来源与决策 |
|---|---:|---|
| [controlBroadcastThread](../../src/stream.cpp#L1736) | 438 | Sunshine 原始结构。保留分派顺序，只隔离本地扩展参数处理 |
| [videoBroadcastThread](../../src/stream.cpp#L2978) | 447 | Sunshine 原始结构。先测队列及 pacing，避免移动热循环 |
| [cmd_announce](../../src/rtsp.cpp#L1127) | 318 | Sunshine 原始协商。以协议样例保护默认行为和错误返回 |
| [micRecvThread](../../src/stream.cpp#L2191) | 631 | `6a5e2d0` 新增，`bbaa5d7` 增加 WebRTC 音频。验证并发、混音、背压和停机 |
| [create_session](../../src/webrtc_transport.cpp#L3068) | 636 | 本地 WebRTC，见 08 |
| [pacer_loop](../../src/webrtc_transport.cpp#L1820) | 393 | 保留队列和调度算法，先核对锁与回调边界 |
| [handle_control_json](../../src/webrtc_transport.cpp#L1183) | 364 | 可将消息解码和字段验证移出状态操作 |

Lumax [438188ce](https://github.com/saxlamen/Lumax/commit/438188ce9f33611b7dc83b29f40f89c98b47e2d7) 晚于本地麦克风实现。其线程体约 88 行，职责不同，只参考接收与处理的分界。不要用上游行数决定重写。

### 08　WebRTC 传输同时承担会话和宿主职责

**源码 · 阶段 5、6 · 高**　`bbaa5d7` 开始加入本地 WebRTC。两个上游均无相同模块。传输文件约 3,765 行，已有协议、RTP、pacer、启动 IDR 和宿主接口。仍直接依赖平台 HDR、虚拟显示、配置、流、音频、输入及进程状态。

优先抽离宿主边界，复用现有 [webrtc_host.h](../../src/webrtc/webrtc_host.h)。按失败点验证显示初始化、应用启动、PeerConnection 创建和启动线程取消。确认每个资源仅由实际获得者释放，不能终止同一应用上的其他会话。

### 09　播放器状态和组件边界

**源码 · 阶段 5 · 高**　`137e85d` 加入播放器，`830f3a6` 加入虚拟按键，`02ff6d3`、`f0b365b` 已做过拆分。两上游无对应播放器。先测真实状态流，再决定哪些逻辑应移动。

| [播放器目录](../../src_assets/common/assets/web/play)中的文件 | 行数 | 重点 |
|---|---:|---|
| CustomButtonsOverlay.vue | 2,736 | 可见布局与手势状态分开，覆盖多点触摸和取消 |
| PlayHudBar.vue | 2,634 | 视图与快捷操作解耦，避免频繁重算 |
| custom_buttons.js | 2,146 | 区分用户编辑、预设、迁移及导入校验 |
| webrtc_session.js | 1,842 | 连接资源、信令、取消和统计所有权 |
| PlayApp.vue | 1,640 | 保留页面装配，减少跨层传递的状态 |
| input_handler.js | 1,624 | 确保释放按键、鼠标和触点，不增加事件延迟 |
| PlayConnectForm.vue | 1,532 | 从能力和设置构造有效选项 |
| use_stream_session.js | 1,460 | 统一重连、页面可见性和销毁时序 |
| play_settings.js | 1,432 | 规范化和历史格式处理集中在读写边界 |
| FileTransferDrawer.vue | 1,353 | 任务状态与视图分开，关闭和取消语义明确 |

### 10　类型检查遗漏播放器

**复现 · 阶段 5 · 中**　`99fd690` 建立 [tsconfig.json](../../tsconfig.json#L16) 时只包含管理端，`6b1a6ef` 合并 SPA 后仍未覆盖播放器。基线 `vue-tsc --listFilesOnly` 统计 Admin 42、Play 0；20 个播放器 Vue 组件使用普通脚本。管理端类型检查通过不表示 Play 正确。

先迁移协议及共享数据类型，逐步处理 JS 和 Vue。验证实际纳入的文件、未覆盖清单与故意错误样例，不能靠通配声明和批量忽略通过。上游 SPA 仅提供测试方法参考。

## 平台与资产

### 11　过期系统版本分支

**源码 · 阶段 3 · 中至高**　`8a1c9b5` 将 Mizar 部署基线统一到 macOS 15。导入的旧麦克风逻辑、`eaca647` 的显示移植、`f7ce4ef` 的音频移植及 `225809e`、`357744f` 的本地实现都有低版本判断。当前 Sunshine 和 Lumax 仍有部分相同判断。

按[平台表](compatibility.md)分别处理。只有最低系统已保证、且没有另一个硬件条件的分支才直接删除。验证编译警告、最低部署版本、设备发现、物理显示与虚拟显示。

### 12　两条 ScreenCaptureKit 音频路径被混淆

**候选 · 阶段 3 · 高**　初始导入中 [显示采集](../../src/platform/macos/display.mm#L681) 已设 `captureAudio:NO`，系统音频另走 `SCAudioCapture`。后者在 `f7ce4ef` 引入 Tap 之后由 `de5a965` 删除。保留至今的是 [SCCapture](../../src/platform/macos/sc_capture.m#L570) 内部的音频队列、输出注册和回调；显示端仍传 `audioCallback:nil`。注：基线之后 `aeadaa2` 及 SCK 高刷管线已调整 `sc_capture.m` 的采集过滤和行号，但内部 `audioQueue` / `SCStreamOutputTypeAudio` 仍存在，清理时须按最新源码核对，并保护新的全屏直采与 >300 Hz 管线。

[旧 Lumen](https://github.com/saxlamen/Lumax/blob/59e7c46d57888ccd961afa64f5cd07fd85d8d30d/src/platform/macos/microphone.mm#L235) 有独立音频回退。当前 [Sunshine](https://github.com/SunshineStream/Sunshine/blob/93cf1bca8637a174084aaa37c15d9f86b8722a66/src/platform/macos/microphone.mm#L118) 和 [Lumax](https://github.com/saxlamen/Lumax/blob/75980fe0db31786a992cbfdca54d16547fdd9a95/src/platform/macos/microphone.mm#L128) 在 Tap 失败时处理不同。本地 [microphone.mm](../../src/platform/macos/microphone.mm#L841) 还有 AVFoundation 和 BlackHole 流程。只删除经验证未使用的一条，验证授权和输入选择。

### 13　round_robin 头文件

**候选 · 阶段 2 · 低**　`src/round_robin.h`（已在 `ab4e453` 删除）约 191 行，导入即存在。Sunshine 的 Linux KMS 和 Wayland 仍使用，Lumax 有对应单测。Mizar 未找到实际包含它的源文件，仍在 [CMake 清单](../../cmake/compile_definitions/common.cmake#L142) 中。检查生成源码和所有本地目标，删除后干净编译，避免带入 Linux 专用替代品。

### 14　直接依赖和锁文件残留

**候选 · 阶段 2 · 低至中**　比较 [package.json](../../package.json)、[锁文件](../../package-lock.json)根节点、实际 import、打包入口和 [NOTICE](../../NOTICE#L130)。

| 依赖 | 历史与处置 |
|---|---|
| date-fns、marked、vue3-simple-icons | Sunshine 旧管理端依赖，导入时存在，上游仍有消费者。本地旧页面被替换后未发现业务引用 |
| dompurify | `0f7ba67` 本地引入，先核实是否还渲染外部 HTML；不能移除仍在使用的净化能力 |
| bootstrap、vite-plugin-ejs | 锁文件根声明与当前清单不一致。前者由本地 UI 变动留下，后者初始导入已有 |
| nv-codec-headers | 本地 `bc89183` 已清理 NVIDIA 相关实现。Sunshine [c19ad3db](https://github.com/SunshineStream/Sunshine/commit/c19ad3db01624b6e8bda1d902d5ec5be26143a78) 更换依赖来源，上游仍需编码支持。核实 9 个跟踪文件及间接包含后再移除 |

不以包名未命中判定可删。核对工具插件、动态加载、传递依赖、许可证和双端构建，限制锁文件的无关变化。

### 15　图片和应用图标

**候选 · 阶段 2 · 低**　`desktop-alt.png` 初始导入已有且与 Sunshine 历史对象相同；`mizar-icon-256.png` 由 `9404f9d` 加入。检索无直接引用。192 和 64 像素图标有 Web Manifest 引用，不属于该候选。检查运行期 URL 拼接、应用封面、PWA 和包内资源清单后处理。

### 16　旧管理端语言资源

**候选 · 阶段 2、5 · 中**　[Admin 语言入口](../../src_assets/common/assets/web/admin/i18n/index.ts#L45) 合并 `play` 子树。`6b1a6ef` 整合后，每种语言的 1,040 个叶子中 586 个属 Play，另 454 个需分类。两种语言的 908 个非 Play 词条只是审查范围，部分仍被旧测试读取。

先替换配置测试，再查动态键和直接 HTTP 访问（不再受旧同步规则约束）。按消费者迁移，逐语言比较缺失键和插值参数。当前上游管理端仍有自己的消费者，不能直接复制其语言目录。

## 兼容、生命周期与重复规则

### 17　旧配置兼容与用户数据迁移

**源码 · 阶段 3–5 · 中**　[历史键表](../../src/config.cpp#L869)由 `bc89183` 在清理非 Mac 编码器后加入；原 NVENC、QSV、AMD、VAAPI 配置来自 Sunshine 多平台设计。两个上游仍需处理其他平台配置。先确认未知键在加载、告警和保存时是否会被丢弃，不能简单去掉名单后引入大量噪声或破坏往返。

播放器由本地演进。[旧坐标](../../src_assets/common/assets/web/play/play_settings.js#L490)来自 `f0b365b`，旧方向布局由 `3b7e18a` 处理，[自定义按键升级](../../src_assets/common/assets/web/play/custom_buttons.js#L1781)见 `97ba42b`。在读入或显式导入时规范化一次；覆盖用户改过预设、横竖屏、重复导入、旧备份和未知未来版本。不要自动覆盖唯一副本。Windows 共享路径按模块迁移单独处理。

### 18　HTTP 重启与关机依赖延时线程

**源码 · 阶段 6 · 中至高**　[关机](../../src/confighttp.cpp#L4800)来自 `4c51bb8`，[重启](../../src/confighttp.cpp#L5046)来自 `1a11b2c`，都在分离线程内等待 150ms。导入版本和两个上游无同一延时机制。固定等待不保证响应送达，本轮没有实测到丢响应。

先确认现有 HTTP 库的异步发送完成及错误回调语义。验证慢连接、对端断开、并发请求、重复点击和应用正在退出的情形。只安排一次终止动作，明确错误时是否已接受请求，避免无限等待。保留干净退出与请求重启的区别。

### 19　Swift 同步退出的总等待时间

**源码 · 阶段 6 · 高**　`d3ed897` 引入宿主，`78a5f35` 拆出 [CoreProcessSupervisor](../../macos/MizarApp/Sources/MizarCore/CoreProcessSupervisor.swift#L118)。[退出钩子](../../macos/MizarApp/Sources/Mizar/MizarApp.swift#L299)调同步停止。IPC、最多 0.4 秒宽限、20ms 轮询、终止后默认 3 秒等待及 30ms 轮询可能叠加。两个上游都没有对应的 SwiftUI 宿主。

先用受控 mock 记录实际耗时。只有在能保持正常退出、超时升级和无孤儿进程时才合并截止时间。保留强退兜底、宿主意图、代次隔离、登录启动和崩溃退避。不要把推算时间写成已发生的卡顿。

### 20　安全和回退逻辑应按用途分类

**源码 · 阶段 3–6 · 高**　Sunshine 有基础 HTTPS 和请求策略，见 [31b85802](https://github.com/SunshineStream/Sunshine/commit/31b85802d0550adee6e31968e236bcc1ad46e9b7)。本地 `4c51bb8`、`f601545` 及后续设备授权扩大了策略范围。`dec7438` 移植共享文件模块，外部原始作者未逐行核实。两上游无完整对应 Web/Swift 组合。

| 机制 | 保留的行为 | 可以简化的部分 |
|---|---|---|
| HTTPS、同源、CSRF、浏览器授权 | 各请求入口执行自己的身份与权限检查 | 统一解析与策略调用，保留宿主自己的认证模型 |
| 本地令牌、WKWebView | 限制受信页面、桥接方法和生命周期 | 收拢重复参数转换，不放宽允许来源 |
| 设备与文件 | 分开设备权限、目录范围、上传目录管理及运行中撤权 | 复用公共校验和错误类型，拒绝结果不因 UI 差异变化 |
| ICE、TURN、浏览器播放 | 实际需要的网络、自动播放、渲染回退 | 去掉对已不存在宿主的猜测和反复重试 |
| 编码、显示、音频 | 硬件探测、有效软件编码、真实设备失败处理 | 清理低版本路径及没有调用者的后端 |

以拒绝、允许、运行时撤权三组行为验证。单次失败不能触发更宽的访问权限或意外的输入设备。不得用移除校验换取更少代码。

### 21　默认 Web 端口多处重复

**源码 · 阶段 4 · 低**　Sunshine 的基础端口 47989 加管理端偏移产生默认值 47990。`d3ed897` 之后 Swift [EngineController](../../macos/MizarApp/Sources/MizarCore/EngineController.swift#L136)、[Models](../../macos/MizarApp/Sources/MizarCore/Models.swift#L288)和 [ConsoleWebView](../../macos/MizarApp/Sources/Mizar/ConsoleWebView.swift#L98) 各有默认值。两上游没有这个 Swift 问题。

统一 Swift 侧未就绪时的默认值；拿到可信的实际端口后统一切换。验证自定义端口、重启端口变化、二维码、WebView 目标以及受信来源限制。不要改变 Moonlight 协议端口映射。

### 22　码率与帧率上下限及单位分散

**源码 · 阶段 4、5 · 中**　本地 `64d5eb6` 在 [Play 设置](../../src_assets/common/assets/web/play/play_settings.js#L8)、[控制消息](../../src/webrtc_transport.cpp#L1217)和[会话创建](../../src/webrtc_transport.cpp#L3168)分别处理 500 Mbps 与 500000 Kbps；基线之后 `0320bac` 又在 `stream.cpp`、`webrtc_transport.{h,cpp}` 和 `play_settings.js` 中分别将 WebRTC 帧率上限提升至 500 FPS。当前上下限一致，但多处重复定义属于漂移风险。上游无本地 WebRTC 对应。

后端统一可用范围（码率与帧率上限）和宿主动态上限，前端显示时换算。确定固定协议范围、管理员上限、客户端请求和 ABR 实际发送值的先后关系。覆盖无上限配置、最小值、高帧率与边界及会话中修改。保持原生 FEC 预算与 WebRTC 预算分离。

### 23　相似实现不一定共享语义

**候选 · 阶段 4–6 · 中至高**　逐项判断所有权和失败路径。相同行数或正则命中不构成重构理由。

| 位置 | 来源 | 决策与验证 |
|---|---|---|
| [输入](../../src/input.cpp#L1038) 1039 / 1104 | Sunshine 双输入结构，`e315e77` 增强状态检查，`e9f4738` 增加设备限制 | 可提取坐标有效性，触摸和笔的取消、悬浮和结束语义分别测 |
| [NVHTTP](../../src/nvhttp.cpp#L1810) 1816 / 1862 | `75576a6` 的客户端剪贴板端点 | 仅共用序列化和数据读取，保留独立路由与权限 |
| [Web 上传](../../src/confighttp.cpp#L2135)及 [Moonlight 上传](../../src/nvhttp.cpp#L1658) | `a5fa42c`、`767b896`，后者实现 Foundation 协议 | 复用现有头部校验及错误映射，客户端标识和失败响应各自验证 |
| [process.cpp](../../src/process.cpp#L165) 166 / 190 | `6ab5a47` 修改的移动构造和赋值 | 两种锁与旧资源处置不同，默认保留 |
| [display.mm](../../src/platform/macos/display.mm#L113) 与 [Metal](../../src/platform/macos/metal_downscaler.mm#L118) | 本地显示功能，`357744f` 新增下采样 | 先比较单位、坐标和缩放时机，不能证明语义相同就保留 |
| [PlayApp](../../src_assets/common/assets/web/play/PlayApp.vue#L832) 与组合式函数 | `f0b365b` 的接口拆分 | 减少重复传入传出，验证订阅释放和状态归属 |

## 测试、构建和文档

### 24　旧页面配置测试被跳过

**复现 · 阶段 2 · 中**　Sunshine [14fc19dd](https://github.com/SunshineStream/Sunshine/commit/14fc19ddbdc986da609f9fbd61270356cae7be2f) 引入配置一致性测试。Mizar 在 `4c51bb8` 后对不存在的页面跳过部分断言。现有 [测试](../../tests/integration/test_config_consistency.cpp#L527)还将 `video_pacing_threshold`、`web_files_allow_home` 视为内部选项，但 Schema 中已有这两项。

| 基线跳过项 | 替代验证 |
|---|---|
| ConfigTabsMatchDocumentationSections | Schema 分组与管理端实际呈现、当前说明一致 |
| ConfigOptionsInSameOrderWithinSections | 有顺序约定的字段按 Schema 展示，内部字段按明确规则排除 |
| TestFrameworkDetectsMissingOptions | 用临时缺字段、缺翻译和非法依赖样例证明检查确实失败 |

Sunshine [d23336dc](https://github.com/SunshineStream/Sunshine/commit/d23336dc4ddcae025252e550d59d0f50ad500b97) 和 Lumax [03af061b](https://github.com/saxlamen/Lumax/commit/03af061b2c786bd4a11a773ce4ea0df5ba9e52e0) 已改用新版 SPA 资源。本地直接验证 Schema 和消费者，无需再造旧网页或再维护一份字段清单。

### 25　Web 测试对源码写法敏感

**源码 · 阶段 2、5 · 中**　`6eccfc9`、`852cbbd` 以来的[运行时回归测试](../../tests/web/test_runtime_regressions.mjs#L862)包含对 Vue 函数调用写法的正则断言。许多现有测试已执行实际行为，不能一概删除。[桥接契约](../../tests/web/test_bridge_contract.mjs#L154)涉及 Swift 和注入脚本，存在合理的静态校验用途。

保留现有 node:test。先以粗指针 HUD 默认值、页面可见性、离开后的按键释放和重连取消为样例，验证改变量名后仍能通过、破坏行为后确实失败。参考上游 [7c8926d7](https://github.com/SunshineStream/Sunshine/commit/7c8926d7019d99881986fb53fb4bba7d98daa606) 与 [75d3897f](https://github.com/SunshineStream/Sunshine/commit/75d3897f)。仅在确有挂载测试缺口时评估新工具。

### 26　本地、CI 和发布覆盖不同

**源码 · 阶段 1、6 · 中**　`9b2107d`、`1ec8277` 分别建立流程，`99fd690` 收敛部分入口，`f91c95a` 增加本地打包检查。上游发布目标不同，无对应的一键移植。

| 基线检查 | [本地](../../scripts/check.sh) | [普通 CI](../../.github/workflows/ci.yml) | [Release](../../.github/workflows/release.yml) |
|---|---|---|---|
| 同步脚本单测 / Mac 锁 | 有（按第 01 项待移除） | 有（按第 01 项待移除） | 未见对应调用 |
| 打包门禁 Python 单测 | 有 | 未见对应调用 | 未见对应调用 |
| Web 类型与单测、Swift | 有 | 有 | 有 |
| C++ | 默认完整 | 排除指定鼠标和音频用例 | 同普通 CI |
| 应用打包 | check-all | 有 | 有，另有签名与分发步骤 |

复用公共校验入口，工作流保留环境准备、筛选和签名差异。用调用路径和测试结果确认覆盖，不运行真实发布。

### 27　构建入口和缓存规则分散

**源码 · 阶段 1、3、6 · 中**　[测试脚本](../../scripts/test.sh#L11)只检查二进制存在，`9bfd69f`、`99fd690` 后直接运行测试有旧产物风险。[构建脚本](../../scripts/build.sh#L56)与 [CMake web-ui](../../cmake/targets/common.cmake#L55)各自装依赖，CI 用 `npm ci`。Swift 测试在 Makefile 与 check 脚本中使用不同 scratch 路径。

先区分直接目标、默认目标以及打包复用，不假设每次构建都会重复执行。检验源码改动、仅锁文件改动、首次安装、缓存复用和指定构建目录。将无效平台选项移除，保留仍有脚本或外部消费者的宏和环境变量。

### 28　AV1 能力描述超出默认构建

**源码 · 阶段 2、4 · 低至中**　[原生编码器](../../src/platform/macos/vt_encoder.mm#L1783)仅处理 H.264 和 HEVC。`ba0c3f9` 引入本地原生实现。[软件路径](../../src/video.cpp#L734)受 `ENABLE_BROKEN_AV1_ENCODER` 条件限制，历史见 [4f748c53](https://github.com/SunshineStream/Sunshine/commit/4f748c5343512623602635a1088940fc56164388)。当前 [Sunshine](https://github.com/SunshineStream/Sunshine/blob/93cf1bca8637a174084aaa37c15d9f86b8722a66/src/platform/macos/vt_encoder.mm#L807) 和 [Lumax](https://github.com/saxlamen/Lumax/blob/75980fe0db31786a992cbfdca54d16547fdd9a95/src/platform/macos/vt_encoder.mm#L492) 的原生 VT 同样拒绝格式 2。

修正产品宣传和实际选项，保留共用协议及其他宿主可用的 AV1 表达。复核 `UnsupportedAv1ReturnsNullptr`、宿主探测、Offer 和 UI。不能为了匹配文档打开被禁用的软件路径。

### 29　说明与当前实现脱节

**源码 · 阶段 2–6 · 低**　当前产品文档由本仓库维护。文档随对应实现修正，旧版本记录原样保留。

| 目标 | 失效原因与复核证据 |
|---|---|
| [中文 README](../../README.zh-CN.md)、[英文 README](../../README.md)、[架构](../architecture.md) | `4e72c3b`、`8a1c9b5` 等描述 AV1；以第 28 项的编码探测为准 |
| 架构音频图和 microphone.mm 文件头 | `c701110` 等历史说明与 `de5a965` 后的实际回退不同；按第 12 项复核 |
| 架构 Web 技术栈 | `6b1a6ef` 合并入口未带来 Play 全量检查；以实际类型检查文件为准 |
| 双平台契约 `docs/dual-platform-sync.md`（已在 `fc6fbf7` 删除） | 按第 01 项决策随旧同步机制一并弃用；运行时能力契约见 [Web 模块设计](web-module.md) 与 [能力响应](../../src/confighttp.cpp#L1901) |
| [贡献指南](../../CONTRIBUTING.md) | `4e72c3b` 后各门禁变化；按第 26 项列明差异 |
| NOTICE 和配置测试注释 | 新管理端与 Schema 已替代部分消费者；按第 14、16、24 项核实清单 |

[回到主方案](../maintenance-plan.zh-CN.md) · [下一步核对上游与客户端](compatibility.md)
