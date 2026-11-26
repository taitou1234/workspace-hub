# Workspace Hub

一款面向 macOS 13.0+ 的原生桌面应用（SwiftUI + AppKit + SQLite），用于统一扫描、索引、搜索、预览与管理分散在本地多个目录中的 AI Agent 工作区与可交付成品。

---

## 核心原则

- **绝对只读**：绝不向被扫描的工作区写入、创建、修改、移动、重命名或删除任何文件。
- **完全离线**：无任何网络请求、无遥测、无云端上传。
- **独立存储**：所有扫描索引、追踪状态、本地别名、进度状态、备注和配置均独立保存在 `~/Library/Application Support/WorkspaceHub/index.sqlite`。
- **合法隐私授权**：不绕过 macOS 系统隐私保护（TCC），遇权限受限目录时在侧边栏与设置页显式提醒并提供系统隐私设置跳转入口。

---

## 主要特性

- **多根目录只读扫描**：支持「子目录模式」与「自身模式」，嵌套根目录自动按外层优先去重；内置符号链接防死循环、`.app`/`.bundle` 包目录单条目计数、缺失时间戳不回退 1970 年、跳过构建缓存（`node_modules`、`.build`、`dist`、`.git` 等）与自定义排除规则。
- **来源识别与自动归类**：自动识别 WorkBuddy、Codex、Qoder 等 Agent 来源；按单一文件类型占比 ≥ 60% 自动归类为文档、图片与设计、代码项目、视频、3D 或混合项目。
- **可交付成品跨项目汇总**：自动提取 PDF、PPTX、DOCX、HTML、MP4、GLB、ZIP、DMG 等成品文件，按路径去重并支持按类型筛选与详情联动。
- **应用内混合文件浏览（不主动跳访达）**：双击工作区卡片默认在应用内进入面包屑下钻浏览器；支持树形展开多级子目录、选中文件按空格或双击直接 Quick Look 预览；仅在主动点击「在 Finder 中打开/显示」时才跳出到访达。
- **实时追踪与本地工作流**：钉住工作区即可通过 FSEvents 实时监听变动（内置 1.5 秒防抖合并与 `.DS_Store`/临时文件噪音过滤），支持本地别名、进度状态、一句话备注与未读蓝点提醒。
- **自定义侧边栏与响应式三栏**：支持侧栏/详情栏拖拽调宽、分组折叠、顺序调整与显隐自定义；支持卡片/列表双视图切换与界面无级缩放（80%–140%）。

---

## 安装与首次打开

从 [GitHub Releases](../../releases) 下载 Universal 通用版安装包（同时原生支持 Apple Silicon M 系列芯片与 Intel Mac）：
- `WorkspaceHub-v0.1.0-universal.dmg`（推荐，双击后拖入 `Applications`）
- `WorkspaceHub-v0.1.0-universal.zip`

> **首次打开提示（未公证 ad-hoc 签名）**  
> 当前开源构建采用本地 ad-hoc 签名，未使用 Apple 付费开发者证书公证。首次打开若被 macOS Gatekeeper 拦截（提示“无法验证开发者”或“已损坏”），请执行以下任一方式即可正常使用：
> 1. 在终端运行：
>    ```bash
>    xattr -cr /Applications/WorkspaceHub.app
>    ```
> 2. 或在访达中按住 `Control` 点击 `WorkspaceHub.app` → 选择「打开」。

---

## 常用快捷键

| 快捷键 | 功能 |
| --- | --- |
| `Space` | Quick Look 预览选中文件 / 工作区首个成品 |
| `⌘F` | 聚焦搜索框 |
| `⌘R` | 重新扫描全部根目录 |
| `⌥⌘S` | 显示 / 隐藏左侧栏 |
| `⌥⌘I` | 显示 / 隐藏右侧详情面板 |
| `⇧⌘L` | 切换卡片 / 列表视图 |
| `⌘,` | 打开设置 |
| `⌘+` / `⌘-` / `⌘0` | 放大 / 缩小 / 重置界面缩放（100%） |
| `⌘[` / `Esc` | 返回上一级目录 / 关闭预览窗或浮层 |

---

## 从源码构建与测试

环境要求：**macOS 13.0+**，安装 Command Line Tools 或 Xcode（无需完整 Xcode 即可编译与测试）。

```bash
# 运行核心引擎单元测试
./scripts/test.sh

# 编译 Debug 版并运行
./scripts/build.sh debug --run

# 编译 Universal 通用版 Release 应用
./scripts/build.sh release --universal

# 一键打包 Universal .dmg、.zip 与 SHA256SUMS.txt
./scripts/package.sh 0.1.0
```

打包产物位于 `dist/release/` 目录。

---

## 开源协议

本项目基于 [MIT License](LICENSE) 开源。
