# LxWatch — Apple Watch 音乐播放器

手表上的洛雪音乐：**watchOS App + iOS 伴侣 App**，音源格式兼容洛雪音乐自定义音源（`.js`），
搜索网易云 / QQ / 酷狗 / 酷我 / 咪咕，解析完整歌曲播放。界面按苹果审美做：黑底、大封面、
SF Symbols、表冠调音量，不堆功能。

> ⚠️ 先说最重要的一点：**编译必须用 Mac + Xcode**（watchOS App 只能在 Xcode 里编译安装）。
> 如果你手头没有 Mac，可以借一台、用云 Mac（如 MacStadium / 按小时租的云主机），
> 或者先用 GitHub Actions 的 macOS runner 做编译检查（只能验证编不编得过，装不到手表上）。
> 另外需要一部 iPhone + 一块 Apple Watch，以及一个 Apple ID（免费的个人开发者账号就能
> 装到自己的设备上，不用交 99 美元年费）。

## 开箱能播什么

- **不用导任何音源**：内置 iTunes 源（Apple 官方免费接口），发现页有热门榜单，
  搜到的歌点开就能播——是 30 秒试听片段，不是完整歌曲。
- **导入洛雪音源后**：搜到的歌走音源脚本解析真实播放地址，播完整歌曲。
  音源就是洛雪音乐用的那种 `.js` 文件，直接导入，不用改格式。

## 功能

| 功能 | 说明 |
| --- | --- |
| 发现 | iTunes 中国区热门榜单，点开即播 |
| 搜索 | 歌名 / 歌手，平台筛选（全部 / iTunes / 网易云 / QQ / 酷狗 / 酷我 / 咪咕） |
| 播放页 | 大封面、进度条、上一曲 / 播放暂停 / 下一曲、**转动表冠调音量**、歌词、队列 |
| 我的 | 最近播放、收藏、音源状态 |
| 后台播放 | 锁屏 / 控制中心显示正在播放，支持耳机线控 |
| 音质 | 首选 128K / 320K / FLAC / 24bit，解析失败自动逐级降档 |
| 音源管理（iPhone） | 粘贴链接或从文件导入 `.js`，导入时自动校验脚本，同步到手表 |

## 架构

```
iPhone App（LxWatch）                    Apple Watch App（LxWatchWatch）
┌─────────────────────────┐            ┌──────────────────────────────┐
│ 音源导入 / 管理 / 验证    │  WCSession │ 发现 / 搜索 / 播放页 / 我的   │
│ 偏好设置（音质）          │◄──────────►│ 播放器（AVPlayer + Now Playing)│
└─────────────────────────┘  传 .js 文件 └──────────────────────────────┘
        ▲                                        ▲
        │                                        │ 共享代码 Shared/
        └────────────── 共用 ──────────────────────┘
              LxSourceEngine（JS 沙箱跑洛雪源）
              PlatformSearch（各平台搜索接口）
              ITunesSource（内置 iTunes 试听源）
              Player / SourceStore / Models / Lyrics
```

**音源引擎怎么工作（和洛雪一致）：**

1. iPhone 导入 `.js` 时先解析头部 `@name/@version/...`，再丢进 JS 沙箱跑一次，
   脚本必须 `lx.send('inited')` 声明平台与音质，校验通过才入库。
2. 搜歌由 App 内置的平台接口完成（不依赖脚本）。
3. 点播时，宿主把歌曲信息发给脚本：`lx.on('request')` 收到
   `{ source, action: 'musicUrl', info: { musicInfo } }`，脚本用 `lx.request`
   调平台接口、算签名、返回播放地址，宿主交给 AVPlayer。
4. 沙箱暴露的 API 与洛雪移动端一致：`lx.request / lx.on / lx.send /
   lx.utils.crypto（MD5、AES-128、RSA）/ lx.utils.buffer / setTimeout`，
   另有 `eval` / `Function` 构造器禁用、内置对象冻结等防护。

预加载脚本 `Shared/LxPreload.js` 改编自洛雪移动端官方
`user-api-preload.js`（Apache-2.0），区别只有两点：运行环境改为 Apple
JavaScriptCore；RSA（NoPadding）改用 JS 原生 BigInt 实现。

## 编译与安装

1. 用 Xcode 16 打开 `LxWatch.xcodeproj`。
2. 选中 `LxWatch` target → Signing & Capabilities，选你的 Team，
   把 Bundle Identifier `com.putao.lxwatch` 改成你自己的
   （手表端 `com.putao.lxwatch.watchapp` 和 `WKCompanionAppBundleIdentifier`
   要同步改，两处都要是你的前缀）。
3. iPhone 连上 Mac，选 iPhone 为运行目标，Run。手表 App 会随 iPhone App 一起装上。
   （手表须与 iPhone 配对；第一次装可能要在手表上点信任。）
4. 也可以只编 watchOS target 做检查：Scheme 选 `LxWatchWatch`，
   目标选一台模拟器手表。

