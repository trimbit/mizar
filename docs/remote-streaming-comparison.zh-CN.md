# Mizar 远程串流对比研究

> [打开 HTML 横向对比报告](./remote-streaming-comparison.zh-CN.html)　下载后用浏览器打开，可按场景筛选并查看实现取舍。本文保留详细技术依据。

2026-12-18 · 以 Apple Silicon 主机、Moonlight 原生客户端和免安装浏览器为决策场景

**建议保留 Mizar 的两条媒体路径，先改 Web 端绝对指针的点击语义。** 本轮可以直接复现一个具体差异。当移动通道的待发数据达到 65,537 字节时，Mizar 仍发送按下和抬起，但本次点击的坐标没有发出。TailRemote 在同样的模拟条件下，两条按键消息都自带坐标和序号。这个差异比替换整套传输更值得先验证。

[结论与选型](#结论与选型) · [协议路径](#协议路径) · [弱网与恢复](#弱网与恢复) · [指针实验](#指针实验) · [功能与交互](#功能与交互) · [落地次序](#落地次序) · [证据与限制](#证据与限制)

## 结论与选型

“最简”按完成同一任务需要的协议、状态和部署组件判断。“最优”按场景要求与已核实的失效处理判断。没有同机同网的延迟、功耗、画质数据，本报告不排绝对性能名次。文中每个蓝色实现名可跳到固定提交的源码。

| 要解决的问题 | 实现最简 | 本场景优选及理由 |
|---|---|---|
| 现有 Moonlight 用户开串流 | Sunshine 的现成握手和媒体路径 | Mizar 继续兼容，复用现有配对、解码器和手柄生态 |
| 内网或已有隧道的浏览器接入 | TailRemote 的单次 offer 和空 ICE 服务器列表 | 网络已互通可选 TailRemote。需要覆盖受限网络时，优先 Mizar 的可配置中继 |
| 新写一对可控的原生端 | AirHand 用 QUIC 提供可靠流和数据报 | 借其媒体过期和在途预算。对现有网页换成该方案，还要承担浏览器接入和解码工作 |
| 视频丢包恢复 | 固定保护比例的前向纠错容易预测 | 原生弱网看 Osmium 的分层保护。浏览器优先 Mizar 已有的反馈、重传、限速和关键帧恢复 |
| 鼠标移到目标立即点击 | CrossDesk Web 的按键对象直接携带位置 | TailRemote 在按键中附落点，并拒绝迟到的旧移动。最适合 Mizar 处理跨通道乱序 |
| 调整浏览器播放缓冲 | CrossDesk Web 尝试固定 20 ms | Mizar 的均衡模式能分辨稳定高 RTT 和突发排队，值得保留并做实测 |
| 平板办公 | 复用 Mizar 的自定义按键 | 参考 Yosei Pad 的键盘和触控板组合、TailRemote 的逻辑尺寸和像素密度分离 |
| 边传文件边操作 | TailRemote 用独立 HTTP 上传请求 | Mizar [已有上传队列、取消与重试](https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src_assets/common/assets/web/play/FileTransferDrawer.vue#L725-L792)，优先验证按画面排队时长限制上传速度。纯点对点再考虑 CrossDesk 的数据通道方案 |

## 协议路径

### 从连接到第一帧

| 项目与核查端 | 发现、信令、鉴权 | 实际媒体及控制路径 |
|---|---|---|
| Sunshine 上游主机 | [配对、列表、启动和恢复][S1]，随后 [RTSP SETUP、ANNOUNCE、PLAY][S2]。ANNOUNCE 解析[分片尺寸和协商加密标志][S3] | [UDP 视频分片和 RTP 序号][S4]，附 GameStream 头与纠错数据。控制有 [ENet 可靠包][S5]。管理网页和串流客户端分工明确 |
| Mizar 原生 | 保留 [NVHTTP][L6] 与 [RTSP 路由][L7] | [ENet 控制][L8]、[视频 FEC][L9]、[音频纠错][L10]。这条路径可直接服务 Moonlight |
| Mizar Web | 浏览器发起 [音视频协商][L11]。主机 [offer 验证身份、同源和内容类型][L12]。浏览器可[强制 relay][L13] | 主机创建 [rtc::PeerConnection][L14]，按协商组装 [AV1、H.265、H.264 和可选 RTX][L15]，通过两条 DataChannel 发输入。编解码器可协商不代表每个浏览器都能硬解 |
| CrossDesk 桌面 | [桌面发送适配层][C16] 进入 MiniRTC。固定依赖中的[选择逻辑][M17]对 direct 或远端 ID 不含 web 的情况创建 MiniRtcConnection | [ICE 传输与 SRTP 保护][M18]，桌面[把 SRTP 配置交给底层][C19]。自有传输控制器负责反馈、调度和 FEC |
| CrossDesk Web | 另一分支为 DataChannelConnection。网页读取 [ICE 配置][X20]，接收[会话票据][X21]，由浏览器[生成 answer][X22] | 底层创建 [rtc::PeerConnection][M23]、[视频轨][M24]和[可配置可靠性的数据通道][M25]。网页按标签分派[文件、剪贴板、QoS 和移动][X26] |
| AirHand 桌面与 Web | Rust [quinn 单向流][A27]。已知身份、首次接触、配对分别定义 [Noise IK、XX、XXpsk3][A28]，另有 [SPAKE2 配对实现][A29] | [Control 和 Bulk 分流][A30]，视频逐帧开流，音频走数据报。浏览器的接入段是 [WebSocket][A31] 到 [Web 服务 /ws][A32]，再用 [WebCodecs][A33] 解码 |
| Osmium Windows 引擎 | [LAN 与 STUN][O34]、[打洞选端口][O35]、[分方向 AES-GCM 密钥][O36]，另有 [WebSocket 云中继][O37] | [SendEncrypted][O38] 仅在非中继且 KCP 已激活时按消息选择可靠通道。视频、普通移动和按键并非全塞入 KCP。直连失败后另有[恢复探测][O39] |
| Yosei Pad 兼容端 | [TCP Socket][Y40]、[Noise 发起端][Y41]和 [CPace 配对][Y42]，另起 [UDP Socket][Y43] | [TCP 能接收视频和音频][Y44]，另有 [UDP 重组后的交付路径][Y45]。输入的数据报失败可进入可靠路径。只能据此描述兼容端 |
| TailRemote macOS 与 Web | 浏览器 [iceServers 为空][T46]，向主机 [POST /api/offer][T47]，由 [Swift 路由][T48] 接收 | [Swift 调用 TailRTC][T49]，C 层[保护 RTCP][T50]、处理反馈，浏览器收 [MediaStreamTrack][T51]。空列表仍有 ICE 连通性检查，跨网需要可达路径 |

**最容易误判的三个细节**

1. Mizar 在[同一条视频发送循环][L52]取到编码结果。WebRTC 发送后立即 continue，后面的 GameStream 分片和纠错不会再执行。[音频也分支][L53]。因此调整原生 FEC 不能直接解决浏览器花屏。
2. CrossDesk 的 MiniRTC 对桌面和网页走不同实现。不能把桌面路径的自适应 FEC 直接算进网页能力。它用 ID 字符串参与分支，Mizar 若要协商新能力，建议显式版本与能力位。
3. AirHand 原生传输和浏览器入口之间还有一段 WebSocket。即使 QUIC 各帧分流，网页这段有序字节流仍可能让后面的帧等待前面的字节。只比较 UDP 与 QUIC 会漏掉这段代价。


## 弱网与恢复

### 同样丢一个视频包，各家怎么处理

前向纠错（FEC）预先发送冗余，能在冗余足够时免去一次往返。接收端请求补包（NACK）按需消耗带宽，却可能错过播放时限。两者都要处理同一个问题——参考帧已经丢失时，后面的依赖帧还能否解码。

| 路径 | 代码中的恢复动作 | 取舍与可借鉴点 |
|---|---|---|
| Sunshine | [Reed–Solomon 编码][S54]使用[会话比例和最少校验片][S55]，另接收[请求 IDR 与参考帧失效通知][S56] | 容易算冗余成本。请求刷新与局部参考帧修复分开，实际能否局部修复还看编码后端 |
| Mizar 原生 | [Reed–Solomon 编码][L57]，与上游类似。另有[客户端 ABR 状态和主机回退分支][L58] | 先排查是编码、发包突发还是链路丢包，再调保护比例。避免主机与客户端同时争调码率 |
| Mizar Web | [缓存首个可用 IDR][L59]，按[队首年龄、积压和超大帧][L60]决定是否清队列，清队列时同时废弃旧重传状态。另有 [NACK 入队][L61]、[限制请求关键帧频率][L62]和[超大 IDR 降码率再恢复][L63] | 已有参考链保护。优先补充各原因的计数和恢复耗时，避免再叠一个控制器 |
| CrossDesk 原生 | [发送节奏][M64]、[包级到达反馈与按 SSRC 分发 NACK][M65]、[活跃流更新 FEC 并分配预算][M66] | 多屏共享带宽时，冗余也要计入预算。实现较复杂，单路局域网不必完整照搬 |
| AirHand | [逐帧开 QUIC 单向流，直连写失败转中继][A67]。有[写入限时和 reset][A68]，也能[按解码进度放弃后续未完成流][A69]。前端解码队列超过 8 时[重置并请求关键帧][A70] | 各帧不必在同一可靠流上依序交付，仍共享拥塞预算和视频参考链。[直连写限时为 1 秒][A71]，不能当成一帧的播放时限 |
| Osmium Windows | [FEC 策略][O72]区分 LAN、关键帧、拥塞和千分比丢包。引擎[调用策略][O73]，可[请求关键帧缺片][O74]并[处理请求][O75]。接收侧还有[解码队列选择][O76] | 原生端最值得拆解的组合。保护重要帧、修少量缺片、失去参考链后再等关键帧。实现代价是双端都维护分片和依赖状态 |
| Yosei Pad | [UDP 定时轮询与缺片请求][Y77]，普通帧和关键帧的[请求上限分别为 3、6][Y78]。切换 TCP 与 UDP 时[拒收新路径的非关键帧][Y79] | 切换条件简单且明确。适用于编码器重建或来源改变。仅 ICE 地址改变且参考链连续时，强制 IDR 会增加突发 |
| TailRemote | C 端[处理 NACK 和 TWCC 到达反馈][T80]，带宽估计器[合并时延与丢包目标][T81]，必要时[请求关键帧][T82] | 浏览器使用标准收流接口，原生端掌握发包细节。代价是长期维护自有 RTC 栈 |

**一个可以手算的策略差异。** 把 Osmium 的保护函数代入非 LAN、丢包参数 20（2%），关键帧分支得到 25% 和至少 2 片，普通帧在拥塞等级 ≥ 2 时得到 13% 和至少 1 片。两个返回字段为[百分比和最少片数][O83]。关键帧分支保护恢复点，普通帧分支控制附加流量。这是[分支公式][O84]的结果，实际发送字节还受片数取整和包头影响。Mizar 原生端可先离线回放轨迹，检查不改变 Moonlight 包格式时的收益。

### 谁测到了什么

| 对象 | 采样与动作 | 容易误读的地方 |
|---|---|---|
| AirHand | [Worker 收到即确认][A85]，即使旧窗口帧随后被丢弃也会确认。[合并确认间隔 8 ms][A86]。[队列估计扣掉最小单向样本][A87]，再用[持续排队阈值][A88]控制速率。桌面端[等待窗口][A89]并[改编码器码率][A90] | ACK 表示抵达，不能代表已经显示。常量有[32 帧、4 MiB、10 秒基线、30/10 ms 阈值][A91]，字节窗口还按[速率和时延收紧][A92] |
| Mizar Web | [浏览器回报丢包][L93]、[NACK][L94]和[RTCP RR][L95]影响发送状态。快速 ABR 路径要求[样本就绪、有效丢包超过 2%、ABR 活跃][L96] | 通过这三个条件才会继续评估，不能解读为一超过 2% 就必降码率。发送排队与接收缓冲要分别观测 |
| CrossDesk Web | [尝试把视频 jitterBufferTarget 设为 20 ms][X97] | 固定目标最简，浏览器是否支持及实际缓冲另测 |
| TailRemote Web | [读取候选对 RTT][T98]，≥80 ms 设 50 ms，20 至不足 80 设 30 ms，<3 设 0，3 至不足 15 恢复默认，15 至不足 20 没有新赋值 | 阶梯容易解释。RTT 高不一定抖动大，阈值间空档也要测试 |
| Mizar Web 均衡模式 | [跟踪 RTT 基线][L99]。有丢包时目标为 1.5×RTT+15 ms，限制在 25–60 ms。无丢包时也看 RTT 突升与抖动，[稳定一段时间回到 20 ms][L100]，[保持期 3 秒][L101] | 在本组浏览器方案里，判据最贴近“稳定远程”和“突然拥堵”的区别。结论仅限此模式 |

以 RTT 40 ms 为例，代入这些分支，CrossDesk 目标 20 ms，TailRemote 目标 30 ms，Mizar 均衡模式在干净稳定后为 20 ms，有丢包时为 60 ms。这里比较的是设置值，不能把差值直接当成操作延迟。

## 指针实验

### 从移动到点击

| 实现 | 普通移动 | 按下、抬起、触控边界 |
|---|---|---|
| Sunshine 与 Mizar 原生 | 主机面对 Moonlight 协议，实际发包策略由客户端决定 | [上游控制路径][S102]能证明主机侧存在可靠发送。未审计具体 Moonlight 客户端，不把主机发送标志套到所有输入上 |
| Mizar Web | [motion 无序且零重传][L103]。超过[64 KiB 水位][L104]便[返回 false][L105] | 非指针锁定模式[先报绝对位置，再走 control 按下][L106]。[坐标函数][L107]没有处理失败返回值。[按钮包仅 9 字节][L108]，不带坐标。笔的[移动与落笔也分流][L109]，但笔事件本身含坐标 |
| CrossDesk Web | 移动优先走 motion，缺少独立通道时检查普通通道积压 | [动作展开 normalizedPos 后再分流][X110]，按键动作也带位置。表达最直接，接收端是否拒绝旧移动需另核 |
| AirHand | [普通输入合并间隔为 8 ms][A111]，[紧急事件不等待][A112] | [绝对位置和按键变化放到同一批事件][A113]，体现“点击发生在哪里”应一起表达 |
| Osmium | 普通移动可绕开 KCP，鼠标模式切换例外 | [键、按钮、滚轮、Unicode 文本走控制流][O114]。[触摸只要含非 Move 或清空触点就可靠发][O115]。适合避免手指抬起消息丢失 |
| Yosei Pad | [UDP 输入附 q 和 r][Y116]，记录本次序号和最近可靠序号 | 数据报发送失败继续执行可靠发送逻辑。可借鉴可靠事件与快速事件之间的顺序关系，未验证官方主机处理方式 |
| TailRemote | [input 和 mouse 双通道][T117]，另有[停止移动后的补发计划][T118]、[滚轮前同步位置][T119] | [按钮包含位置和序号][T120]。macOS [按 11 字节解析][T121]、[拒绝迟到的旧移动][T122]、[用按键自带位置构造事件][T123] |

### 实验记录

使用 Node.js 26.8.1 调用两个项目的真实 JS 发送函数。只替代 DOM 几何和 DataChannel，可靠通道始终开放且无积压。Mizar 模拟未锁定的 1920×1080 视频，在 (960, 540) 左键按下再抬起。TailRemote 对应归一化坐标 (0.5, 0.5)。记录 send 调用时立即复制的字节，避免发送缓冲复用污染结果。

| 发送端 | 移动通道 bufferedAmount | 观察到的发送顺序 | 接收方能否从按钮本身取得落点 |
|---|---:|---|---|
| Mizar | 0 | 18 字节移动 → 9 字节按下 → 9 字节抬起 | 不能 |
| Mizar | 65,536 | 同上 | 不能 |
| Mizar | 65,537 | 9 字节按下 → 9 字节抬起 | 不能，且没有本次位置包 |
| TailRemote | 0 和 65,537 分别运行 | 11 字节按下 → 11 字节抬起 | 都能，x、y 为 32768，序号分别为 1、2 |

可复核样本为 Mizar 的按下包 `000000050800000001`，TailRemote 的按下包 `0200000080008001000000`。后者坐标为小端序。调用入口分别是 [StreamInputHandler 的鼠标处理][L124]及 [inputSender 的按键分支][T125]。

**主机源码补充。** Mizar 从按钮包[读取按键编号与按下或释放状态][L126]，经[平台调用][L127]进入 macOS。这里[读取当前鼠标位置并投递点击][L128]。主机没有从这条按钮消息恢复本次网页坐标的依据。

**实测只证明发送差异。** 如果远端光标仍在旧位置，存在点错目标的风险。这里未通过真实 SCTP、主机输入注入和显示器复现误点，也没测发生频率。即使积压为零，两条通道也不能靠 JS 调用顺序保证跨通道抵达顺序。

**最小改法**是在非锁定模式的点击前，用有序 control 发送同一落点的现有绝对移动包，再发按钮。主机端[两条通道都进入 handle_binary_input][L129]，因此可以先在现有格式上验证。它能覆盖本次坐标被水位丢掉的情况，仍挡不住迟到的旧 motion。**完整改法**是仅在 WebRTC 两端协商支持时让按钮携带落点与序号，让旧移动失效。保留原生 Moonlight 格式。相对鼠标、锁定指针和游戏视角单独测试，不能把相对增量强行换成绝对定位。


## 功能与交互

### 采集、编解码与设备形态

| 项目 | 已核实的实现 | 对 Mizar 的意义 |
|---|---|---|
| Sunshine | macOS [ScreenCaptureKit 启动失败有 AVFoundation 分支][S130]，视频有 [VideoToolbox 设备入口][S131]，音频 [Opus 多流编码][S132] | 当前上游也有 SCK。用“上游仅支持旧采集”评估 Mizar 会高估差异 |
| Mizar | [虚拟屏辅助进程][L133]、[按目标尺寸配置 SCK][L134]、[VideoToolbox 实时参数与关闭帧重排][L135]、[Opus 多流配置][L136] | 优势在虚拟显示、编码、Web 控制的组合。统计时把采集尺寸、编码尺寸、逻辑桌面尺寸各自列出 |
| CrossDesk | 桌面 macOS [SCK 帧间隔跟随 fps][C137]。网页分支使用 [Opus RTP 打包及 RTCP Sender Report][M138] | 不同客户端各自协商媒体能力，底层可以共享采集策略 |
| AirHand | [SCK 选择双平面像素格式、队列和最小帧间隔][A139]，[VT 实时属性][A140]、[立体声 Opus][A141]。音频[优先直连，用数据报发送][A142] | 视频要保参考链，音频以时效为先。其前端可自行管理解码队列，但需维护渲染和音画同步 |
| Osmium | Windows [DXGI DuplicateOutput1 及回退][O143]，[AV1 后端候选含 NVENC、AMF、QSV][O144]，[48 kHz 双声道 Opus][O145] | 借鉴后端能力探测和失败提示。候选表不能证明设备实际启用了硬编 |
| Yosei Pad | [HEVC MediaCodec 与低延迟请求][Y146]，[关键帧入队后才结束等待][Y147]，有[麦克风发送][Y148] | 该证据只涵盖 Android 接收与回传，无法据此认定官方 Mac 具体采集格式或编码参数 |
| TailRemote | macOS [SCStream 队列配置][T149]、[VTCompressionSession][T150]、[AudioToolbox Opus][T151] | 与 Mizar 同平台，适合对照采集至编码时间。队列容量无法直接换算成排队时延 |

### 显示、触控、键鼠和重连

**显示尺寸优先借鉴 CrossDesk 的记忆范围和 Yosei Pad 的单位划分。**

- CrossDesk Web 用[服务 origin、路径和远端 ID][X152]组成偏好键，连接时[先通告已存分辨率][X153]。适合一台平板切换多台主机。
- TailRemote 的 [viewerMatchTarget][T154] 对 Windows 把尺寸乘 DPR，其他平台另传 HiDPI 意图。Yosei Pad [先将窗口像素换算成逻辑点，再传 scale=2 和刷新率][Y155]。这样可单独表达“字多大”和“边缘多清楚”。
- Mizar [按窗口请求调整尺寸][L156]，软键盘弹出和多会话锁定时主动跳过。应保留这两个保护条件。优先把“保持主机布局、适应当前窗口、指定逻辑大小”做成可记忆的偏好，切屏后显示实际生效尺寸。

**触控优先借鉴 Yosei Pad 的任务切换，精确操作优先 TailRemote。**

- [Yosei 官网](https://yosei.app/)展示适配设备形态的桌面和触控体验。兼容端有独立证据链。[MainActivity][Y157] 打开 [KeysOnlyScreen][Y158]，里面挂载 [LaptopSplitDeck 键盘行][Y159]，传入粘滞修饰键、文本和触控控制器。还有[双指操作判定][Y160]和[屏幕手柄][Y161]。
- Mizar 已有[三种触摸模式选项][L162]、[笔与悬停事件][L163]、[失焦释放输入][L164]和[可中断宏序列][L165]。适合先增加“办公键盘＋触控板”布局预设，复用现有控制器。独立无视频键盘模式还涉及主机权限和会话资源，需要单独评估。
- TailRemote 在[手势结束时补抬起][T166]。CrossDesk 的[相对控制会请求指针锁定][X167]。AirHand 还有[摄像头采集入口][A168]和[麦克风入口][A169]。Osmium 在 Windows 通过 [UI Automation 读取焦点][O170]并查询[文本插入点][O171]。Mizar 可先做用户主动唤起的文本输入栏，避免仅凭焦点变化频繁弹键盘。

**恢复要区分页面重连、路径切换和视频可解码三个阶段。**

Mizar 已有[退避序列][L172]及[丢失连接的触发点][L173]，TailRemote 有[自动重连调度][T174]，Osmium 有[中继恢复期间的直连判断][O175]。AirHand 在换目标窗口时[确认旧帧但不送给新解码器][A176]。最值得移植的是最后一项的边界语义。给每次重建分配会话代号，丢弃旧回调，并把“网络已通”“等待可解码首帧”“可以操作”分开显示。仅在目标或编码上下文确实变化时重新建立参考链。

### 文件与剪贴板

| 对象 | 实现细节 | 同时操作桌面时的取舍 |
|---|---|---|
| Mizar | [HTTPS 默认 4 MiB 分块][L177]，有[失败重试][L178]和[结束、取消接口][L179]。浏览器可[写 PNG 与文本][L180] | 文件不进入输入 DataChannel，但仍与视频争用同一物理链路。优先对持续上传限速 |
| TailRemote | [XHR 上传与进度][T181]、[取消作业][T182]，剪贴板[通过 API 提交][T183] | 单次上传交互最简。取消和失败应以单个任务为单位，避免打断串流 |
| CrossDesk Web | [16 KiB 块、256 KiB 缓冲限制、1 MiB 窗口][X184]，发送还看 [SCTP 最大消息和未确认数据量][X185]，另有[剪贴板读写][X186] | 适合必须走 RTC 的文件传输。通道分开仍共享关联资源，要同时限制本地缓冲和远端未确认数据 |
| AirHand | QUIC 分 Bulk 流，前端支持[目录枚举和按偏移切片读取][A187] | 大文件可按需读取。能按偏移读取并不能证明断线后自动续传 |
| Osmium | [AuxData 独立 KCP 通道][O188]，应用层另有[选择确认范围 64][O189]和[重传窗口计算][O190] | 能表达接收缺口，协议状态多。Mizar 目前的 HTTPS 传输无需再叠同类可靠层 |
| Yosei Pad | 剪贴板分片有[入站处理][Y191]、[确认][Y192]和[发送下一片][Y193] | 可以让大对象单独显示进度和取消。该证据不等于通用远程文件管理器 |
| Sunshine | 此次上游核验覆盖配对、应用启动、控制与流媒体，未确认与 Mizar 同等的浏览器文件面板 | 不把第三方 Moonlight 客户端的文件或剪贴板功能记入上游主机 |

## 落地次序

| 顺序 | 最小范围 | 如何验收 |
|---|---|---|
| 1 · 绝对指针 | 在 Web 端复现高水位，先验证按下和抬起是否能可靠携带最终落点。需要防旧包时再协商序号 | 模拟 65,536 与 65,537 字节、通道未开、旧移动晚到、快速双击和拖放。记录远端实际坐标与最终按钮状态。锁定鼠标和原生 Moonlight 保持原语义 |
| 2 · 恢复诊断 | 复用 Mizar [现有解码丢帧、冻结和抖动缓冲采样][L194]。增加发送端清队列原因、关键帧请求到首个可显示帧的耗时 | 对照稳定高 RTT、突发排队、连续丢包、切屏、重连五类轨迹。分别统计重传成功、等关键帧时间、画面冻结，避免把网络恢复当作画面恢复 |
| 3 · 平板办公 | 增加按主机记忆的尺寸策略和键盘触控板预设，沿用自定义按键、失焦释放和软键盘保护 | 横竖屏切换、输入法弹出、切后台、换显示器、多会话并行。检查是否多次改分辨率、坐标错位或修饰键残留 |
| 4 · 上传时的响应 | 在现有上传队列中按画面排队时长节流，暂停时不启动下一块 | 固定带宽下对照无上传、满速上传、节流上传。比较输入到显示的 P95、冻结总时长、文件吞吐和取消后清理 |
| 5 · 原生弱网实验 | 先在离线轨迹里模拟按关键帧和拥塞状态调整 FEC 比例 | 固定总线上码率、GOP、编码器和场景，比较可恢复帧数、额外字节、IDR 次数。确定客户端兼容后再考虑进入实际发送循环 |

### 建议的公平测试条件

同一台 Mac 上分别测原生和浏览器，Windows 专用引擎单列。选择共同支持的编码器、分辨率、帧率和码率，记录硬件与软件解码、色深、显示刷新率和实际路径。网络分别设置稳定局域网、稳定长 RTT、突发丢包、上行拥塞和中继。每组重复运行，报告中位数、P95、P99 和样本数。

端到端延迟用高速摄影同时记录输入指示与显示变化，或使用经过时钟校准的帧标识。单独保留采集、编码、排队、到达、解码和呈现时间。浏览器缓冲目标、网络 RTT、收到 ACK 的时刻都不能替代这个结果。

## 证据与限制

以下为本次读取的源码快照。CrossDesk 的 MiniRTC 按父仓库记录的依赖提交锁定，独立 Web 客户端按自身快照阅读，未验证两者部署版本是否一致。Mizar 以研究开始时的 HEAD 为基准，已有的前端未提交改动不计入对比。指针实验使用的三个 Mizar 模块在当时均无本地改动。

| 范围 | 固定版本 |
|---|---|
| Mizar | [trimbit/mizar · 027ab2ce55](https://github.com/trimbit/mizar/commit/027ab2ce552cec47e72ecb963a20b1395421862d) |
| Sunshine | [SunshineStream/Sunshine · 30662b32a0](https://github.com/SunshineStream/Sunshine/commit/30662b32a06664afcef4a06b81cb0cbc7593e9d7) |
| CrossDesk 桌面、依赖、独立网页 | [kunkundi/crossdesk · e10806879d](https://github.com/kunkundi/crossdesk/commit/e10806879d98e4dab6cf82ce910d45b57b2c1ab5) · [kunkundi/minirtc · ba4208abda](https://github.com/kunkundi/minirtc/commit/ba4208abda6dd286676116e4a03407be6508195f) · [kunkundi/crossdesk-web-client · 8774458302](https://github.com/kunkundi/crossdesk-web-client/commit/87744583027a7aa66fddfc2fea1b92b5146e1234) |
| AirHand | [sqlpxc/airhand · 347ec1962e](https://github.com/sqlpxc/airhand/commit/347ec1962e9d19360df865c53f87667a11c2f777) |
| Osmium | [OsmiumRemote/Osmium · 6cd34d744c](https://github.com/OsmiumRemote/Osmium/commit/6cd34d744c05435e2ed60b970f17aa695dfa4513) |
| TailRemote | [LewisOrton/tailremote · 0730c67e1c](https://github.com/LewisOrton/tailremote/commit/0730c67e1c070347822645238023c16e8d906a29) |
| Yosei 对照 | [官方产品页](https://yosei.app/) · 第三方兼容端 [GuangYiDing/yosei-pad · dbafd9d640](https://github.com/GuangYiDing/yosei-pad/commit/dbafd9d6409bcd60b9c49111e01dcdf235235633) |

- **Yosei 的证据边界最窄。** 本次未取得官方 macOS、iOS 客户端完整源码。Android 兼容客户端的策略、阈值和界面不能直接归给官方产品。未验证其与当前官方版本的互通性。
- 除指针发送实验和明确标注的公式代入，其余为源码审阅。没有编译运行所有项目、抓取真实网络流量或实施横向性能测试。平台特有细节只对标注的端成立。未核实的能力不按缺失计分。
- 这份研究仅提出设计建议。Mizar 的 GPL-3.0-only 项目规范明确排除 AGPL 依赖。鉴于 [TailRemote 的 AGPL 许可](https://github.com/LewisOrton/tailremote/blob/0730c67e1c070347822645238023c16e8d906a29/LICENSE)，建议仅借鉴交互语义和测试条件，独立实现，不引入对方代码或依赖。

[S1]: https://github.com/SunshineStream/Sunshine/blob/30662b32a06664afcef4a06b81cb0cbc7593e9d7/src/nvhttp.cpp#L1769-L1779
[S2]: https://github.com/SunshineStream/Sunshine/blob/30662b32a06664afcef4a06b81cb0cbc7593e9d7/src/rtsp.cpp#L1328-L1331
[S3]: https://github.com/SunshineStream/Sunshine/blob/30662b32a06664afcef4a06b81cb0cbc7593e9d7/src/rtsp.cpp#L1100-L1131
[S4]: https://github.com/SunshineStream/Sunshine/blob/30662b32a06664afcef4a06b81cb0cbc7593e9d7/src/stream.cpp#L1854-L1896
[S5]: https://github.com/SunshineStream/Sunshine/blob/30662b32a06664afcef4a06b81cb0cbc7593e9d7/src/stream.cpp#L456-L462
[L6]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src/nvhttp.cpp#L1811-L1821
[L7]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src/rtsp.cpp#L1439-L1442
[L8]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src/stream.cpp#L341-L352
[L9]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src/stream.cpp#L3179
[L10]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src/stream.cpp#L3439
[L11]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src_assets/common/assets/web/play/webrtc_session.js#L1025-L1070
[L12]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src/confighttp.cpp#L1391-L1400
[L13]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src_assets/common/assets/web/play/webrtc_session.js#L947
[L14]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src/webrtc_transport.cpp#L3117
[L15]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src/webrtc_transport.cpp#L2487-L2512
[C16]: https://github.com/kunkundi/crossdesk/blob/e10806879d98e4dab6cf82ce910d45b57b2c1ab5/apps/desktop/src/gui/runtime/peer_transport.cpp#L79-L95
[M17]: https://github.com/kunkundi/minirtc/blob/ba4208abda6dd286676116e4a03407be6508195f/src/pc/peer_connection.cpp#L500-L507
[M18]: https://github.com/kunkundi/minirtc/blob/ba4208abda6dd286676116e4a03407be6508195f/src/transport/ice_transport_controller.cpp#L335-L345
[C19]: https://github.com/kunkundi/crossdesk/blob/e10806879d98e4dab6cf82ce910d45b57b2c1ab5/apps/desktop/src/gui/runtime/gui_runtime.cpp#L602
[X20]: https://github.com/kunkundi/crossdesk-web-client/blob/87744583027a7aa66fddfc2fea1b92b5146e1234/web_client.js#L826-L830
[X21]: https://github.com/kunkundi/crossdesk-web-client/blob/87744583027a7aa66fddfc2fea1b92b5146e1234/web_client.js#L1134-L1142
[X22]: https://github.com/kunkundi/crossdesk-web-client/blob/87744583027a7aa66fddfc2fea1b92b5146e1234/web_client.js#L1592
[M23]: https://github.com/kunkundi/minirtc/blob/ba4208abda6dd286676116e4a03407be6508195f/src/pc/datachannel_connection.cpp#L419
[M24]: https://github.com/kunkundi/minirtc/blob/ba4208abda6dd286676116e4a03407be6508195f/src/pc/datachannel_connection.cpp#L677-L692
[M25]: https://github.com/kunkundi/minirtc/blob/ba4208abda6dd286676116e4a03407be6508195f/src/pc/datachannel_connection.cpp#L619-L627
[X26]: https://github.com/kunkundi/crossdesk-web-client/blob/87744583027a7aa66fddfc2fea1b92b5146e1234/web_client.js#L1490-L1508
[A27]: https://github.com/sqlpxc/airhand/blob/347ec1962e9d19360df865c53f87667a11c2f777/crates/airhand-link/src/lanes.rs#L18-L42
[A28]: https://github.com/sqlpxc/airhand/blob/347ec1962e9d19360df865c53f87667a11c2f777/crates/airhand-proto/src/handshake.rs#L118-L120
[A29]: https://github.com/sqlpxc/airhand/blob/347ec1962e9d19360df865c53f87667a11c2f777/crates/airhand-link/src/secure.rs#L577
[A30]: https://github.com/sqlpxc/airhand/blob/347ec1962e9d19360df865c53f87667a11c2f777/crates/airhand-link/src/controller/link.rs#L55-L78
[A31]: https://github.com/sqlpxc/airhand/blob/347ec1962e9d19360df865c53f87667a11c2f777/client/src/lib/console-worker.ts#L236-L237
[A32]: https://github.com/sqlpxc/airhand/blob/347ec1962e9d19360df865c53f87667a11c2f777/web/src/http.rs#L57
[A33]: https://github.com/sqlpxc/airhand/blob/347ec1962e9d19360df865c53f87667a11c2f777/client/src/lib/video.ts#L205-L226
[O34]: https://github.com/OsmiumRemote/Osmium/blob/6cd34d744c05435e2ed60b970f17aa695dfa4513/native/osmium-engine/src/OsmiumTransport.cpp#L525-L579
[O35]: https://github.com/OsmiumRemote/Osmium/blob/6cd34d744c05435e2ed60b970f17aa695dfa4513/native/osmium-engine/src/OsmiumTransport.cpp#L1831
[O36]: https://github.com/OsmiumRemote/Osmium/blob/6cd34d744c05435e2ed60b970f17aa695dfa4513/native/osmium-engine/src/OsmiumTransport.cpp#L2648-L2662
[O37]: https://github.com/OsmiumRemote/Osmium/blob/6cd34d744c05435e2ed60b970f17aa695dfa4513/src/Osmium.Core/Network/CloudRelayTransport.cs#L112-L115
[O38]: https://github.com/OsmiumRemote/Osmium/blob/6cd34d744c05435e2ed60b970f17aa695dfa4513/native/osmium-engine/src/OsmiumTransport.cpp#L3512-L3565
[O39]: https://github.com/OsmiumRemote/Osmium/blob/6cd34d744c05435e2ed60b970f17aa695dfa4513/src/Osmium.Core/Network/DirectRelayRecovery.cs#L40-L61
[Y40]: https://github.com/GuangYiDing/yosei-pad/blob/dbafd9d6409bcd60b9c49111e01dcdf235235633/app/src/main/java/app/yosei/pad/protocol/YoseiSession.kt#L1774-L1784
[Y41]: https://github.com/GuangYiDing/yosei-pad/blob/dbafd9d6409bcd60b9c49111e01dcdf235235633/app/src/main/java/app/yosei/pad/protocol/YoseiSession.kt#L410
[Y42]: https://github.com/GuangYiDing/yosei-pad/blob/dbafd9d6409bcd60b9c49111e01dcdf235235633/app/src/main/java/app/yosei/pad/protocol/YoseiSession.kt#L549-L555
[Y43]: https://github.com/GuangYiDing/yosei-pad/blob/dbafd9d6409bcd60b9c49111e01dcdf235235633/app/src/main/java/app/yosei/pad/protocol/YoseiUdpTransport.kt#L108-L115
[Y44]: https://github.com/GuangYiDing/yosei-pad/blob/dbafd9d6409bcd60b9c49111e01dcdf235235633/app/src/main/java/app/yosei/pad/protocol/YoseiSession.kt#L976-L988
[Y45]: https://github.com/GuangYiDing/yosei-pad/blob/dbafd9d6409bcd60b9c49111e01dcdf235235633/app/src/main/java/app/yosei/pad/protocol/YoseiSession.kt#L268-L275
[T46]: https://github.com/LewisOrton/tailremote/blob/0730c67e1c070347822645238023c16e8d906a29/web/session.js#L366-L369
[T47]: https://github.com/LewisOrton/tailremote/blob/0730c67e1c070347822645238023c16e8d906a29/web/session.js#L653-L674
[T48]: https://github.com/LewisOrton/tailremote/blob/0730c67e1c070347822645238023c16e8d906a29/macos/Sources/TailRemote/HostController.swift#L607-L608
[T49]: https://github.com/LewisOrton/tailremote/blob/0730c67e1c070347822645238023c16e8d906a29/macos/Sources/TailRemote/Media/TailRTCBackend.swift#L230
[T50]: https://github.com/LewisOrton/tailremote/blob/0730c67e1c070347822645238023c16e8d906a29/tailrtc/src/tailrtc_media.c#L23-L38
[T51]: https://github.com/LewisOrton/tailremote/blob/0730c67e1c070347822645238023c16e8d906a29/web/session.js#L580
[L52]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src/stream.cpp#L2986-L3005
[L53]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src/stream.cpp#L3386-L3398
[S54]: https://github.com/SunshineStream/Sunshine/blob/30662b32a06664afcef4a06b81cb0cbc7593e9d7/src/stream.cpp#L952-L954
[S55]: https://github.com/SunshineStream/Sunshine/blob/30662b32a06664afcef4a06b81cb0cbc7593e9d7/src/stream.cpp#L1854
[S56]: https://github.com/SunshineStream/Sunshine/blob/30662b32a06664afcef4a06b81cb0cbc7593e9d7/src/stream.cpp#L1240-L1255
[L57]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src/stream.cpp#L1293
[L58]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src/stream.cpp#L673-L690
[L59]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src/webrtc_transport.cpp#L243-L255
[L60]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src/webrtc_transport.cpp#L491-L521
[L61]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src/webrtc_transport.cpp#L1576-L1603
[L62]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src/webrtc_transport.cpp#L1021-L1035
[L63]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src/webrtc_transport.cpp#L536-L570
[M64]: https://github.com/kunkundi/minirtc/blob/ba4208abda6dd286676116e4a03407be6508195f/src/transport/ice_transport_controller.cpp#L224
[M65]: https://github.com/kunkundi/minirtc/blob/ba4208abda6dd286676116e4a03407be6508195f/src/transport/ice_transport_controller.cpp#L4173-L4193
[M66]: https://github.com/kunkundi/minirtc/blob/ba4208abda6dd286676116e4a03407be6508195f/src/transport/ice_transport_controller.cpp#L4855-L4863
[A67]: https://github.com/sqlpxc/airhand/blob/347ec1962e9d19360df865c53f87667a11c2f777/crates/airhand-link/src/host/write.rs#L151-L185
[A68]: https://github.com/sqlpxc/airhand/blob/347ec1962e9d19360df865c53f87667a11c2f777/crates/airhand-link/src/host/write.rs#L193-L201
[A69]: https://github.com/sqlpxc/airhand/blob/347ec1962e9d19360df865c53f87667a11c2f777/crates/airhand-link/src/host/write.rs#L113-L121
[A70]: https://github.com/sqlpxc/airhand/blob/347ec1962e9d19360df865c53f87667a11c2f777/client/src/lib/video.ts#L205
[A71]: https://github.com/sqlpxc/airhand/blob/347ec1962e9d19360df865c53f87667a11c2f777/crates/airhand-link/src/host/write.rs#L73
[O72]: https://github.com/OsmiumRemote/Osmium/blob/6cd34d744c05435e2ed60b970f17aa695dfa4513/native/osmium-engine/include/VideoFecPolicy.h#L51-L65
[O73]: https://github.com/OsmiumRemote/Osmium/blob/6cd34d744c05435e2ed60b970f17aa695dfa4513/native/osmium-engine/src/OsmiumEngine.cpp#L2156-L2163
[O74]: https://github.com/OsmiumRemote/Osmium/blob/6cd34d744c05435e2ed60b970f17aa695dfa4513/native/osmium-engine/src/OsmiumEngine.cpp#L5817-L5826
[O75]: https://github.com/OsmiumRemote/Osmium/blob/6cd34d744c05435e2ed60b970f17aa695dfa4513/native/osmium-engine/src/OsmiumEngine.cpp#L4532-L4556
[O76]: https://github.com/OsmiumRemote/Osmium/blob/6cd34d744c05435e2ed60b970f17aa695dfa4513/native/osmium-engine/include/VideoDecodeGate.h#L149-L194
[Y77]: https://github.com/GuangYiDing/yosei-pad/blob/dbafd9d6409bcd60b9c49111e01dcdf235235633/app/src/main/java/app/yosei/pad/protocol/YoseiUdpTransport.kt#L486-L523
[Y78]: https://github.com/GuangYiDing/yosei-pad/blob/dbafd9d6409bcd60b9c49111e01dcdf235235633/app/src/main/java/app/yosei/pad/protocol/YoseiUdpTransport.kt#L1408-L1409
[Y79]: https://github.com/GuangYiDing/yosei-pad/blob/dbafd9d6409bcd60b9c49111e01dcdf235235633/app/src/main/java/app/yosei/pad/protocol/YoseiSession.kt#L1925-L1944
[T80]: https://github.com/LewisOrton/tailremote/blob/0730c67e1c070347822645238023c16e8d906a29/tailrtc/src/tailrtc_media.c#L357-L367
[T81]: https://github.com/LewisOrton/tailremote/blob/0730c67e1c070347822645238023c16e8d906a29/tailrtc/src/bwe.c#L59-L64
[T82]: https://github.com/LewisOrton/tailremote/blob/0730c67e1c070347822645238023c16e8d906a29/tailrtc/src/tailrtc_media.c#L386
[O83]: https://github.com/OsmiumRemote/Osmium/blob/6cd34d744c05435e2ed60b970f17aa695dfa4513/native/osmium-engine/include/VideoFecPolicy.h#L14-L17
[O84]: https://github.com/OsmiumRemote/Osmium/blob/6cd34d744c05435e2ed60b970f17aa695dfa4513/native/osmium-engine/include/VideoFecPolicy.h#L54-L64
[A85]: https://github.com/sqlpxc/airhand/blob/347ec1962e9d19360df865c53f87667a11c2f777/client/src/lib/console-worker.ts#L267-L279
[A86]: https://github.com/sqlpxc/airhand/blob/347ec1962e9d19360df865c53f87667a11c2f777/client/src/lib/ack.ts#L9
[A87]: https://github.com/sqlpxc/airhand/blob/347ec1962e9d19360df865c53f87667a11c2f777/crates/airhand-link/src/flow.rs#L274
[A88]: https://github.com/sqlpxc/airhand/blob/347ec1962e9d19360df865c53f87667a11c2f777/crates/airhand-link/src/flow.rs#L559
[A89]: https://github.com/sqlpxc/airhand/blob/347ec1962e9d19360df865c53f87667a11c2f777/client/src-tauri/src/host/pipeline.rs#L363
[A90]: https://github.com/sqlpxc/airhand/blob/347ec1962e9d19360df865c53f87667a11c2f777/client/src-tauri/src/host/pipeline.rs#L415
[A91]: https://github.com/sqlpxc/airhand/blob/347ec1962e9d19360df865c53f87667a11c2f777/crates/airhand-link/src/flow.rs#L65-L79
[A92]: https://github.com/sqlpxc/airhand/blob/347ec1962e9d19360df865c53f87667a11c2f777/crates/airhand-link/src/flow.rs#L401-L402
[L93]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src/webrtc_transport.cpp#L1402-L1406
[L94]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src/webrtc_transport.cpp#L1586
[L95]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src/webrtc_transport.cpp#L1621
[L96]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src/webrtc_transport.cpp#L1667-L1681
[X97]: https://github.com/kunkundi/crossdesk-web-client/blob/87744583027a7aa66fddfc2fea1b92b5146e1234/web_client.js#L1410-L1414
[T98]: https://github.com/LewisOrton/tailremote/blob/0730c67e1c070347822645238023c16e8d906a29/web/codec.js#L253-L268
[L99]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src_assets/common/assets/web/play/webrtc_session.js#L52-L74
[L100]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src_assets/common/assets/web/play/webrtc_session.js#L79-L93
[L101]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src_assets/common/assets/web/play/webrtc_session.js#L21
[S102]: https://github.com/SunshineStream/Sunshine/blob/30662b32a06664afcef4a06b81cb0cbc7593e9d7/src/stream.cpp#L456-L462
[L103]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src_assets/common/assets/web/play/webrtc_session.js#L1092-L1095
[L104]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src_assets/common/assets/web/play/webrtc_session.js#L43
[L105]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src_assets/common/assets/web/play/webrtc_session.js#L1288-L1296
[L106]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src_assets/common/assets/web/play/input_handler.js#L809-L824
[L107]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src_assets/common/assets/web/play/input_handler.js#L635-L647
[L108]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src_assets/common/assets/web/play/moonlight_input.js#L395-L402
[L109]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src_assets/common/assets/web/play/input_handler.js#L697-L701
[X110]: https://github.com/kunkundi/crossdesk-web-client/blob/87744583027a7aa66fddfc2fea1b92b5146e1234/control.js#L616-L630
[A111]: https://github.com/sqlpxc/airhand/blob/347ec1962e9d19360df865c53f87667a11c2f777/client/src/lib/input.ts#L71
[A112]: https://github.com/sqlpxc/airhand/blob/347ec1962e9d19360df865c53f87667a11c2f777/client/src/lib/input.ts#L329
[A113]: https://github.com/sqlpxc/airhand/blob/347ec1962e9d19360df865c53f87667a11c2f777/client/src/lib/input.ts#L510-L531
[O114]: https://github.com/OsmiumRemote/Osmium/blob/6cd34d744c05435e2ed60b970f17aa695dfa4513/native/osmium-engine/include/OsmiumProtocol.h#L650-L684
[O115]: https://github.com/OsmiumRemote/Osmium/blob/6cd34d744c05435e2ed60b970f17aa695dfa4513/native/osmium-engine/include/OsmiumProtocol.h#L686-L708
[Y116]: https://github.com/GuangYiDing/yosei-pad/blob/dbafd9d6409bcd60b9c49111e01dcdf235235633/app/src/main/java/app/yosei/pad/protocol/YoseiSession.kt#L612-L646
[T117]: https://github.com/LewisOrton/tailremote/blob/0730c67e1c070347822645238023c16e8d906a29/web/session.js#L367-L369
[T118]: https://github.com/LewisOrton/tailremote/blob/0730c67e1c070347822645238023c16e8d906a29/web/input-sender.js#L49-L50
[T119]: https://github.com/LewisOrton/tailremote/blob/0730c67e1c070347822645238023c16e8d906a29/web/input-sender.js#L349-L362
[T120]: https://github.com/LewisOrton/tailremote/blob/0730c67e1c070347822645238023c16e8d906a29/web/input-sender.js#L176-L186
[T121]: https://github.com/LewisOrton/tailremote/blob/0730c67e1c070347822645238023c16e8d906a29/macos/Sources/TailRemote/Platform/PlatformInput.swift#L27-L37
[T122]: https://github.com/LewisOrton/tailremote/blob/0730c67e1c070347822645238023c16e8d906a29/macos/Sources/TailRemote/Platform/PlatformInput.swift#L295-L299
[T123]: https://github.com/LewisOrton/tailremote/blob/0730c67e1c070347822645238023c16e8d906a29/macos/Sources/TailRemote/Platform/PlatformInput.swift#L341-L355
[L124]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src_assets/common/assets/web/play/input_handler.js#L796-L824
[T125]: https://github.com/LewisOrton/tailremote/blob/0730c67e1c070347822645238023c16e8d906a29/web/input-sender.js#L416-L424
[L126]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src/input.cpp#L659-L673
[L127]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src/input.cpp#L717
[L128]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src/platform/macos/input.mm#L1041-L1051
[L129]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src/webrtc_transport.cpp#L1068-L1127
[S130]: https://github.com/SunshineStream/Sunshine/blob/30662b32a06664afcef4a06b81cb0cbc7593e9d7/src/platform/macos/display.mm#L631-L675
[S131]: https://github.com/SunshineStream/Sunshine/blob/30662b32a06664afcef4a06b81cb0cbc7593e9d7/src/platform/macos/display.mm#L432-L444
[S132]: https://github.com/SunshineStream/Sunshine/blob/30662b32a06664afcef4a06b81cb0cbc7593e9d7/src/audio.cpp#L132-L145
[L133]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src/platform/macos/virtual_display.m#L502
[L134]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src/platform/macos/display.mm#L844-L895
[L135]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src/platform/macos/vt_encoder.mm#L1962-L1974
[L136]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src/audio.cpp#L100-L114
[C137]: https://github.com/kunkundi/crossdesk/blob/e10806879d98e4dab6cf82ce910d45b57b2c1ab5/apps/desktop/src/platform/macos/screen_capturer/screen_capturer_sck_impl.mm#L906
[M138]: https://github.com/kunkundi/minirtc/blob/ba4208abda6dd286676116e4a03407be6508195f/src/pc/datachannel_connection.cpp#L710-L718
[A139]: https://github.com/sqlpxc/airhand/blob/347ec1962e9d19360df865c53f87667a11c2f777/client/src-tauri/src/host/capture/sck.rs#L180-L190
[A140]: https://github.com/sqlpxc/airhand/blob/347ec1962e9d19360df865c53f87667a11c2f777/client/src-tauri/src/host/encoder/vt.rs#L243
[A141]: https://github.com/sqlpxc/airhand/blob/347ec1962e9d19360df865c53f87667a11c2f777/client/src-tauri/src/host/audio/mod.rs#L81-L85
[A142]: https://github.com/sqlpxc/airhand/blob/347ec1962e9d19360df865c53f87667a11c2f777/crates/airhand-link/src/host/write.rs#L224-L228
[O143]: https://github.com/OsmiumRemote/Osmium/blob/6cd34d744c05435e2ed60b970f17aa695dfa4513/native/osmium-engine/src/HostCapture.cpp#L1483-L1505
[O144]: https://github.com/OsmiumRemote/Osmium/blob/6cd34d744c05435e2ed60b970f17aa695dfa4513/native/osmium-engine/src/HostVideoEncoder.cpp#L519-L521
[O145]: https://github.com/OsmiumRemote/Osmium/blob/6cd34d744c05435e2ed60b970f17aa695dfa4513/native/osmium-engine/src/HostAudioCapture.cpp#L149
[Y146]: https://github.com/GuangYiDing/yosei-pad/blob/dbafd9d6409bcd60b9c49111e01dcdf235235633/app/src/main/java/app/yosei/pad/media/HevcVideoDecoder.kt#L341-L364
[Y147]: https://github.com/GuangYiDing/yosei-pad/blob/dbafd9d6409bcd60b9c49111e01dcdf235235633/app/src/main/java/app/yosei/pad/media/HevcVideoDecoder.kt#L215
[Y148]: https://github.com/GuangYiDing/yosei-pad/blob/dbafd9d6409bcd60b9c49111e01dcdf235235633/app/src/main/java/app/yosei/pad/protocol/YoseiSession.kt#L676
[T149]: https://github.com/LewisOrton/tailremote/blob/0730c67e1c070347822645238023c16e8d906a29/macos/Sources/TailRemote/Media/MediaCapture.swift#L276-L284
[T150]: https://github.com/LewisOrton/tailremote/blob/0730c67e1c070347822645238023c16e8d906a29/macos/Sources/TailRemote/Media/TailRTCBackend+Video.swift#L215-L231
[T151]: https://github.com/LewisOrton/tailremote/blob/0730c67e1c070347822645238023c16e8d906a29/macos/Sources/TailRemote/Media/TailRTCBackend+Audio.swift#L9-L30
[X152]: https://github.com/kunkundi/crossdesk-web-client/blob/87744583027a7aa66fddfc2fea1b92b5146e1234/display_resolutions.js#L31-L41
[X153]: https://github.com/kunkundi/crossdesk-web-client/blob/87744583027a7aa66fddfc2fea1b92b5146e1234/display_resolutions.js#L96-L104
[T154]: https://github.com/LewisOrton/tailremote/blob/0730c67e1c070347822645238023c16e8d906a29/web/display-mode.js#L64-L71
[Y155]: https://github.com/GuangYiDing/yosei-pad/blob/dbafd9d6409bcd60b9c49111e01dcdf235235633/app/src/main/java/app/yosei/pad/MainActivity.kt#L1035-L1048
[L156]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src_assets/common/assets/web/play/PlayApp.vue#L758-L773
[Y157]: https://github.com/GuangYiDing/yosei-pad/blob/dbafd9d6409bcd60b9c49111e01dcdf235235633/app/src/main/java/app/yosei/pad/MainActivity.kt#L676
[Y158]: https://github.com/GuangYiDing/yosei-pad/blob/dbafd9d6409bcd60b9c49111e01dcdf235235633/app/src/main/java/app/yosei/pad/ui/KeysOnlyScreen.kt#L165-L177
[Y159]: https://github.com/GuangYiDing/yosei-pad/blob/dbafd9d6409bcd60b9c49111e01dcdf235235633/app/src/main/java/app/yosei/pad/ui/LaptopSplitDeck.kt#L243-L248
[Y160]: https://github.com/GuangYiDing/yosei-pad/blob/dbafd9d6409bcd60b9c49111e01dcdf235235633/app/src/main/java/app/yosei/pad/input/TouchInputController.kt#L571-L594
[Y161]: https://github.com/GuangYiDing/yosei-pad/blob/dbafd9d6409bcd60b9c49111e01dcdf235235633/app/src/main/java/app/yosei/pad/ui/RemoteDesktopScreen.kt#L263
[L162]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src_assets/common/assets/web/play/input_handler.js#L140-L158
[L163]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src_assets/common/assets/web/play/input_handler.js#L720-L733
[L164]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src_assets/common/assets/web/play/input_handler.js#L473-L487
[L165]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src_assets/common/assets/web/play/custom_buttons_runtime.js#L209-L217
[T166]: https://github.com/LewisOrton/tailremote/blob/0730c67e1c070347822645238023c16e8d906a29/web/input-touch.js#L201-L215
[X167]: https://github.com/kunkundi/crossdesk-web-client/blob/87744583027a7aa66fddfc2fea1b92b5146e1234/control.js#L891
[A168]: https://github.com/sqlpxc/airhand/blob/347ec1962e9d19360df865c53f87667a11c2f777/client/src/lib/camera.ts#L36
[A169]: https://github.com/sqlpxc/airhand/blob/347ec1962e9d19360df865c53f87667a11c2f777/client/src/lib/mic.ts#L48
[O170]: https://github.com/OsmiumRemote/Osmium/blob/6cd34d744c05435e2ed60b970f17aa695dfa4513/native/osmium-engine/src/HostTextFocus.cpp#L259
[O171]: https://github.com/OsmiumRemote/Osmium/blob/6cd34d744c05435e2ed60b970f17aa695dfa4513/native/osmium-engine/src/HostTextFocus.cpp#L58-L65
[L172]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src_assets/common/assets/web/play/reconnect_controller.js#L1-L8
[L173]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src_assets/common/assets/web/play/PlayApp.vue#L2480
[T174]: https://github.com/LewisOrton/tailremote/blob/0730c67e1c070347822645238023c16e8d906a29/web/session.js#L237-L253
[O175]: https://github.com/OsmiumRemote/Osmium/blob/6cd34d744c05435e2ed60b970f17aa695dfa4513/src/Osmium.Core/Network/DirectRelayRecovery.cs#L40-L61
[A176]: https://github.com/sqlpxc/airhand/blob/347ec1962e9d19360df865c53f87667a11c2f777/client/src/lib/console-worker.ts#L272-L279
[L177]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src_assets/common/assets/web/play/file_transfer.js#L6
[L178]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src_assets/common/assets/web/play/file_transfer.js#L162-L180
[L179]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src/confighttp.cpp#L4033-L4035
[L180]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src_assets/common/assets/web/play/play_clipboard.js#L181-L191
[T181]: https://github.com/LewisOrton/tailremote/blob/0730c67e1c070347822645238023c16e8d906a29/web/transfer-queue.js#L41-L55
[T182]: https://github.com/LewisOrton/tailremote/blob/0730c67e1c070347822645238023c16e8d906a29/web/transfer-queue.js#L179-L193
[T183]: https://github.com/LewisOrton/tailremote/blob/0730c67e1c070347822645238023c16e8d906a29/web/transfer-clipboard.js#L285-L290
[X184]: https://github.com/kunkundi/crossdesk-web-client/blob/87744583027a7aa66fddfc2fea1b92b5146e1234/file_transfer.js#L5-L7
[X185]: https://github.com/kunkundi/crossdesk-web-client/blob/87744583027a7aa66fddfc2fea1b92b5146e1234/file_transfer.js#L219-L230
[X186]: https://github.com/kunkundi/crossdesk-web-client/blob/87744583027a7aa66fddfc2fea1b92b5146e1234/clipboard.js#L255-L277
[A187]: https://github.com/sqlpxc/airhand/blob/347ec1962e9d19360df865c53f87667a11c2f777/client/src/lib/files.ts#L128-L141
[O188]: https://github.com/OsmiumRemote/Osmium/blob/6cd34d744c05435e2ed60b970f17aa695dfa4513/native/osmium-engine/include/OsmiumProtocol.h#L707-L711
[O189]: https://github.com/OsmiumRemote/Osmium/blob/6cd34d744c05435e2ed60b970f17aa695dfa4513/src/Osmium.Core/Network/AuxTransferChannel.cs#L98-L102
[O190]: https://github.com/OsmiumRemote/Osmium/blob/6cd34d744c05435e2ed60b970f17aa695dfa4513/src/Osmium.Core/Network/AuxTransferChannel.cs#L678
[Y191]: https://github.com/GuangYiDing/yosei-pad/blob/dbafd9d6409bcd60b9c49111e01dcdf235235633/app/src/main/java/app/yosei/pad/protocol/ClipboardTransferEngine.kt#L92-L103
[Y192]: https://github.com/GuangYiDing/yosei-pad/blob/dbafd9d6409bcd60b9c49111e01dcdf235235633/app/src/main/java/app/yosei/pad/protocol/ClipboardTransferEngine.kt#L152-L162
[Y193]: https://github.com/GuangYiDing/yosei-pad/blob/dbafd9d6409bcd60b9c49111e01dcdf235235633/app/src/main/java/app/yosei/pad/protocol/ClipboardTransferEngine.kt#L202-L211
[L194]: https://github.com/trimbit/mizar/blob/027ab2ce552cec47e72ecb963a20b1395421862d/src_assets/common/assets/web/play/webrtc_session.js#L2084-L2112
