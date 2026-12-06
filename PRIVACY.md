# Privacy Policy / 隐私政策

Last updated: 2026-12-06

**TodoIsland** is a local-only macOS menu-bar / notch application. It runs entirely on your Mac and operates no backend servers, analytics, or telemetry.

## Data Accessed and Stored

1. **Google Tasks (`https://www.googleapis.com/auth/tasks`)** — Optional, only when you explicitly connect your Google Account:
   - **Access & Use**: Reads your task lists and incomplete tasks, and creates, edits, or marks tasks completed directly between your Mac and `tasks.googleapis.com`.
   - **Storage**: Your OAuth refresh token is stored solely in your local macOS Keychain (`app.todoisland.TodoIsland.google`) and deleted immediately when you click **Disconnect**. Task order and UI preferences are stored locally in macOS `UserDefaults`.
   - **Sharing**: Zero Google user data is transmitted to the developer or any third party.
2. **Apple Reminders & Local Permissions** — Accessed locally via macOS EventKit; optional Accessibility (frontmost window title) and Screen Recording (in-memory Vision OCR, never written to disk) stay strictly in local memory on your Mac.

## Google API Services User Data Policy

TodoIsland's use and transfer of information received from Google APIs adheres to the [Google API Services User Data Policy](https://developers.google.com/terms/api-services-user-data-policy), including the Limited Use requirements.

---

**TodoIsland** 是纯本地运行的 macOS 刘海待办应用，无任何后端服务器、统计或遥测：

- **Google Tasks 数据**：仅在你主动授权连接后，由你的 Mac 直接请求 `tasks.googleapis.com` 读取、新增、编辑或完成待办；OAuth 刷新令牌只保存在本机 macOS 钥匙串（点击“断开连接”即刻删除），不经过、不上传任何第三方或开发者服务器。
- **提醒事项与活动识别**：Apple 提醒事项通过本机 EventKit 读取；前台窗口标题与可选的屏幕 OCR 文字仅在内存中用于本机关键词匹配，不落盘、不外发。

Contact / 联系：通过 [GitHub Issues](https://github.com/cynicalight/todo-island/issues) 反馈。
