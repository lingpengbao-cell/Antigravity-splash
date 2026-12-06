# v3.1.0 启动性能与实机验收

## 已测样本

在 Apple M5 MacBook Air（32 GB、内建 Retina 屏、macOS 27.2.1）上，使用隔离的数据目录运行 20 次 `pulse-dots` 精简模式预览。测试通过模拟就绪信号和 8 倍播放速率缩短退场时间。

| 样本 | P50 | P95 |
| --- | ---: | ---: |
| 预览窗口启动至首帧（20 次） | 267.5 ms | 293 ms |

同一环境下验证了脚本抛错后的基础动画兜底、连续两次失败后的隔离、修改动画内容后自动恢复、首帧超时和资源越界访问返回 HTTP 403。用 `python3 tools/test-macos-runtime.py <AntigravitySplash.app>` 可复测。

补充故障测试中，连续五次在兜底动画播放期间出现宿主超时，均未增加原动画包的隔离计数。缺失运行时入口 HTML 时，WKWebView 以 `nav-failed` 退场，释放输入后在 300ms 内完成，每次退出仅产生一条记录。模拟单实例锁无法打开时，隔离的 AppKit 测试宿主正常获得焦点，覆盖层未显示。另在只读配置目录中验证了 MCP 返回写入错误且原配置字节保持一致。

Windows x64 启动器在 Mono 中验证了配置指向缺失宿主时返回失败、记录错误路径并跳过覆盖层。相同测试已接入 Windows CI。

## 宿主可交互时间

Windows 和 macOS 的 Antigravity 实机对照数据待采集。分别在同一设备上交替采集关闭及开启覆盖层的冷启动和热启动，每组至少 20 次。开启覆盖层的热启动将 `coldStartOnly` 设为 `false`。固定宿主版本、工程、显示设置和电源模式。每次用同一输入动作，从发起启动计时到 Antigravity 编辑器首次接受输入。预览首帧和窗口探测就绪对应不同事件，单独记录。

将实测结果按 `startup,overlay,interactiveMs` 三列写入 CSV。前两列分别使用 `cold` 或 `warm`、`off` 或 `on`。使用 `python3 tools/measure-startup.py measurements.csv --warn-delta-ms <毫秒阈值>` 输出分组 P50、P95 及覆盖层带来的 P95 增量。回归告警阈值在首轮双端对照后锁定。

`runs.jsonl` 使用单调时钟记录 `hostLaunchMs`、`webviewReadyMs`、`firstFrameMs`、`appReadyMs`、`clickThroughMs` 和 `durationMs`。值 `-1` 表示本次运行未观察到该事件。可结合 `exitReason` 定位早退原因，用 `avgFrameMs` 核验 8ms 帧耗目标。

## 硬件验收

- Windows 10/11 x64 实测 WebView2 启动、导航和渲染故障退场。主屏 150%、左侧副屏 100% 时测量窗口四边贴合误差和宿主焦点。
- macOS 补测最低支持版本和 Intel、外屏拔插、Retina 与刘海全屏 Space。跟随窗口模式测量四边偏差，目标为 8pt 以内。
- 两端用 NVDA 或 VoiceOver 分别验证首帧前、等待、退场时的点击、Esc、Tab 和 Space。多轮预览记录句柄数与内存，检查长时泄漏。
