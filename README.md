<!-- SPDX-License-Identifier: MIT OR Apache-2.0 -->
# RDMA soft stack

[中文](README.zh-CN.md) · [Measured F5 sessions](evidence/demo.md) · [Component evidence](evidence/components.md)

Run a file-backed NVMe-oF session on one Windows x64 machine without an RDMA card. Two user-mode processes talk to the same SoftND provider. The host writes **128 MiB**, flushes, reads every block back and verifies four SHA-256 results. This test uses a fresh regular file. It leaves physical drives, the system provider list and the Windows storage driver configuration untouched.

## Ten-minute walkthrough

**Using manual workflow artifacts?** Follow the [offline package guide](docs/offline.md) to unpack both ZIPs and verify the matching `softnd-demo.json`. The steps below use the binaries from the recorded local tests.

1. Open **64-bit PowerShell 5.1 or later** in this checkout. Choose a writable directory on a local drive with at least 128 MiB available plus free space for logs. Both test processes run in the current login session. No elevation is required.
2. Put `softnd.dll`, `nd-transport.exe` and `f5-target.exe` together in `bin`, or point `-ProgramDirectory` at an existing trusted folder. The executables must be built with the `softnd` feature. A review bundle places the MSVC binaries in `rust\msvc` and the GNU binaries in `rust`. [Pinned build instructions](evidence/demo.md#build) are included.
3. For the measured MSVC artifacts run the following command. For the GNU artifacts switch the manifest name to `windows-x64-gnu.json`. Each invocation needs a new output folder.

```powershell
.\scripts\try-softnd.ps1 -ProgramDirectory .\bin -ManifestPath .\manifests\windows-x64-msvc.json -OutputDirectory .\results
```

The manifests pin the three measured files byte for byte. For trusted local rebuilds with different hashes omit `-ManifestPath`. The script still logs each actual hash. It first checks dual-stack discovery, waits for the target on `127.0.0.1`, then runs the host. A 1 MiB quick check uses `-MiB 1`. To choose another unused SoftND port use `-Port 31686`.

**Read the result** in `demo.log` and `summary.csv`. The default run expects 2,048 WRITE, two FLUSH and 2,048 READ commands. The earlier input, protocol readback, closed target file and PowerShell `Get-FileHash` must match. A result CSV is written only after the script has removed its image. An occupied port, incorrect provider or mismatched digest fails the run. Only child processes started by this invocation can be stopped by its timeout handling.

## Where the components meet

```mermaid
flowchart TB
  A["nvmeof-windows-nd · Rust F5 / ND transport"] --> L["softnd-loader + nd2-sys"]
  C["nvmeof-windows-nd · C++ suites"] --> S["ndutil_softnd.c"]
  F["rdmaio · Release-SoftND"] --> S
  L --> N["SoftND V4 · NDv2 COM provider"]
  S --> N
  N --> M["Same-session memory mappings + IOCP"]
  N -. "Proposed cross-host backend" .-> V["Softverbs V4 · SRD2"]
  V --> T["SHM / UDP / TCP / Windows RIO"]
  A --> D["Fresh 128 MiB namespace file"]
```

Solid arrows describe implemented paths. The dashed edge requires a future peer protocol. SoftND currently uses local shared memory. Softverbs has its own SRD2 transport and C99 APIs. Software loopback figures cannot predict physical RoCE throughput. Keep both processes and input binaries within one trust boundary.

| Project | Available path | Evidence and limit |
| --- | --- | --- |
| softverbs | Rust and C99 software verbs | [Four Windows transports](evidence/components.md#softverbs). The RC adapter provides source compatibility for a subset. |
| softnd | Local NDv2 provider, C shim, Rust loader and ABI | [COM, heartbeats, pages and ABI checks](evidence/components.md#softnd). These runs used ordinary pages. |
| nvmeof-windows-nd | Real NDv2 Send/Receive and bounded Rust F5 | [Three runs](evidence/demo.md#results). No kernel driver or block-device mount is exercised. |
| rdmaio | File transfer and shared memory over the SoftND configuration | [File sizes and reconnects](evidence/components.md#rdmaio). The GUI is outside this run. |
| Hardware history | A cabled two-port ConnectX-3 Pro | [Separate historical baseline](evidence/components.md#hardware) on one machine. No two-host SoftND results are claimed. |

## Optional pinned downloads

The NVMe-oF workflow at `c2fe85e` can stage a local ZIP or publish a
versioned F5 set. Its `softnd_e2e` switch selects the loopback tests.
Leave `softnd_release_tag` empty to keep the files as an artifact.
A maintainer who explicitly supplies a new version tag requests a release
after the tests and file checks. Only the release form of `softnd-demo.json`
contains download URLs. Keep the manifest for that exact version alongside
the demo script and use it as `my-release.json` below.

Local mode never requests a release. For published, **raw** x64 binaries, supply a trusted local JSON manifest with one HTTPS `url` per asset and independently verified SHA-256 values. Keep the exact three names in the [MSVC example](manifests/windows-x64-msvc.json) or [GNU example](manifests/windows-x64-gnu.json). These reference manifests deliberately contain no hosting URLs. Distributions may publish ZIP files instead. Extract a trusted ZIP into a fresh directory and use local mode. Keep the DLL from the same package.

```powershell
.\scripts\try-softnd.ps1 -ManifestPath .\my-release.json -Download -OutputDirectory .\release-results
```

Downloads are explicit, written under the new output folder and checked before launch. A mismatched download is discarded. The remote mode and hosted release workflow have **not been run** in this verification.

## Maintainers

`python -B tests/check_package.py` checks recorded receipts and manifests without network access. The [manual workflow](.github/workflows/package.yml) packages this repository only. A blank tag creates a workflow artifact. An explicitly supplied new `vMAJOR.MINOR.PATCH` tag requests publication. The archive contains documentation, scripts, manifests and evidence. Runtime programs come from the component builds.

Choose [MIT](LICENSE-MIT) or [Apache-2.0](LICENSE-APACHE) for the original files in this repository. Each component retains its own licensing terms.
