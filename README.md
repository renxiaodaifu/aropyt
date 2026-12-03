# AropytEditor

macOS 上的本地 Markdown 编辑器，使用 Swift + AppKit 开发，纯 Swift Package Manager 构建（无 Xcode 项目）。

版本历史见 [更新日志](CHANGELOG.md)。

## 功能

### 已实现

-   打开 / 新建 / 保存 `.md` 文件（NSDocument）
-   导出 HTML / PDF：文件菜单提供独立导出分组，源码和预览右键菜单也可导出；PDF 默认快捷键 `Cmd+E`，HTML 默认无快捷键，均可在设置中自定义
-   打开目录工作区：左侧按层展开且仅显示 `.md` 的文件树；支持同窗切换、侧边栏收起/展开，以及新建、重命名、确认删除、刷新、访达显示和复制路径
-   **源码模式**：基于 `NSTextView`，带行号和正则语法高亮
-   **预览模式**：基于 `WKWebView` + 本地 `marked.js` + `highlight.js`，支持完整 CommonMark/GFM
    -   粗体、斜体、删除线、列表、标题、代码块（带语法高亮；行号与自动换行可配置）、表格、图片、链接、引用块、HR 等
    -   数学公式：默认支持 `$...$`、`$$...$$`；可在“设置 → 语法偏好”启用 `\\(...\\)`、`\\[...\\]` 和 `math` fenced code block，基于本地 KaTeX 离线渲染
    -   Mermaid 图表：本地离线渲染，支持 50%–500% 缩放、拖动平移和 SVG 导出
-   工具栏一键切换源码 / 预览模式
-   预览模式下的所见即所得编辑（基于 contenteditable + turndown 反向生成 markdown）
-   预览模式 Cmd+点击 链接由系统浏览器打开
-   `Cmd+F` 全文查找、`Cmd+R` 展开替换，支持替换当前项 / 全部替换，以及 `Cmd+G` / `Cmd+Shift+G` 跳转匹配项（源码与预览模式）
-   Settings 窗口（`Cmd+,`）：应用启动行为、自动保存、自定义快捷键、主题（亮 / 暗 / 跟随系统）、语法偏好、About
-   文档大纲：视图 → 文档大纲；目录窗口侧栏可切换“文件 / 大纲”，支持层级折叠、点击跳转及当前章节高亮
-   表格编辑：格式 → 插入表格，预览右键增删行列、列对齐、删除表格；支持从 Excel 粘贴单元格并撤销 / 重做
-   外部文件变更检测：无编辑时自动刷新，有本地修改时显示双栏对照并暂停保存；文件移除后保留内容
-   最近文件 / 最近目录各保存 20 项；目录模式 `Cmd+P` 快速搜索文件名和路径，支持模糊匹配与键盘操作
-   `Cmd+V` 图片粘贴及预览图片右键操作：显示宽度、替代文本、更换图片、原图查看、访达定位、路径复制和删除引用

### 预览图片与语言设置

点击图片后拖动右下角手柄，或右键设置宽度，可按比例调整显示尺寸。设置尺寸的图片以 `<img src="..." width="...">` 写回源码，保存、重开及导出时保留；恢复原始尺寸后回写普通 Markdown 图片。更换图片遵循 Images 中的路径 / 复制偏好，删除引用不删除磁盘文件。

应用菜单随设置中的语言更新；切换语言后重启应用，使系统菜单、自动填充子项和系统对话框使用相同语言。

### 导出文档

在“文件”菜单选择“导出为 PDF…”或“导出为 HTML…”，也可在正文右键选择“导出”。保存面板默认使用 Markdown 所在目录和同名文件（仅替换为 `.pdf` / `.html`）；未命名文档可自行选择位置，已有同名文件由系统确认覆盖。

导出包含当前未保存的编辑。HTML 内嵌样式、公式字体、本地图片及已渲染的 Mermaid SVG，可独立打开；网络图片保留原 URL，查看时仍需网络。PDF 使用白底 A4 自动分页，代码自动折行并省略行号以适应跨页排版。导出期间显示进度，可取消；图片读取或渲染失败时提示错误，保留已有目标文件。

