<!-- SPDX-License-Identifier: MIT OR Apache-2.0 -->
# Component test records · 各组件验证记录

These are extracts from separate runs. Use the revision next to each command. The [demo](demo.md) uses only the SoftND DLL and two Rust executables. It requires no Softverbs service or rdmaio installation. 以下为各组件独立验收的摘要，脚本只启动 SoftND 与两个 Rust 程序。

## Softverbs

V4 production path `11dbe1c93368ab5eae7f9d7c6e05460363df3fde`. Concurrency tests and documentation are included in `349588d606dc6804b4eb1eec4667dd9f9fc8a24e`. Run in the release directory on Windows x64.

```powershell
foreach ($backend in 'shm','udp','rio','tcp') {
    .\soft-rdma-bench.exe inflight $backend 1000000 32 4194304 --small-bytes 64 --large-every 1024 --metrics-json
    if ($LASTEXITCODE) { throw "Failed $backend" }
}
```

For all four runs the JSON contained `iterations=1000000`, `large_pairs=367`, `small_pairs=374633`, `bytes=3128572160`, `credit_refills=500000`, `errors=0` and `verified=true`. This is one depth-32 QP per process pair, including 4 MiB transfers among smaller commands. The measured bench digest is `f30122ba72e2ddbe395e8483821b9158a675d149e45f72bf5bd70b7395e80a27`. Windows RIO, TCP and UDP were exercised on the same host. The SRD2 protocol needs cooperating trusted endpoints. No wire compatibility with a hardware RoCE device was tested.

这四组各一百万次操作的结果只说明 Softverbs 自己的传输路径。SoftND `5ef865e9b611cb9e7bd262b5643f13188fed2067` 的 `CROSSHOST.md` 描述了仍需实现的双向传输、窗口语义与远端连接管理。跨主机 SoftND 尚未进入本演示。

## SoftND

The final rerun with the demo DLL (`1ab52fb9…`) used the same command
lines below, plus `.\softnd-sdk-v4.exe --rounds 4096`. All 4,097 samples
including the initial baseline reported 80 handles and `unload=S_OK`.
See the SoftND repository at `5fb652c`, `conformance/softnd-v4.md`.
最终复测另有 36 组 KV 场景，完成 1,036,800 次提交，24 次单客户端故障期间其余客户端均完成计划请求。

For the existing NDv2 conformance suite use the SoftND `f7753fbe93416b0ab298b55eaf2ae981310e2175` binaries and the same DLL in both processes. The C++ SDK client is built against Microsoft ND2 headers. The release validation used `softnd.dll` digest `28a94c84018ab2b537398297562da574ffae70683c59ddfab54ba4095ace7cda`. The later loader test used the DLL pinned by this demo.

```powershell
.\softnd-sdk-v4.exe --rounds 256
.\softnd-sdk-v4.exe --kv
.\softnd-kv-bench.exe --clients 16 --iters 4096 --size 65536 --keys 4
```

Observed output included the following lines.

```text
Legacy exports and ordinals 1..4 verified
heartbeat independent stalls=6 handles=80->80 unload=S_OK
pages request=1 minimum=2097152 mr_large=0 mr_normal=2 mr_fallback=2 section_large=0 section_normal=1 section_fallback=1 handles=80->80
PASS SKV4 independent SDK peer + three Rust clients, 64 PUT/GET, 64 MW revocations, 128 stale denials
```

The 16-client KV workload without injected faults measured a median 11,759.58 QPS over three independent runs with 64 KiB values. The provider ran in one Windows login session. Large-page fallback was verified. A successful large-page allocation was **not observed**.

The Rust loader change is `c8cd2e853280eaec98a36333763e98fdd2ec1a9a`. With the SDK headers available locally, the shared ABI check at `d441063b02e280d5c5694b50145f2e1638676f29` used `python3 conformance/abi-check.py --sdk target/ndref`. The Windows command was `.\softnd-ping.exe --loader-check`.

