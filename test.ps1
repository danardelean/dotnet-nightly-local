#!/usr/bin/env pwsh
#Requires -Version 7.0
# Tests for install.ps1 that need no Microsoft download: the pure functions, end-to-end runs on fake SDK folders (a fake
# `dotnet` that logs its calls) with the real RC1-band manifests from nuget.org, and the same against a local server that
# stands for the feeds, GitHub and the SDK hosts. Nothing depends on which channels exist or what they publish today.
# Needs PowerShell 7 and access to nuget.org and GitHub. Windows, macOS or Linux.
#   ./test.ps1
param([string]$Script = (Join-Path $PSScriptRoot 'install.ps1'))
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$Script = (Resolve-Path $Script).Path
$pwsh = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
$script:pass = 0; $script:fail = 0

function Ok([string]$Name) { $script:pass++; Write-Host "  ok   $Name" }
function Bad([string]$Name, $Got) { $script:fail++; Write-Host "  FAIL $Name`n       got: $Got" }
function Check([string]$Name, $Expected, $Actual) {
  if ("$Expected" -eq "$Actual") { Ok $Name } else { Bad "$Name (expected: $Expected)" $Actual }
}
# Runs install.ps1 in a child pwsh (real exit code, real stdout/stderr) from a working directory
function Run([string]$WorkingDirectory, [string[]]$Arguments) {
  $out = New-TemporaryFile; $err = New-TemporaryFile
  $p = Start-Process -FilePath $pwsh -ArgumentList (@('-NoProfile', '-NonInteractive', '-File', $Script) + $Arguments) `
    -WorkingDirectory $WorkingDirectory -RedirectStandardOutput $out -RedirectStandardError $err -PassThru -Wait -NoNewWindow
  $lines = @(Get-Content $out) + @(Get-Content $err)
  Remove-Item $out, $err -Force
  [pscustomobject]@{ Lines = $lines; Text = ($lines -join "`n"); ExitCode = $p.ExitCode }
}
function CountMatching($Lines, [string]$Pattern) { @($Lines | Where-Object { $_ -match $Pattern }).Count }
# The path a child process started in $Path reports as its working directory. On macOS /var/folders is a symlink to
# /private/var/folders: the OS resolves it for the child, Resolve-Path does not.
function PhysicalPath([string]$Path) {
  $prev = [IO.Directory]::GetCurrentDirectory()
  try { [IO.Directory]::SetCurrentDirectory($Path); [IO.Directory]::GetCurrentDirectory() }
  finally { [IO.Directory]::SetCurrentDirectory($prev) }
}
$nuget = 'https://api.nuget.org/v3/index.json'

Write-Host '== functions'
. $Script -DefineOnly
Check 'band rc.2'        '11.0.100-rc.2'      (Get-Band '11.0.100-rc.2.26504.105')
Check 'band rtm'         '11.0.100'           (Get-Band '11.0.100-rtm.26480.113')
Check 'band preview'     '11.0.100-preview.7' (Get-Band '11.0.100-preview.7.26380.1')
Check 'band alpha 12'    '12.0.100-alpha.1'   (Get-Band '12.0.100-alpha.1.26480.102')
Check 'band release'     '11.0.100'           (Get-Band '11.0.100')
Check 'band 2xx'         '11.0.200-rc.1'      (Get-Band '11.0.201-rc.1.26500.1')
Check 'label rc.2'       'rc.2'               (Get-Label '11.0.100-rc.2')
Check 'label none'       ''                   (Get-Label '11.0.100')
Check 'major'            '11'                 (Get-Major '11.0.100-rc.2.26504.105')
Check 'band 2xx daily: the build number is no lane' '11.0.200' (Get-Band '11.0.200-preview.26610.126')
Check 'band servicing'   '11.0.100'           (Get-Band '11.0.102')
Check 'bands for rc.2: its own' '11.0.100-rc.2' ((Get-BandsFor '11.0.100-rc.2') -join ' ')
Check 'bands for 2xx: 1xx after it' '11.0.200 11.0.100' ((Get-BandsFor '11.0.200') -join ' ')
Check 'bands for 2xx rc' '11.0.200-rc.1 11.0.100' ((Get-BandsFor '11.0.200-rc.1') -join ' ')
function Lanes([string]$Label, [string[]]$Versions) { $l = Get-LanePattern $Label; -join ($Versions | ForEach-Object { if ($_ -match $l) { 'y' } else { 'n' } }) }
Check 'lane rc.2: rc.2, not p2, rc.20 or a main build' 'yynnn' (Lanes 'rc.2' @('37.2.0-rc.2.84', '27.0.12212-net11-rc.2', '27.0.11720-net11-p2', '11.0.0-rc.20.1', '37.99.0-preview.1.4'))
Check 'lane preview.2: preview.2 and -p2, not p20' 'yynn' (Lanes 'preview.2' @('11.0.100-preview.2.1', '27.0.11720-net11-p2', '27.0.1-net11-p20', '37.2.0-rc.2.84'))
Check 'release band: no lane' '' (Get-LanePattern '')
Check 'url version: daily' '12.0.100-alpha.1.5' (Get-UrlVersion 'https://x/Sdk/12.0.100-alpha.1.5/dotnet-sdk-12.0.100-alpha.1.5-linux-x64.tar.gz')
Check 'url version: final number, with its build' '11.0.102 (build 11.0.102-servicing.5)' (Get-UrlVersion 'https://x/Sdk/11.0.102-servicing.5/dotnet-sdk-11.0.102-linux-x64.tar.gz')
Check 'flat nuget.org'   'https://api.nuget.org/v3-flatcontainer' (Get-FlatUrl $nuget)
Check 'flat dnceng'      'https://pkgs.dev.azure.com/dnceng/public/_packaging/dotnet11/nuget/v3/flat2' (Get-FlatUrl 'https://pkgs.dev.azure.com/dnceng/public/_packaging/dotnet11/nuget/v3/index.json')
Check 'pick rc over preview' '11.0.0-rc.2.26504.105' (Select-HighestVersion @('11.0.0-preview.7.26471.7', '11.0.0-rc.2.26504.105', '11.0.0-rc.2.26480.1'))
Check 'pick core'        '27.0.12211-net11-rc.2' (Select-HighestVersion @('26.5.12253-net11-rc.2', '27.0.12211-net11-rc.2', '27.0.12195-net11-rc.2'))
Check 'pick release > rc' '11.0.0'            (Select-HighestVersion @('11.0.0-rc.2.26504.105', '11.0.0'))
Check 'pick build number' '11.0.100-rc.2.26502.119' (Select-HighestVersion @('11.0.100-rc.2.26425.128', '11.0.100-rc.2.26502.119'))
Check 'pick empty'       ''                   (Select-HighestVersion @())
$spaced = Join-Path ([IO.Path]::GetTempPath()) ("nightly-space-" + [Guid]::NewGuid().ToString('N'))
foreach ($v in '11.0.100-rc.2.1', '11.0.100-rc.2.10', '11.0.100-rc.2.9') { New-Item -ItemType Directory -Force -Path (Join-Path $spaced "2026 Projects/sdk/$v") | Out-Null }
Check 'Get-NewestDir: a space in the path' '11.0.100-rc.2.10' (Get-NewestDir (Join-Path $spaced '2026 Projects/sdk'))
Remove-Item -Recurse -Force $spaced
Check 'pick keeps the feed' 'B' (Select-Highest @([pscustomobject]@{ Version = '1.0.0-rc.1'; Feed = 'A' }, [pscustomobject]@{ Version = '1.0.0-rc.2'; Feed = 'B' })).Feed
$newest10 = Get-NewestPublicRuntime 10
Check 'newest public .NET 10 runtime (nuget.org)' '10.0.' $newest10.Substring(0, 5)
Check 'newest public .NET 10 runtime is a release' $false $newest10.Contains('-')
Check 'no public .NET 99 runtime: empty, no error' '' (Get-NewestPublicRuntime 99)

