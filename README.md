# TodoIsland

<p align="center">
  <img src="assets/banner.png" width="100%" alt="TodoIsland 横版海报">
</p>

**把你原本就在用的待办清单，直接搬上 macOS 刘海岛。**

TodoIsland 是住在 macOS 顶部刘海里的“当前在做什么”提醒岛（交互与外形参考 [CodeIsland](https://github.com/wxtsky/CodeIsland)，MIT）。它**不另起炉灶、不单独维护一套封闭的待办数据**，而是直接复用你已经习惯的 **Apple 提醒事项（Reminders）** 或 **Google Tasks** —— 手机上用 Siri 随手记下的事、日常维护的多张列表，直接出现在屏幕顶端；在岛内勾选完成、新增条目、双击改标题和备注，都会原路同步回原生态。

- **收起时**：刘海两侧显示当前任务和当前应用 / 窗口标题。
- **展开**：默认鼠标悬停在小岛上就展开，移开自动收起；在岛内点一下（包括点进输入框）会让它保持展开，方便连续添加，点外面或按 Esc 收起。也可以按快捷键（默认 `F9`）或点击切换。展开后的高度随内容变化，最高为屏幕高度的 80%，超出部分可以滚动。展开后列出所选来源（Apple 提醒事项或 Google Tasks）里未完成的条目（行尾显示到期日，副标题显示备注；同时显示多个列表时还会标出列表名），按标签分区（默认 `#ongoing`、`#todo`，可在设置里改），可以勾选完成、新增、把某条设为“当前任务”（单击条目，或悬停时点行尾的 ◎）、双击某条就地编辑标题和备注（Tab 切换，回车或点到别处保存，Esc 取消）、上下拖动调整顺序（顺序由小岛在本机独立维护，可以拖到别的分区，包括空分区）。在“今天”或“已计划”范围下新增的条目会自动设为今天到期，否则会被范围过滤掉。
- **复制任务内容**：双击条目进入编辑，拖选标题和备注的一部分，或按 ⌘A 全选，再按 ⌘C 复制。标题和备注之间保留换行。
- **自动识别当前活动**，两种模式：
  - **应用 + 窗口标题**：每秒读取前台应用和聚焦窗口标题（需“辅助功能”权限）。
  - **OCR**：按设定间隔截取前台窗口，用 Vision 识别中英文文字（需“屏幕录制”权限）。文字只留在内存，不写盘。
- 识别结果和提醒标题做关键词匹配（中文按 NLTokenizer 分词，英文按整词），命中的提醒会自动显示为当前任务；手动设定的“当前任务”优先。

## 界面预览

### 整体界面概览

悬停或按快捷键（默认 `F9`）从刘海自然展开，聚合所选列表与 `#ongoing` / `#todo` 分区，并与前台正在处理的工作自动呼应：

<p align="center">
  <img src="assets/app-overview.png" width="100%" alt="TodoIsland 整体应用与设置界面">
</p>

### 复用熟悉的生态：Apple 提醒事项 & Google Tasks

无需迁移习惯——直接读取系统“提醒事项”（支持今天 / 已计划智能范围与原生列表颜色），或通过内置桌面端 OAuth 一键连接 Google Tasks，切换来源时各自保留列表开关与岛内排序：

<p align="center">
  <img src="assets/detail-sources.png" width="100%" alt="Apple 提醒事项与 Google Tasks 双生态支持">
</p>

### 局部交互细节

| 收起态刘海锚点 & 前台活动识别 | 标签分区与双击就地编辑 |
|---|---|
| <img src="assets/detail-notch-bar.png" width="100%" alt="收起态刘海栏：自动感知与手动锁定"><br><br><img src="assets/detail-activity-match.png" width="100%" alt="前台窗口标题与 OCR 自动匹配当前任务"> | <img src="assets/detail-inline-edit.png" width="100%" alt="标签分区与双击行内编辑标题和备注"> |

## 安装

从 [Releases](https://github.com/cynicalight/todo-island/releases) 下载 `TodoIsland-<版本>.dmg`，打开后把 TodoIsland 拖进“应用程序”。支持 macOS 14+，Apple 芯片和 Intel 都能用。

这个 app 用的是自签名证书，没有经过 Apple 公证，所以第一次打开会被系统拦下，提示“无法验证开发者”。放行方法二选一：

- 打开“系统设置 → 隐私与安全性”，拉到底，点 TodoIsland 旁边的“仍要打开”。
- 或者在终端运行：`xattr -dr com.apple.quarantine /Applications/TodoIsland.app`

放行只需要一次。之后的版本都用同一张证书签名，覆盖安装后，已经授予的“辅助功能”“屏幕录制”和“完全磁盘访问权限”都会保留。

从 0.4.0 起自带自动更新（[Sparkle](https://sparkle-project.org)）：每天检查一次 GitHub Releases，有新版本时弹窗提示，确认后自动下载、替换并重启。也可以在菜单栏图标 →“检查更新…”或设置 → 更新里手动检查、关闭自动检查。0.3.0 及更早的版本没有这个功能，需要手动装一次 0.4.0。

首次启动会请求“提醒事项”和“辅助功能”权限；切到 OCR 模式时请求“屏幕录制”。分区默认用备注第一行的 `#标签`，不需要额外权限；想让“提醒事项”里的真正标签也参与分区，才需要手动授予“完全磁盘访问权限”（见下方“设置 → 分区”）。

## 构建运行

需要 macOS 14+、Xcode / Swift 6 工具链。`build.sh` 会预编译 Metal 着色器；如果 Xcode 缺少 Metal Toolchain，先运行 `xcodebuild -downloadComponent MetalToolchain`。macOS 26 及以上使用原生 Liquid Glass 控件，旧系统使用标准控件。

```bash
./build.sh --run      # 生成通用二进制的 build/TodoIsland.app 并启动
swift test            # 匹配逻辑的单元测试
scripts/release.sh    # 生成 build/TodoIsland-<版本>.dmg 和 build/appcast.xml
```

`build.sh` 按以下顺序选签名证书：`SIGN_IDENTITY` 环境变量 → 钥匙串里的 `TodoIsland Release` → `Apple Development` → ad-hoc。不用 ad-hoc 是因为 macOS 按签名证书记录权限，证书不变，重新构建后就不用重新授权。Sparkle.framework 会嵌进 `Contents/Frameworks` 并用同一张证书签名；自签名证书没有 Team ID，所以 app 带了 `com.apple.security.cs.disable-library-validation` 权限，否则 hardened runtime 不允许加载这个框架。

发布用的 `TodoIsland Release` 是一张自签名代码签名证书，私钥只存在维护者的登录钥匙串里。换了证书，所有用户升级后都要重新授予权限，所以 `scripts/release.sh` 找不到这张证书时会直接报错退出。

旧版本叫 FocusIsland，改名时连同 `CFBundleIdentifier`（`app.todoisland.TodoIsland`）和签名证书（`TodoIsland Release`）一起换了：macOS 按 bundle id + 签名证书记录 TCC 授权（提醒事项、完全磁盘访问、辅助功能、屏幕录制）和 `SMAppService` 登录项，换成新的就等于另一个 app。所以旧版不靠 Sparkle 升级 —— 删掉 `/Applications/FocusIsland.app`，装新的 TodoIsland，重新授权一次。

### 发版与自动更新

1. 改 `Resources/Info.plist` 里的 `CFBundleShortVersionString` 和 `CFBundleVersion`（Sparkle 按 `CFBundleVersion` 比较新旧，必须递增）。
2. 运行 `scripts/release.sh`，生成 dmg 和 `appcast.xml`。appcast 里带 dmg 的 EdDSA 签名，签名用的私钥由 Sparkle 的 `generate_keys` 生成，存在维护者的登录钥匙串里；对应公钥是 Info.plist 里的 `SUPublicEDKey`。私钥丢了，已安装的版本就再也收不到更新。
3. 把两个文件都传到同一个 release：`gh release create v<版本> build/TodoIsland-<版本>.dmg build/appcast.xml`。已安装的 app 读取 `releases/latest/download/appcast.xml`，所以每个 release 都必须带上自己的 appcast，并且是 Latest。

## 设置

展开小岛后点击右上角的齿轮，或再次打开 TodoIsland.app，即可进入设置。菜单栏图标默认隐藏，在「系统 → 应用」中打开「显示菜单栏图标」后，也可以从图标菜单进入设置。

| 项目 | 说明 |
|---|---|
| 展开方式 | 悬停展开（默认）/ 点击展开 |
| 展开快捷键 | 默认 `F9`。点按钮后按下新按键：F1–F20 可以单独用，其他键需含 ⌃/⌥/⌘；Esc 取消，可恢复默认。MacBook 键盘上默认要按 fn+F9，除非在系统设置里把 F1、F2 等键用作标准功能键 |
| 开机自动启动 | `SMAppService` 登录项，注册的是当前这个 .app 的路径 |
| 显示器 | 主屏幕（带菜单栏）或指定显示器；指定的显示器断开时暂用主屏幕 |
| 小岛宽度 | 在「小岛 → 尺寸」分别拖动收起和展开宽度，屏幕顶部实时预览，松开后记住设置。展开宽度不会小于收起宽度；可一键恢复默认 |
| 水平位置 | 按住小岛顶栏左右拖动，可沿屏幕顶边移动小岛（展开和收起时都行），松手后记住位置；拖到中间附近会吸附回刘海。设置里点“居中”恢复 |
| 识别方式 / OCR 间隔 | 应用 + 窗口标题，或 OCR（1/2/5/10/30 秒） |
| 任务来源 | 提醒事项（默认）或 Google Tasks。切换后各自保存列表开关和顺序设置 |
| 显示的提醒事项 | 范围：全部 / 今天（今天到期和已过期）/ 已计划（设了日期的），与“提醒事项”App 里的智能列表规则一致；再逐个开关普通列表，新建的列表默认显示 |
| 分区 | 逗号分隔的标签，默认 `ongoing, todo`，空分区也会显示。提醒归入第一个匹配的分区，没有匹配标签的归入最后一个；留空不分区。标签有两个来源：备注里写的 `#标签`（不需要额外权限），以及“提醒事项”里的真正标签。真正标签 EventKit 不提供，是从“提醒事项”的本地数据库只读读取的（私有格式，系统更新后可能失效），需要给 TodoIsland“完全磁盘访问权限”：读不到时，设置 → 分区里会出现“授予完全磁盘访问权限…”按钮，点它会打开该设置并在访达里选中 TodoIsland.app，拖进列表、打开开关后重启 TodoIsland。把条目拖到别的分区时，岛把备注第一行改成该分区的 `#标签`（拖到最后一个分区就去掉这行）；岛内显示和编辑备注时都隐藏这行，保存时它保持在第一行。带真正分区标签的提醒要在“提醒事项”里去掉标签才能换分区 |
| 更新 | 自动检查更新开关（默认开，每天一次）和“检查更新…”按钮，显示当前版本 |
| 退出 | “退出 TodoIsland”按钮；小岛展开或设置窗口在前台时也可以按 ⌘Q |

### Google Tasks

发行版已内置桌面端 OAuth 客户端：在设置 → 任务来源里切换到 **Google Tasks**，点“连接…”在浏览器里完成 Google 授权即可。刷新令牌存在本机钥匙串，“断开连接”会删掉它。

使用提醒事项时，应用不会读取 Google 凭据。切换到 Google Tasks 后，应用会先尝试静默恢复连接。如果 macOS 要求重新授权，请在任务来源里点“允许访问钥匙串…”，无需重新登录 Google。Debug 构建和未打包的命令行程序使用单独的钥匙串记录。

从源码自行构建时，把 Google Cloud 控制台（已启用 **Tasks API**）下载的 **Desktop app** 凭据文件放到 `Resources/google-oauth.json`（已加入 `.gitignore`，`build.sh` 会打进 `TodoIsland.app/Contents/Resources/`），或在未内置凭据时直接在设置面板里填入客户端 ID 和密钥。

和提醒事项的差别：Google Tasks 没有原生标签和列表颜色，分区只认备注里的 `#标签`；到期日只有日期没有时间；列表颜色按列表 ID 固定生成；没有推送通知，岛每 60 秒拉一次。

## 图标

`Resources/AppIcon.svg` 是源文件，改完运行 `scripts/make-icon.sh` 重新生成 `Resources/AppIcon.icns`。

## 代码结构

| 文件 | 作用 |
|---|---|
| `IslandController.swift` | 置顶无边框面板、悬停/点击/快捷键展开收起、点外部或 Esc 收起、点岛内其它位置结束行内编辑 |
| `IslandView.swift` | 收起条与展开列表 UI |
| `SettingsWindow.swift` | 设置窗口、快捷键录制、更新设置 |
| `AppUpdater.swift` | Sparkle 自动更新、手动检查更新 |
| `NotchShape.swift` | 刘海形状、弹簧动画、MorphText（改编自 CodeIsland） |
| `ActivityMonitor.swift` / `ScreenOCR.swift` | 前台应用、窗口标题、OCR |
| `TaskStore.swift` | 与来源无关的列表状态：范围、分区、列表开关、排序；写入交给 backend |
| `EventKitBackend.swift` | Apple 提醒事项：读取 / 完成 / 新增 / 编辑 |
| `GoogleAccount.swift` | OAuth：钥匙串里的刷新令牌、浏览器授权、令牌续期 |
| `ReminderTags.swift` | 从“提醒事项”本地数据库只读读取标签 |
| `HotKey.swift` | Carbon 全局快捷键 |
| `TodoIslandCore/ActivityMatcher.swift` | 活动文本 ↔ 提醒标题匹配 |
| `TodoIslandCore/ReminderTitle.swift` | 行内改标题的清洗规则（去首尾空白、空改动忽略） |
| `TodoIslandCore/NoteTags.swift` | 备注里的 `#标签`：读取、固定写在第一行、编辑备注时保留 |
| `TodoIslandCore/TagSections.swift` | 分区标签解析与归属规则 |
| `TodoIslandCore/ManualOrder.swift` | 拖动排序的合并规则 |
| `TodoIslandCore/TaskModel.swift` | `TaskSnapshot` 与 `TaskBackend`：两种来源共用的数据结构和协议 |
| `TodoIslandCore/GoogleTasksApi.swift` | Tasks v1 客户端：分页、401 续期、due 日期换算 |
| `TodoIslandCore/GoogleTasksBackend.swift` | 把 Google 任务映射成 `TaskSnapshot` 并实现 `TaskBackend` |
| `TodoIslandCore/GoogleOAuth.swift` | PKCE、授权 URL、令牌请求、回调解析 |
| `TodoIslandCore/LoopbackServer.swift` | 127.0.0.1 上的 OAuth 回环回调服务器 |

## 隐私政策

见 [PRIVACY.md](https://github.com/cynicalight/todo-island/blob/main/PRIVACY.md)。
