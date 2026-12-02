<#
.SYNOPSIS
    Bumps the Android version, exports a signed release AAB with headless Godot and uploads it to
    the Internal testing track of de.strierk.freisassen through the Google Play Developer API.

.DESCRIPTION
    Dependency-free: Windows PowerShell 5.1 or PowerShell 7 on Windows. Changes are left
    uncommitted. Env vars:
      PLAY_KEY_PATH  Play service-account JSON key. Read only to sign the OAuth JWT in memory;
                     never printed, copied or committed.
      GODOT_PATH     Godot 4.6 console executable (the *_console.exe build).
    The release keystore is not handled here: Godot reads .godot/export_credentials.cfg itself.

    Step 2 bumps version/code by one and rewrites version/name and export_path in
    export_presets.cfg. If the export fails, the preset is restored. A failed upload leaves the
    bump in place, so the next run needs a higher code.

.PARAMETER VersionName
    New version name, e.g. 0.1.1. Also used in the AAB file name.

.PARAMETER ReleaseNotes
    en-US release notes, at most 500 characters. Optional.

.PARAMETER DryRun
    Checks the env, computes the new version and exports an AAB to the temp folder. Does not edit
    export_presets.cfg and does not upload, so that AAB still carries the CURRENT version code.

.EXAMPLE
    $env:PLAY_KEY_PATH = 'C:\secure\play-key.json'
    $env:GODOT_PATH = 'C:\Godot\Godot_v4.6-stable_win64_console.exe'
    .\tools\release-play.ps1 -VersionName 0.1.1 -ReleaseNotes 'Trade tuning and fixes.' -DryRun
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$VersionName,
    [string]$ReleaseNotes = '',
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$Package = 'de.strierk.freisassen'
$Track = 'internal'
$Root = Split-Path -Parent $PSScriptRoot
$PresetsFile = Join-Path $Root 'export_presets.cfg'
$CredsFile = Join-Path $Root '.godot\export_credentials.cfg'
$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

# 1. Inputs and env vars (the key is checked for existence only, never read here)
if ($VersionName -notmatch '^\d+(\.\d+){1,2}$') { throw "VersionName must look like 0.1.1 (got '$VersionName')." }
if ($ReleaseNotes.Length -gt 500) { throw 'ReleaseNotes is over the 500-character Play limit.' }
if (-not $env:PLAY_KEY_PATH) { throw 'PLAY_KEY_PATH is not set. Point it at the Play service-account JSON key.' }
if (-not (Test-Path -LiteralPath $env:PLAY_KEY_PATH -PathType Leaf)) { throw 'PLAY_KEY_PATH does not point to an existing file.' }
if (-not $env:GODOT_PATH) { throw 'GODOT_PATH is not set. Point it at the Godot 4.6 console executable.' }
if (-not (Test-Path -LiteralPath $env:GODOT_PATH -PathType Leaf)) { throw 'GODOT_PATH does not point to an existing file.' }
if (-not (Test-Path -LiteralPath $CredsFile -PathType Leaf)) { throw 'Missing .godot/export_credentials.cfg. Set up the release keystore in the Godot editor first.' }

# 2. Version bump. Lookaheads keep the CRLF line endings of export_presets.cfg intact.
$presetBytes = [IO.File]::ReadAllBytes($PresetsFile)
$presetText = [Text.Encoding]::UTF8.GetString($presetBytes)
function Set-PresetLine([string]$Text, [string]$Pattern, [string]$Replacement) {
    $rx = New-Object System.Text.RegularExpressions.Regex($Pattern, [System.Text.RegularExpressions.RegexOptions]::Multiline)
    if ($rx.Matches($Text).Count -ne 1) { throw "export_presets.cfg: expected exactly one line matching $Pattern." }
    return $rx.Replace($Text, $Replacement, 1)
}
$codeLine = [regex]::Match($presetText, '(?m)^version/code=(\d+)(?=\r?$)')
if (-not $codeLine.Success) { throw 'export_presets.cfg: version/code not found.' }
$oldCode = [int]$codeLine.Groups[1].Value
$newCode = $oldCode + 1
if ($newCode -le $oldCode) { throw "New version code $newCode is not higher than $oldCode." }