Write-Host '== channels (network: GitHub and aka.ms; only the shape is checked)'
$channels = Run (Get-Location).Path @('-ListChannels')
$channels.Lines | ForEach-Object { Write-Host "     | $_" }
Check 'exit code'          '0' $channels.ExitCode
Check 'header'             ('{0,-20} {1}' -f 'channel', 'current daily SDK') $channels.Lines[0]
Check 'some channel has a daily' $true ((CountMatching ($channels.Lines | Select-Object -Skip 1) ' \d+\.\d+\.\d') -gt 0)
Check 'channel names look like channels' '0' (CountMatching ($channels.Lines | Select-Object -Skip 1 | ForEach-Object { ($_ -split ' +')[0] }) '^(?!\d+\.\d+\.\dxx(-[a-z0-9]+)?$)')
Check 'versions are versions or ?, never a web page' '0' (CountMatching ($channels.Lines | Select-Object -Skip 1 | ForEach-Object { ($_ -split ' +')[1] }) '^(?!(\?|\d+\.\d+\.\d+(-[A-Za-z0-9.]+)?)$)')
Check 'channel_version: unknown channel gives ?' '?' (Get-ChannelVersion 'no.such.channel')

Write-Host '== -Help'
$helpText = (Run (Get-Location).Path @('-Help')).Text
$options = @((Get-Command $Script).Parameters.Keys | Where-Object { [System.Management.Automation.PSCmdlet]::CommonParameters -notcontains $_ -and $_ -ne 'Help' })
Check 'every parameter is described' '' (@($options | Where-Object { $helpText -notmatch "(?m)^\s+-$_ [^\n]*\n\s+\S" }) -join ' ')

Write-Host '== channel required'
$r = Run (Get-Location).Path @('-NoGlobalJson')
Check 'no channel: exit 1' '1' $r.ExitCode
Check 'no channel: points at -ListChannels' $true (($r.Text -replace '\s+', ' ') -match '-Channel .*-ListChannels')
Check 'no dated default anywhere' '0' (CountMatching (Get-Content $Script) '\d+\.\d+\.\d{3}[-.][a-z0-9.]*\d{5}')

Write-Host '== compat manifest patch'
$t = Join-Path ([IO.Path]::GetTempPath()) ("nightly-test-" + [Guid]::NewGuid().ToString('N'))
$m = Join-Path $t 'sdk-manifests/11.0.100-rc.2/microsoft.net.workload.mono.toolchain.net10/11.0.100-rc.2.1'
New-Item -ItemType Directory -Force -Path $m | Out-Null
Set-Content -Path (Join-Path $m 'WorkloadManifest.json') -Value '{ "version": "10.0.99", "packs": { "Microsoft.NETCore.App.Runtime.Mono.android-x64": { "kind": "framework", "version": "10.0.99" }, "Microsoft.NET.Runtime.MonoAOTCompiler.Task": { "kind": "Sdk", "version": "10.0.99" } } }' -NoNewline
$patchLog = @(Update-CompatManifests $t 10 '10.0.12' 6>&1 | ForEach-Object { "$_" })
Check 'patch logs'       '  compat manifest microsoft.net.workload.mono.toolchain.net10: .NET 10.0.99 -> 10.0.12' ($patchLog -join "`n")
$patched = Get-Content -Raw (Join-Path $m 'WorkloadManifest.json')
Check 'patch applied'    '0' ([regex]::Matches($patched, '10\.0\.99').Count)
Check 'patch count'      '3' ([regex]::Matches($patched, '10\.0\.12').Count)
Check 'patch idempotent' '' (@(Update-CompatManifests $t 10 '10.0.12' 6>&1) -join '')
$patchLog = @(Update-CompatManifests $t 10 '10.0.13' 6>&1 | ForEach-Object { "$_" })
Check 'public runtime left alone (10.0.12 is older than 10.0.13)' '' ($patchLog -join "`n")
Check 'public runtime still referenced' '3' ([regex]::Matches((Get-Content -Raw (Join-Path $m 'WorkloadManifest.json')), '10\.0\.12').Count)
$patchLog = @(Update-CompatManifests $t 10 '10.0.13' -Force 6>&1 | ForEach-Object { "$_" })
Check 'explicit version always applied' '  compat manifest microsoft.net.workload.mono.toolchain.net10: .NET 10.0.12 -> 10.0.13' ($patchLog -join "`n")
Remove-Item -Recurse -Force $t