## 文件结构与各文件作用

### 顶层

| 文件 | 作用 |
| --- | --- |
| `Package.swift` | SPM 构建配置。定义两个 target（`MarkdownCore` 和 `AropytEditor`），配置 Resources 处理规则，并通过 linker `-sectcreate __TEXT __info_plist` 把 Info.plist 嵌入可执行文件。**改 target / 资源 / 链接选项时改这里。** |
| `README.md` | 本文件。 |
| `ARCHITECTURE.md` | 架构设计、数据流、关键决策、P1 草图。设计层面的"为什么"。 |
| `CODE_MEMORY.md` | 给 AI 协作者的当前开发依据：项目事实、架构约束、Goal 工作流、最近变更和验证记录。 |
| `PROMPT.md` | 原始需求文档。功能优先级 P0/P1 来源。 |

### `Sources/MarkdownCore/`（纯 Swift，无 AppKit 依赖）

| 文件 | 作用 |
| --- | --- |
| `MarkdownRenderer.swift` | 把 markdown 字符串嵌入 HTML 模板返回完整 HTML 文档。包含 `<link>` CSS、`<script>` 引用 marked.js / highlight.js / KaTeX / Mermaid，以及内联 JS 调 `marked.parse` 渲染。**改预览页面样式（暗色模式、代码块、数学公式、Mermaid 图表等）时改这里。** 字符串嵌入用 `JSONSerialization` 安全转义为 JS 字面量。 |

### `Sources/AropytEditor/`（App 主体，AppKit）

| 文件 | 作用 |
| --- | --- |
| `main.swift` | 程序入口。**第一行必须 `_ = AppDocumentController()`** —— 让 `NSDocumentController.shared` 返回我们的子类。然后构造 NSApp、设置 delegate、`run()`。 |
| `AppDelegate.swift` | NSApplicationDelegate。负责安装菜单栏（App / File / Edit / View / Window 五组）、决定最后窗口关闭时是否退出、决定启动时是否自动开 untitled 窗口。**想加菜单项 / 快捷键时改这里。** |
| `ApplicationLaunchCoordinator.swift` | 根据 General 中的启动行为决定创建 untitled 或打开目标文件；目标无效或打开失败时回退到 untitled。 |
| `AppDocumentController.swift` | NSDocumentController 子类。硬编码 `documentClassNames`、`defaultType`、`documentClass(forType:)`、`typeForContents(of:)`，绕过脱 .app bundle 时 Info.plist 不被读取的问题。同时定制 Open 面板的允许文件类型。**想改打开文件时支持的扩展名时改这里。** |

### `Sources/AropytEditor/Document/`

| 文件 | 作用 |
| --- | --- |
| `MarkdownDocument.swift` | NSDocument 子类。**单一数据源**：所有 ViewController 都从 `document.text` 读写。负责文件读写（`read(from:ofType:)` / `data(ofType:)`，UTF-8 / UTF-16 兜底）、注册 undo（`updateText(_:actionName:)`）、文本变化时通过 `Notification` 广播给监听者。**改文档持久化逻辑、改文本变更通知、改 undo 行为时改这里。** 注意此文件内 `print(...)` 必须写 `Swift.print(...)`。 |

### `Sources/AropytEditor/Window/`

