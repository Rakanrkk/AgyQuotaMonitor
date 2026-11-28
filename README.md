# AgyQuotaMonitor

原生 macOS SwiftUI 菜单栏应用，通过本地 `agy` `statusLine` 协议被动接收多账号额度快照，并增量统计 Orca 与 Antigravity 桌面端本地会话 Token 用量。

仓库：https://github.com/Rakanrkk/AgyQuotaMonitor

## 功能特性

- **菜单栏纯圆环（无文字）**：4 款矢量圆环可在设置页实时切换，5h（天青蓝系）与 7d（靛紫蓝系）双色区分，自动跟随当前登录 / 最新调用账号，也可手动固定账号：
  - **E · 上下分裂圆环（默认）**：上半 5h、下半 7d，从右往左消耗，接缝处柔和色带过渡
  - **B · 270° 开口表盘环**：单表盘环展示当前更紧缺的周期
  - **C · 并排双小环**：左环 5h、右环 7d 独立显示
  - **D · 圆环 + 底部微条**：上环 5h、下方视觉等重微条 7d
- **多账号额度卡片**：按 `email` 自动归档平铺多张账号卡片，拆分为 **Gemini** 与 **Claude / GPT** 两组 `5h` / `7d` 蓝色渐变进度条，带 **Pace 时间进度刻度线**、重置倒计时、满额待机识别与账号自定义别名。
- **进程内 Headless 刷新**：应用内嵌 PTY 以 headless 方式拉起 `agy` 获取额度快照，无需打开终端窗口；对话产生新用量后事件驱动自动刷新（带防抖与冷却）。
- **二级「用量」面板**：增量扫描本地 `transcript.jsonl`，统计 5 小时、今日与 7 天的调用次数、Token 构成与缓存命中率。
- **statusLine 采集器**：接管 `~/.gemini/antigravity-cli/settings.json` 的 `statusLine`，默认只落盘快照不透传；可在设置页开启透传原有上游命令，或一键还原原配置。

## 系统要求

- macOS 14.0 或更高版本
- 已安装 `agy` CLI（Antigravity CLI）

## 安装

### GitHub Releases

1. 从 [Releases](https://github.com/Rakanrkk/AgyQuotaMonitor/releases) 下载 `.zip`，解压得到 `AgyQuotaMonitor.app`，拖入 `/Applications`。
2. 首次打开如提示无法验证开发者，执行：
   ```bash
   xattr -cr /Applications/AgyQuotaMonitor.app
   ```

### 从源码构建

```bash
git clone https://github.com/Rakanrkk/AgyQuotaMonitor.git
cd AgyQuotaMonitor
./scripts/build-app.sh                                  # 编译并安装到 /Applications/AgyQuotaMonitor.app
./scripts/build-app.sh --universal                      # 编译 arm64 + x86_64 Universal 二进制
./scripts/build-app.sh --no-install --zip dist/AgyQuotaMonitor.zip   # 只组装打包，不覆盖安装
APP_VERSION=1.2.0 APP_BUILD=5 ./scripts/build-app.sh    # 自定义 Bundle 版本号
```

安装后接入采集器并启动：

```bash
/Applications/AgyQuotaMonitor.app/Contents/Helpers/agy-quota-statusline --install
open /Applications/AgyQuotaMonitor.app
```

## 常用 CLI 命令

- **接入采集器**（自动备份并改写 `~/.gemini/antigravity-cli/settings.json`）：
  ```bash
  agy-quota-statusline --install
  ```
- **刷新一次额度快照**：
  ```bash
  agy-quota-statusline --refresh
  ```
- **本地自检**（活跃账号、各账号四桶额度、近 5 小时 / 7 天用量统计）：
  ```bash
  agy-quota-statusline --self-check
  ```
- **还原原上游 statusLine 配置**：
  ```bash
  agy-quota-statusline --restore
  ```

`--install` 未显式指定路径时优先使用当前可执行文件自身位置，把 `agy-quota-statusline` 放在任意目录（如 `~/Applications`）也能一键安装。

## 数据存储

- 应用数据目录：`~/Library/Application Support/AgyQuotaMonitor/`
  - `official-quota.json`：各账号额度快照
  - `quota-history.jsonl`：历史用量
  - `config.json`：应用配置
  - `alert-state.json`：提醒状态
  - 可用环境变量 `AGY_QUOTA_DATA_DIR` 重定向
- 改写 `~/.gemini/antigravity-cli/settings.json` 前会生成 `settings.json.bak-agy-quota-<时间戳>` 备份。
- 登录自启动写入 `~/Library/LaunchAgents/io.github.rakanrkk.agy-quota-monitor.plist`。

## License

[MIT](LICENSE)
