<# : batch portion
@echo off
setlocal EnableExtensions
title AppPersona Download Manager

rem ============================================================================
rem AppPersona Batch Download Launcher
rem Dual-syntax batch/PowerShell polyglot wrapper.
rem Locates 64-bit PowerShell engine and executes script logic directly.
rem Project: https://github.com/AppPersona/scripts
rem ============================================================================

set "POWERSHELL="

rem Prefer 64-bit engine when invoked from a 32-bit subsystem
if exist "%SystemRoot%\sysnative\WindowsPowerShell\v1.0\powershell.exe" (
    set "POWERSHELL=%SystemRoot%\sysnative\WindowsPowerShell\v1.0\powershell.exe"
) else if exist "%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" (
    set "POWERSHELL=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
) else (
    for %%I in (powershell.exe) do set "POWERSHELL=%%~$PATH:I"
)

if not defined POWERSHELL (
    echo [ERROR] Windows PowerShell 5.1+ was not found on this system.
    pause
    exit /b 2
)

rem Execute the polyglot file content directly via script block
set "APPP_SELF=%~f0"
set "APPP_ARGS=%*"
"%POWERSHELL%" -NoLogo -NoProfile -ExecutionPolicy Bypass -Command "$sb = [ScriptBlock]::Create([IO.File]::ReadAllText($env:APPP_SELF)); Invoke-Expression ('& $sb ' + $env:APPP_ARGS)"
exit /b %ERRORLEVEL%
: end of batch portion #>

<#
.SYNOPSIS
    Downloads and verifies software installers generated via AppPersona.

.DESCRIPTION
    Automated batch installer download utility.
    Batch Source : AppPersona Download Manager
    Generated    : {{generatedDate}}

.NOTES
    - Direct Upstream Downloads: Files are fetched directly from vendor servers.
    - Zero Telemetry: No external tracking, pings, or analytics requests.
    - Integrity Verification: Files are verified against published SHA-256 hashes.
    - Idempotent: Existing files matching the expected hash are skipped automatically.

.PARAMETER OutputDir
    Destination folder for downloaded packages. Defaults to %USERPROFILE%\Downloads\<BatchTitle>.

.PARAMETER Force
    Forces re-download of all packages, ignoring existing files.

.PARAMETER OnHashMismatch
    Action to take if a downloaded file does not match its expected SHA-256:
    Ask (default), Keep, or Delete.

.PARAMETER Unattended
    Suppresses confirmation prompts and terminal pauses (defaults hash mismatch to Delete).

.PARAMETER RetryCount
    Maximum HTTP retry attempts for transient connection failures (default: 2).

.PARAMETER TimeoutSec
    Per-request download timeout in seconds (default: 600).

.LINK
    https://apppersona.com/

.LINK
    https://github.com/AppPersona/scripts
#>

#Requires -Version 5.1
[CmdletBinding()]
param(
    [string]$OutputDir,
    [switch]$Force,
    [ValidateSet('Ask', 'Keep', 'Delete')]
    [string]$OnHashMismatch = 'Ask',
    [switch]$Unattended,
    [ValidateRange(0, 10)]
    [int]$RetryCount = 2,
    [ValidateRange(10, 7200)]
    [int]$TimeoutSec = 600
)

$ErrorActionPreference = 'Stop'

#region Configuration ===========================================================

# ---- BEGIN GENERATED MANIFEST --------------------------------------------------
$ManifestJson = @'
{
    "title": "AppPersona Download Manager",
    "packages": [
        {
            "name": "Microsoft Edge",
            "url": "https://download.microsoft.com/download/95817642-04c6-4382-ac01-c00310522ce2/MicrosoftEdgeEnterpriseX64.msi",
            "sha256": "6C6096D6B599BC4D1B7B4B7EADC6FF8B727C7B3F31F2C01FE153E4467B9DF261"
        },
        {
            "name": "Mozilla Firefox (en-US)",
            "url": "https://download-installer.cdn.mozilla.net/pub/firefox/releases/162.0.2/win64/en-US/Firefox%20Setup%20162.0.2.exe",
            "sha256": "5C5920BC40F1BC130ADFEFA1A97CCF39153F9FAC7EBCACBB40788F605A7D7B93"
        },
        {
            "name": "Google Chrome (EXE)",
            "url": "https://dl.google.com/release2/chrome/heozedttcijaqlsmbnaqw5ksja_159.0.8154.113/159.0.8154.113_chrome_installer_uncompressed.exe",
            "sha256": "4E16A0E8BC94B24C0218DDC69CAF5CB1C053026F4D4249A242E65DC3E965137C"
        }
    ]
}
'@
# ---- END GENERATED MANIFEST ----------------------------------------------------

