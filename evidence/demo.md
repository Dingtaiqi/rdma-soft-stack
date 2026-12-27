<!-- SPDX-License-Identifier: MIT OR Apache-2.0 -->
# F5 loopback evidence · F5 回环证据

**Scope / 范围**　One Windows 11 x64 workstation, build 26300. Both processes were in the same login session. The target opened a new regular file. No physical volume, system disk mount, driver installation or external network link was involved. 本轮测试用同一台电脑上的两个用户态进程完成文件读写，不代表物理网卡或块设备性能。

## Build

These revisions identify the files used for the recorded measurements. The component checkouts can be prepared offline from local Git objects. Preserve each repository's lock file. Do not combine older tools with another major mapping revision.

| Input | Revision |
| --- | --- |
| Demo entry point | `1570f18c3dbbe2d11a6ebfbe14860e14abb6cf99` |
| NVMe-oF Rust consumers | `0ad464fe66561217127da5cc07e345933bacd4b0` |
| SoftND archive used for the Rust dependency graph | `26d2003216d485382e53dd225c40c15903b94e80` |
| Shared ABI and Rust loader changes | `aba2b89` and `c8cd2e8` in SoftND |
| Original V4 DLL in the measured folders | SHA-256 `1ab52fb92069d68800fcc51762af0f4d25340620e7dec13a4b3e646579a4fb1e` |

The measured DLL was built for `x86_64-pc-windows-gnu`. The consumers used Rust 1.100.0 for the MSVC target and 1.100.1 for GNU. Exact file digests are in the [MSVC manifest](../manifests/windows-x64-msvc.json) and [GNU manifest](../manifests/windows-x64-gnu.json). The component binaries remain separate from this demo repository.

To build from preinstalled targets and cached dependencies, open a developer shell at the root of `nvmeof-windows-nd` with an adjacent `softnd-rs` checkout. Run the following in a clean build directory. The examples use the source tree's default Cargo target directories. If you select a different target directory, collect the files from that directory instead.

```powershell
$env:CARGO_NET_OFFLINE = 'true'
$env:CARGO_BUILD_JOBS = '2'
$env:SOFTND_ROOT = (Resolve-Path ..\softnd-rs).Path
$gnu = 'x86_64-pc-windows-gnu'
$abi = 'x86_64-pc-windows-msvc'
cargo build --manifest-path "$env:SOFTND_ROOT\Cargo.toml" --offline --locked --release --target $gnu -p softnd --lib
cargo build --manifest-path rust/nd-transport/Cargo.toml --offline --locked --release --target $abi --features softnd
cargo build --manifest-path rust/f5-target/Cargo.toml --offline --locked --release --target $abi --features softnd
$bin = (New-Item -ItemType Directory .\demo-bin).FullName
Copy-Item "$env:SOFTND_ROOT\target\$gnu\release\softnd.dll" $bin
Copy-Item ".\rust\nd-transport\target\$abi\release\nd-transport.exe" $bin
Copy-Item ".\rust\f5-target\target\$abi\release\f5-target.exe" $bin
```

For GNU consumers set `$abi = $gnu`. Rebuilding can change binary hashes. Run the demo against the trusted new folder with `-ProgramDirectory $bin` and omit the reference manifest unless every digest matches.

本机已有配套程序时可跳过编译。每个清单只匹配对应的一组三个二进制文件。脚本会把子进程的 `SOFTND_DLL` 指向这份 DLL，不覆盖父进程的设置。

## Results

The following commands reproduce the workload from this checkout. For the third line use Windows PowerShell 5.1. The observed script was read into memory from the build repository. Its SHA-256 is `cf56c35042938718f748da40ee6651966701c39a631a5ee5719fdff451cbb708`. The three runs reused port 31686 sequentially.

```powershell
.\scripts\try-softnd.ps1 -ProgramDirectory .\bin\msvc -ManifestPath .\manifests\windows-x64-msvc.json -OutputDirectory .\results\msvc -Port 31686
.\scripts\try-softnd.ps1 -ProgramDirectory .\bin\gnu -ManifestPath .\manifests\windows-x64-gnu.json -OutputDirectory .\results\gnu -Port 31686
.\scripts\try-softnd.ps1 -ProgramDirectory .\bin\msvc -ManifestPath .\manifests\windows-x64-msvc.json -OutputDirectory .\results\powershell51 -Port 31686
```

| PowerShell | Consumer target | WRITE phase (µs) | First FLUSH (µs) | READ phase (µs) | Time to verified receipt (ms) |
| --- | --- | ---: | ---: | ---: | ---: |
| 7.7.0 | MSVC | 137,002 | 41,603 | 114,594 | 1,187 |
| 7.7.0 | GNU | 107,811 | 38,401 | 105,421 | 1,088 |
| 5.1 | MSVC | 145,277 | 42,009 | 126,363 | 1,139 |

Each row is one observation. Transfer timers exclude connection setup, data generation, hashing and the final drain. The elapsed measurement includes binary hashing, discovery, both F5 processes and the independent hash. It excludes obtaining the script, prebuilt binaries and final report cleanup. It is not a compiler comparison.

每轮使用 64 KiB 分块，1 条管理队列和 1 条 I/O 队列。主机向设备写时，目标从主机窗口发起 ND Read。主机读回时，目标向窗口发起 ND Write。两次 Fabrics Connect 和一次 Identify 共使用另外三个窗口。因此 4,099 个窗口对应 2,050 次 RDMA Read 和 2,049 次 RDMA Write。第一次 FLUSH 位于写完后，第二次在读回后辅助有序关闭。整个过程在普通文件命名空间内完成。

The host's original buffer, the readback buffer, the file reopened by the target and PowerShell's independent file check agreed in all three runs. The script removed the disposable image in each case.

```text
PASS SoftND F5 128 MiB, 2048 WRITE, 2 FLUSH, 2048 READ, SHA-256 0f038799d0ab4d1b157a3cc1180ed2dd8d4af7cf49bf69f2dbc941ac29cfcc0a
```

[Full process output](loopback.log) · [Counters and all four digests](loopback.csv) · [Offline checks](../tests/check_package.py)

Four additional preflight cases rejected an incorrect hash, an existing results folder, a missing local artifact and simultaneous download and local-directory options. The failed hash and missing-file runs had no child start record. 未使用任何在线下载、发布或远程执行工作流。
