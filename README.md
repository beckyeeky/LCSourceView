# LCSourceView

LiveContainer 宿主侧的源浏览插件。适配基线为 nightly 3.8.14，部署目标为 iOS 15+、arm64。

## 安装

1. 下载[最新正式版 LCSourceView.dylib](https://github.com/beckyeeky/LCSourceView/releases/latest/download/LCSourceView.dylib)，在 LiveContainer「模块」的全局根目录导入，并使用模块页的签名操作重签。
2. 在「设置」底部连点版本号五次，进入开发者设置，打开「Load Tweaks to LiveContainer Itself」。
3. 完全退出并重新启动 LiveContainer，切到「源」。如果模块根目录中仅有这一个条目，3.8.14 的加载器会跳过加载。可在根目录新建一个空文件夹，再重启。
4. 浏览器左上角「原生」可切回宿主页面，「源浏览器」按钮可再次进入。要停用插件，可在模块页禁用它，再重启。

## 插件 dylib 更新

从「源 → 可更新 → 管理插件 dylib」进入，点「添加 dylib 订阅」填写 `owner/repo` 或粘贴 GitHub 链接。订阅会显示仓库最新正式 Release，并按附件名匹配原生「模块」页面的本地全局 dylib。需要管理共享副本或子文件夹时，在右上角「…」启用「检查共享目录和子文件夹」。TweakLoader 由 LiveContainer 管理。LCSourceView、LCGridLayout 和识别到的 LCFloatingMenu 会自动关联官方仓库。多个订阅匹配同一份模块时，可点模块手动选择仓库。仓库关联后，仍无法识别的本地版本可单独填写。

自动检查默认开启。打开 LiveContainer 或回到前台时会检查，到达间隔后会在前台继续检查，也可随时点「检查更新」。发现新版后可单独更新，或在「插件 dylib」中点「全部更新」。更新会核对 SHA-256 和 dylib 标识，用 LiveContainer 证书重签，经系统验证后覆盖原位置。看到成功提示后，完全退出并重启 LiveContainer。如果旧版自更新仍报 403，可从 GitHub Release 手动导入新版并重签一次。

打开「插件 dylib」或从后台返回时，会重新扫描所选目录。该页面停留在前台时，删除的文件也会自动从列表移除。

## 浏览与维护

- 首页按订阅列出源。点源浏览全部应用，下拉刷新。首页搜索跨源，源内搜索限定到当前源。在源内或「可更新」页，点右上角「…」可选择源内顺序、按名称或按更新时间排序。按更新时间会把每个源中最近发布的兼容版本排在前面，同一时间保留源内顺序，缺少有效日期的应用排在末尾。
- 应用行显示图标、版本和最多两行简介。点应用阅读完整介绍。「安装」将所选下载地址交给当前 LiveContainer 实例处理。
- 在「源 → 可更新」点「更新全部 App」，会按订阅顺序检查所有已安装 App，即使正在搜索也更新完整列表。同一包标识只下载一次，优先选择最高兼容版本；有多个旧副本时分别准备覆盖。点应用行的「更新」可只更新这一款。
- 要在浏览源时自动更新，在「可更新 → …」打开「自动更新全部 App」（默认关闭）。主 LiveContainer 会在源和本机应用检查完成后依次下载、核对 IPA 并按宿主设置处理签名。某个应用失败会显示原因，其他应用继续。
- 显示「待重启」后，完全退出并重启主 LiveContainer 一次，即可在原位置启用所有准备好的更新，沿用各副本的数据容器和设置。准备完成后已被移除或修改的安装会跳过。首次安装或在详情选择「宿主安装选项…」时仍可使用宿主安装页面。
- 打开源浏览器或回到前台时会检查当前 LiveContainer 的本地和共享 IPA，并按原始包标识匹配订阅。比较数字版本，同版本再比较构建号。隐藏应用沿用宿主的隐藏设置。
- 「＋」添加订阅。「管理」中可拖动排序、点行编辑本地名称和地址。添加或换址时会先获取并解析新源，检查失败后可继续使用旧订阅。仅修改别名时可离线保存。
- 新增、换址、移除在插件内立即生效。插件记录本次变更，下次加载插件时，在宿主首次读取订阅之前，将它们合并到当时的原生列表。需要将修改同步到原生列表时，请保持插件启用并完整重启一次。排序和别名保存在插件自己的偏好项中。
- 浏览时先显示可读缓存，再自动检查订阅。每个源的自动请求间隔至少 15 分钟，下拉可立即刷新。刷新失败时保留现有目录，并显示错误。插件缓存存于自身的 Caches/LCSourceView 目录。

## 构建与验证

每次推送后，[Build LCSourceView 工作流](https://github.com/beckyeeky/LCSourceView/actions/workflows/build.yml) 会在 macOS 上运行回归测试、编译插件并检查设备架构和签名。登录 GitHub，打开 **Actions → Build LCSourceView → 对应的成功运行 → Artifacts**，可直接下载 `LCSourceView.dylib`。运行摘要提供该文件的 SHA-256。

每次提交到 `main` 都发布正式版。提交时递增 `Sources/PluginRelease.h` 中的 `LCSV_PLUGIN_VERSION`，为该提交创建对应的版本标签（例如 `v1.0.1`），将 `main` 和标签一同推送。工作流核对标签、运行测试并构建，将通过检查的 dylib 附到 GitHub Release，供设备免登录下载和检查更新。

需要重新编译某个分支时，可在同一工作流页面选择 **Run workflow**。工作流使用临时签名，导入后的重签仍在 LiveContainer 内完成。

在安装 Xcode、iPhoneOS SDK 的 macOS 上运行：

```sh
./scripts/build.sh
./scripts/test.sh dist/LCSourceView.dylib
```

Linux 交叉编译可指定 `IOS_SDKROOT` 和 `LD64_LLD`，需要 Clang、Mach-O LLD 与 Python 3。构建产物写入 `dist/LCSourceView.dylib`。

回归用例覆盖 500 项大源、宽泛搜索、简介回退、相对地址、旧版本字段、异常条目、订阅变更合并及 IPA 版本匹配与更新判断。真机验收重点为切换标签、恢复原生、提示更新并交接安装，以及修改订阅并重启后的结果。

[宿主源页面和缓存格式](https://github.com/LiveContainer/LiveContainer/blob/b0f53e8934df325970e9b6ff52932a43b585c424/LiveContainerSwiftUI/Views/LCAltStoreSourcesView.swift) · [宿主启动顺序](https://github.com/LiveContainer/LiveContainer/blob/b0f53e8934df325970e9b6ff52932a43b585c424/LiveContainer/LCBootstrap.m#L935-L960) · [参考插件 LCGridLayout](https://github.com/Kan9e/LCGridLayout)

## 许可证

Copyright © 2026 beckyeeky。本项目采用 [GNU Affero General Public License v3.0（AGPL-3.0-only）](LICENSE)。
