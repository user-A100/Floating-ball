# Floating Ball

Windows 桌面上的 Codex 余量悬浮球，用圆环和百分比显示滚动 7 天额度的剩余用量。

## 获取与运行

应用包位于 [`mycraft/floating-ball`](mycraft/floating-ball)。下载该目录后，双击 `Launch Codex Usage Ball.vbs` 即可启动。

它使用 Windows 自带的 PowerShell 与 WPF，无需安装额外运行库，也不会联网。额度数据来自当前用户本机的 `%USERPROFILE%\.codex\sessions`，程序只解析会话日志中的 `rate_limits` 额度快照。

详细操作、隐私说明及数据更新时间请参阅包内的 [README](mycraft/floating-ball/README.md)。

## 功能

- 显示 Codex 滚动 7 天额度的剩余百分比与重置时间
- 支持拖动、左右吸边、位置记忆和多显示器
- 根据剩余额度显示绿色、橙色或红色状态
- 单击展开详情，右键立即刷新、管理开机启动或退出
- 每 15 秒检查本地额度快照，不读取或展示对话正文

