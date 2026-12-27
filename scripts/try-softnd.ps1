# SPDX-License-Identifier: MIT OR Apache-2.0
# Requires Windows x64, PowerShell 5.1+ and SoftND-enabled Rust executables.
# Write a new namespace image only. No driver, disk, mount or global settings.
[CmdletBinding()]
param(
    [string] $ProgramDirectory,
    [string] $ManifestPath,
    [switch] $Download,
    [string] $OutputDirectory,
    [ValidateRange(1,128)] [int] $MiB = 128,
    [ValidateRange(1,65535)] [int] $Port = 31384,
    [ValidateRange(1,600)] [int] $TimeoutSeconds = 90
)
Set-StrictMode -Version 3
$ErrorActionPreference = 'Stop'
if ($env:OS -ne 'Windows_NT' -or ![Environment]::Is64BitProcess) {
    throw 'Run this demo with 64-bit PowerShell on Windows.'
}
if ($Download -and (!$ManifestPath -or $ProgramDirectory)) {
    throw 'Use -Download with a trusted local -ManifestPath and without -ProgramDirectory.'
}
$names = @('softnd.dll', 'nd-transport.exe', 'f5-target.exe')
$pins = @{}
if ($ManifestPath) {
    $manifest = Get-Content -LiteralPath $ManifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($manifest.schema -ne 1 -or @($manifest.assets).Count -ne $names.Count) {
        throw 'Expected a version 1 manifest with exactly three assets.'
    }
    foreach ($entry in $manifest.assets) {
        if ($entry.name -cnotin $names -or $pins.ContainsKey($entry.name) -or
            $entry.sha256 -cnotmatch '^[a-fA-F0-9]{64}$') {
            throw 'Unexpected name, duplicate asset or invalid SHA-256 in the manifest.'
        }
        if ($Download) {
            $uri = [uri]$entry.url
            if (!$uri.IsAbsoluteUri -or $uri.Scheme -ne 'https' -or $uri.UserInfo) {
                throw "Provide an absolute HTTPS release URL without credentials for $($entry.name)."
            }
        }
        $pins.Add($entry.name, $entry)
    }
}
if (!$Download) {
    if (!$ProgramDirectory) { $ProgramDirectory = Join-Path (Get-Location).Path 'bin' }
    $bin = (Get-Item -LiteralPath $ProgramDirectory).FullName
}
if (!$OutputDirectory) {
    $OutputDirectory = Join-Path (Get-Location).Path ('softnd-' + [guid]::NewGuid().ToString('N'))
}
if (Test-Path -LiteralPath $OutputDirectory) { throw 'Choose a fresh output directory.' }
$result = (New-Item -ItemType Directory -Path $OutputDirectory).FullName
$log = Join-Path $result 'demo.log'
$csv = Join-Path $result 'summary.csv'
$leaf = 'ns-' + [guid]::NewGuid().ToString('N') + '.img'
$image = Join-Path $result $leaf
if (Test-Path -LiteralPath $image) { throw 'Unexpected namespace collision.' }

function Write-VerificationLine([string]$Line) {
    $Line | Add-Content -LiteralPath $log -Encoding UTF8
}

function Start-VerificationChild([string]$Name, [string]$Arguments, [switch]$WaitReady) {
    $start = [Diagnostics.ProcessStartInfo]::new()
    $start.FileName = Join-Path $bin $Name
    $start.Arguments = $Arguments
    $start.WorkingDirectory = $result
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.RedirectStandardError = $true
    $start.RedirectStandardOutput = $true
    $start.EnvironmentVariables['SOFTND_DLL'] = $library
    $start.EnvironmentVariables['SOFTND_LEGACY_IPV4'] = '0'
    $start.EnvironmentVariables['SOFTND_STATS'] = '0'
    $start.EnvironmentVariables['SOFTND_LARGE_PAGES'] = '0'
    $p = [Diagnostics.Process]::Start($start)
    try {
        Write-VerificationLine "start pid=$($p.Id) $Name $Arguments"
        $output = $p.StandardOutput.ReadToEndAsync()
        if ($WaitReady) {
            $ready = $p.StandardError.ReadLineAsync()
            if (!$ready.Wait(1000 * [Math]::Min(15,$TimeoutSeconds))) {
                throw 'The target did not become ready in time.'
            }
            $banner = $ready.GetAwaiter().GetResult()
            Write-VerificationLine "target=$banner"
            if ($banner -cne "listening on 127.0.0.1:$Port") {
                throw "Target failed to start on the selected port. $banner"
            }
        }
        [pscustomobject]@{
            Process=$p
            Stdout=$output
            Stderr=$p.StandardError.ReadToEndAsync()
        }
    } catch {
        if (!$p.HasExited) { $p.Kill(); $p.WaitForExit() }
        $p.Dispose()
        throw
    }
}