| 文件 | 作用 |
| --- | --- |
| `EditorWindowController.swift` | NSWindowController。在 `convenience init()` 里创建窗口对象，**不依赖 `windowDidLoad`**（用 `init(window:)` 时不会触发）；通过显式 `setup(document:)` 由 document 调用，绑定 contentViewController、安装 toolbar。同时实现 `NSToolbarDelegate` 提供"切换源码/预览"toolbar 按钮。**改窗口尺寸、标题、toolbar 内容时改这里。** |
| `MainViewController.swift` | 模式协调器。持有 `document` 引用、`sourceVC` 实例、懒加载的 `previewVC`，维护当前 `mode`。`toggleMode(_:)` 是切换入口（菜单和 toolbar 都连到这里）；切换时移除旧子 VC、嵌入新子 VC，并把最新文本同步到对方。监听 `markdownDocumentTextChanged` 通知实现外部变更同步。**改源码/预览之间的同步逻辑、模式切换行为时改这里。** |
| `SourceViewController.swift` | 源码模式 ViewController。在 `loadView()` 里手动构造 `NSScrollView` + `NSTextView`（必须设 `minSize/maxSize/isVerticallyResizable/textContainer` 等，否则可能空白），通过垂直 ruler 绘制随滚动和文本变化同步的逻辑行号，关闭所有自动替换/拼写检查/链接检测/富文本，并使用等宽字体。`textDidChange` 回调把文本传给 `onTextChanged`，并调 `applyHighlighting()` 重新染色。**改编辑器字体、颜色、行为（如缩进、wrapping）时改这里。** |
| `PreviewViewController.swift` | 预览模式 ViewController。**懒加载 `webView`**：`load(markdown:)` 入口必须先 `_ = self.view` 触发 `loadView()` 才能访问 `webView`。`renderInternal` 调 `MarkdownRenderer.htmlDocument(for:)` 拿到 HTML，然后 `loadHTMLString(_:baseURL:)`（baseURL 指向 `Bundle.module.resourceURL`，让相对路径资源生效）。`WKNavigationDelegate` 拦截 `linkActivated`，用 `NSWorkspace.shared.open` 在系统浏览器打开。**改预览的 WebView 配置、链接打开行为时改这里。** |

### `Sources/AropytEditor/Workspace/`

| 文件 | 作用 |
| --- | --- |
| `WorkspaceFileSystem.swift` | 目录读取和创建 / 重命名 / 删除的落盘层；目录优先排序，并过滤掉隐藏项、符号链接和非 `.md` 文件。 |
| `WorkspaceTreeModel.swift` | 文件树节点与逐层懒加载缓存；刷新时使目标子树缓存失效。 |
| `WorkspaceSidebarViewController.swift` | `NSOutlineView` 文件树、左键选择/展开，以及带分隔区域的动态右键菜单。 |
| `WorkspaceContainerViewController.swift` | 左侧目录树 + 右侧编辑器的 split view，负责侧边栏动画收起 / 展开。 |

### `Sources/AropytEditor/Highlighter/`

| 文件 | 作用 |
| --- | --- |
| `MarkdownHighlighter.swift` | 源码模式的语法高亮器。基于 `NSRegularExpression` 的 9 条规则（标题、引用、列表、代码块围栏、行内代码、粗体、斜体、链接、图片、删除线），对 `NSTextStorage` 设置 `.foregroundColor` 和 `.font` 属性。**想加新的高亮规则、改高亮颜色时改这里。** |

### `Sources/AropytEditor/Settings/`

| 文件 | 作用 |
| --- | --- |
| `SettingsWindowController.swift` | Settings 窗口的单例 NSWindowController。`Cmd+,` 通过 `AppDelegate` 触发，内容是一个 `SettingsTabViewController`。**想改设置窗口尺寸、出现行为时改这里。** |
| `SettingsTabViewController.swift` | 左右布局的设置主界面（`NSSplitViewController`）：左侧 sidebar 列出 Shortcuts / Theme / About 三项，右侧 container 嵌入对应子 VC。**想加新的设置 tab 时改这里**（同时加对应的 tab VC）。 |
| `ApplicationLaunchPreferences.swift` | 启动行为、上次关闭文件路径和指定文件路径的 UserDefaults 持久化与有效性检查。 |
| `GeneralTabViewController.swift` | General tab。配置启动行为和自动保存；“打开指定的文件”通过系统文件选择面板保存目标路径。 |
| `ShortcutsTabViewController.swift` | Shortcuts tab。`NSTableView` 列出所有可绑定 action，点击行进入录制模式捕获新组合键，检测冲突并通过 `ShortcutManager` 持久化。**想改快捷键 UI / 录制行为时改这里。** |
| `ShortcutManager.swift` | 快捷键的数据层：`ShortcutAction` 枚举（newDocument / open / save / close / toggleMode / bold / italic / settings）+ 默认绑定 + UserDefaults 持久化 + 变更通知。`AppDelegate` 通过它给菜单项动态设置 `keyEquivalent`。**想加新的可绑定动作时改这里。** |
| `ThemeTabViewController.swift` | Theme tab。三选一：Follow System / Light / Dark，写入 `NSApp.appearance` 并持久化。 |
| `AboutTabViewController.swift` | About tab。展示 logo、版本号和权限说明。 |

