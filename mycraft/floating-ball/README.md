# Codex 余量球

一个轻量的 Windows 桌面悬浮球，用于显示 Codex 滚动 7 天额度的剩余百分比。

## 启动

双击 `Launch Codex Usage Ball.vbs`。

程序使用 Windows 自带的 PowerShell 和 WPF，无需安装依赖。重复启动不会创建多个悬浮球。

## 操作

- 拖动：移动悬浮球；松开后自动吸附左右边缘并保存位置。
- 单击：展开或收起额度详情。
- 右键：立即刷新、启用或关闭开机启动、退出。
- 颜色：剩余 30% 及以上为绿色，10%–29% 为橙色，低于 10% 为红色。

## 数据与隐私

程序每 15 秒检查 `%USERPROFILE%\.codex\sessions` 中的 Codex 会话日志，只解析主 Codex 套餐（`limit_id=codex`）的 `rate_limits` 7 天窗口字段，忽略其他功能或模型的独立额度桶，并按额度事件自身的时间戳选择最新快照。它不会联网，也不会展示对话内容。

额度快照通常在 Codex 完成新活动后更新。如果悬浮球显示 `--`，请先在 Codex 中完成一次任务，然后右键选择“立即刷新”。

## 文件位置

窗口位置设置保存在：

`%LOCALAPPDATA%\CodexUsageBall\settings.json`

开机启动通过当前用户的 Windows“启动”文件夹实现，可随时在右键菜单中关闭。
