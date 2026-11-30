<#
.SYNOPSIS
    Downloads the third-party binaries listed in build/third-party.json into third-party/.

.DESCRIPTION
    Each download is verified against its pinned SHA-256 before use and kept in
    .cache/third-party/<sha256>/ so later runs (and CI, via actions/cache) don't re-fetch it.
    third-party/ is fully generated: it is cleared and rebuilt whenever the manifest or this script
    changes, and a stamp file (in the cache folder) makes other runs a no-op without network access.
    Runs automatically from MediaDownloader.csproj (opt out with -p:SkipThirdPartyRestore=true).
    Compatible with Windows PowerShell 5.1 and PowerShell 7.

.PARAMETER Force
    Rebuild third-party/ even if the stamp says it is up to date.
#>
[CmdletBinding()]
param(
    [switch] $Force
)

if ($PSVersionTable.PSEdition -ne 'Core') {
    # Launched from a PowerShell 7 session (e.g. a pwsh terminal running dotnet build), Windows
    # PowerShell inherits a PSModulePath pointing at PowerShell 7 modules it cannot load, which
    # breaks even built-in cmdlets. Reset it to the Windows PowerShell defaults before any cmdlet use.
    $env:PSModulePath = @(
        [IO.Path]::Combine([Environment]::GetFolderPath('MyDocuments'), 'WindowsPowerShell', 'Modules'),
        [IO.Path]::Combine($env:ProgramFiles, 'WindowsPowerShell', 'Modules'),
        [IO.Path]::Combine($PSHOME, 'Modules')
    ) -join ';'
}

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # Invoke-WebRequest is very slow with the progress bar on 5.1.

$repoRoot     = Split-Path -Parent $PSScriptRoot
$manifestPath = Join-Path $PSScriptRoot 'third-party.json'
$targetDir    = Join-Path $repoRoot 'third-party'
$cacheDir     = Join-Path $repoRoot '.cache\third-party'
$stampPath    = Join-Path $cacheDir 'restored-manifest.sha256'

function Get-Sha256([string] $path) {
    (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()
}

# Serialize concurrent builds of the same user (e.g. an IDE build racing a command-line one).
$mutex = New-Object System.Threading.Mutex($false, 'Local\MediaDownloader.Get-ThirdParty')
$hasMutex = $false
try {
    try {
        $hasMutex = $mutex.WaitOne()
    }
    catch [System.Threading.AbandonedMutexException] {
        # The previous holder was killed (e.g. a cancelled build); the mutex is ours now, and the
        # stamp is written last, so an interrupted restore is simply redone below.
        $hasMutex = $true
    }

    # The stamp covers the manifest and this script, so changes to either trigger a restore.
    $stamp = "$(Get-Sha256 $manifestPath) $(Get-Sha256 $PSCommandPath)"
    $manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
    $targets = @($manifest.downloads | ForEach-Object { $_.files } | ForEach-Object { Join-Path $targetDir $_.to })

    $upToDate = (-not $Force) -and (Test-Path -LiteralPath $stampPath) -and
        ((Get-Content -LiteralPath $stampPath -Raw).Trim() -eq $stamp) -and
        (@($targets | Where-Object { -not (Test-Path -LiteralPath $_) }).Count -eq 0)
    if ($upToDate) {
        return
    }

    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    Add-Type -AssemblyName System.IO.Compression.FileSystem

    # Download (or reuse from cache) and verify everything before touching third-party/.
    $sources = @{}
    foreach ($d in $manifest.downloads) {
        $expected = $d.sha256.ToLowerInvariant()
        $fileName = [IO.Path]::GetFileName(([Uri] $d.url).AbsolutePath)
        $entryDir = Join-Path $cacheDir $expected
        $cached   = Join-Path $entryDir $fileName

        if ((Test-Path -LiteralPath $cached) -and ((Get-Sha256 $cached) -eq $expected)) {
            Write-Host "third-party: $($d.name) $($d.version) (cached)"
        }
        else {
            Write-Host "third-party: downloading $($d.name) $($d.version) from $($d.url)"
            New-Item -ItemType Directory -Force -Path $entryDir | Out-Null
            $partial = "$cached.partial"
            Invoke-WebRequest -Uri $d.url -OutFile $partial -UseBasicParsing
            $actual = Get-Sha256 $partial
            if ($actual -ne $expected) {
                Remove-Item -LiteralPath $entryDir -Recurse -Force
                throw "SHA-256 mismatch for $($d.name) ($($d.url)): expected $expected, got $actual."
            }
            Move-Item -LiteralPath $partial -Destination $cached -Force
        }
        $sources[$d.url] = $cached
    }

    if (Test-Path -LiteralPath $targetDir) {
        Remove-Item -LiteralPath $targetDir -Recurse -Force
    }
    New-Item -ItemType Directory -Force -Path $targetDir | Out-Null

    foreach ($d in $manifest.downloads) {
        $source = $sources[$d.url]
        $isArchive = @($d.files | Where-Object { $_.from -ne '.' }).Count -gt 0
        $zip = if ($isArchive) { [IO.Compression.ZipFile]::OpenRead($source) } else { $null }
        try {
            foreach ($f in $d.files) {
                $dest = Join-Path $targetDir $f.to
                New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dest) | Out-Null
                if ($f.from -eq '.') {
                    Copy-Item -LiteralPath $source -Destination $dest -Force
                }
                else {
                    $entry = $zip.GetEntry($f.from)
                    if ($null -eq $entry) {
                        throw "Entry '$($f.from)' not found in $($d.url)."
                    }
                    [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $dest, $true)
                }
                # Extraction keeps the archive's date and Copy-Item the download's, but the build
                # copies with PreserveNewest; a restored file must always look newer than the copy
                # already in bin/ or publish/, or a version rollback would leave the old binary there.
                (Get-Item -LiteralPath $dest).LastWriteTimeUtc = [DateTime]::UtcNow
            }
        }
        finally {
            if ($null -ne $zip) { $zip.Dispose() }
        }
    }

    # Written last, so an interrupted run is redone next time.
    Set-Content -LiteralPath $stampPath -Value $stamp -NoNewline
    Write-Host "third-party: restored into $targetDir"
}
catch {
    # Canonical MSBuild error format, so the Exec task surfaces the message.
    Write-Host "Get-ThirdParty.ps1 : error TP0001: $($_.Exception.Message)"
    exit 1
}
finally {
    if ($hasMutex) {
        $mutex.ReleaseMutex()
    }
    $mutex.Dispose()
}