### `Sources/AropytEditor/Resources/`

| 文件 | 作用 |
| --- | --- |
| `Info.plist` | App 元信息。**通过 linker `-sectcreate` 嵌入**（不能作为 SPM 普通资源），所以在 `Package.swift` 的 `exclude:` 里排除。包含 `CFBundleDocumentTypes` 注册 `.md` 文件类型，以及 `NSDocumentClass = AropytEditor.MarkdownDocument`。**改 bundle id、版本号、文件类型支持时改这里**（同时记得改 `AppDocumentController` 里的硬编码）。 |
| `marked.umd.js` | 第三方 Markdown→HTML 解析器（marked v12）。被预览 HTML 的 `<script src>` 加载。**想升级 marked 时替换这个文件。** |
| `highlight.min.js` | 第三方代码块语法高亮库（highlight.js v11.9）。在预览 HTML 中调 `hljs.highlightElement` 高亮 `<pre><code>`。 |
| `katex.min.js` | 第三方数学公式渲染库（KaTeX）。用于把 TeX 公式渲染为 HTML/MathML。 |
| `auto-render.min.js` | KaTeX auto-render 插件。扫描预览内容中的 `$...$`、`$$...$$`，并按语法偏好选择是否渲染 `\\(...\\)`、`\\[...\\]`。 |
| `katex.min.css` | KaTeX 样式。依赖 `fonts/` 下的 KaTeX woff2 字体文件。 |
| `mermaid.min.js` | 第三方图表渲染库（Mermaid v11.16.0）。把 `mermaid` fenced code block 离线渲染为 SVG。 |
| `turndown.js` | 第三方 HTML→Markdown 反向转换库。预览模式下 `contenteditable` 编辑后，把当前 DOM 转回 markdown 写回 `document.text`。 |
| `turndown-plugin-gfm.js` | turndown 的 GFM 插件，补齐表格 / 删除线 / 任务列表的反向转换。 |
| `github.min.css` | highlight.js 的 GitHub light 主题。通过 `media="(prefers-color-scheme: light)"` 仅亮色模式生效。 |
| `github-dark.min.css` | highlight.js 的 GitHub dark 主题。通过 `media="(prefers-color-scheme: dark)"` 仅暗色模式生效。 |
| `github-markdown.css` | GitHub 风格的 markdown body 样式（标题、列表、引用、表格等）。 |

## 环境要求

-   macOS 13+
-   Swift 6.x（Apple toolchain，`/usr/bin/swift` 即可）
-   不需要 Xcode 项目；如果 `xcode-select` 指向 Command Line Tools 也能编译

```sh
swift --version    # 应输出 swift-driver / Apple Swift 6.x
```

## 构建与运行

### 编译

```sh
swift build              # debug 构建
swift build -c release   # release 构建
```

### 运行

```sh
swift run AropytEditor
# 或直接跑产物
.build/debug/AropytEditor
```

默认启动后会自动出现一个空白 Markdown 文档窗口。可在“设置 → 通用 → 应用启动时行为”改为重新打开上次关闭的文件或打开指定文件；文件无效或打开失败时仍会创建空白文档。

使用“文件 → 打开目录…”可创建目录工作区窗口。点击目录逐层展开，点击 `.md` 文件会在同一窗口右侧打开；右键项目可执行文件树操作。

### 常用快捷键

| 操作 | 快捷键 |
| --- | --- |
| 新建文档 | `Cmd+N` |
| 打开文件 | `Cmd+O` |
| 保存 | `Cmd+S` |
| 全文查找 | `Cmd+F` |
| 查找与替换 | `Cmd+R` |
| 下一个 / 上一个匹配项 | `Cmd+G` / `Cmd+Shift+G` |
| 切换源码 / 预览 | `Cmd+Shift+P` |
| 关闭窗口 | `Cmd+W` |
| 打开 Settings | `Cmd+,` |