$script:KnownExtensions = @(
    '.exe', '.msi', '.msix', '.msixbundle', '.appx', '.appxbundle', '.msp', '.zip', '.7z', '.cab', '.iso'
)

$script:ContentTypeToExtension = @{
    'application/x-msdownload'                      = '.exe'
    'application/vnd.microsoft.portable-executable' = '.exe'
    'application/x-msi'                             = '.msi'
    'application/x-ms-installer'                    = '.msi'
    'application/zip'                               = '.zip'
    'application/x-zip-compressed'                  = '.zip'
    'application/x-7z-compressed'                   = '.7z'
    'application/vnd.ms-cab-compressed'             = '.cab'
}

try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }
Add-Type -AssemblyName System.Net.Http

#endregion


#region Helpers ================================================================

function Get-DomainFromUrl {
    param([string]$Url)
    $uri = $null
    if ([Uri]::TryCreate($Url, [UriKind]::Absolute, [ref]$uri) -and $uri.Scheme -in @('http', 'https')) {
        return ($uri.Host -replace '^www\.', '')
    }
    return $null
}

function Format-Size {
    param([double]$Bytes)
    if ($Bytes -ge 1GB) { return '{0:N2} GB' -f ($Bytes / 1GB) }
    if ($Bytes -ge 1MB) { return '{0:N1} MB' -f ($Bytes / 1MB) }
    if ($Bytes -ge 1KB) { return '{0:N0} KB' -f ($Bytes / 1KB) }
    return '{0:N0} B' -f $Bytes
}

function Get-SafeFileName {
    param([string]$Name)
    foreach ($c in [IO.Path]::GetInvalidFileNameChars()) { $Name = $Name.Replace([string]$c, '_') }
    return $Name.Trim().Trim('.')
}

function Write-PackageStatus {
    param([string]$Tag, [string]$Message, [ConsoleColor]$Color)
    Write-Host ('      [{0}] {1}' -f $Tag, $Message) -ForegroundColor $Color
}

function New-DownloadException {
    param([string]$Message, [bool]$Permanent)
    $ex = New-Object System.InvalidOperationException($Message)
    $ex.Data['Permanent'] = $Permanent
    return $ex
}

function Test-FileHash {
    param([string]$Path, [string]$Expected)
    $actual = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
    return [pscustomobject]@{ Match = ($actual -eq $Expected.Trim()); Actual = $actual }
}

function Close-Script {
    param([int]$Code)
    if (-not $Unattended -and [Environment]::UserInteractive) {
        try { [void](Read-Host 'Press Enter to close') } catch { }
    }
    exit $Code
}

#endregion


#region Download Engine ========================================================

function Resolve-FileName {
    param($Response, [string]$Url)

    $name = $null
    $cd = $Response.Content.Headers.ContentDisposition
    if ($cd) {
        if ($cd.FileNameStar) { $name = $cd.FileNameStar }
        elseif ($cd.FileName) { $name = $cd.FileName }
        if ($name) { $name = $name.Trim('"') }
    }

    if (-not $name) {
        foreach ($u in @($Response.RequestMessage.RequestUri, [Uri]$Url)) {
            $candidate = [IO.Path]::GetFileName([Uri]::UnescapeDataString($u.AbsolutePath))
            if ($candidate -and [IO.Path]::GetExtension($candidate)) { $name = $candidate; break }
        }
    }

    if (-not $name) {
        $mt = $Response.Content.Headers.ContentType.MediaType
        if ($mt -and $script:ContentTypeToExtension.ContainsKey($mt.ToLower())) {
            $base = [IO.Path]::GetFileName([Uri]::UnescapeDataString(([Uri]$Url).AbsolutePath))
            if (-not $base) { $base = 'download' }
            $name = $base + $script:ContentTypeToExtension[$mt.ToLower()]
        }
    }

    if (-not $name) {
        throw (New-DownloadException 'Could not determine file name (link is probably not a direct download)' $true)
    }

    $safeName = Get-SafeFileName $name
    if (-not $safeName) {
        throw (New-DownloadException 'Could not determine a usable file name' $true)
    }
    return $safeName
}

