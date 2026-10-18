# MacKit Mac App Store / TestFlight · 2026-10-18

状态：**本地沙盒版完成；等 ASC 记录，尚未上传 TestFlight。**

本轮 task：`chapter-task:659a55c97fc44130ae773f2e16d27828`。工作副本 `/Users/tianli/Library/Caches/chapter/worktrees/fix-659a55c9`，分支 `chapter/fix-659a55c9`，基于 `a62f9881147c`。范围仅为新增 `store/`、忽略生成的 Xcode 工程及本交接；没有修改下载版源码、构建/安装入口或原工作区。完成本地提交后，由 Chapter 合回 main 并负责推送、远端回读及缺失阶段接续。

写入前复用 Chapter 的 `--pid 84819 --session chapter-task:659a55c97fc44130ae773f2e16d27828` 做 claims check，未另开或释放声明。开工时分支工作树/暂存为空，本轮差异与新增文件均为本轮产物；提交守卫提示的持有者正是这条已授权复用的 Chapter 声明，特在此告知接续者。

## 工程、版本与权限

- `store/project.yml`：xcodegen、macOS 14+、arm64、bundle ID `cyou.tianli.mackit`、team `B9LJH93LA4`、自动签名、`APP_STORE` 编译条件。
- 营销版本 `0.3.7` 与根目录 `VERSION` 一致。本地验收 build 为 `1`；**这不是已上传的 ASC build 号**，正式上传号交共享脚本实时读取 ASC 后分配。
- 共用原 `macos/Sources/Models.swift` 的快捷键模型。`resources.py` 从原 `data/keys.json`、`profiles/` 和 `mackit.cli.EDIT` 对应配置生成 923 条快捷键、17 个模板，以及许可证/第三方说明。生成物只作为 JSON 参考数据，不执行其中脚本。
- 使用正式 `icon/AppIcon.png` 生成 10 张 Mac PNG，保留原透明边缘；不创建新品牌图标。

源 entitlement 只有两项：

| Entitlement | 用途 |
| --- | --- |
| `com.apple.security.app-sandbox` | 启用真实 App Sandbox |
| `com.apple.security.files.user-selected.read-write` | 系统文件面板选择的配置文件导入与导出 |