没有 Mac 时的替代：把仓库推到 GitHub，用 Actions 的 `macos-15` runner 跑
`xcodebuild -project LxWatch.xcodeproj -scheme LxWatch -destination 'generic/platform=iOS' build`
做编译检查（不签名、装不到真机，仅验证代码能编过）。

## 导入音源

在 iPhone 上打开 LxWatch，点右上角 `+`：

- **在线链接**：粘贴洛雪音源的 `.js` raw 链接（例如 GitHub 上的公开音源仓库），点导入。
- **本地文件**：从“文件”里选下载好的 `.js`。

导入成功后自动同步到手表（手表在线时即时同步，不在线时排队，下次连接补传）。
每条音源都可以在列表里点“验证”，看它声明了哪些平台。

> 音源来自第三方作者，质量参差不齐，建议从洛雪官网或可信仓库获取。
> 脚本在沙箱里运行，只能发网络请求、解析链接，不能读写你的文件。
> 音源失效（平台改接口）是常态，失效时换个音源或等作者更新。

自己写音源可以参考 `Sources/SOURCE_TEMPLATE.js`，里面有完整的
`lx.send('inited')` + `lx.on('request')` 骨架和 `lx.request` 用法。

## 已验证 / 未验证

在本机（Linux 沙箱，无 Xcode）已验证：

- 音源引擎协议全链路（`tools/test_preload.mjs`，Node 模拟 Swift 宿主）：**11/11 通过**，
  包括 init 声明、音质过滤、固定地址取链、经 `lx.request` 的真实网络取链
  （实测拿到 iTunes 试听地址）、MD5、buffer 编解码、AES-128-CBC 与 Node 互通、
  RSA NoPadding 加密解密 roundtrip、setTimeout 桥接、eval 禁用。
- 搜索接口实测可用：iTunes、网易云 cloudsearch、酷狗、酷我（2026-12-10 实测返回正常数据）。
- 工程结构校验：`project.pbxproj` 85 个对象无重复 UUID、无悬空引用；
  两个 Info.plist、全部 asset JSON 可解析；两个 JS 文件 `node --check` 通过；
  全部 Swift 文件括号平衡。

**未验证（需要 Mac + Xcode + 真机）：** 工程编译、真机安装、手表播放、
后台音频、表冠、WatchConnectivity 同步、真实洛雪音源的取链成功率。
第一次编过后大概率有少量 API 细节要调（比如个别 watchOS API 的可用版本），
按 Xcode 报错逐条改即可，结构不用动。

## 已知限制

- QQ 音乐搜索接口在沙箱测试时返回为空，适配器已按公开接口实现，但稳定性待真机验证；
  咪咕搜索是实验性适配器，可能搜不到。
- 歌词依赖音源是否声明 `lyric` 动作，多数音源只提供取链，没有歌词时播放页不显示歌词行。
- 暂不支持离线下载（手表存储有限）；暂无表盘复杂功能（Complication）。
- 第三方音源解析的音质取决于音源本身与平台接口，不是所有歌都有 FLAC。
- **本项目不适合上架 App Store**：第三方音源涉及各平台非官方接口，
  上架审核基本过不了。请作为个人自用项目，用免费个人账号装到自己的设备上。
- 请支持正版音乐：音源只是解析播放地址的工具，版权归各平台与音乐人所有。

## 目录结构

```
LxWatch/
├── LxWatch.xcodeproj/        Xcode 工程（tools/gen_project.py 生成，可重复生成）
├── Shared/                   双端共用代码
│   ├── Models.swift          歌曲 / 平台 / 音质 / 音源模型
│   ├── LxPreload.js          音源沙箱预加载（洛雪协议）
│   ├── LxSourceEngine.swift  JavaScriptCore 沙箱 + lx 桥接
│   ├── Crypto.swift          MD5 / AES（CommonCrypto）
│   ├── PlatformSearch.swift  网易 / QQ / 酷狗 / 酷我 / 咪咕搜索
│   ├── ITunesSource.swift    内置 iTunes 试听源 + 热门榜单
│   ├── Player.swift          AVPlayer 队列 + Now Playing
│   ├── SourceStore.swift     音源导入 / 持久化 / WatchConnectivity 同步
│   ├── Lyrics.swift          LRC 解析
│   └── AppSettings.swift     音质 / 音量 / 最近播放 / 收藏
├── LxWatch/                  iOS 伴侣 App（音源管理）
├── LxWatchWatch/             watchOS App（发现 / 搜索 / 播放 / 我的）
├── Sources/SOURCE_TEMPLATE.js 自定义音源模板
├── Assets/AppIcon-1024.png   占位图标（可替换）
└── tools/
    ├── gen_project.py        重新生成 project.pbxproj
    ├── gen_icon.py           重新生成占位图标（克隆后如缺失图标，运行 python3 tools/gen_icon.py，需先 pip install pillow）
    └── test_preload.mjs      音源引擎协议测试（node tools/test_preload.mjs）
```

## License

Apache-2.0，见 `LICENSE`。与洛雪音乐无隶属关系。