function New-AttemptResult {
    param(
        [string]$Path,
        [long]$Bytes,
        [bool]$Skipped = $false,
        [string]$Warning = $null,
        [bool]$HashMismatch = $false,
        [string]$ActualHash = $null
    )
    return [pscustomobject]@{
        Path = $Path; Bytes = $Bytes; Skipped = $Skipped
        Warning = $Warning; HashMismatch = $HashMismatch; ActualHash = $ActualHash
    }
}

function Invoke-DownloadAttempt {
    param(
        [System.Net.Http.HttpClient]$Client,
        [string]$Name,
        [string]$Url,
        [string]$Dir,
        [string]$Sha256,
        [bool]$Overwrite
    )

    $response = $null; $inStream = $null; $outStream = $null; $partPath = $null; $completed = $false
    try {
        $response = $Client.GetAsync($Url, [System.Net.Http.HttpCompletionOption]::ResponseHeadersRead).GetAwaiter().GetResult()

        if (-not $response.IsSuccessStatusCode) {
            $code = [int]$response.StatusCode
            $permanent = ($code -ge 400 -and $code -lt 500 -and $code -ne 408 -and $code -ne 429)
            throw (New-DownloadException "HTTP $code $($response.ReasonPhrase)" $permanent)
        }

        $mediaType = $response.Content.Headers.ContentType.MediaType
        if ($mediaType -and $mediaType.ToLower() -in @('text/html', 'application/xhtml+xml')) {
            throw (New-DownloadException 'Target returned a web page instead of a binary' $true)
        }

        $fileName  = Resolve-FileName -Response $response -Url $Url
        $ext       = [IO.Path]::GetExtension($fileName).ToLower()
        $finalPath = Join-Path $Dir $fileName

        if ((Test-Path -LiteralPath $finalPath) -and -not $Overwrite) {
            $size = (Get-Item -LiteralPath $finalPath).Length
            if (-not $Sha256 -or (Test-FileHash -Path $finalPath -Expected $Sha256).Match) {
                return New-AttemptResult -Path $finalPath -Bytes $size -Skipped $true
            }
            Write-PackageStatus 'INFO' 'Existing file hash differs; re-downloading' DarkYellow
        }

        $warning = $null
        if ($ext -notin $script:KnownExtensions) {
            $warning = "Unusual installer extension '$ext'"
        }

        $total     = $response.Content.Headers.ContentLength
        $partPath  = "$finalPath.part"
        $inStream  = $response.Content.ReadAsStreamAsync().GetAwaiter().GetResult()
        $outStream = [IO.File]::Open($partPath, [IO.FileMode]::Create, [IO.FileAccess]::Write, [IO.FileShare]::None)

        $buffer     = New-Object byte[] 81920
        $downloaded = [long]0
        $clock      = [Diagnostics.Stopwatch]::StartNew()
        $lastUpdate = [long]-1000

        while (($read = $inStream.Read($buffer, 0, $buffer.Length)) -gt 0) {
            $outStream.Write($buffer, 0, $read)
            $downloaded += $read
            if (($clock.ElapsedMilliseconds - $lastUpdate) -ge 250) {
                $lastUpdate = $clock.ElapsedMilliseconds
                $speed = if ($clock.Elapsed.TotalSeconds -gt 0) { Format-Size ($downloaded / $clock.Elapsed.TotalSeconds) } else { '...' }
                if ($total) {
                    $pct = [int](($downloaded * 100) / $total)
                    Write-Progress -Activity "Downloading $Name" -Status "$(Format-Size $downloaded) / $(Format-Size $total) ($speed/s)" -PercentComplete $pct
                } else {
                    Write-Progress -Activity "Downloading $Name" -Status "$(Format-Size $downloaded) ($speed/s)" -PercentComplete 0
                }
            }
        }
        $outStream.Dispose(); $outStream = $null
        Write-Progress -Activity "Downloading $Name" -Completed

        if ($total -and $downloaded -ne $total) {
            throw (New-DownloadException "Incomplete download ($downloaded of $total bytes)" $false)
        }
        if ($downloaded -eq 0) {
            throw (New-DownloadException 'Server returned an empty file (0 bytes)' $true)
        }

        $mismatch = $false; $actualHash = $null
        if ($Sha256) {
            $h = Test-FileHash -Path $partPath -Expected $Sha256
            if (-not $h.Match) { $mismatch = $true; $actualHash = $h.Actual }
        }

        Move-Item -LiteralPath $partPath -Destination $finalPath -Force
        $completed = $true
        return New-AttemptResult -Path $finalPath -Bytes $downloaded -Warning $warning -HashMismatch $mismatch -ActualHash $actualHash
    }
    finally {
        Write-Progress -Activity "Downloading $Name" -Completed
        if ($outStream) { $outStream.Dispose() }
        if ($inStream)  { $inStream.Dispose() }
        if ($response)  { $response.Dispose() }
        if (-not $completed -and $partPath -and (Test-Path -LiteralPath $partPath)) {
            Remove-Item -LiteralPath $partPath -Force -ErrorAction SilentlyContinue
        }
    }
}