> 文档与格式快捷键可在 Settings → Shortcuts 里改绑；查找快捷键为系统固定快捷键。

## 调试

由于不通过 .app bundle 启动，可直接 `print` / `Swift.print` 到终端。

```sh
swift build && .build/debug/AropytEditor
```

如需用 LLDB：

```sh
lldb .build/debug/AropytEditor
(lldb) run
```

要重置构建产物：

```sh
rm -rf .build
swift build
```

## 打包发布

使用项目根目录的 `package.sh` 一键打包。脚本会自动执行 `swift build -c release`、组装 `.app` bundle、ad-hoc 签名，再生成指定格式的安装包，输出到 `dist/`。

```sh
./package.sh        # 默认打 DMG
./package.sh dmg    # 明确指定 DMG
./package.sh pkg    # 打 PKG（安装到 /Applications）
```

打包保留 `dist/AropytEditor.app` 的目录身份，并在退出时恢复打包前已指向 Aropyt 的 Markdown 默认关联（包括打包失败时）。签名 identifier 与固定 designated requirement 均从 `Info.plist` 的 bundle ID 派生。

若之前的默认关联已经丢失，安装后在 Finder 中选中一个 `.md` 文件，打开“显示简介 → 打开方式”，选择 `/Applications/AropytEditor.app` 并点“全部更改”。后续打包会保留这一选择。

### 两种格式的区别

| | DMG | PKG |
|---|---|---|
| 用户操作 | 挂载后拖 .app 到 Applications | 双击运行安装向导 |
| 安装位置 | 用户自选 | 固定写入 `/Applications` |
| 适用场景 | 独立分发、个人使用 | 企业/MDM 静默部署 |

### 脚本步骤说明

1. **编译**：`swift build -c release`，产物在 `.build/release/`
2. **组装 .app**：
   - `Contents/MacOS/AropytEditor` — 主二进制
   - `Contents/Resources/AropytEditor_AropytEditor.bundle` — SPM 资源包（本地化/JS/CSS/图标），代码通过 `AppResources` 定位
   - `Contents/Info.plist` — 从 `Sources/AropytEditor/Resources/Info.plist` 复制（bundle 模式由系统读；裸跑时靠 Mach-O `__TEXT,__info_plist` 段）
3. **签名**：`codesign --deep --sign -`（ad-hoc），无需 Apple 开发者账号，但接收方首次打开需右键→打开绕过 Gatekeeper
4. **打包**：
   - DMG：用系统自带 `hdiutil` 生成，通过内置 `.DS_Store` 保留 560×340 窗口、100 pt 图标及左右拖拽安装布局，打包过程不打开 Finder
   - PKG：用 `pkgbuild --root … --install-location /Applications` 生成安装包

DMG 布局模板为 `Scripts/dmg-layout.dsstore`。日常打包直接复制，无额外 Python 依赖；修改布局时，可在安装 `ds_store==1.3.3` 的 Python 环境运行 `Scripts/generate_dmg_layout.py` 重新生成。

### 正式分发

Ad-hoc 签名在自己机器上可用，分发给他人需要：

1. 申请 [Apple Developer Program](https://developer.apple.com/programs/)（$99/年）
2. 用开发者证书替换 `codesign -s -` 中的 `-`
3. 用 `xcrun notarytool` 向 Apple 提交 notarization，再 `staple` 回包

## 关键架构决策

详见 [ARCHITECTURE.md](ARCHITECTURE.md)。简短版：

-   **NSDocument 单一数据源**：所有编辑都经过 `MarkdownDocument.text`
-   **预览渲染本地化**：`marked.js`、`highlight.js`、`KaTeX` 和 `Mermaid` 打包在 `Resources/`，离线可用
-   **Info.plist 通过 linker 嵌入**：因为 SPM `.process("Resources")` 禁止把 Info.plist 当资源
-   **自定义 NSDocumentController**：脱 .app bundle 跑时让文档类型注册生效