```text
PASS x64 SDK/Rust COFF comparisons=447 interfaces=10 ND2_slots=91 constants=68 requests=6
PASS SoftND Rust loader RAII raw dual-stack lifetime concurrent=4x64 handles=73->73 unloaded=true
```

上面的 SDK 验收与本演示的 Rust 加载器测试来自不同版本。二者均在本机执行，硬件对照单列。C/C++ 调用方可以单独编译 `shim/ndutil_softnd.c`，Rust 程序由 `softnd-loader` 解析本地适配器。

## NVMe-oF

Rust consumer `0ad464fe66561217127da5cc07e345933bacd4b0`, Windows x64, GNU and MSVC targets. From the NVMe-oF checkout use `.\tests\nd-transport\softnd.ps1 -ProgramDirectory .\bin -OutputDirectory .\new-run -Port 31358 -MiB 128` with a fresh results folder. The dual-stack probe and five matched two-process Send/Receive cases completed at each target. Cases were 64 B, 4,096 B, 4,095 B, 65,536 B and 1 MiB. The following [three script runs](demo.md#results) repeated the NVMe readback on independent processes, and each reported 4,099 window grants. Neither TCP simulation flag was used.

## rdmaio

The executable revision was `b4f63b13282bb4b0fb7ace120324e93f05e30258`. The component report at `9305bc921ac98aff47a739290d09e4aff595c5cf` is `evidence/softnd-loopback-2026-12-27.md`. The original GUI and hardware configuration are separate from this test.

Run the command below from the rdmaio checkout. It uses the MinGW-w64 cross-build directory. For an existing MSBuild `Release-SoftND|x64` build set `-BinDir .\rdmaio\x64\Release-SoftND`. For a workflow ZIP, point `-BinDir` at the extracted folder containing `rdmaio.exe`, `rdma_transfer.dll`, `softnd.dll` and the four examples. Use `revision` from its `BUILD-INFO.log` in place of the measured revision below.

以下命令在 rdmaio 仓库根目录执行。MinGW 交叉编译输出到 `.\x64\Release-SoftND`，MSBuild 输出到 `.\rdmaio\x64\Release-SoftND`。使用工作流 ZIP 时，把 `-BinDir` 指向解压后包含七个程序文件的目录，将 `-Revision` 换成包内 `BUILD-INFO.log` 的 `revision`，并保留原配的两个 DLL。

```powershell
.\tests\run-softnd.ps1 -BinDir .\x64\Release-SoftND -ReportDir .\new-results -Repeats 3 -MemoryCycles 80 -Revision b4f63b13282bb4b0fb7ace120324e93f05e30258
```

```text
PASS destination conflict preserved original
PASS memory session reuses=80
PASS verified cases=63 repeats=3 memory_reuse=80 adapter=127.0.0.1 port=29047
```

The three rounds verified 45 pairs of file digests and included six process-loss cases. File sizes were 0 B, 1 B, 4,095 B, 1 MiB, 1 MiB + 1 B and 256 MiB. The 256 MiB file median was 843.289 MiB/s for Write and 788.351 MiB/s for Read. The Read observations ranged from 71.974 to 947.323 MiB/s. The timing includes file processing and completion receipts after negotiation, and excludes external hashing. 同端口额外复用 80 次。两方向共六次故障均由本轮测试进程执行，幸存方收到断链状态后可重新建连。

## Hardware

The historical NVMe-oF record `evidence/nd-transport-connectx3-2026-11-29.md` at `18f186f949f98e0ed6338bb408c8fb12515fff00` used one HP 544+FLR-QSFP ConnectX-3 Pro with two cabled physical ports on the same workstation. It reports 490 sessions and 3,304,861 measured DATA messages totaling 94,975,541,032 B. Its paired CSV can be checked at that revision from the NVMe-oF checkout.

```sh
git show 18f186f:evidence/nd-transport-connectx3-2026-11-29.md
git show 18f186f:evidence/nd-transport-connectx3-2026-11-29.csv
```

历史数据来自实体双端口和同主机两个进程。本轮未复测物理网卡，也没有测试双机 SoftND、内核挂载或 WinUI。
