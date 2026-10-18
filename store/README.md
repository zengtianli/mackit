# MacKit Mac 沙盒内测版

本 target 共用下载版的 `Models.swift`、`data/keys.json`、预设与原配置文件。`APP_STORE` 只编译 `store/Sources` 的沙盒界面，下载版构建入口不变。资源由 `resources.py` 从原配置生成，不维护第二份配置源。

可用：快捷键搜索、Developer/Tianli 预设与组件筛选、配置模板查看和编辑、沙盒内草稿自动保存/重开/恢复、通过系统文件面板导入和导出。内置许可证与第三方说明随包携带。

当前包不提供配置安装/回滚、CLI 链接、Homebrew/依赖安装、窗口服务控制、修改其他 App 语言、读取个人键位或自带更新器。导出单文件可能依赖同组件其他配置，导出不自动安装。界面首页和版本说明均展示限制。

## 构建与验收

```sh
cd /绝对工作副本/store
xcodegen generate
bash check.sh
```

`xcodebuild -project MacKit.xcodeproj -scheme MacKit -configuration Release -derivedDataPath ../build/store build` 必须在共享 `sim_lane.BuildSlot` 中执行，保留工程的 sandbox entitlement；不要使用会剥离权限的 `sim_lane.build(mac)`。本机验收可覆盖 `CODE_SIGN_IDENTITY=-`、`CODE_SIGN_STYLE=Manual` 做临时签名，不改工程的自动签名配置。

直接运行构建包 `Contents/MacOS/MacKit --ui-self-test`，以禁止激活的模式离屏验证原数据检索、草稿持久化/损坏文件保护、导出导入序列化和三个生产页面；JSON 会给出截图和临时目录。不会修改生产草稿或真实配置。真实系统文件面板授权与 TestFlight 安装不在此自检覆盖范围。

## 权限与发布

只有 `com.apple.security.app-sandbox` 和 `com.apple.security.files.user-selected.read-write`；后者供系统面板选择的文件导入/导出。没有网络、iCloud、辅助功能、跨 App 偏好或 temporary-exception 权限。

上传仅用 `chapter store testflight --app mackit --platform macos --json`，由共享脚本取 build 号、归档、上传并加内部测试组；不提交商店审核或 Beta 外测审核。上传前须确认 ASC 已有 `cyou.tianli.mackit` 记录。

当前 Chapter 上传器只读取组件正式 repo 登记，不接受 worktree 源路径；独立工作副本应先由 Chapter 合回，再从正式入口上传，不能从此处误把原仓当作当前源码。