function Invoke-PackageDownload {
    param(
        [System.Net.Http.HttpClient]$Client,
        $Package,
        [int]$Position,
        [int]$Total,
        [string]$OutputDir
    )

    $label = '[{0}/{1}]' -f $Position, $Total
    $name  = [string]$Package.name
    $url   = [string]$Package.url
    $sha   = [string]$Package.sha256
    if ([string]::IsNullOrWhiteSpace($name)) { $name = "(unnamed #$Position)" }

    $clock  = [Diagnostics.Stopwatch]::StartNew()
    $result = [ordered]@{
        Name = $name; Domain = '-'; Status = 'Failed'; File = ''; Path = ''; Bytes = 0
        Error = ''; Seconds = 0; Expected = $sha; Actual = ''
    }
    $domain = if ($url) { Get-DomainFromUrl $url } else { $null }

    if ([string]::IsNullOrWhiteSpace($url)) {
        Write-Host "$label $name" -ForegroundColor Yellow
        Write-PackageStatus 'FAIL' 'No download URL specified' Red
        $result.Error = 'No download URL specified'
    }
    elseif (-not $domain) {
        Write-Host "$label $name" -ForegroundColor Yellow
        Write-PackageStatus 'FAIL' "Invalid URL scheme: $url" Red
        $result.Error = 'Invalid URL (must start with http:// or https://)'
    }
    else {
        $result.Domain = $domain
        Write-Host "$label Downloading " -NoNewline
        Write-Host $name -ForegroundColor Yellow -NoNewline
        Write-Host ' from ' -NoNewline
        Write-Host $domain -ForegroundColor Cyan

        $attempt = 0
        while ($true) {
            $attempt++
            try {
                $r = Invoke-DownloadAttempt -Client $Client -Name $name -Url $url -Dir $OutputDir -Sha256 $sha -Overwrite $Force.IsPresent
                $result.File  = Split-Path $r.Path -Leaf
                $result.Path  = $r.Path
                $result.Bytes = $r.Bytes

                if ($r.Skipped) {
                    $result.Status = 'Skipped'
                    Write-PackageStatus 'SKIP' "$($result.File) already exists and matches hash" DarkYellow
                }
                elseif ($r.HashMismatch) {
                    $result.Status = 'HashMismatch'
                    $result.Actual = $r.ActualHash
                    Write-PackageStatus 'WARN' "$($result.File) downloaded ($(Format-Size $r.Bytes)) but SHA-256 differs" DarkYellow
                }
                else {
                    $result.Status = 'OK'
                    Write-PackageStatus ' OK ' "$($result.File) ($(Format-Size $r.Bytes)) in $([math]::Round($clock.Elapsed.TotalSeconds, 1))s" Green
                }
                if ($r.Warning) { Write-PackageStatus 'WARN' $r.Warning DarkYellow }
                break
            }
            catch {
                $ex = $_.Exception
                $permanent = $ex.Data.Contains('Permanent') -and $ex.Data['Permanent']
                $msg = if ($ex -is [System.Threading.Tasks.TaskCanceledException]) { "Request timed out ($TimeoutSec s)" }
                       else { $ex.GetBaseException().Message }

                if (-not $permanent -and $attempt -le $RetryCount) {
                    Write-PackageStatus 'RETRY' "$msg (attempt $attempt of $($RetryCount + 1))" DarkYellow
                    Start-Sleep -Seconds ([math]::Min(2 * $attempt, 10))
                    continue
                }
                $result.Error = $msg
                Write-PackageStatus 'FAIL' $msg Red
                break
            }
        }
    }

    $result.Seconds = [math]::Round($clock.Elapsed.TotalSeconds, 1)
    return [pscustomobject]$result
}