if ($DryRun) {
    $aabPath = Join-Path ([IO.Path]::GetTempPath()) "freisassen-$VersionName-dryrun.aab"
} else {
    $newText = Set-PresetLine $presetText '(?m)^version/code=\d+(?=\r?$)' "version/code=$newCode"
    $newText = Set-PresetLine $newText '(?m)^version/name="[^"\r\n]*"(?=\r?$)' ('version/name="{0}"' -f $VersionName)
    $newText = Set-PresetLine $newText '(?m)^export_path="deployments/[^"\r\n]*\.aab"(?=\r?$)' ('export_path="deployments/freisassen-{0}.aab"' -f $VersionName)
    $aabPath = Join-Path $Root "deployments\freisassen-$VersionName.aab"
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $aabPath) | Out-Null
    [IO.File]::WriteAllText($PresetsFile, $newText, $Utf8NoBom)
}
$codeNote = if ($DryRun) { "$oldCode (not bumped in dry run; planned $newCode)" } else { "$newCode (was $oldCode)" }
Write-Host "Version: $VersionName, code $codeNote -> $aabPath"

# 3. Headless export. Restore the preset byte-for-byte if this fails.
try {
    & $env:GODOT_PATH --headless --path $Root --import
    if ($LASTEXITCODE -ne 0) { throw "Godot --import failed (exit $LASTEXITCODE)." }
    # The Gradle build needs android/build; the flag only works together with an export.
    $tpl = @(); if (-not (Test-Path -LiteralPath (Join-Path $Root 'android\build'))) { $tpl = @('--install-android-build-template') }
    # Godot prints "[ DONE ] export" and writes the AAB, but the process can then hang (the Gradle
    # daemon it started keeps it alive). So don't wait for its exit: stop once the AAB is complete.
    $outLog = Join-Path ([IO.Path]::GetTempPath()) 'godot-export.out.log'
    $errLog = Join-Path ([IO.Path]::GetTempPath()) 'godot-export.err.log'
    $godotArgs = ('--headless --path "{0}" {1} --export-release Android "{2}"' -f $Root, ($tpl -join ' '), $aabPath)
    $started = Get-Date
    $proc = Start-Process -FilePath $env:GODOT_PATH -ArgumentList $godotArgs -PassThru -NoNewWindow -RedirectStandardOutput $outLog -RedirectStandardError $errLog
    $exportDone = $false
    while (-not $proc.HasExited -and -not $exportDone -and ((Get-Date) - $started).TotalMinutes -lt 20) {
        Start-Sleep -Seconds 5
        try {
            $fs = [IO.File]::Open($outLog, 'Open', 'Read', 'ReadWrite'); $sr = New-Object IO.StreamReader($fs)
            $logText = $sr.ReadToEnd(); $sr.Close()
            $exportDone = ($logText -match 'DONE[^\r\n]*export') -and (Test-Path -LiteralPath $aabPath) -and ((Get-Item -LiteralPath $aabPath).LastWriteTime -gt $started)
        } catch { }
    }
    if ($exportDone -and -not $proc.HasExited) { Start-Sleep -Seconds 5; Stop-Process -Id $proc.Id -Force }
    elseif (-not $exportDone) {
        if (-not $proc.HasExited) { Stop-Process -Id $proc.Id -Force; throw 'Godot export timed out after 20 minutes.' }
        if ($proc.ExitCode -ne 0) { throw "Godot export failed (exit $($proc.ExitCode)). See $errLog and $outLog." }
    }
    if (-not (Test-Path -LiteralPath $aabPath) -or (Get-Item -LiteralPath $aabPath).Length -eq 0) { throw 'Export produced no AAB.' }
} catch {
    if (-not $DryRun) { [IO.File]::WriteAllBytes($PresetsFile, $presetBytes) }
    throw
}
Write-Host "AAB written: $aabPath"

