<div align="center">

<h1>FlClash Enhanced</h1>

<p><strong>安卓增强版</strong> — 非 App 进程走代理 · 代理分身软件 · LSPosed 隐藏 VPN · Root 开机自启动</p>

<p>
  <a href="https://github.com/hhhmb763-collab/FlClash-Enhanced/releases/latest"><img src="https://img.shields.io/github/v/release/hhhmb763-collab/FlClash-Enhanced?style=flat-square&label=Release&labelColor=1f2328&color=238636" alt="Latest Release" /></a>
  <a href="https://github.com/concord-net/FlClash"><img src="https://img.shields.io/badge/Upstream-concord-net%2FFlClash-0969da?style=flat-square&labelColor=1f2328" alt="Upstream" /></a>
  <img src="https://img.shields.io/badge/Android-arm64%20only-3ddc84?style=flat-square&labelColor=1f2328" alt="Android arm64 only" />
</p>

</div>

基于 [concord-net/FlClash](https://github.com/concord-net/FlClash) 的安卓增强版（当前基于上游版本见 [`.github/upstream-version.txt`](.github/upstream-version.txt)）。只构建**安卓 arm64 发布版 APK**，版本号从 0.0.1 开始，应用内更新检测指向本仓库。上游发布新版（含 pre 版本）后会自动适配、云端构建并发布新版。

包名：`io.github.hhhmb763collab.flclashenhanced`（与上游版可共存）

## 增强功能

### 非App进程走代理（Root）

位置：**增强工具 → 非App进程走代理（Root）**

安卓 VPN 只捕获 App 的流量，chroot Ubuntu 等非 App 进程用不了代理。开启后：

- 点启动时检测 root，没授权会提醒去 KernelSU / Magisk 开启，未授权不启动；
- 保留原 VPN，启动后用 root 把非 App 进程（uid 0-9999）的流量也路由进同一个 VPN，chroot 里即可走代理；
- 不开启则完全走原来的 VPN，不检测 root。

原理：`ip rule add priority 8000 uidrange 0-9999 lookup <VPN路由表>`，关闭代理时自动移除。没有另外的捕获引擎，VPN 和核心与上游一致。

验证（chroot 里，用国外站点测，国内站可能被规则直连）：

```bash
curl -s https://ipinfo.io/json
```

出口为代理节点 IP 即生效。使用前请关闭系统「私人 DNS」。

### 非App进程日志

位置：**增强工具 → 非App进程日志**

单独记录上面这个功能的开关、启动时开关状态、root 检测、路由添加/移除和脚本输出，不和核心日志混在一起。可复制全部、导出为 txt 文件、清空，方便排查问题。

### 代理 ColorOS 分身软件（Root）

位置：**访问控制**（分身软件与主应用分开显示，名称带「分身」）

ColorOS 应用分身跑在另一个用户（999，个别机型 10），主用户的 VPN 访问控制管不到分身，分身默认不走代理。本功能需要 root：

- 打开访问控制页时用 root 枚举分身软件并显示，可搜索、可勾选；没 root 授权时只显示主应用并在页面说明；
- 白名单模式：只代理勾选的分身；黑名单模式：代理所有分身、勾选的是排除；访问控制未开启（全局）：分身全部走代理，与主应用一致；
- 启动时按分身 uid 用 root 加策略路由进同一个 VPN（`priority 8001 iif lo uidrange <分身uid>-<分身uid>`），没 root 授权会弹窗提醒，不会静默直连；添加/移除/校验记录在「非App进程日志」；
- 改完勾选后重启 VPN 生效（首页重启提示即可）；全局/黑名单模式先打开一次访问控制页加载分身列表，之后启动会自动代理分身；
- 请求信息里分身请求显示为「包名（分身）」并带主应用图标，可按包名或「分身」搜索筛选；
- 分身流量另加防火墙放行链和 DNS 重定向（到 VPN DNS 198.18.0.2），避免 ColorOS 防火墙拦截分身进 TUN。

### LSPosed 隐藏 VPN（API 102）

本 App 同时是 LSPosed 模块（libxposed API 102）。在 LSPosed 里启用本模块并勾选作用域后，作用域 App 检测不到 VPN 开启，防止检测到开启 VPN；勾选后需重启目标 App。覆盖 Java 层常见检测（NetworkCapabilities 的 VPN 标记、网络类型、tun 网卡枚举等），native 层直接读 `/proc/net/dev` 的检测不在覆盖范围。

### Root 开机自启动

位置：**通用设置 → Root 开机自启动**（在原「开机启动」下面）

用 root 的 service.d 脚本开机自启动（KernelSU / Magisk / APatch 通用），优先级最高：等系统启动和首次解锁、等底层网络恢复后再启动，含软重启修复，连通性测试不通自动重启一次，诊断日志在 `/data/adb/service.d/flclash-enhanced.log`。

- 开启时检测 root，没授权会提醒去 KernelSU / Magisk 开启；
- 与原「开机启动」**二选一互斥**：开启这个会自动关闭那个，反之亦然；
- 关闭时自动移除 service.d 脚本。

## 安装与下载

前往 **[GitHub Releases](https://github.com/hhhmb763-collab/FlClash-Enhanced/releases/latest)** 下载最新版 arm64 版 APK 安装即可。仅支持 arm64 安卓设备；增强功能需要 root（KernelSU / Magisk / APatch）和 LSPosed（隐藏 VPN 功能）。

## 常见问题

- **chroot 出口还是本地 IP？** 先用国外站点测（如 ipinfo.io），国内站（如 cip.cc）可能被你的分流规则直连。再看「非App进程日志」里路由添加和校验结果，并确认系统「私人 DNS」已关闭。
- **开启功能时提示需要 root？** 在 KernelSU / Magisk 的超级用户列表中给 FlClash Enhanced 授权 root 后再开启/启动。
- **Root 开机自启动没生效？** 看 `/data/adb/service.d/flclash-enhanced.log`，里面有每一步的诊断和结论提示；没有这个文件说明脚本没被执行（检查 root 管理器是否启用 service.d）。
- **和上游 FlClash 的区别？** 只多了上面几个增强功能，其余与上游一致；只提供安卓 arm64 版，没有桌面端。

## 构建

云端构建（GitHub Actions）：推送 `v*` 标签即只构建安卓 arm64 发布版 APK 并自动发布 Release。构建使用工具缓存（Android NDK、Rust、Pub、Gradle、Go），后续构建直接命中缓存、无需重新下载。签名密钥只放在 GitHub Secrets，不进仓库。

本地构建需要 Flutter、Golang、Rust、Android NDK，入口为 `dart tool/package.dart android --arch arm64 --env stable`，产物在 `dist/`。

## 致谢与协议

- 上游：[concord-net/FlClash](https://github.com/concord-net/FlClash)
- 核心：[concord](https://github.com/concord-net/concord)（Mihomo 系）

本项目采用 [GPL-3.0 License](LICENSE) 开源协议。
