# HyperHelper

一个独立运行的 macOS 原生菜单栏应用。七个开关分别控制 Caps、Tab、右 Control、左右 Command 和两个 Hyper 标点组合。支持 macOS 13 及以上。

## 使用

1. 将 HyperHelper.app 放在准备长期使用的位置。要启用登录启动，建议放入“应用程序”。
2. 从 Karabiner-Elements 的 **Quit, Restart** 退出 Karabiner，避免它继续独占实体键盘。原有配置可以保留。
3. 打开 HyperHelper，在首次设置窗口点击 **前往辅助功能设置…**，允许这个应用，然后返回设置窗口。若系统要求重新启动应用，退出再打开即可。Caps 规则就绪后，点击 **试键**，按住 Caps Lock 再按 J，窗口会显示识别到的 ⇧⌃⌥⌘ + J。
4. 点击菜单栏图标可暂停、恢复或退出。**设置…** 可单独启停规则，还可开启 **登录时自动启动**。暂停会记住各项选择。
5. 在设置中关闭 **显示菜单栏图标** 即可后台运行。再次打开 HyperHelper.app 可返回设置，暂停、退出或重新显示图标。

短按 Caps 发送 Control + 空格。单独短按左、右 Command 会直接切到各自绑定的输入源。在设置中可分别选择已启用的输入源。初次优先匹配 ABC 和简体拼音，其他英文或中文输入源只有一个匹配时会自动选中。已选输入源暂时停用时会保留绑定，重新启用即可继续使用。

先按 Caps 再按搭配键会形成右侧 ⇧⌃⌥⌘。先按 Tab 使用左侧 ⌃⌥⌘，先按右 Control 使用左侧 ⌃⇧⌘。Caps + 逗号产生裸 F13，Caps + 句号被吞掉。单独按住达到 500 毫秒会触发长按动作；在 1000 毫秒内单独松开仍执行单按动作，与原规则一致。

Caps 在运行期间占用一个可用的 F20、F19 或 F18。应用会避开已有 HID 映射、系统快捷键和键盘声明的实体功能键。若其他工具也生成这些功能键，请避免复用代理键。关闭 Caps 时，两个标点规则随之停用，重新开启 Caps 后恢复各自的选择。暂停、关闭 Caps 规则或退出时，应用会撤回自己的映射。如果暂停时恢复失败，可在菜单或设置中点击 **重试恢复 Caps Lock**。适用范围为已登录的普通输入会话和由 Caps 形成的诊断组合。

## 构建和测试

用 Xcode 16 或更新版本打开 HyperHelper.xcodeproj，选择 **HyperHelper** 和 **My Mac**。也可在项目目录运行以下命令。

```sh
xcodebuild -project HyperHelper.xcodeproj -scheme HyperHelper -configuration Release -derivedDataPath .build build
xcodebuild -project HyperHelper.xcodeproj -scheme HyperHelper -destination 'platform=macOS' -derivedDataPath .build -parallel-testing-enabled NO test
```

构建产物位于 `.build/Build/Products/Release/HyperHelper.app`。项目默认使用本机签名。重新编译或更换签名后，macOS 可能要求重新授予辅助功能权限。测试宿主不会接管系统键盘。

若重新构建后系统开关已开，应用仍提示“需要辅助功能权限”，在系统权限页选中旧 HyperHelper 条目，点减号移除，再用加号选择实际运行的 `.app`。回到 HyperHelper 设置窗口刷新。系统会按新的签名识别这份应用。

## 本机构建记录

- 在 macOS 27.0.1 上通过 34 项 XCTest。Release 为 Apple Silicon 和 Intel 通用应用，已通过本机签名校验。
- 在实际设置窗口验证了规则开关，以及登录项的注册和注销。通过 IOKit 识别了内置键盘和蓝牙 MX Mechanical Mini。
- 授权生效后，WindowServer 确认有一个启用的 HyperHelper 会话事件过滤器。内置和 MX 两块键盘均读回 Caps → F20；关闭 Caps 规则后，两块键盘的映射均为空，重新开启后均恢复。
- Release 设置窗口打开、等待首次授权时，每秒采样一次，共五次。CPU 均显示 0.0%，macOS 报告的内存占用（physical footprint）为 29.8 MiB。
- 连续输入微基准使用 Release 优化的规则引擎。预热后测量七轮，每轮十万次操作，按轮次取中位数。普通按键约 0.111 微秒/事件，Caps + J 约 0.324 微秒/事件。同机用相同输入回放改动前的规则引擎，分别为 0.107 和 0.322 微秒/事件。测量范围仅含规则计算和输出事件描述的生成。

## 实体验收

- 在内置键盘及 MX Mechanical Mini 上分别尝试 Caps 短按、单独按住约 700 毫秒、单独按住超过 1 秒。对照指示灯、输入源和原 Karabiner 的行为。
- 在常用应用测试已有 Hyper 快捷键、Tab 长按重复、⌘C、⌘Tab、⇧Tab、⌘点击，以及组合键中先松开修饰键。连续短按同侧 Command 应保持目标语言。
- 检查 Caps + 逗号的 F13 绑定和 Caps + 句号，确认没有多余标点或诊断。暂停和退出后检查普通 Caps Lock，唤醒和蓝牙重连后再试一次。