if ($DryRun) { Write-Host 'Dry run finished. Nothing uploaded; export_presets.cfg untouched.'; exit 0 }

# 4. Upload. Google OAuth via a signed JWT (RS256, CNG so it works on Windows PowerShell 5.1).
function ConvertTo-Base64Url([byte[]]$Bytes) {
    [Convert]::ToBase64String($Bytes).TrimEnd('=').Replace('+', '-').Replace('/', '_')
}
function Get-PlayAccessToken {
    $key = Get-Content -LiteralPath $env:PLAY_KEY_PATH -Raw | ConvertFrom-Json
    $der = [Convert]::FromBase64String(($key.private_key -replace '-----[^-]+-----', '' -replace '\s', ''))
    $cng = [System.Security.Cryptography.CngKey]::Import($der, [System.Security.Cryptography.CngKeyBlobFormat]::Pkcs8PrivateBlob)
    $rsa = New-Object System.Security.Cryptography.RSACng $cng
    $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    $exp = $now + 3600
    $header = ConvertTo-Base64Url ([Text.Encoding]::UTF8.GetBytes('{"alg":"RS256","typ":"JWT"}'))
    $claims = @{ iss = $key.client_email; scope = 'https://www.googleapis.com/auth/androidpublisher'
                 aud = 'https://oauth2.googleapis.com/token'; iat = $now; exp = $exp } | ConvertTo-Json -Compress
    $unsigned = "$header." + (ConvertTo-Base64Url ([Text.Encoding]::UTF8.GetBytes($claims)))
    $sig = $rsa.SignData([Text.Encoding]::UTF8.GetBytes($unsigned), [System.Security.Cryptography.HashAlgorithmName]::SHA256, [System.Security.Cryptography.RSASignaturePadding]::Pkcs1)
    $body = @{ grant_type = 'urn:ietf:params:oauth:grant-type:jwt-bearer'; assertion = "$unsigned." + (ConvertTo-Base64Url $sig) }
    return (Invoke-RestMethod -Method Post -Uri 'https://oauth2.googleapis.com/token' -Body $body).access_token
}

$headers = @{ Authorization = 'Bearer ' + (Get-PlayAccessToken) }
$api = "https://androidpublisher.googleapis.com/androidpublisher/v3/applications/$Package"
$uploadApi = "https://androidpublisher.googleapis.com/upload/androidpublisher/v3/applications/$Package"
$editId = (Invoke-RestMethod -Method Post -Uri "$api/edits" -Headers $headers -ContentType 'application/json' -Body '{}').id
try {
    $bundle = Invoke-RestMethod -Method Post -Uri "$uploadApi/edits/$editId/bundles?uploadType=media" -Headers $headers -InFile $aabPath -ContentType 'application/octet-stream' -TimeoutSec 900
    if ([int]$bundle.versionCode -ne $newCode) { throw "Play returned versionCode $($bundle.versionCode), expected $newCode." }
    $release = @{ name = $VersionName; versionCodes = @("$newCode"); status = 'completed' }
    if ($ReleaseNotes) { $release.releaseNotes = @(@{ language = 'en-US'; text = $ReleaseNotes }) }
    $trackBody = @{ track = $Track; releases = @($release) } | ConvertTo-Json -Depth 6
    Invoke-RestMethod -Method Put -Uri "$api/edits/$editId/tracks/$Track" -Headers $headers -ContentType 'application/json' -Body $trackBody | Out-Null
    Invoke-RestMethod -Method Post -Uri "$api/edits/${editId}:commit" -Headers $headers | Out-Null
} catch {
    try { Invoke-RestMethod -Method Delete -Uri "$api/edits/$editId" -Headers $headers | Out-Null } catch { }
    throw
}
Write-Host "Uploaded versionCode $newCode to the $Track track. Check Play Console for review status."