没有 temporary-exception、网络、辅助功能、跨 App 偏好、iCloud 或后台服务权限。文件选择权限口径参考 [Apple App Sandbox entitlement 文档](https://developer.apple.com/library/archive/documentation/Miscellaneous/Reference/EntitlementKeyReference/Chapters/EnablingAppSandbox.html)。本地临时签名验证包由 Xcode 额外注入开发用 `get-task-allow`；实际签名权限已记录在 `store/verification/build.json`，没有把它添加到源 entitlement。正式 TestFlight 签名/导出尚未执行。

## 相对下载版的差异

| 功能 | 本轮沙盒包 |
| --- | --- |
| 快捷键 | 保留内置目录搜索、预设/组件筛选、高级键位；不读取本机个人覆盖或 Keyboard Maestro |
| 配置文件 | 查看原版内置模板、编辑、容器内自动保存草稿、重开、恢复内置模板；导入/导出通过系统文件面板 |
| 配置生效 | 不安装或回滚真实配置；导出单文件可能依赖同组件其他文件，界面明确说明不会自动安装 |
| 软件与系统 | 不提供 Homebrew/依赖安装、窗口服务启停、修改其他 App 语言 |
| CLI 与更新 | 不打包 Python 引擎、CLI 软链或自带更新器；更新交 TestFlight / App Store 客户端 |
| 同步 | 不同步云端；草稿仅存此 App 容器的 Application Support |

首页与“版本与说明”均展示能力范围。无需登录，无账号或联网服务。没有将不可用的安装按钮保留为假成功入口。

实测签名沙盒中，真实用户 `.config` 读取被拒（Cocoa error 257），可写性检查也为 false；原样本所依赖的默认跨目录读写路径不能直接沿用。这一结果只证明默认访问边界，没有声称通过用户授权文件夹也永远无法实现。

## 验证结果与覆盖

- Xcode `27.1 / 27A9275`，直接 `xcodebuild build` **通过**。使用共享 `sim_lane.BuildSlot`，没有加严格开机/测量锁，也没有使用会剥离沙盒权限的 `sim_lane.build(mac)`。
- 本地命令：`xcodebuild -project store/MacKit.xcodeproj -scheme MacKit -configuration Release -derivedDataPath build/store CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual MACKIT_STORE_PYTHON=/Users/tianli/Dev/.venv/bin/python3 build`，由 BuildSlot 包裹。工程默认自动签名不变，命令只对本地验收覆盖临时签名。
- `store/check.sh`、共享 `spec_lint.py store`、三个 plist 格式检查 **通过**。系统 Python 3.9 的资源生成也通过。
- `codesign --verify --deep --strict` **通过**；签名包实际有 App Sandbox 与用户选择文件权限，包内 Mach-O 只有 `Contents/MacOS/MacKit`。
- 生产沙盒界面 `--ui-self-test`：**24/24 通过**。覆盖原目录和筛选逻辑、模板读取、草稿保存/重开/恢复、损坏草稿保护、UTF-8 导出读回/导入、真实沙盒边界，以及三个页面的离屏渲染、尺寸、非透明图、关闭与不激活验证。
- 原数据相关回归：`pytest -n auto tests/test_localkeys.py tests/test_gui.py -q`，**10 passed**。
- 目视检查三个实际页面；页面切换使用可见的分段导航。离屏运行不上屏、不抢焦点、不进入 Dock，没有写生产草稿或安装真实配置。
- **未覆盖**真实系统文件面板授予访问的操作、TestFlight 客户端安装及正式分发签名；自检的导入/导出只证明容器内实际读写与相应序列化，不冒充用户文件授权验收。没有运行下载版完整构建或全量系统安装测试，下载版实现没有改动。

持久证据：`store/verification/build.json`、`self-test.json`、`asc-record-check.json` 与三张 `store-*.png`。本地包：`build/store/Build/Products/Release/MacKit.app`；构建日志 `build/store-build.log`。构建目录为忽略的本机产物，Chapter 合回后应按工程重新归档。

## ASC 回读与接续

首次检查及完成后的最终检查均没有记录。最终 `2026-10-18 15:46:09 +08:00`，`asc.py apps` 返回 0、无 stderr，按 `cyou.tianli.mackit` 匹配为空；完整本轮摘要在 `store/verification/asc-record-check.json`。

另读取指定建记录轮次 `chapter/handoffs/mas-app-records-20261018/output/result.json`：该包名记录为 `create_submitted: false`、`failure_stage: open_create_form`。该轮记载共享 Chrome 的 ASC 列表空白，未取得创建表单；这只是该轮证据，本轮没有自行进入网页建记录。

因此按用户第 3 步停止：**等 ASC 记录**。上传 build 号：无。ASC `VALID`：未取得。内部组关联：未执行。没有提交商店审核、Beta 外测审核，也没有修改价格或协议。

Chapter 合回本轮提交、ASC 记录存在后，执行唯一入口：

```sh
chapter store testflight --app mackit --platform macos --json
/Users/tianli/Dev/.venv/bin/python3 /Users/tianli/Dev/tools/dev/lib/tools/macapp/ios/asc.py builds cyou.tianli.mackit --platform macos
```

共享上传脚本负责实时 build 号、正式归档/上传、等待 VALID 与加入内部组。接续者需回读实际 build 与内测组再宣告 TestFlight 完成；非零先回读，不盲重传。

重要选源限制：当前 `chapter/engine/store_stage.py:testflight` 只读正式组件 `app['repo']`，不读 cwd，也无 worktree/source override；macos 在该正式 repo 中选择 `store/`。**不要在本独立工作副本直接调用真实上传而误归档原仓另一轮源码**。先由 Chapter 合回，再使用上面的固定命令。本轮没有改 Chapter 上传器或正式登记；没有推送，推送由 Chapter 接续，不属于本轮受阻项。
