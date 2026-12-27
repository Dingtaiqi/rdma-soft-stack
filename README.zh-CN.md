<!-- SPDX-License-Identifier: MIT OR Apache-2.0 -->
# Windows RDMA 软件栈

[English](README.md) · [F5 实测](evidence/demo.md) · [各组件证据](evidence/components.md)

一台 Windows x64 电脑即可完成文件命名空间的 NVMe-oF 验证，无需 RDMA 网卡。两个用户态进程通过 SoftND 建立 NDv2 连接，写入 **128 MiB**、刷盘、读回，再核对四份 SHA-256。全程使用新建普通文件。物理磁盘、系统 Provider 注册和存储驱动配置均保持原状。

## 10 分钟体验

**使用手动工作流产物时**，请按[离线解包指南](docs/offline.md)校验两个 ZIP，并使用同次构建的 `softnd-demo.json`。下列步骤适用于本次实测的二进制文件。

1. 在本仓库根目录打开 64 位 PowerShell 5.1 或更高版本。选择一个可写的本地目录，为临时文件预留 128 MiB，另留日志空间。两个进程共用当前登录会话，无需管理员权限。
2. 将 `softnd.dll`、`nd-transport.exe` 和 `f5-target.exe` 放在 `bin` 中，或用 `-ProgramDirectory` 指定可信的现有目录。两个程序都要启用 `softnd` 功能。审阅包的 `rust\msvc` 存放 MSVC 目标，`rust` 存放 GNU 目标。需要自行编译时见[构建方法](evidence/demo.md#build)。
3. 使用本次验证的 MSVC 文件时运行以下命令。GNU 版换用 `windows-x64-gnu.json`。每次选择新的结果目录。

```powershell
.\scripts\try-softnd.ps1 -ProgramDirectory .\bin -ManifestPath .\manifests\windows-x64-msvc.json -OutputDirectory .\results
```

清单记录本次三个文件的确切哈希。可信的自行编译版本可能有不同哈希，这时可省略 `-ManifestPath`，实际哈希仍会写入日志。脚本先验证双栈枚举，再等待 `127.0.0.1` 上的目标就绪，最后启动主机进程。快速检查可用 `-MiB 1`。端口被占用时可以加 `-Port 31686` 或选择其他可用的 SoftND 端口。

**如何判断成功**　查看 `demo.log` 和 `summary.csv`。默认负载应为 2,048 次写、两次刷盘和 2,048 次读。写前、读回、服务端关闭后的文件及 PowerShell `Get-FileHash` 必须给出相同 SHA-256。脚本删除临时镜像后才写结果 CSV。端口占用、加载错误、数据不一致都会令命令失败。超时处理只针对本次启动的子进程。

## 各层如何连接

```mermaid
flowchart TB
  A["nvmeof-windows-nd · Rust F5 / ND 传输"] --> L["softnd-loader 与 nd2-sys"]
  C["nvmeof-windows-nd · C++ 套件"] --> S["ndutil_softnd.c"]
  F["rdmaio · Release-SoftND"] --> S
  L --> N["SoftND V4 · NDv2 COM Provider"]
  S --> N
  N --> M["同会话共享映射与 IOCP"]
  N -. "跨主机后端设计提案" .-> V["Softverbs V4 · SRD2"]
  V --> T["SHM / UDP / TCP / Windows RIO"]
  A --> D["新建 128 MiB 文件命名空间"]
```

实线表示已有路径。虚线仍需扩展对端协议。当前 SoftND 使用同会话共享内存。Softverbs 独立提供 SRD2 传输及 C99 接口。软件回环数据不能外推为物理 RoCE 吞吐。请只在双方可信的环境使用。

| 项目 | 当前可用能力 | 证据和边界 |
| --- | --- | --- |
| softverbs | Rust 与 C99 软件动词 | [Windows 四种传输](evidence/components.md#softverbs)。RC 适配仅提供源码兼容子集 |
| softnd | 本地 NDv2、C 兼容层、Rust 加载器和 ABI | [COM、心跳、大页和布局验证](evidence/components.md#softnd)。本机实际使用普通页 |
| nvmeof-windows-nd | 真实 NDv2 收发和有界 Rust F5 | [三轮实测](evidence/demo.md#results)。不涉及内核驱动或磁盘挂载 |
| rdmaio | SoftND 配置下传文件和共享内存 | [文件边界与重连](evidence/components.md#rdmaio)。本轮不含 GUI |
| 历史硬件 | ConnectX-3 Pro 双物理端口通过线缆直连 | [先前硬件记录](evidence/components.md#hardware)使用同一主机，尚无双机 SoftND 实测结论 |

## 可选的发行文件下载

NVMe-oF 仓库的 `c2fe85e` 工作流支持两种交付方式。选择 `softnd_e2e` 后，留空 `softnd_release_tag` 只保留本次构建的附件。维护者明确填写全新版本标签时，才会在通过测试与包校验后申请发布。只有发布版 `softnd-demo.json` 含有三个配套的下载地址。请从可信发行版取得对应清单，以下示例将其命名为 `my-release.json`。

本地模式无需联网。若已发布三个独立的 Windows x64 二进制，可用可信的本地 JSON 清单为每项加入 HTTPS `url` 和另行核对的 SHA-256。请保留 [MSVC 示例](manifests/windows-x64-msvc.json)或 [GNU 示例](manifests/windows-x64-gnu.json)中的三个文件名。示例不预设任何托管地址。若仅有可信 ZIP 包，请先解压到全新目录并使用本地模式，保留同包的 DLL。

```powershell
.\scripts\try-softnd.ps1 -ManifestPath .\my-release.json -Download -OutputDirectory .\release-results
```

只有明确指定 `-Download` 才会请求远端文件。下载目录位于新建结果目录内，启动前逐项核验哈希，不匹配的下载会被丢弃。远端下载和托管发布流程本轮均**未运行**。

## 维护与许可

运行 `python -B tests/check_package.py` 可离线检查已有结果和清单。[手动工作流](.github/workflows/package.yml)只打包本仓库。留空标签时只产生工作流附件，显式指定全新 `v主版本.次版本.修订号` 时请求发布。包内有文档、脚本、清单和证据。程序来自对应组件的构建结果。

本仓库原创文件可选 [MIT](LICENSE-MIT) 或 [Apache-2.0](LICENSE-APACHE)。各组件仍遵循自身的许可证。
