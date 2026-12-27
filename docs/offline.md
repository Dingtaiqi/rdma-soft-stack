<!-- SPDX-License-Identifier: MIT OR Apache-2.0 -->
# Run a Windows workflow package offline · 离线运行 Windows 工作流产物

The demo needs two packages. Obtain them from trusted runs, then disconnect if desired. The hosted workflows have not been run as part of the [recorded local tests](../evidence/demo.md#results).

演示需要两份配套文件。可提前从可信的构建任务中取得，之后全程离线。本文介绍工作流约定的交付格式。[本地实测记录](../evidence/demo.md#results)没有运行托管工作流。

| Package / 来源 | What to keep / 所需内容 |
| --- | --- |
| `rdma-soft-stack` → `Package the file-backed SoftND demo` | Leave `publish_tag` blank for an artifact only. Extract the outer artifact. It contains `rdma-soft-stack.zip` and `SHA256SUMS.txt`. 留空标签只生成附件。解压外层附件，保留脚本压缩包和校验文件。 |
| `nvmeof-windows-nd` → `ci` | Enable `softnd_e2e`, leave `softnd_release_tag` empty and select a matching SoftND checkout. The default pin comes from `src/softnd.lock`. Extract the successful `softnd-e2e-<commit>` artifact and keep its entire `distribution` directory. 勾选软件回环选项并留空发布标签，默认使用锁文件中的 SoftND 提交。解压成功任务的附件，保留完整的 `distribution` 目录。 |

Place the files as shown below on a writable local drive. The actual inner ZIP name ends with the first 12 digits of the NVMe-oF commit. Use one run per directory. The JSON file sits **beside** the inner ZIP. Keep the DLL from this same ZIP with both Rust programs. Copying another component's `softnd.dll` here can break the tested combination.

在可写的本地磁盘上按下列结构放置文件。内层 ZIP 名称以 NVMe-oF 提交号前 12 位结尾。每个目录只放一次构建的产物。JSON 与内层 ZIP **同级**。请保留 ZIP 内随两个 Rust 程序一起构建的 DLL，切勿用其他组件包里的 `softnd.dll` 覆盖它。

```text
rdma-soft-stack.zip
SHA256SUMS.txt
distribution/
  nvmeof-windows-x64-<12-hex>.zip
  nvmeof-windows-x64-<12-hex>.zip.sha256
  softnd-demo.json
```

Open **64-bit PowerShell 5.1 or later** here. The block below checks the two archives, extracts them into new directories, checks the component files and compares both commit IDs before invoking the demo. Use a fresh directory for each run.

在该目录打开 **64 位 PowerShell 5.1 或以上版本**，整段运行以下命令。命令先核对两个压缩包，再解压至新目录，逐个校验组件文件，并在启动演示前核对两个提交号。再次运行时请换用新的目录。

```powershell
& {
    $ErrorActionPreference = 'Stop'
    $zips = @(Get-ChildItem -LiteralPath .\distribution -File -Filter 'nvmeof-windows-x64-*.zip')
    if ($zips.Count -ne 1) { throw 'Expected one NVMe-oF ZIP.' }
    $zip = $zips[0]
    $manifest = (Get-Item -LiteralPath .\distribution\softnd-demo.json).FullName
    $meta = Get-Content -LiteralPath $manifest -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($meta.schema -ne 1 -or $meta.target -ne 'x86_64-pc-windows-msvc') {
        throw 'Expected the Windows x64 MSVC demo manifest.'
    }
    foreach ($path in '.\rdma-soft-stack','.\nvmeof-bin','.\demo-results') {
        if (Test-Path -LiteralPath $path) { throw "Already exists: $path" }
    }
    function Test-DemoFiles($Folder, $Checksums, $ArchiveName) {
        $lines = @(Get-Content -LiteralPath $Checksums -Encoding UTF8)
        if (!$lines.Count) { throw "Empty checksum list: $Checksums" }
        if ($ArchiveName -and ($lines.Count -ne 1 -or ($lines[0] -split '  ', 2)[1] -ne $ArchiveName)) {
            throw 'Unexpected archive name in checksum list.'
        }
        foreach ($line in $lines) {
            $expected, $name = $line -split '  ', 2
            if ($expected -notmatch '^[0-9a-f]{64}$' -or $name -notmatch '^[a-z0-9_.-]+$') {
                throw "Invalid checksum record: $line"
            }
            $file = Join-Path $Folder $name
            if ((Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -ne $expected) {
                throw "SHA-256 mismatch: $name"
            }
        }
    }
    Test-DemoFiles . .\SHA256SUMS.txt 'rdma-soft-stack.zip'
    Test-DemoFiles .\distribution ($zip.FullName + '.sha256') $zip.Name
    Expand-Archive -LiteralPath .\rdma-soft-stack.zip -DestinationPath .
    Expand-Archive -LiteralPath $zip.FullName -DestinationPath .\nvmeof-bin
    Test-DemoFiles .\nvmeof-bin .\nvmeof-bin\SHA256SUMS.txt
    $build = Get-Content -LiteralPath .\nvmeof-bin\BUILD-INFO.log -Raw | ConvertFrom-StringData
    if ($build.name -ne 'nvmeof' -or $build.revision -notmatch '^[0-9a-f]{40}$' -or
        $build.softnd_revision -notmatch '^[0-9a-f]{40}$' -or
        $build.revision -ne $meta.sources.'nvmeof-windows-nd' -or
        $build.softnd_revision -ne $meta.sources.softnd) {
        throw 'The demo manifest and packaged revisions do not match.'
    }
    & .\rdma-soft-stack\scripts\try-softnd.ps1 -ProgramDirectory .\nvmeof-bin -ManifestPath $manifest -OutputDirectory .\demo-results
}
```

The script compares `softnd.dll`, `nd-transport.exe` and `f5-target.exe` to `softnd-demo.json` before launching any process. Read `demo-results\demo.log` and `demo-results\summary.csv`. The [reference manifests](../evidence/demo.md#build) belong to the earlier measured binaries. Keep them separate from this run. Local use requires no `-Download` flag, SDK, compiler or provider registration.

脚本启动进程前会用 `softnd-demo.json` 核验这三个程序。结果见 `demo-results\demo.log` 和 `demo-results\summary.csv`。仓库内的[参考清单](../evidence/demo.md#build)只对应当时实测的二进制文件，请勿混用。离线体验无需加 `-Download`，无需 SDK、编译器或注册系统 Provider。
