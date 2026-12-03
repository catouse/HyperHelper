# HyperHelper

HyperHelper 是一个 macOS 原生菜单栏应用。你可以把 Caps Lock、Tab 和右 Control 设为组合键，为 Caps 配上自己的快捷操作，或短按左、右 Command 切换输入法。支持 macOS 13 及以上。

<img src="Design/hyper-keys.png" width="520" alt="HyperHelper 的 Hyper键设置页，展示三个触发键的修饰键组合，以及用 Caps + H 向左移动光标的配置示例">

## 使用

1. 从[最新版本](https://github.com/catouse/HyperHelper/releases/latest)下载 macOS 压缩包，解压后将 HyperHelper.app 放在准备长期使用的位置。要启用登录启动，建议放入“应用程序”。
2. 如果正在使用 Karabiner-Elements，从它的 **Quit, Restart** 退出 Karabiner，避免它继续独占实体键盘。原有配置可以保留。
3. 打开 HyperHelper。首次需要授权时，应用会打开 **通用** 页。在 **辅助功能权限** 下点击 **前往辅助功能设置…**，在辅助功能中允许 HyperHelper，然后返回设置窗口。若系统要求重新启动应用，退出再打开即可。

从菜单栏打开 **设置…** 即可调整功能。内置规则首次使用时默认开启，更改立即生效。暂停、恢复和升级都会保留你的选择。

### 自定义 Hyper 组合键

按住 Caps Lock、Tab 或右 Control，在半秒内按下另一个键，即可分别触发右侧 ⇧⌃⌥⌘、左侧 ⌃⌥⌘ 或左侧 ⇧⌃⌘。在设置的 **Hyper键** 页，点击触发键右侧的修饰键菜单，可从 Shift、Control、Option、Command 的 15 种组合中选择。菜单首项标有“默认”，可恢复该行原有输出。点击 **试键**，按提示尝试 Caps + J。若已给 J 分配专属操作，窗口会改用空格验证修饰键。

在 **Caps 专属组合** 右侧点击 **添加…**，选一个搭配键和一个动作。例如选择 **H** 和 **← 向左**，保存后按 Caps + H 即可向左移动光标。可选来源包括美式键位的字母、数字和标点。保存后会展开专属组合列表并定位到新规则。在这里可以编辑、停用或删除各条组合。

预置的 Caps + 逗号发送 F13，Caps + 句号屏蔽按键。关闭 Caps Lock 会停用整组，重新开启时恢复各条选择。单独按住 Caps Lock 满半秒会切换大写锁定，在一秒内单独松开还会发送 Control + 空格。

**用 Caps + J 切换 VS Code 主侧栏**

依次按 `⌘K`、`⌘S` 打开「键盘快捷方式」，搜索「切换主侧栏可见性」（Toggle Primary Side Bar Visibility）。双击这条命令，按住 Caps Lock 并在半秒内按 J，再按回车保存。回到编辑器，按一次 Caps + J 收起主侧栏，再按一次展开。

![在 VS Code 中录入 Caps + J 并按回车保存，随后用同一快捷键收起并展开主侧栏](Design/caps-j-sidebar.gif)

### 切换输入法

打开设置的 **输入法切换** 页，在 **短按左 ⌘** 和 **短按右 ⌘** 两行分别选择输入源。单独按一下对应的 Command 键就会切到所选输入法。关闭某一侧时会保留它的选择。

首次优先匹配 ABC 和简体拼音，其他英文或中文输入源只有一个匹配时会自动选中。若已选输入源不可用，可以重新选择，也可以在系统设置中启用原输入源，继续使用已有绑定。

### 通用

设置最左侧的 **通用** 页可查看辅助功能授权状态，也可切换界面语言。默认跟随系统，支持简体中文、繁體中文、English、日本語、Deutsch 和 Français，选择后立即生效。

在 **启动** 下可分别勾选 **登录时自动启动** 和 **启动时显示设置面板**。后者默认关闭。勾选后，手动启动应用或登录时自动启动都会打开设置面板。

点击菜单栏图标可暂停、恢复或退出。关闭 **显示菜单栏图标** 后应用继续在后台运行，再次打开 HyperHelper.app 即可返回设置，暂停、恢复、退出或重新显示图标。

### Caps Lock 映射

如果蓝牙键盘重连后提示无法更新 Caps 映射，点击提示旁或菜单栏里的 **修复 Caps 映射**。应用会重新识别键盘并校验映射，成功后提示会消失。

Caps 在运行期间占用一个可用的 F20、F19 或 F18。应用会避开已有 HID 映射、系统快捷键和键盘声明的实体功能键。若其他工具也生成这些功能键，请避免复用代理键。暂停、关闭 Caps 规则或退出时，应用会撤回自己的映射。如果暂停时恢复失败，可在菜单或设置中点击 **重试恢复 Caps Lock**。适用范围为已登录的普通输入会话和由 Caps 形成的诊断组合。

## 构建和测试

用 Xcode 16 或更新版本打开 HyperHelper.xcodeproj，选择 **HyperHelper** 和 **My Mac**。也可在项目目录运行以下命令。

```sh
xcodebuild -project HyperHelper.xcodeproj -scheme HyperHelper -configuration Release -derivedDataPath .build build
xcodebuild -project HyperHelper.xcodeproj -scheme HyperHelper -destination 'platform=macOS' -derivedDataPath .build -parallel-testing-enabled NO test
```

构建产物位于 `.build/Build/Products/Release/HyperHelper.app`。项目默认使用本机签名。重新编译或更换签名后，macOS 可能要求重新授予辅助功能权限。测试宿主不会接管系统键盘。

若重新构建后系统开关已开，应用仍提示“需要辅助功能权限”，在系统权限页选中旧 HyperHelper 条目，点减号移除，再用加号选择实际运行的 `.app`。回到 HyperHelper 设置窗口刷新。系统会按新的签名识别这份应用。

## 本机构建记录

2026-12-03 的可配置规则版本通过 55 项 XCTest。已验证双架构 Release、本机签名、长列表定位和规则计算耗时。详见[体验走查与后续方案](Design/UX-review.md)。

### 既有版本实测

- 在 macOS 27.0.1 上通过 37 项 XCTest。Release 为 Apple Silicon 和 Intel 通用应用，已通过本机签名校验。
- 在实际设置窗口验证了规则开关，以及登录项的注册和注销。通过 IOKit 识别了内置键盘和蓝牙 MX Mechanical Mini。
- 授权生效后，WindowServer 确认有一个启用的 HyperHelper 会话事件过滤器。内置和 MX 两块键盘均读回 Caps → F20；关闭 Caps 规则后，两块键盘的映射均为空，重新开启后均恢复。
- Release 设置窗口打开、等待首次授权时，每秒采样一次，共五次。CPU 均显示 0.0%，macOS 报告的内存占用（physical footprint）为 29.8 MiB。
- 连续输入微基准使用 Release 优化的规则引擎。预热后测量七轮，每轮十万次操作，按轮次取中位数。普通按键约 0.111 微秒/事件，Caps + J 约 0.324 微秒/事件。同机用相同输入回放改动前的规则引擎，分别为 0.107 和 0.322 微秒/事件。测量范围仅含规则计算和输出事件描述的生成。

## 实体验收

- 在内置键盘及 MX Mechanical Mini 上分别尝试 Caps 短按、单独按住约 700 毫秒、单独按住超过 1 秒。对照指示灯、输入源和原 Karabiner 的行为。
- 在常用应用测试已有 Hyper 快捷键、Tab 长按重复、⌘C、⌘Tab、⇧Tab、⌘点击，以及组合键中先松开修饰键。连续短按同侧 Command 应保持目标语言。
- 检查 Caps + 逗号的 F13 绑定和 Caps + 句号，确认没有多余标点或诊断。暂停和退出后检查普通 Caps Lock，唤醒和蓝牙重连后再试一次。