#endregion


#region Reporting & Verification ================================================

function Resolve-HashMismatches {
    param($Results, [string]$Policy)

    $mismatched = @($Results | Where-Object Status -eq 'HashMismatch')
    if (-not $mismatched.Count) { return }

    Write-Host ''
    Write-Host ('-' * 60) -ForegroundColor DarkGray
    Write-Host " $($mismatched.Count) file(s) failed SHA-256 verification:" -ForegroundColor Yellow
    foreach ($m in $mismatched) {
        Write-Host "   - $($m.Name)  [$($m.File)]" -ForegroundColor Yellow
    }
    Write-Host ''
    Write-Host ' This typically occurs when a vendor issues an unannounced update,' -ForegroundColor DarkGray
    Write-Host ' but can also indicate corruption or tampering. Delete if unsure.' -ForegroundColor DarkGray

    $decision = $Policy
    if ($decision -eq 'Ask') {
        if ($Unattended -or -not [Environment]::UserInteractive) {
            $decision = 'Delete'
        } else {
            $answer = $null
            try { $answer = Read-Host ' [K]eep unverified files or [D]elete them? (default: D)' } catch { }
            $decision = if ($answer -match '^\s*k') { 'Keep' } else { 'Delete' }
        }
    }

    foreach ($m in $mismatched) {
        if ($decision -eq 'Keep') {
            $m.Status = 'KeptMismatch'
        } else {
            Remove-Item -LiteralPath $m.Path -Force -ErrorAction SilentlyContinue
            $m.Status = 'Failed'
            $m.Error  = 'SHA-256 mismatch (file purged)'
        }
    }
    Write-Host (' Decision: ' + $(if ($decision -eq 'Keep') { 'kept' } else { 'deleted' })) -ForegroundColor Cyan
}