Write-Host '== end to end on a fake SDK folder (manifests from nuget.org, RC1 band)'
$root = Join-Path ([IO.Path]::GetTempPath()) ("nightly-e2e-" + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $root | Out-Null
$root = PhysicalPath $root   # the script runs from $root and prints the paths it sees there
$dotnetDir = Join-Path $root '.dotnet'
$SDKV = '11.0.100-rc.1.26451.107'
foreach ($d in "sdk/$SDKV", 'sdk/11.0.100-preview.7.26380.1', 'shared/Microsoft.NETCore.App/11.0.0-rc.1.1', 'shared/Microsoft.NETCore.App/11.0.0-preview.7.1', 'host/fxr/11.0.0-rc.1.1',
    'sdk-manifests/11.0.100-preview.6/microsoft.net.sdk.ios/26.5.11720-net11-p6',
    'metadata/workloads/Arm64/11.0.100-rc.1/InstallState', 'metadata/workloads/X64/11.0.100-rc.1/InstallState') {
  New-Item -ItemType Directory -Force -Path (Join-Path $dotnetDir $d) | Out-Null
}
Set-Content -Path (Join-Path $dotnetDir "sdk/$SDKV/KnownWorkloadManifests.txt") -Value "Microsoft.NET.Sdk.Android`nMicrosoft.NET.Sdk.iOS`nMicrosoft.NET.Sdk.Maui`nMicrosoft.NET.Workload.Mono.ToolChain.Current`nMicrosoft.NET.Workload.Mono.ToolChain.net10`nnot.a.real.manifest"
# stale baseline manifest in an older band folder, as a daily SDK ships it; pins left by an earlier install, where the
# SDK keeps them: metadata/workloads/<ProcessArchitecture>/<band>/InstallState
Set-Content -Path (Join-Path $dotnetDir 'sdk-manifests/11.0.100-preview.6/microsoft.net.sdk.ios/26.5.11720-net11-p6/WorkloadManifest.json') -Value '{ "version": "26.5.11720-net11-p6" }'
foreach ($a in 'Arm64', 'X64') { Set-Content -Path (Join-Path $dotnetDir "metadata/workloads/$a/11.0.100-rc.1/InstallState/default.json") -Value '{}' }
# an older version of a manifest in the band folder, as a previous run leaves it: the update must replace it
New-Item -ItemType Directory -Force -Path (Join-Path $dotnetDir 'sdk-manifests/11.0.100-rc.1/microsoft.net.sdk.ios/26.5.12000-net11-rc.1') | Out-Null
Set-Content -Path (Join-Path $dotnetDir 'sdk-manifests/11.0.100-rc.1/microsoft.net.sdk.ios/26.5.12000-net11-rc.1/WorkloadManifest.json') -Value '{ "version": "26.5.12000-net11-rc.1" }'
# fake dotnet: logs every call, answers `workload list`
$fakeLog = Join-Path $root 'dotnet-calls.log'
$env:FAKE_LOG = $fakeLog
if ($IsWindows) {
  $fakeDotnet = Join-Path $dotnetDir 'dotnet.cmd'
  Set-Content -Path $fakeDotnet -Value "@echo off`r`necho %CD% :: %*>> `"%FAKE_LOG%`"`r`nif `"%1 %2`"==`"workload list`" (echo Installed Workload Id    Manifest Version& echo maui-android             fake)`r`n" -Encoding ascii
} else {
  $fakeDotnet = Join-Path $dotnetDir 'dotnet'
  Set-Content -Path $fakeDotnet -Value "#!/usr/bin/env bash`necho `"`$PWD :: `$*`" >> `"`$FAKE_LOG`"`ncase `"`$1 `$2`" in `"workload list`") echo `"Installed Workload Id    Manifest Version`"; echo `"maui-android             fake`" ;; esac`n"
  & chmod +x $fakeDotnet
}
New-Item -ItemType File -Force -Path $fakeLog | Out-Null
# an old global.json pinning another version, which must not disturb the run
Set-Content -Path (Join-Path $root 'global.json') -Value '{ "sdk": { "version": "11.0.100-preview.7.26380.1", "paths": [ ".dotnet", "$host$" ] } }'

$run1 = Run $root @('-SkipSdk', '-NoDefaultFeeds', '-MauiBranch', 'none', '-Feeds', $nuget, '-Workloads', 'android,maui-android')
$run1.Lines | ForEach-Object { Write-Host "     | $_" }
$bandDir = Join-Path $dotnetDir 'sdk-manifests/11.0.100-rc.1'
Check 'exit code'            '0' $run1.ExitCode
Check 'SDK picked (newest in folder, not the pinned one)' "SDK $SDKV (band 11.0.100-rc.1) in $dotnetDir" (@($run1.Lines | Where-Object { $_ -like 'SDK *' }) -join '')
Check 'ios manifest placed'  '26.5.12194-net11-rc.1' ((Get-ChildItem (Join-Path $bandDir 'microsoft.net.sdk.ios') -Directory | ForEach-Object Name) -join ' ')
Check 'older ios manifest version replaced (update)' '1' @(Get-ChildItem (Join-Path $bandDir 'microsoft.net.sdk.ios') -Directory).Count
Check 'ios manifest files'   'WorkloadManifest.json WorkloadManifest.targets' ((Get-ChildItem (Join-Path $bandDir 'microsoft.net.sdk.ios/26.5.12194-net11-rc.1') -File | ForEach-Object Name | Where-Object { $_ -notlike '*Dependencies*' } | Sort-Object) -join ' ')
Check 'android manifest placed' '37.0.0-rc.1.2257' ((Get-ChildItem (Join-Path $bandDir 'microsoft.net.sdk.android') -Directory | ForEach-Object Name) -join ' ')
Check 'maui manifest placed' '11.0.0-rc.1.26451.6' ((Get-ChildItem (Join-Path $bandDir 'microsoft.net.sdk.maui') -Directory | ForEach-Object Name) -join ' ')
Check 'toolchain manifest placed' '11.0.100-rc.1.26425.128' ((Get-ChildItem (Join-Path $bandDir 'microsoft.net.workload.mono.toolchain.current') -Directory | ForEach-Object Name) -join ' ')
Check 'unknown manifest reported' '1' (CountMatching $run1.Lines 'not\.a\.real\.manifest: no not\.a\.real\.manifest\.manifest-11\.0\.100-rc\.1 on any feed')
Check 'stale baseline untouched' '26.5.11720-net11-p6' ((Get-ChildItem (Join-Path $dotnetDir 'sdk-manifests/11.0.100-preview.6/microsoft.net.sdk.ios') -Directory | ForEach-Object Name) -join ' ')
Check 'install state pins removed (every architecture folder)' '0' @(Get-ChildItem (Join-Path $dotnetDir 'metadata/workloads') -Recurse -Filter 'default.json' -File).Count
Check 'net10 compat manifest is public already (no patch line)' '0' (CountMatching $run1.Lines 'compat manifest')
$net10 = Get-Content -Raw (Get-ChildItem (Join-Path $bandDir 'microsoft.net.workload.mono.toolchain.net10') -Recurse -Filter WorkloadManifest.json | Select-Object -First 1).FullName | ConvertFrom-Json
Check 'net10 compat packs left at the manifest''s own public runtime' '10.0.12' (($net10.packs.PSObject.Properties.Value.version | Sort-Object -Unique) -join ' ')
$calls = @(Get-Content $fakeLog)
Check 'workload install call' "workload install android maui-android --skip-manifest-update --skip-sign-check --source $nuget" (@($calls | Where-Object { $_ -match 'workload install' } | ForEach-Object { ($_ -split ' :: ', 2)[1] }) -join '')
Check 'dotnet ran outside the repo dir' '0' (CountMatching $calls ('^' + [regex]::Escape($root) + ' ::'))
Check 'workload clean + list called' '2' (CountMatching $calls 'workload (clean|list)')
Check 'build servers shut down after a refresh' '1' (CountMatching $calls 'build-server shutdown')
Check 'global.json re-pinned' $SDKV ([regex]::Match((Get-Content -Raw (Join-Path $root 'global.json')), '11\.0\.100[^"]*').Value)
Check 'global.json relative path' '"paths": [ ".dotnet", "$host$" ],' (@(Get-Content (Join-Path $root 'global.json') | Where-Object { $_ -match 'paths' } | ForEach-Object { $_.Trim() }) -join '')
Check 'old SDK not pruned without -Prune' '2' @(Get-ChildItem (Join-Path $dotnetDir 'sdk') -Directory).Count
Check 'workload command hint' '1' (CountMatching $run1.Lines ([regex]::Escape("use $fakeDotnet workload list")))

Write-Host '== second run: idempotent, -ManifestsOnly, -NoGlobalJson, -Prune'
Remove-Item (Join-Path $root 'global.json') -Force
Set-Content -Path $fakeLog -Value '' -NoNewline
$run2 = Run $root @('-SkipSdk', '-NoDefaultFeeds', '-MauiBranch', 'none', '-Feeds', $nuget, '-ManifestsOnly', '-NoGlobalJson', '-Prune')
Check 'exit code'            '0' $run2.ExitCode
Check 'manifests present, not re-downloaded' '5' (CountMatching $run2.Lines '\(present\)')
Check 'no dotnet call'       '' ("$(Get-Content -Raw $fakeLog)".Trim())
Check 'no global.json'       $false (Test-Path (Join-Path $root 'global.json'))
Check 'pruned old sdk'       $SDKV ((Get-ChildItem (Join-Path $dotnetDir 'sdk') -Directory | ForEach-Object Name) -join ' ')
Check 'pruned old runtime'   '11.0.0-rc.1.1' ((Get-ChildItem (Join-Path $dotnetDir 'shared/Microsoft.NETCore.App') -Directory | ForEach-Object Name) -join ' ')
Check 'prune logged'         '2' (CountMatching $run2.Lines 'pruning')
$run2b = Run $root @('-SkipSdk', '-NoDefaultFeeds', '-MauiBranch', 'none', '-Feeds', $nuget, '-NoGlobalJson')
Check 'no workloads: hint instead of install' '1' (CountMatching $run2b.Lines ('No workloads requested \(-Workloads\)\. Later: .*workload install <id> --skip-manifest-update --skip-sign-check --source ' + [regex]::Escape($nuget)))
Check 'no workloads: still no dotnet call' '' ("$(Get-Content -Raw $fakeLog)".Trim())

Write-Host '== update: a newer SDK appears in the folder'
$NEWV = '11.0.100-rc.1.26470.101'
New-Item -ItemType Directory -Force -Path (Join-Path $dotnetDir "sdk/$NEWV") | Out-Null
Copy-Item (Join-Path $dotnetDir "sdk/$SDKV/KnownWorkloadManifests.txt") (Join-Path $dotnetDir "sdk/$NEWV/")
$run2c = Run $root @('-SkipSdk', '-NoDefaultFeeds', '-MauiBranch', 'none', '-Feeds', $nuget, '-ManifestsOnly', '-Prune')
Check 'exit code'            '0' $run2c.ExitCode
Check 'newer SDK picked'     "SDK $NEWV (band 11.0.100-rc.1) in $dotnetDir" (@($run2c.Lines | Where-Object { $_ -like 'SDK *' }) -join '')
Check 'same band: manifests kept' '5' (CountMatching $run2c.Lines '\(present\)')
Check 'older SDK pruned'     $NEWV ((Get-ChildItem (Join-Path $dotnetDir 'sdk') -Directory | ForEach-Object Name) -join ' ')
Check 'global.json re-pinned to the newer SDK' $NEWV ([regex]::Match((Get-Content -Raw (Join-Path $root 'global.json')), '11\.0\.100[^"]*').Value)
$SDKV = $NEWV

Write-Host '== -Dir outside cwd, -CompatRuntime override'
$other = Join-Path ([IO.Path]::GetTempPath()) ("nightly-other-" + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path (Join-Path $other "sdk/$SDKV") | Out-Null
$other = (Resolve-Path $other).Path
Copy-Item $fakeDotnet (Join-Path $other (Split-Path $fakeDotnet -Leaf))
Set-Content -Path (Join-Path $other "sdk/$SDKV/KnownWorkloadManifests.txt") -Value 'Microsoft.NET.Workload.Mono.ToolChain.net10'
$run3 = Run $root @('-SkipSdk', '-Dir', $other, '-NoDefaultFeeds', '-MauiBranch', 'none', '-Feeds', $nuget, '-ManifestsOnly', '-CompatRuntime', '10.0.5')
Check 'exit code'            '0' $run3.ExitCode
Check 'compat override applied' '1' (CountMatching $run3.Lines '-> 10\.0\.5')
Check 'global.json absolute path' ('"paths": [ "' + ($other -replace '\\', '/') + '", "$host$" ],') (@(Get-Content (Join-Path $root 'global.json') | Where-Object { $_ -match 'paths' } | ForEach-Object { $_.Trim() }) -join '')
Remove-Item -Recurse -Force $other
Check 'ConvertTo-JsonText: backslash, quote, tab' 'a\\b\"c\td' (ConvertTo-JsonText "a\b`"c`td")
if (-not $IsWindows) {
  # a quote is legal in folder names on macOS and Linux (PowerShell reads a backslash there as a separator)
  $oddParent = Join-Path ([IO.Path]::GetTempPath()) ("nightly-odd-" + [Guid]::NewGuid().ToString('N'))
  $odd = Join-Path (New-Item -ItemType Directory -Force -Path $oddParent).FullName 'we"ird dir'
  New-Item -ItemType Directory -Force -Path (Join-Path $odd "sdk/$SDKV") | Out-Null
  Copy-Item $fakeDotnet (Join-Path $odd (Split-Path $fakeDotnet -Leaf))
  Set-Content -LiteralPath (Join-Path $odd "sdk/$SDKV/KnownWorkloadManifests.txt") -Value 'Microsoft.NET.Workload.Mono.ToolChain.net10'
  # called as a native command: Start-Process (Run) joins its arguments into one string and breaks the embedded quote
  Push-Location $root
  $null = & $pwsh -NoProfile -NonInteractive -File $Script -SkipSdk -Dir $odd -NoDefaultFeeds -MauiBranch none -Feeds $nuget -ManifestsOnly 2>&1
  $code = $LASTEXITCODE
  Pop-Location
  Check 'quote in -Dir: exit code' '0' $code
  $parsed = try { (Get-Content -Raw (Join-Path $root 'global.json') | ConvertFrom-Json).sdk.paths[0] } catch { "invalid JSON: $_" }
  Check 'quote in -Dir: global.json is valid JSON naming the folder' $odd $parsed
  Push-Location $root
  $null = & $pwsh -NoProfile -NonInteractive -File $Script -Clean -Dir $odd 2>&1
  $code = $LASTEXITCODE
  Pop-Location
  Check 'quote in -Dir: -Clean removes its global.json' '0 False' "$code $(Test-Path (Join-Path $root 'global.json'))"
  Remove-Item -Recurse -Force -LiteralPath $oddParent
}

Write-Host '== -ListWorkloads (manifests discovered on nuget.org, RC1 band, no SDK download)'
$wm = Join-Path ([IO.Path]::GetTempPath()) ("nightly-wm-" + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $wm | Out-Null
Set-Content -Path (Join-Path $wm 'WorkloadManifest.json') -Value "{`n  // a comment`n  `"workloads`": {`n    `"maui`": { `"packs`": [ `"a`", ], },`n    `"runtimes-x`": { `"abstract`": true, },`n  },`n}"
Check 'manifest workload ids: comments, trailing commas, abstract skipped' 'maui' ((Get-ManifestWorkloads (Join-Path $wm 'WorkloadManifest.json')) -join ' ')
Remove-Item -Recurse -Force $wm
Clear-Content $fakeLog
$run6 = Run $root @('-ListWorkloads', '-Version', '11.0.100-rc.1.26425.128', '-NoDefaultFeeds', '-Feeds', $nuget, '-MauiBranch', 'none')
$run6.Lines | ForEach-Object { Write-Host "     | $_" }
Check 'list-workloads: exit code' '0' $run6.ExitCode
Check 'list-workloads: band from the version' 'SDK 11.0.100-rc.1.26425.128 (band 11.0.100-rc.1)' (@($run6.Lines | Where-Object { $_ -like 'SDK *' }) -join '')
Check 'list-workloads: maui manifest found on nuget.org' '  microsoft.net.sdk.maui: 11.0.0-rc.1.26451.6  (nuget.org)' (@($run6.Lines | Where-Object { $_ -like '  microsoft.net.sdk.maui:*' }) -join '')
$i = [array]::IndexOf($run6.Lines, '  microsoft.net.sdk.maui: 11.0.0-rc.1.26451.6  (nuget.org)')
Check 'list-workloads: maui workloads listed' $true ($i -ge 0 -and ($run6.Lines[$i + 1] -split ' ') -contains 'maui')
$j = -1; for ($k = 0; $k -lt $run6.Lines.Count; $k++) { if ($run6.Lines[$k] -like '  microsoft.net.workload.emscripten.current:*') { $j = $k; break } }
Check 'list-workloads: abstract-only manifest says so' $true ($j -ge 0 -and $run6.Lines[$j + 1].Contains('abstract workloads only'))
Check 'list-workloads: no dotnet call' '0' @(Get-Content $fakeLog -ErrorAction SilentlyContinue).Count
$run7 = Run $root @('-ListWorkloads')
Check 'list-workloads without a channel: exit 1' '1' $run7.ExitCode

Write-Host '== -Clean'
Set-Content -Path (Join-Path $root 'global.json') -Value '{ "sdk": { "version": "x", "paths": [ ".dotnet", "$host$" ] } }'
$c1 = Run $root @('-Clean')
Check 'exit code'            '0' $c1.ExitCode
Check 'folder removed'       $false (Test-Path $dotnetDir)
Check 'global.json pointing at it removed' $false (Test-Path (Join-Path $root 'global.json'))
Check 'clean logs both'      '2' (CountMatching $c1.Lines '^Removed ')
New-Item -ItemType Directory -Force -Path (Join-Path $root 'notdotnet/stuff') | Out-Null
Set-Content -Path (Join-Path $root 'notdotnet/stuff/file') -Value ''
$c2 = Run $root @('-Clean', '-Dir', 'notdotnet')
Check 'refuses a folder that is not a .NET folder: exit 1' '1' $c2.ExitCode
Check 'refuses: folder untouched' $true (Test-Path (Join-Path $root 'notdotnet/stuff/file'))
New-Item -ItemType Directory -Force -Path (Join-Path $root 'other-sdk/sdk/1.0.0') | Out-Null
Set-Content -Path (Join-Path $root 'global.json') -Value '{ "sdk": { "paths": [ ".elsewhere", "$host$" ] } }'
$c3 = Run $root @('-Clean', '-Dir', 'other-sdk')
Check 'clean by sdk/ marker: exit 0' '0' $c3.ExitCode
Check 'unrelated global.json kept' $true (Test-Path (Join-Path $root 'global.json'))

Remove-Item -Recurse -Force $root

# ---- the feeds, GitHub and the SDK hosts, from a local server --------------------------------------------------------
$srv = Join-Path ([IO.Path]::GetTempPath()) ("nightly-srv-" + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path (Join-Path $srv 'www') | Out-Null
$srv = PhysicalPath $srv; $www = Join-Path $srv 'www'
# serves $www; /dnceng/down* answers 503
$probe = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0); $probe.Start(); $port = $probe.LocalEndpoint.Port; $probe.Stop()
$W = "http://localhost:$port"
$listener = [Net.HttpListener]::new(); $listener.Prefixes.Add("$W/"); $listener.Start()
$server = Start-ThreadJob -ArgumentList $listener, $www -ScriptBlock {
  param($listener, $www)
  while ($listener.IsListening) {
    try { $c = $listener.GetContext() } catch { break }
    $path = $c.Request.Url.AbsolutePath; $file = Join-Path $www $path.TrimStart('/')
    if ($path.StartsWith('/dnceng/down')) { $c.Response.StatusCode = 503 }
    elseif (Test-Path $file -PathType Leaf) {
      $bytes = [IO.File]::ReadAllBytes($file)
      $c.Response.ContentType = if ($file -match '\.(nupkg|gz|zip)$') { 'application/octet-stream' } else { 'text/plain' }
      $c.Response.OutputStream.Write($bytes, 0, $bytes.Length)
    } else { $c.Response.StatusCode = 404 }
    $c.Response.Close()
  }
}
function Put([string]$Path, [string]$Text) { $p = Join-Path $www $Path; New-Item -ItemType Directory -Force -Path (Split-Path $p) | Out-Null; Set-Content -Path $p -Value $Text }
function PackageDir([string]$Feed, [string]$Id) { if ($Feed -eq 'nuget.org') { "nuget.org/$Id" } else { "dnceng/$Feed/nuget/v3/flat2/$Id" } }
# a package as the index of a feed (nuget.org or a dnceng name) shows it
function Package([string]$Feed, [string]$Id, [string]$PackageVersion) {
  $index = Join-Path $www "$(PackageDir $Feed $Id)/index.json"
  $versions = @(if (Test-Path $index) { (Get-Content -Raw $index | ConvertFrom-Json).versions }) + $PackageVersion
  Put "$(PackageDir $Feed $Id)/index.json" (@{ versions = $versions } | ConvertTo-Json)
}
# a manifest package, with the repository and commit of its .nuspec and its packs ("Id/Version")
function Manifest([string]$Feed, [string]$Id, [string]$Band, [string]$PackageVersion, [string]$WorkloadIds, [string]$Repo, [string]$Sha, [string[]]$Packs, [string]$Xcode) {
  $pkg = "$Id.manifest-$Band"; Package $Feed $pkg $PackageVersion
  $d = "$(PackageDir $Feed $pkg)/$PackageVersion"
  $source = if ($Repo) { "<repository type=`"git`" url=`"https://github.com/$Repo`" branch=`"b`" commit=`"$Sha`" />" } else { '' }
  Put "$d/$pkg.nuspec" "<package><metadata><id>$pkg</id>$source</metadata></package>"
  $packsJson = [ordered]@{}
  foreach ($p in $Packs) { $name, $v = $p -split '/'; $packsJson[$name] = @{ kind = 'sdk'; version = $v } }
  if ($Packs) { $packsJson['Aliased.Pack'] = @{ kind = 'sdk'; version = '1.0.0'; 'alias-to' = @{ 'osx-arm64' = 'Real.Pack.osx' } } }
  $workloadsJson = [ordered]@{}; foreach ($w in $WorkloadIds -split ' ') { $workloadsJson[$w] = @{} }
  $content = Join-Path $srv 'pkg/data'; New-Item -ItemType Directory -Force -Path $content | Out-Null
  Set-Content -Path (Join-Path $content 'WorkloadManifest.json') -Value (@{ version = $PackageVersion; workloads = $workloadsJson; packs = $packsJson } | ConvertTo-Json -Depth 5)
  $dependencies = Join-Path $content 'WorkloadDependencies.json'
  if ($Xcode) { Set-Content -Path $dependencies -Value (@{ $Id = @{ workload = @{ version = $PackageVersion }; xcode = [ordered]@{ version = "[$Xcode,)"; recommendedVersion = $Xcode } } } | ConvertTo-Json -Depth 5) }
  elseif (Test-Path $dependencies) { Remove-Item $dependencies }
  $nupkg = Join-Path $www "$d/$pkg.$PackageVersion.nupkg"
  [IO.Compression.ZipFile]::CreateFromDirectory((Join-Path $srv 'pkg'), $nupkg)
}
Add-Type -AssemblyName System.IO.Compression.FileSystem
$A = 'aaaaaaaa11111111111111111111111111111111'; $B = 'bbbbbbbb22222222222222222222222222222222'; $C = 'cccccccc33333333333333333333333333333333'
$sdk = 'microsoft.net.sdk'; $mono = 'microsoft.net.workload.mono.toolchain.current'
foreach ($f in 'dotnet11', 'dotnet12', 'general-testing', 'darc-pub-dotnet-dotnet-aaaaaaaa', 'darc-pub-dotnet-dotnet-aaaaaaaa-1', 'darc-pub-dotnet-macios-cccccccc', 'darc-pub-dotnet-maui-bbbbbbbb') { Put "dnceng/$f/nuget/v3/index.json" '{}' }
Manifest 'nuget.org' "$sdk.android" '11.0.100' '37.2.65' 'android' 'dotnet/android' $A
Manifest 'nuget.org' "$sdk.ios" '11.0.100' '27.2.40' 'ios'
Manifest 'nuget.org' "$sdk.maui" '11.0.100' '11.0.0' 'maui maui-android'
Manifest 'nuget.org' $mono '11.0.100' '11.0.101' 'wasm-tools'
# a maui with a pack next to it, one of a previous major on an isolated feed its NuGet.config names, and one nowhere
foreach ($f in 'dotnet11', 'general-testing') { Package $f 'real.pack.osx' '1.0.0'; Package $f 'microsoft.maui.sdk' '11.0.30' }
Package 'darc-pub-dotnet-macios-cccccccc' 'microsoft.ios.sdk.net10' '26.5.1'
$mauiPacks = 'Microsoft.Maui.Sdk/11.0.30', 'Microsoft.iOS.Sdk.net10/26.5.1'
Manifest 'dotnet11' "$sdk.maui" '11.0.100' '11.0.30-ci.inflight.1' 'maui maui-android' 'dotnet/maui' $B ($mauiPacks + 'Not.Anywhere/1.2.3')
Manifest 'general-testing' "$sdk.maui" '12.0.100-alpha.1' '12.0.0-ci.main.1' 'maui' 'dotnet/maui' $B $mauiPacks
Manifest 'dotnet12' "$sdk.ios" '12.0.100-alpha.1' '27.2.9-net12-p1' 'ios'
Put "raw/dotnet/maui/$B/NuGet.config" (('darc-pub-dotnet-macios-cccccccc', 'darc-pub-dotnet-macios-gone0000', 'dotnet10' | ForEach-Object { "<add key=`"$_`" value=`"https://pkgs.dev.azure.com/dnceng/public/_packaging/$_/nuget/v3/index.json`" />" }) -join "`n")
Put 'nuget.org/microsoft.netcore.app.ref/index.json' '{"versions":["10.0.16","11.0.1"]}'
# the script in a child pwsh, with every service replaced by the local one
function LocalRun([string]$WorkingDirectory, [hashtable]$Options, [string]$search = 'search') {
  $wrapper = Join-Path $srv 'run.ps1'
  $assign = @($Options.GetEnumerator() | ForEach-Object { $v = if ($_.Value -is [bool]) { '$' + $_.Value } else { "'" + $_.Value + "'" }; '$' + $_.Key + ' = ' + $v }) -join "`n"
  Set-Content -Path $wrapper -Value @"
. '$Script' -DefineOnly
`$Dnceng = '$W/dnceng'; `$NugetOrg = '$W/nuget.org/index.json'; `$NugetOrgFlat = '$W/nuget.org'; `$RawGithub = '$W/raw'; `$GithubApi = '$W/api'; `$FeedsApi = '$W/$search'; `$SdkHosts = @('$W/released', '$W/daily'); `$RetryDelay = 0
$assign
function Get-InstalledXcode { '27.2' }
try { if (`$ListWorkloads) { Show-Workloads } else { Invoke-Main } } catch { Write-Host `$_; exit 1 }
"@
  $out = New-TemporaryFile
  $p = Start-Process -FilePath $pwsh -ArgumentList @('-NoProfile', '-NonInteractive', '-File', $wrapper) -WorkingDirectory $WorkingDirectory -RedirectStandardOutput $out -PassThru -Wait -NoNewWindow
  $lines = @(Get-Content $out); Remove-Item $out -Force
  [pscustomobject]@{ Lines = $lines; Text = ($lines -join "`n"); ExitCode = $p.ExitCode }
}
# an SDK folder as the archive leaves it, with a fake dotnet
function New-FakeSdk([string]$Path, [string]$SdkVersion, [string]$Commit, [string]$Runtime) {
  New-Item -ItemType Directory -Force -Path (Join-Path $Path "sdk/$SdkVersion"), (Join-Path $Path "shared/Microsoft.NETCore.App/$Runtime") | Out-Null
  Set-Content -Path (Join-Path $Path "sdk/$SdkVersion/.version") -Value "$Commit`n$SdkVersion"
  Set-Content -Path (Join-Path $Path "sdk/$SdkVersion/KnownWorkloadManifests.txt") -Value "Microsoft.NET.Sdk.Android`nMicrosoft.NET.Sdk.iOS`nMicrosoft.NET.Sdk.Maui`nMicrosoft.NET.Workload.Mono.ToolChain.Current"
  Set-Content -Path (Join-Path $Path "sdk/$SdkVersion/Microsoft.NETCoreSdk.BundledVersions.props") -Value "<Project><PropertyGroup><BundledNETCoreAppPackageVersion>$Runtime</BundledNETCoreAppPackageVersion></PropertyGroup></Project>"
  if ($IsWindows) { Set-Content -Path (Join-Path $Path 'dotnet.cmd') -Value "@echo off`r`necho %*>> `"%FAKE_LOG%`"`r`n" -Encoding ascii }
  else { Set-Content -Path (Join-Path $Path 'dotnet') -Value "#!/usr/bin/env bash`necho `"`$*`" >> `"`$FAKE_LOG`""; & chmod +x (Join-Path $Path 'dotnet') }
}
# a manifest already in the folder
function Add-Bundled([string]$Path, [string]$Band, [string]$Id, [string]$ManifestVersion, [string]$Workload) {
  $d = Join-Path $Path "sdk-manifests/$Band/$Id/$ManifestVersion"; New-Item -ItemType Directory -Force -Path $d | Out-Null
  Set-Content -Path (Join-Path $d 'WorkloadManifest.json') -Value "{ `"version`": `"$ManifestVersion`", `"workloads`": { `"$Workload`": {} } }"
}
function Folders([string]$Path) { (@(Get-ChildItem $Path -Directory -ErrorAction SilentlyContinue | ForEach-Object Name | Sort-Object)) -join ' ' }
function Calls { @(Get-Content $env:FAKE_LOG) }
# the feeds of the last workload install, by name
function Sources {
  $call = @(Calls | Where-Object { $_ -like 'workload install*' })[-1]
  ([regex]::Matches($call, '--source (\S+)') | ForEach-Object { ($_.Groups[1].Value.Substring($W.Length + 1) -replace '^dnceng/', '').Split('/')[0] }) -join ' '
}
function New-Project([string]$Name) { $p = Join-Path $srv $Name; New-Item -ItemType Directory -Force -Path $p | Out-Null; Set-Content -Path $env:FAKE_LOG -Value '' -NoNewline; $p }
$env:FAKE_LOG = Join-Path $srv 'calls.log'

Write-Host '== servicing SDK (final version number): provenance feeds, nothing downgraded'
$p = New-Project 'svc'; $d = Join-Path $p '.dotnet'; $m = Join-Path $d 'sdk-manifests/11.0.100'
New-FakeSdk $d '11.0.102' $A '11.0.2'
Add-Bundled $d '11.0.100' $mono '11.0.102' 'wasm-tools'; Add-Bundled $d '11.0.100' $mono '11.0.101' 'wasm-tools'
Add-Bundled $d '11.0.100' "$sdk.ios" '27.2.50' 'ios'; Add-Bundled $d '11.0.100' "$sdk.android" '37.2.10' 'android'
$r = LocalRun $p @{ SkipSdk = $true; Workloads = 'maui,android' }
$r.Lines | ForEach-Object { Write-Host "     | $_" }
Check 'exit code' '0' $r.ExitCode
Check 'the SDK''s own runtime manifest stays, alone, though nuget.org has another' '11.0.102' (Folders "$m/$mono")
Check 'a bundled manifest newer than the feeds'' is kept' '27.2.50' (Folders "$m/$sdk.ios")
Check 'an older bundled manifest is replaced' '37.2.65' (Folders "$m/$sdk.android")
Check 'the newest maui, from dotnet11' '11.0.30-ci.inflight.1' (Folders "$m/$sdk.maui")
Check 'sources: the feeds of the SDK''s commit and the one with the pack the others lack' 'nuget.org dotnet11 darc-pub-dotnet-dotnet-aaaaaaaa darc-pub-dotnet-dotnet-aaaaaaaa-1 darc-pub-dotnet-macios-cccccccc' (Sources)
Check 'a pack that is nowhere is reported, and only that' '      ! not.anywhere 1.2.3 is on none of the feeds: a workload that needs it will not install' (@($r.Lines | Where-Object { $_ -match '  ! ' }) -join '|')
$r = LocalRun $p @{ SkipSdk = $true; Workloads = 'maui,android' }
Check 'second run: nothing changes' '3' (CountMatching $r.Lines '\(present\)')

Write-Host '== NuGet.config: the same feeds, its own package folder'
function ConfigOf([string]$Path) { try { $x = [xml](Get-Content -Raw $Path) } catch { return 'not XML' }; "$(($x.configuration.packageSources.add | ForEach-Object key) -join ' ') | $($x.configuration.config.add.value)" }
function Entries([string]$Path) { (@(Get-ChildItem $Path -Force | ForEach-Object Name | Sort-Object)) -join ' ' }
Check 'written: the feeds of the install, packages inside the folder' 'nuget.org dotnet11 darc-pub-dotnet-dotnet-aaaaaaaa darc-pub-dotnet-dotnet-aaaaaaaa-1 darc-pub-dotnet-macios-cccccccc | .dotnet/nuget-packages' (ConfigOf (Join-Path $p 'NuGet.config'))
$mine = Join-Path $srv 'mine'; $none = Join-Path $srv 'none'; $ours = Join-Path $srv 'ours'
foreach ($x in $mine, $none) { New-Item -ItemType Directory -Force -Path $x | Out-Null; Copy-Item -Recurse $d $x }
Copy-Item -Recurse $p $ours
Set-Content -Path (Join-Path $mine 'nuget.config') -Value '<configuration />'
$r = LocalRun $mine @{ SkipSdk = $true; ManifestsOnly = $true }
Check 'one that is not ours: untouched' '<configuration />' (Get-Content (Join-Path $mine 'nuget.config'))
Check 'one that is not ours: what to add is printed' '1 1' "$(CountMatching $r.Lines '<add key="dotnet11" value="http') $(CountMatching $r.Lines 'globalPackagesFolder" value="\.dotnet/nuget-packages"')"
$r = LocalRun $none @{ SkipSdk = $true; ManifestsOnly = $true; NoNugetConfig = $true }
Check '-NoNugetConfig: global.json only' '.dotnet global.json' (Entries $none)
Remove-Item (Join-Path $none 'global.json')
$r = LocalRun $none @{ SkipSdk = $true; ManifestsOnly = $true; NoGlobalJson = $true }
Check '-NoGlobalJson: neither' '.dotnet' (Entries $none)
$r = LocalRun $mine @{ Clean = $true }
Check '-Clean keeps one that is not ours' 'nuget.config' (Entries $mine)
$r = LocalRun $ours @{ Clean = $true }
Check '-Clean removes ours' '' (Entries $ours)
$odd = Join-Path $srv 'odd'; New-Item -ItemType Directory -Force -Path $odd | Out-Null; Copy-Item -Recurse $d (Join-Path $odd 'a&b--c')
$r = LocalRun $odd @{ SkipSdk = $true; ManifestsOnly = $true; Dir = 'a&b--c' }
Check 'a folder name with & and --: valid XML' 'a&b--c/nuget-packages' ((ConfigOf (Join-Path $odd 'NuGet.config')) -replace '.*\| ', '')
$r = LocalRun $odd @{ Clean = $true; Dir = 'a&b--c' }
Check 'and -Clean still knows it' '' (Entries $odd)

Write-Host '== a workload no manifest defines, a feed that is down: the run ends, nothing installed'
Set-Content -Path $env:FAKE_LOG -Value '' -NoNewline; $before = Get-Content -Raw (Join-Path $p 'global.json')
$r = LocalRun $p @{ SkipSdk = $true; Workloads = 'maui,no-such,nor-this' }
Check 'undefined workload: exit 1' '1' $r.ExitCode
Check 'undefined workload: named, with what there is' '1' (CountMatching $r.Lines 'defines: no-such, nor-this\. Nothing was installed; the workloads it has: android ios maui maui-android wasm-tools')
Check 'undefined workload: no dotnet call' '0' @(Calls).Count
Check 'undefined workload: global.json untouched' $before (Get-Content -Raw (Join-Path $p 'global.json'))
$r = LocalRun $p @{ SkipSdk = $true; Workloads = 'maui'; Feeds = "$W/dnceng/down/nuget/v3/index.json" }
Check 'feed down (503): exit 1' '1' $r.ExitCode
Check 'feed down: says which and why' '1' (CountMatching $r.Lines 'no usable answer from .*/dnceng/down/.*HTTP 503')
Check 'feed down: no dotnet call' '0' @(Calls).Count
Check 'feed down: manifests untouched' '37.2.65' (Folders "$m/$sdk.android")

Write-Host '== -MauiBranch, -NoDefaultFeeds'
$r = LocalRun $p @{ SkipSdk = $true; NoDefaultFeeds = $true; Feeds = "$W/nuget.org/index.json"; MauiBranch = $B; Workloads = 'maui' }
Check 'branch feeds added, no provenance, no default feeds' 'darc-pub-dotnet-macios-cccccccc nuget.org' (Sources)
$r = LocalRun $p @{ SkipSdk = $true; MauiBranch = 'no-such-branch' }
Check 'unknown branch: exit 1' '1' $r.ExitCode

Write-Host '== 11.0.2xx: the 11.0.100 manifests until the band has its own'
$p = New-Project '2xx'; $d = Join-Path $p '.dotnet'
New-FakeSdk $d '11.0.200-preview.26610.126' $C '11.0.0'; Add-Bundled $d '11.0.100' "$sdk.maui" '11.0.0' 'maui'
$r = LocalRun $p @{ SkipSdk = $true; Workloads = 'maui' }
Check 'exit code' '0' $r.ExitCode
Check 'band' "SDK 11.0.200-preview.26610.126 (band 11.0.200) in $d" (@($r.Lines | Where-Object { $_ -like 'SDK *' }) -join '')
Check 'maui updated in the 11.0.100 folder' '11.0.30-ci.inflight.1' (Folders "$d/sdk-manifests/11.0.100/$sdk.maui")
Check 'no empty 11.0.200 folder' '11.0.100' (Folders "$d/sdk-manifests")
Check 'maui installed' '1' (CountMatching (Calls) '^workload install maui ')
Manifest 'dotnet11' "$sdk.maui" '11.0.200' '11.0.200-own' 'maui'
$r = LocalRun $p @{ SkipSdk = $true; Workloads = 'maui' }
Check 'its own band wins once published' '11.0.200-own' (Folders "$d/sdk-manifests/11.0.200/$sdk.maui")

Write-Host '== alpha: maui only exists as a CI build'
$p = New-Project 'alpha'; $d = Join-Path $p '.dotnet'
New-FakeSdk $d '12.0.100-alpha.1.26615.101' $C '12.0.0-alpha.1.26615.101'; Add-Bundled $d '11.0.100-rc.1' "$sdk.maui" '11.0.0-rc.1.9' 'maui'
$r = LocalRun $p @{ SkipSdk = $true; Workloads = 'maui,ios' }
Check 'exit code' '0' $r.ExitCode
Check 'maui from the CI feed' '1' (CountMatching $r.Lines "$sdk\.maui: 12\.0\.0-ci\.main\.1  \(general-testing\)")
Check 'the CI feed is a source because a manifest came from it' 'nuget.org dotnet12 general-testing darc-pub-dotnet-macios-cccccccc' (Sources)
Check 'the older band''s maui is left alone' '11.0.0-rc.1.9' (Folders "$d/sdk-manifests/11.0.100-rc.1/$sdk.maui")
Manifest 'general-testing' "$sdk.maui" '12.0.100-alpha.1' '12.0.0-ci.main.2' 'maui'
$r = LocalRun $p @{ SkipSdk = $true; Workloads = 'maui' }
Check 'a newer CI build replaces the one in the folder' '12.0.0-ci.main.2' (Folders "$d/sdk-manifests/12.0.100-alpha.1/$sdk.maui")

Write-Host '== a released SDK: nuget.org only'
Put 'released/Sdk/11.0.101/productCommit-linux-x64.txt' "sdk_commit=`"$A`" sdk_version=`"11.0.101`""
$r = LocalRun $srv @{ ListWorkloads = $true; Version = '11.0.101' }
Check 'exit code' '0' $r.ExitCode
Check 'one feed' '1 1' "$(CountMatching $r.Lines '^  http') $(CountMatching $r.Lines '^  http.*/nuget\.org/')"
Check 'the released maui, not the newer CI one' '1' (CountMatching $r.Lines "$sdk\.maui: 11\.0\.0  \(nuget\.org\)")
Put 'released/Sdk/11.0.100-rc.1.5/productCommit-linux-x64.txt' "sdk_commit=`"$A`" sdk_version=`"11.0.100-rc.1.5`""
$r = LocalRun $srv @{ ListWorkloads = $true; Version = '11.0.100-rc.1.5' }
Check 'a released prerelease: the nightly feeds too' $true ((CountMatching $r.Lines '^  http') -gt 1)

Write-Host '== -PlatformFixes: the newest builds of the release branches, for the Xcode there is'
function Sha([string]$Digit) { $Digit * 40 }
function Commits([string]$Repo, [string[]]$Digits) { Put "api/repos/$Repo/commits" (ConvertTo-Json -Depth 5 @($Digits | ForEach-Object { @{ sha = (Sha $_); parents = @(@{ sha = 'f' * 40 }) } })) }
Commits 'dotnet/macios' @('1', '2', '3', '4', '5'); Commits 'dotnet/android' @('6', '7')
foreach ($f in 'macios-22222222', 'macios-33333333', 'macios-44444444', 'macios-55555555', 'android-66666666', 'android-77777777') { Put "dnceng/darc-pub-dotnet-$f/nuget/v3/index.json" '{}' }
Manifest 'darc-pub-dotnet-macios-22222222' "$sdk.ios" '11.0.100' '27.3.9' 'ios' 'dotnet/macios' (Sha '2') $null '27.3'
Manifest 'darc-pub-dotnet-macios-33333333' "$sdk.ios" '11.0.100' '27.3.8' 'ios' 'dotnet/macios' (Sha '3') $null '27.3'
Manifest 'darc-pub-dotnet-macios-44444444' "$sdk.ios" '11.0.100' '27.2.60' 'ios' 'dotnet/macios' (Sha '4') $null '27.2'
Manifest 'darc-pub-dotnet-macios-55555555' "$sdk.ios" '11.0.100' '27.2.55' 'ios' 'dotnet/macios' (Sha '5') $null '27.2'
Manifest 'darc-pub-dotnet-android-66666666' "$sdk.android" '11.0.100' '37.2.99' 'android' 'dotnet/android' (Sha '6')
Manifest 'darc-pub-dotnet-android-77777777' "$sdk.android" '11.0.100' '37.2.98' 'android' 'dotnet/android' (Sha '7')
$p = New-Project 'fixes'; $d = Join-Path $p '.dotnet'; $m = Join-Path $d 'sdk-manifests/11.0.100'
New-FakeSdk $d '11.0.102' $A '11.0.2'; Add-Bundled $d '11.0.100' $mono '11.0.102' 'wasm-tools'
$r = LocalRun $p @{ SkipSdk = $true; Workloads = 'ios' }
Check 'without it: the released ones' '27.2.40 37.2.65' "$(Folders "$m/$sdk.ios") $(Folders "$m/$sdk.android")"
$r = LocalRun $p @{ SkipSdk = $true; PlatformFixes = $true; Workloads = 'ios' }
Check 'exit code' '0' $r.ExitCode
Check 'ios: the newest for Xcode 27.2, past the ones for 27.3' '27.2.60' (Folders "$m/$sdk.ios")
Check 'android: the newest' '37.2.99' (Folders "$m/$sdk.android")
Check 'sources: the feeds of those two commits' 'nuget.org dotnet11 darc-pub-dotnet-dotnet-aaaaaaaa darc-pub-dotnet-dotnet-aaaaaaaa-1 darc-pub-dotnet-android-66666666 darc-pub-dotnet-macios-44444444 darc-pub-dotnet-macios-cccccccc' (Sources)
$r = LocalRun $p @{ SkipSdk = $true; Workloads = 'ios' }
Check 'a later run without it keeps them' '27.2.60 37.2.99' "$(Folders "$m/$sdk.ios") $(Folders "$m/$sdk.android")"
Check 'no Xcode note when they match' '0' (CountMatching $r.Lines 'made for Xcode')
Manifest 'nuget.org' "$sdk.ios" '11.0.100' '27.3.20' 'ios' '' '' $null '27.3'
$r = LocalRun $p @{ SkipSdk = $true; Workloads = 'ios' }
Check 'an ios for another Xcode: said so' '1' (CountMatching $r.Lines '! made for Xcode 27\.3, this Mac has 27\.2')
$r = LocalRun $p @{ SkipSdk = $true; PlatformFixes = $true; Workloads = 'ios' }
Check 'with it, the one for this Xcode wins over a higher one, on a feed or in the folder' '27.2.60' (Folders "$m/$sdk.ios")
Remove-Item -Recurse -Force $d; New-FakeSdk $d '11.0.102' $A '11.0.2'; Add-Bundled $d '11.0.100' $mono '11.0.102' 'wasm-tools'
$index = Join-Path $www "nuget.org/$sdk.ios.manifest-11.0.100/index.json"; $saved = Get-Content -Raw $index; Set-Content $index '{"versions":["27.2.40"]}'
$r = LocalRun $p @{ SkipSdk = $true; PlatformFixes = $true; ManifestsOnly = $true }; $r = LocalRun $p @{ SkipSdk = $true; Workloads = 'ios' }
Check 'manifests first, packs in a later run: their feeds are still sources' 'darc-pub-dotnet-android-66666666 darc-pub-dotnet-macios-44444444' (@((Sources) -split ' ' | Where-Object { $_ -match 'android|macios-4' } | Sort-Object) -join ' ')
Check 'and in NuGet.config' $true ((Get-Content -Raw (Join-Path $p 'NuGet.config')).Contains('key="darc-pub-dotnet-macios-44444444"'))
Set-Content $index $saved
$r = LocalRun (Join-Path $srv 'alpha') @{ SkipSdk = $true; PlatformFixes = $true; Workloads = 'ios' }
Check 'prerelease band: nothing to add' '1' (CountMatching $r.Lines 'PlatformFixes: nothing to add')

Write-Host '== the same SDK version built again'
$p = New-Project 'rebuild'; $d = Join-Path $p '.dotnet'
$ext = if ($IsWindows) { 'zip' } else { 'tar.gz' }
Put 'daily/Sdk/11.0.102-servicing.2/productCommit-linux-x64.txt' "sdk_commit=`"$A`" sdk_version=`"11.0.102`""
New-FakeSdk (Join-Path $srv 'archive') '11.0.102' $A '11.0.2'
& tar -caf (Join-Path $www "daily/Sdk/11.0.102-servicing.2/dotnet-sdk-11.0.102-$(Get-Rid).$ext") -C (Join-Path $srv 'archive') .
New-FakeSdk $d '11.0.102' $C '11.0.2'
$pack = Join-Path $d 'packs/Some.Runtime.Pack'; $record = Join-Path $d 'metadata/workloads/InstalledPacks/v1/Some.Runtime.Pack'
New-Item -ItemType Directory -Force -Path "$pack/11.0.2", "$pack/10.0.16", "$record/11.0.2", (Join-Path $d 'sdk/11.0.101'), (Join-Path $d 'nuget-packages/microsoft.netcore.app.ref/11.0.2'), (Join-Path $d 'nuget-packages/microsoft.netcore.app.ref/1.0.0') | Out-Null
$archive = Join-Path $www "daily/Sdk/11.0.102-servicing.2/dotnet-sdk-11.0.102-$(Get-Rid).$ext"; Move-Item $archive "$archive.good"; Set-Content $archive 'not an archive'
$r = LocalRun $p @{ Version = '11.0.102-servicing.2'; ManifestsOnly = $true }
Check 'the new build does not arrive: exit 1' '1' $r.ExitCode
Check 'the old one is still whole' "$C 10.0.16 11.0.2" "$(Get-Content (Join-Path $d 'sdk/11.0.102/.version') -TotalCount 1) $(Folders $pack)"
Move-Item -Force "$archive.good" $archive
$r = LocalRun $p @{ Version = '11.0.102-servicing.2'; ManifestsOnly = $true }
Check 'exit code' '0' $r.ExitCode
Check 'said so' '1' (CountMatching $r.Lines "is the build of commit cccccccc, today's is aaaaaaaa: replacing it")
Check 'the new build is in place' $A (Get-Content (Join-Path $d 'sdk/11.0.102/.version') -TotalCount 1)
Check 'packs and records of the old build removed, others kept' '10.0.16|' "$(Folders $pack)|$(Folders $record)"
Check 'its packages in the folder''s cache removed too' '1.0.0' (Folders (Join-Path $d 'nuget-packages/microsoft.netcore.app.ref'))
Check 'another SDK in the folder kept' '11.0.101 11.0.102' (Folders (Join-Path $d 'sdk'))
$r = LocalRun $p @{ Version = '11.0.102-servicing.2'; ManifestsOnly = $true }
Check 'same build again: kept' '0|1' "$(CountMatching $r.Lines 'replacing it')|$(CountMatching $r.Lines 'is already installed')"
$r = LocalRun $p @{ Version = '9.9.999'; ManifestsOnly = $true }
Check 'a build that does not exist: exit 1' '1' $r.ExitCode
$r = LocalRun $p @{ ListWorkloads = $true; Version = '11.0.102-servicing.2' }
Check 'list-workloads on a daily: exit 0' '0' $r.ExitCode
$r = LocalRun $p @{ ListWorkloads = $true; Version = '11.0.102-servicing.2' } 'dnceng/down'
Check 'list-workloads, the feed search is down: exit 1, no list' '1 0' "$($r.ExitCode) $(CountMatching $r.Lines '^Install:')"
$listener.Stop(); Remove-Job $server -Force; Remove-Item -Recurse -Force $srv

Write-Host ''
Write-Host "passed: $script:pass  failed: $script:fail"
if ($script:fail -ne 0) { exit 1 }