function Stop-VerificationChild($Child) {
    if ($null -eq $Child) { return }
    $p = $Child.Process
    try {
        if (!$p.HasExited) { $p.Kill(); $p.WaitForExit() }
    } finally { $p.Dispose() }
}

function Read-VerificationChild($Child) {
    $p = $Child.Process
    if (!$p.WaitForExit(1000 * $TimeoutSeconds)) {
        throw "Timed out waiting for child PID $($p.Id)."
    }
    $stdout = $Child.Stdout.GetAwaiter().GetResult()
    $stderr = $Child.Stderr.GetAwaiter().GetResult()
    Write-VerificationLine "end pid=$($p.Id) exit=$($p.ExitCode)"
    Write-VerificationLine $stdout
    if ($stderr) { Write-VerificationLine $stderr }
    if ($p.ExitCode -ne 0) { throw "Child PID $($p.Id) exited with $($p.ExitCode)." }
    return $stdout
}

function Read-Receipt([string]$Text, [string]$Role) {
    $prefix = "PASS $Role "
    $receipts = @($Text -split '\r?\n' | Where-Object { $_.StartsWith($prefix) })
    if ($receipts.Count -ne 1) { throw "Expected one $Role receipt." }
    $fields = @{}
    foreach ($item in $receipts[0].Substring($prefix.Length).Trim().Split(' ')) {
        $parts = $item.Split('=',2)
        if ($parts.Count -ne 2) { throw "Invalid $Role receipt." }
        $fields.Add($parts[0],$parts[1])
    }
    return $fields
}