function Write-Summary {
    param($Results, [string]$OutputDir, [TimeSpan]$Elapsed)

    $ok      = @($Results | Where-Object Status -eq 'OK')
    $kept    = @($Results | Where-Object Status -eq 'KeptMismatch')
    $skipped = @($Results | Where-Object Status -eq 'Skipped')
    $failed  = @($Results | Where-Object Status -eq 'Failed')
    $bytes   = (@($ok) + @($kept) | Measure-Object -Property Bytes -Sum).Sum
    if (-not $bytes) { $bytes = 0 }

    Write-Host ''
    Write-Host ('=' * 60) -ForegroundColor DarkGray
    Write-Host ' SUMMARY' -ForegroundColor Cyan
    Write-Host ('=' * 60) -ForegroundColor DarkGray
    Write-Host "  Succeeded : $($ok.Count)" -ForegroundColor Green
    if ($kept.Count)    { Write-Host "  Hash warn : $($kept.Count) (kept)" -ForegroundColor DarkYellow }
    if ($skipped.Count) { Write-Host "  Skipped   : $($skipped.Count) (already present)" -ForegroundColor DarkYellow }
    Write-Host "  Failed    : $($failed.Count)" -ForegroundColor $(if ($failed.Count) { 'Red' } else { 'Green' })
    Write-Host "  Transferred: $(Format-Size $bytes) in $([math]::Round($Elapsed.TotalSeconds, 1))s"
    Write-Host "  Folder    : $OutputDir"

    if ($kept.Count) {
        Write-Host ''
        Write-Host '  Retained despite hash discrepancy:' -ForegroundColor DarkYellow
        foreach ($k in $kept) { Write-Host "   - $($k.Name) [$($k.File)]" -ForegroundColor DarkYellow }
    }

    if ($failed.Count) {
        Write-Host ''
        Write-Host '  Failed downloads:' -ForegroundColor Red
        foreach ($f in $failed) {
            Write-Host "   - $($f.Name) ($($f.Domain))" -ForegroundColor Red
            Write-Host "       $($f.Error)" -ForegroundColor DarkGray
        }
    }
    Write-Host ''
}

#endregion


#region Main Execution ==========================================================

function Start-AppPersonaDownload {
    try {
        $manifest  = $ManifestJson | ConvertFrom-Json
        $items     = @($manifest.packages)
        $batchName = [string]$manifest.title
    } catch {
        Write-Host "[ERROR] Manifest data is malformed: $($_.Exception.Message)" -ForegroundColor Red
        Close-Script 2
    }
    if ($items.Count -eq 0) {
        Write-Host '[ERROR] Package list is empty.' -ForegroundColor Red
        Close-Script 2
    }
    if (-not $batchName) { $batchName = 'AppPersona-Downloads' }

    $targetDir = $OutputDir
    if (-not $targetDir) {
        $targetDir = Join-Path (Join-Path $env:USERPROFILE 'Downloads') (Get-SafeFileName $batchName)
    }
    New-Item -ItemType Directory -Path $targetDir -Force | Out-Null
    $targetDir = (Resolve-Path -LiteralPath $targetDir).Path

    Write-Host ''
    Write-Host "Package Set : $batchName" -ForegroundColor Cyan
    Write-Host "$($items.Count) item(s) to process -> $targetDir" -ForegroundColor DarkGray
    Write-Host ''

    $handler = New-Object System.Net.Http.HttpClientHandler
    $handler.AllowAutoRedirect = $true
    $handler.UseCookies = $true

    $client = New-Object System.Net.Http.HttpClient($handler)
    $client.Timeout = [TimeSpan]::FromSeconds($TimeoutSec)
    $client.DefaultRequestHeaders.UserAgent.ParseAdd('Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/129.0.0.0 Safari/537.36')

    $results    = New-Object System.Collections.Generic.List[object]
    $totalClock = [Diagnostics.Stopwatch]::StartNew()
    try {
        for ($i = 0; $i -lt $items.Count; $i++) {
            $results.Add((Invoke-PackageDownload -Client $client -Package $items[$i] -Position ($i + 1) -Total $items.Count -OutputDir $targetDir))
        }
    }
    finally {
        $client.Dispose()
        $handler.Dispose()
        Write-Progress -Activity 'Downloading' -Completed
    }

    Resolve-HashMismatches -Results $results -Policy $OnHashMismatch
    $totalClock.Stop()
    Write-Summary -Results $results -OutputDir $targetDir -Elapsed $totalClock.Elapsed

    $failedCount = @($results | Where-Object Status -eq 'Failed').Count
    if ($failedCount) { return 1 }
    return 0
}

$exitCode = 1
try {
    $exitCode = Start-AppPersonaDownload
}
catch {
    Write-Host ''
    Write-Host "[ERROR] $($_.Exception.Message)" -ForegroundColor Red
}
Close-Script $exitCode

#endregion
