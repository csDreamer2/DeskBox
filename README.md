<div align="center">

# DeskBox for macOS

把常用应用和文件收进桌面上的小盒子。用完点一下，收成一条标题栏。

A native Mac desktop organizer for files and app shortcuts. Built with Swift and AppKit.

[下载安装包](https://github.com/csDreamer2/DeskBox/releases/latest) · [从源码构建](#从源码构建) · [性能实测](#性能实测) · [MIT](LICENSE)

**macOS 26+ · Apple Silicon · 0.6.0**

</div>

![透明模式预览，左侧是常用应用，右侧是项目资料和已收起的稍后阅读盒子](docs/preview.jpg)

*预览使用应用实际渲染的透明面板、示例内容和渐变背景。*

> [!IMPORTANT]
> **拖入普通文件会移动原件**，文件保存在 `~/DeskBox/盒子名/`，原位置的图标会消失。拖入应用只会创建 Finder 替身，应用本体留在原处。移除盒子时保留文件夹和内容。

## 安装与首次使用

1. 从 [GitHub Releases](https://github.com/csDreamer2/DeskBox/releases) 下载 `DeskBox-0.6.0-arm64.dmg`。更新前请先从菜单栏退出旧版。
2. 双击镜像，把 **DeskBox** 拖到 **Applications（应用程序）**，推出镜像后从「应用程序」打开。应用采用本地临时签名，未做 Apple 公证。若系统阻止打开，可按下文从源码构建。
3. 点击「新建盒子」，输入名称后按回车。关闭启动面板后，DeskBox 留在屏幕顶部菜单栏，Dock 不显示图标。在全屏应用中请先切回普通桌面。
4. 需要开机后自动恢复时，点击菜单栏的盒子图标，勾选 **登录时自动启动**。此项默认关闭，若显示「待允许」，点击进入系统设置完成授权。再次点击已勾选的选项即可关闭。

## 桌面操作

| 想做什么 | 操作 |
| --- | --- |
| 创建与改名 | 菜单栏或已有盒子右键 → 新建盒子。双击标题编辑，回车保存，Esc 取消。改名会同步修改对应文件夹名称。 |
| 收起与展开 | 点击左上角 ⌃ 收成标题栏，点击 ⌄ 恢复原尺寸。收起期间不接收文件拖入。 |
| 移动与调整尺寸 | 拖标题栏移动，拖边或角改变长宽。右上角「··· → 固定位置」锁住左上角，仍可从右边、下边和右下角调整尺寸。 |
| 调整外观 | 「··· → 外观」选择液态玻璃、毛玻璃或透明。取消「标题居中」即可左对齐。每个盒子单独记忆设置。 |
| 打开与排序 | 双击打开，右键在 Finder 中显示。拖动图标按插入线重新排序，内容超出时纵向滚动。 |
| 找回盒子 | 菜单栏 → 找回盒子，刷新内容并尽量错开重叠的未固定盒子。再次打开应用也能看到启动面板。 |
| 取回文件 | 「··· → 在 Finder 中打开文件夹」，将文件移到需要的位置。移除盒子后，Finder 也会显示保留的目录。 |

## 文件与隐私

- 仅接收允许移动的本地普通文件和应用。普通文件夹、隐藏文件、符号链接和未下载的云端文件暂不支持。
- 遇到重名可跳过或保留两者。跨卷移动先复制、逐块校验，再提交并移除原件。若无法移除原件，请检查提示中的两个位置。批量操作可用「··· → 停止收纳」，已完成的移动会保留。
- 文件直接保存在 `~/DeskBox/` 下。布局保存在 `~/Library/Application Support/DeskBox/layout.json`。备份时请同时保留文件夹和布局。
- DeskBox 使用本地目录事件监听变化，无需账户，不上传文件或收集使用数据。卸载前可先取消登录启动，再退出并移除应用。**请勿把收纳目录当作缓存清理。**

## 性能实测

在 Apple M5 Pro、48 GB、macOS 26.6 上，以独立 Release 测量版本载入 5 个 360 × 456 pt 盒子，每盒 20 个临时文件。屏幕为 1800 × 1169 pt，2 倍缩放，最高 120 Hz。每约 5 秒采一次进程物理内存，CPU 以单核满载为 100%。

| 预设 | 预热 / 采样 | 平均 CPU | 平均内存 | 采样峰值 | 恢复布局 |
| --- | --- | ---: | ---: | ---: | ---: |
| 液态玻璃 | 60 秒 / 300 秒 | 0.0122% | 25.98 MiB | 26.24 MiB | 149 ms |
| 毛玻璃 | 5 秒 / 30 秒 | 0.0067% | 22.02 MiB | 22.02 MiB | 82 ms |
| 透明 | 5 秒 / 30 秒 | 0.0106% | 21.74 MiB | 21.74 MiB | 74 ms |

**以上为后台测试。** 液态玻璃 60 次、毛玻璃和透明各 6 次采样中，均未出现 5 个面板同时可见的情况。没有测量可见桌面合成或 WindowServer 的开销。三种模式测试时长不同，短测数据仅供参考。

布局恢复从读取配置开始计时。另对已签名应用进行 5 次隔离启动，从启动进程到 macOS 报告启动完成，中位数 **62.81 ms**。本次未重启系统测冷启动。应用包内文件合计约 **1.91 MiB**，包含图标，不含个人数据。

## 从源码构建

需要 Apple Silicon Mac、macOS 26 或更新版本、Swift 6.2+ 和支持 macOS 26 的 SDK。可安装 Xcode Command Line Tools，无第三方 Swift 包依赖。

```bash
git clone https://github.com/csDreamer2/DeskBox.git
cd DeskBox
./scripts/package.sh
open dist/DeskBox.app
```

| 命令 | 用途 |
| --- | --- |
| `swift test` | 运行核心布局、文件操作和配置测试。 |
| `./scripts/test-volume.sh` | 在临时 128 MiB HFS+ 镜像上补测跨卷移动和空间不足，结束后自动卸载。 |
| `swift run DeskBox --smoke-test` | 使用临时目录验证面板、拖放、外观、收起、固定位置和登录事件识别。不会更改系统登录项。 |
| `./scripts/dmg.sh` | 构建签名应用，生成 DMG 和 SHA-256 文件，挂载并自检。 |
| `swift scripts/launch-time.swift` | 打包后测量 5 次隔离启动。 |
| `./scripts/benchmark.sh glass` | 测量液态玻璃。可将参数换为 `blur` 或 `clear`。默认预热 60 秒，采样 300 秒。 |

快速复测可用 `DESKBOX_WARMUP=5 DESKBOX_DURATION=30 ./scripts/benchmark.sh clear`。测试面板忽略鼠标输入，结束后清理临时数据。只有输出中的 `visible` 与 `samples` 相等时，所有采样点才满足五个盒子均至少部分可见。正式安装包不包含性能采样器。

## 参与开发

欢迎[反馈问题](https://github.com/csDreamer2/DeskBox/issues)或提交 Pull Request。请注明 macOS 版本、盒子外观、复现步骤和预期结果。文件移动问题请使用临时文件复现，截图前记得遮住私人信息。

[产品需求](docs/01-需求文档.md) · [设计说明](docs/02-设计文档.md) · [任务与验收记录](docs/03-功能任务文档.md)

桌面分组的交互灵感来自 [Tianyu199509/DeskBox](https://github.com/Tianyu199509/DeskBox)。本项目使用 Swift 和 AppKit 为 macOS 独立实现，代码采用 [MIT 许可证](LICENSE)。