$target = $null
$client = $null
$probe = $null
$watch = [Diagnostics.Stopwatch]::StartNew()
try {
    Write-VerificationLine "utc=$([DateTime]::UtcNow.ToString('o')) ps=$($PSVersionTable.PSVersion) size_mib=$MiB port=$Port download=$Download"
    if ($Download) {
        $bin = (New-Item -ItemType Directory -Path (Join-Path $result 'bin')).FullName
    }
    foreach ($name in $names) {
        $full = Join-Path $bin $name
        if ($Download) {
            # Only verified bytes receive executable names. A failed request
            # never leaves a runnable partial program in the output directory.
            $part = Join-Path $bin ($name + '.part')
            try {
                Invoke-WebRequest -UseBasicParsing -Uri $pins[$name].url -OutFile $part -TimeoutSec $TimeoutSeconds
                if ((Get-FileHash -LiteralPath $part -Algorithm SHA256).Hash -ne $pins[$name].sha256) {
                    throw "SHA-256 mismatch for $name."
                }
                [IO.File]::Move($part,$full)
            } finally {
                if (Test-Path -LiteralPath $part -PathType Leaf) { Remove-Item -LiteralPath $part }
            }
        }
        if (!(Test-Path -LiteralPath $full -PathType Leaf)) { throw "Missing $name." }
        $hash = (Get-FileHash -LiteralPath $full -Algorithm SHA256).Hash.ToLowerInvariant()
        Write-VerificationLine "asset=$name sha256=$hash"
        if ($ManifestPath -and $hash -ne $pins[$name].sha256) { throw "SHA-256 mismatch for $name." }
    }
    $library = Join-Path $bin 'softnd.dll'
    $probe = Start-VerificationChild 'nd-transport.exe' 'probe --require --json'
    $info = (Read-VerificationChild $probe) | ConvertFrom-Json
    $addresses = @($info.addresses | ForEach-Object { $_.address })
    $v4 = @($info.addresses | Where-Object { $_.address -eq '127.0.0.1' })
    if ($info.provider -ne 'softnd' -or $info.transport -ne 'networkdirect-v2' -or
        $info.status -ne 'complete' -or $v4.Count -ne 1 -or $addresses -notcontains '[::1]' -or
        $v4[0].sdk.MaxTransferLength -lt 65536 -or !$v4[0].prerequisites.send_receive -or
        !$v4[0].prerequisites.inbound_read -or !$v4[0].prerequisites.outbound_read) {
        throw 'Expected a dual-stack SoftND provider with 64 KiB transfers and read credits.'
    }
    Write-Host "SoftND ready on 127.0.0.1 and ::1. Verifying $MiB MiB via two local processes."
    $target = Start-VerificationChild 'f5-target.exe' "-softnd-target $Port $leaf $MiB" -WaitReady
    $client = Start-VerificationChild 'f5-target.exe' "-softnd-verify $Port $MiB"
    $hostText = Read-VerificationChild $client
    $targetText = Read-VerificationChild $target
    $bytes = [long]$MiB * 1048576
    $count = [long]($bytes / 65536)
    foreach ($text in $hostText,$targetText) {
        if ($text -notmatch "(?m)^provider=softnd transport=networkdirect-v2 adapter=1 max_bytes=\d+ port=$Port bytes=$bytes\r?$") {
            throw 'Unexpected F5 transport, port or namespace length.'
        }
    }
    $h = Read-Receipt $hostText 'host'
    $t = Read-Receipt $targetText 'target'
    if ([long]$h.bytes -ne $bytes -or [int]$h.chunk -ne 65536 -or
        [long]$h.writes -ne $count -or [long]$h.reads -ne $count -or
        [long]$h.flushes -ne 2 -or [long]$h.windows -ne (2*$count+3) -or
        [long]$t.bytes -ne $bytes -or [long]$t.read -ne $bytes -or [long]$t.written -ne $bytes -or
        [long]$t.flushes -ne 2 -or [long]$t.rdma_reads -ne ($count+2) -or [long]$t.rdma_writes -ne ($count+1)) {
        throw 'Host and target operation counts do not match the requested size.'
    }
    $item = Get-Item -LiteralPath $image
    if ($item.Length -ne $bytes -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw 'The target did not leave a regular file of the expected length.'
    }
    $digest = (Get-FileHash -LiteralPath $image -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($digest -ne $h.input_sha256 -or $digest -ne $h.readback_sha256 -or $digest -ne $t.disk_sha256) {
        throw 'Source, readback, target file and independent SHA-256 must match.'
    }
    Write-VerificationLine "Get-FileHash bytes=$bytes sha256=$digest"
    $record = [pscustomobject]@{
        provider='softnd'; port=$Port; bytes=$bytes; writes=$h.writes; reads=$h.reads; flushes=$h.flushes
        windows=$h.windows; rdma_reads=$t.rdma_reads; rdma_writes=$t.rdma_writes
        write_us=$h.write_us; flush_us=$h.flush_us; read_us=$h.read_us; elapsed_ms=$watch.ElapsedMilliseconds
        input_sha256=$h.input_sha256; readback_sha256=$h.readback_sha256
        disk_sha256=$t.disk_sha256; independent_sha256=$digest
    }
} catch {
    Write-VerificationLine "FAIL $($_.Exception.Message)"
    throw
} finally {
    Stop-VerificationChild $client
    Stop-VerificationChild $target
    Stop-VerificationChild $probe
    if (Test-Path -LiteralPath $image -PathType Leaf) {
        Remove-Item -LiteralPath $image -ErrorAction Stop
        Write-VerificationLine 'Temporary image removed.'
    }
}
$options = @{ LiteralPath=$csv; Encoding='UTF8' }
if ($PSVersionTable.PSVersion.Major -lt 6) { $options['NoTypeInformation'] = $true }
$record | Export-Csv @options
$summary = "PASS SoftND F5 $MiB MiB, $count WRITE, 2 FLUSH, $count READ, SHA-256 $digest"
Write-VerificationLine $summary
$summary
