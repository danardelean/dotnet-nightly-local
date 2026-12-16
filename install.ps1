#!/usr/bin/env pwsh
#Requires -Version 7.0

<#
.SYNOPSIS
install.ps1 (dotnet-nightly-local): a .NET nightly SDK and any of its workloads in a folder of your choice.
PowerShell 7 on Windows, macOS or Linux; the same options and behaviour as install.sh.

.DESCRIPTION
Nothing is written to the machine-wide .NET install: the SDK, its runtime, the workload manifests and packs all land
in one folder (default ./.dotnet), and a global.json in the current directory makes the regular `dotnet` command
pick that SDK up from there ("sdk.paths", a .NET 10 SDK host feature). Run it again to update: a newer daily is
installed next to the old one, the manifests are refreshed, global.json is re-pinned (-Prune drops the old SDKs).
-Clean removes the folder and the global.json that points at it.

Builds (`dotnet build`, the IDE) find the SDK, the workload manifests and the packs through global.json. The
`dotnet workload ...` commands do not: they look at the folder of the dotnet executable that runs them, so run them
as DIR/dotnet workload list (or put DIR first on PATH).

How it works
  1. SDK: the aka.ms link of the SDK archive (https://aka.ms/dotnet/<channel>/<quality>/dotnet-sdk-<rid>.zip|tar.gz)
     redirects to the build's own URL, which carries the version; the archive and its .sha512 are downloaded and the
     archive is extracted with tar into DIR. Microsoft's dotnet-install scripts are not used: the .ps1 one is
     Windows-only and the .sh one is Unix-only.
  2. Feeds: the dotnet<major> feed and nuget.org, plus the isolated feeds found from the builds' own provenance. A build
     with a final version number (an SDK 11.0.102 before its release day) is not on dotnet<major>: it goes to a feed named
     after its commit, darc-pub-<owner>-<repo>-<commit>, and the commit is in sdk/<version>/.version. Every workload
     manifest package names its repository and commit too, and the NuGet.config of that commit lists the isolated feeds of
     the older packs the manifest still refers to; a feed is used when it has a pack that the others lack. Nothing depends on how the branches of the day are called.
     A released final SDK (-Quality ga, or its exact version) needs nuget.org only, and gets nothing newer from elsewhere.
  3. Manifests: for every manifest id the SDK lists (KnownWorkloadManifests.txt) the newest package of the SDK's own
     version band (<id>.Manifest-<band>, or an earlier release band's: an 11.0.2xx SDK uses the 11.0.100 ones until it
     has its own) is placed in sdk-manifests/<band>/, what dotnet/maui's own build does. Builds of the band's own
     prerelease lane (its rc.N or preview.N label) win over other lanes that publish into the band, a manifest the SDK
     brought is never replaced by an older one, and those of the SDK's own build (the runtime ones) stay as they are.
     A workload that only exists as a CI build (maui for an alpha) is taken from the CI feed.
  4. Compat manifests: the *-net<previous> workloads (pulled in by maui, ios, android, wasm-tools for apps on the
     previous .NET) reference the previous runtime the SDK was built with, often a servicing release that reaches
     nuget.org only on Patch Tuesday. They are pointed at the newest public one instead; they are not used to build
     for the new .NET anyway.
  5. Packs: `dotnet workload install` with --skip-manifest-update (exactly the manifests placed above) from the same
     feeds plus nuget.org. `dotnet workload clean` drops packs of replaced manifests.
  6. NuGet.config: a restore needs the same feeds, and its packages go to DIR/nuget-packages instead of the cache of the
     whole machine: before its release day a servicing runtime already has its final version number, and a copy of it left
     in that cache would later stand in for the released one. An existing NuGet.config is left alone (what to add to it is
     printed).

.PARAMETER Dir
Install folder (default: ./.dotnet).
.PARAMETER Channel
Daily-build channel, a release/* branch of dotnet/dotnet without the prefix (see -ListChannels); required unless
-Version or -SkipSdk is given.
.PARAMETER Quality
daily | preview | ga (default: daily).
.PARAMETER Version
An exact SDK version instead of the newest build of the channel.
.PARAMETER Workloads
Workloads to install, comma-separated: maui, ios, android, maui-android, maui-windows, wasm-tools, aspire ...
(default: none, the SDK and the refreshed manifests only).
.PARAMETER MauiBranch
Also search the feeds that the NuGet.config of this dotnet/maui branch lists (default: none; the feeds normally follow
from the builds themselves, see "How it works").
.PARAMETER PlatformFixes
iOS, Mac Catalyst, macOS, tvOS and Android from the newest builds of the release branches of dotnet/macios and
dotnet/android instead of the newest released ones; of the Apple builds, on a Mac, the newest one made for its Xcode.
.PARAMETER Feeds
Extra NuGet v3 feeds to search for manifests and packs, comma-separated.
.PARAMETER NoDefaultFeeds
Search only -Feeds and -MauiBranch: not the dotnet<major> feed, nuget.org, the isolated feeds of the builds' own commits,
nor the CI feed.
.PARAMETER CompatRuntime
Runtime version for the previous major's compat manifests. By default they are patched only when the runtime they
reference is not on nuget.org yet, to the newest one that is; an explicit version is always applied.
.PARAMETER NoGlobalJson
Do not write global.json, nor NuGet.config, in the current directory.
.PARAMETER NoNugetConfig
Do not write NuGet.config in the current directory.
.PARAMETER SkipSdk
Do not (re)install the SDK; use the newest one already in DIR.
.PARAMETER ManifestsOnly
Stop after placing the manifests (no workload install).
.PARAMETER Prune
Remove older SDK, runtime and host versions from DIR.
.PARAMETER ListChannels
Show the channels that currently have daily builds, with today's SDK version, and exit.
.PARAMETER ListWorkloads
Show the manifests of the channel's band on the feeds and the workload ids each defines, without downloading the SDK
(with -Channel or -Version), and exit.
.PARAMETER Clean
Remove DIR and, in the current directory, the global.json that points at it and the NuGet.config written for it, and exit.
.PARAMETER DefineOnly
Dot-source the script for its functions and do nothing (used by test.ps1).

.EXAMPLE
./install.ps1 -Channel 12.0.1xx -Workloads maui
.EXAMPLE
./install.ps1 -ListChannels
#>
[CmdletBinding()]
param(
  [string]$Dir = './.dotnet',
  [string]$Channel = '',
  [ValidateSet('daily', 'preview', 'ga')][string]$Quality = 'daily',
  [string]$Version = '',
  [string]$Workloads = '',
  [string]$MauiBranch = 'none',
  [switch]$PlatformFixes,
  [string]$Feeds = '',
  [switch]$NoDefaultFeeds,
  [string]$CompatRuntime = '',
  [switch]$NoGlobalJson,
  [switch]$NoNugetConfig,
  [switch]$SkipSdk,
  [switch]$ManifestsOnly,
  [switch]$Prune,
  [switch]$ListChannels,
  [switch]$ListWorkloads,
  [switch]$Clean,
  [switch]$DefineOnly,
  [switch]$Help
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$NugetOrg = 'https://api.nuget.org/v3/index.json'
$NugetOrgFlat = 'https://api.nuget.org/v3-flatcontainer'
$Dnceng = 'https://pkgs.dev.azure.com/dnceng/public/_packaging'
$BuildsTableUrl = 'https://raw.githubusercontent.com/dotnet/dotnet/main/docs/builds-table.md'
$AkamsChannelsUrl = 'https://raw.githubusercontent.com/dotnet/arcade/main/src/Microsoft.DotNet.Build.Tasks.Feed/src/model/PublishingConstants.cs'
$FeedsApi = 'https://feeds.dev.azure.com/dnceng/public/_apis/packaging/feeds'
$GithubApi = 'https://api.github.com'
$RawGithub = 'https://raw.githubusercontent.com'
$SdkHosts = @('https://builds.dotnet.microsoft.com/dotnet', 'https://ci.dot.net/public')
$CiFeed = 'general-testing'   # where dotnet/maui's main branch publishes
$HttpTimeout = 60
$RetryDelay = 2
$Released = $false
$AppleLike = ''   # with -PlatformFixes, how the versions made for the installed Xcode start ("27.2.")

function Write-Log([string]$Message) { Write-Host $Message }
function Fail([string]$Message) { throw "error: $Message" }

# HTTP. The response of a GET, or $null when nothing answered; timeouts, 429 and 5xx are tried again.
function Invoke-Http([string]$Url) {
  $r = $null
  foreach ($try in 1..4) {
    try { $r = Invoke-WebRequest -Uri $Url -TimeoutSec $HttpTimeout -SkipHttpErrorCheck } catch { $r = $null }
    if ($null -ne $r -and $r.StatusCode -ne 429 -and $r.StatusCode -lt 500) { break }
    if ($try -lt 4) { Start-Sleep -Seconds ($try * $RetryDelay) }
  }
  $r
}
# The body of URL, '' for a 404. Any other answer ends the run: a feed that is down must not pass for a feed that does not
# have the package. (Raw text: Invoke-RestMethod would parse XML such as NuGet.config into an object.)
function Get-Text([string]$Url) {
  $r = Invoke-Http $Url
  $code = if ($null -eq $r) { 0 } else { [int]$r.StatusCode }
  if ($code -eq 404) { return '' }
  if ($code -ne 200) { Fail "no usable answer from $Url (HTTP $code): nothing was decided on it, run the script again" }
  if ($r.Content -is [byte[]]) { [Text.Encoding]::UTF8.GetString($r.Content) } else { [string]$r.Content }
}

# Version band of an SDK version: the patch number rounded down to the hundred and the preview/rc/alpha label kept,
# the build number and an rtm/servicing label dropped (X.Y.Zpp-<label>.N.<build> -> X.Y.Z00-<label>.N). A label directly
# followed by the build number (X.Y.200-preview.<build>, the dailies of a later release band) names no lane: dropped too.
function Get-Band([string]$SdkVersion) {
  $SdkVersion -replace '^(\d+\.\d+\.\d)\d\d(-(preview|rc|alpha)\.\d{1,2}(?!\d))?.*$', '${1}00${2}'
}
# The bands whose manifests an SDK of BAND can use, best first: its own, then the earlier release bands of the same X.Y
function Get-BandsFor([string]$Band) {
  $x, $y, $patch = ($Band -split '-')[0] -split '\.'
  $Band
  for ($n = [int]$patch / 100 - 1; $n -ge 1; $n--) { "$x.$y.${n}00" }
}
# Prerelease label of a band (rc.N, preview.N, alpha.N), empty for a release band
function Get-Label([string]$Band) { if ($Band.Contains('-')) { $Band.Substring($Band.IndexOf('-') + 1) } else { '' } }
# The regular expression a version of that lane matches: the label itself, and for a preview the short form of the Apple
# manifests too (...-net11-p7); empty for a release band
function Get-LanePattern([string]$Label) {
  if (-not $Label) { return '' }
  $name, $n = $Label -split '\.', 2
  if ($name -eq 'preview') { "(preview\.$n|-p$n)(\D|`$)" } else { "$name\.$n(\D|`$)" }
}
function Get-Major([string]$SdkVersion) { [int](($SdkVersion -split '\.')[0]) }

# NuGet v3 flat container: <feed>/flat2/<id>/index.json lists the versions, <feed>/flat2/<id>/<v>/<id>.<v>.nupkg is the package.
function Get-FlatUrl([string]$Feed) {
  if ($Feed -eq $NugetOrg) { $NugetOrgFlat } else { ($Feed -replace '/index\.json$', '') + '/flat2' }
}
function Get-PackageVersions([string]$Feed, [string]$PackageId) {
  $text = Get-Text "$(Get-FlatUrl $Feed)/$PackageId/index.json"
  if ($text) { @(($text | ConvertFrom-Json).versions) }
}

# Semantic Versioning precedence: numeric core, a release above its prereleases, prerelease fields compared one by
# one, numeric < alphanumeric. Returns -1, 0 or 1.
function Compare-Version([string]$A, [string]$B) {
  $coreA, $preA = $A -split '-', 2; $coreB, $preB = $B -split '-', 2
  $numA = $coreA -split '\.'; $numB = $coreB -split '\.'
  for ($i = 0; $i -lt 3; $i++) {
    $x = if ($i -lt $numA.Count) { [long]$numA[$i] } else { 0 }
    $y = if ($i -lt $numB.Count) { [long]$numB[$i] } else { 0 }
    if ($x -ne $y) { return [Math]::Sign($x - $y) }
  }
  if (-not $preA -and -not $preB) { return 0 }
  if (-not $preA) { return 1 }
  if (-not $preB) { return -1 }
  $fieldsA = $preA -split '\.'; $fieldsB = $preB -split '\.'
  for ($i = 0; $i -lt [Math]::Max($fieldsA.Count, $fieldsB.Count); $i++) {
    if ($i -ge $fieldsA.Count) { return -1 }
    if ($i -ge $fieldsB.Count) { return 1 }
    $x = $fieldsA[$i]; $y = $fieldsB[$i]
    $xNum = $x -match '^\d+$'; $yNum = $y -match '^\d+$'
    $c = if ($xNum -and $yNum) { [Math]::Sign([long]$x - [long]$y) }
         elseif ($xNum) { -1 } elseif ($yNum) { 1 }
         else { [Math]::Sign([string]::CompareOrdinal($x, $y)) }
    if ($c -ne 0) { return $c }
  }
  0
}
# The candidate (an object with a Version property) with the highest version, or $null
function Select-Highest($Candidates) {
  $best = $null
  foreach ($c in @($Candidates)) { if ($null -eq $best -or (Compare-Version $c.Version $best.Version) -gt 0) { $best = $c } }
  $best
}
# Highest of a list of plain version strings
function Select-HighestVersion([string[]]$Versions) {
  $best = Select-Highest @($Versions | ForEach-Object { [pscustomobject]@{ Version = $_ } })
  if ($best) { $best.Version } else { '' }
}

# Newest released MAJOR.0.x runtime on nuget.org (Microsoft.NETCore.App.Ref)
function Get-NewestPublicRuntime([int]$Major) {
  Select-HighestVersion @(Get-PackageVersions $NugetOrg 'microsoft.netcore.app.ref' | Where-Object { $_ -match "^$Major\.0\.\d+$" })
}

# The compat manifests of the previous major (*.net<PREV>) under DIR: point their <PREV>.0.x pack versions at VERSION.
# VERSION is the newest public runtime, so a manifest is patched only when the runtime it references is newer than
# that, i.e. not on nuget.org yet; with -Force (an explicit -CompatRuntime) any other version is replaced.
function Update-CompatManifests([string]$InstallDir, [int]$Prev, [string]$RuntimeVersion, [switch]$Force) {
  $manifestsRoot = Join-Path $InstallDir 'sdk-manifests'
  if (-not (Test-Path $manifestsRoot)) { return }
  foreach ($id in "microsoft.net.workload.mono.toolchain.net$Prev", "microsoft.net.workload.emscripten.net$Prev") {
    foreach ($manifest in Get-ChildItem -Path $manifestsRoot -Recurse -Filter 'WorkloadManifest.json' -File |
        Where-Object { $_.Directory.Parent.Name -eq $id }) {
      $text = Get-Content -Raw -Path $manifest.FullName
      if ($text -match "`"version`"\s*:\s*`"($Prev\.0\.\d+)`"") {
        $current = $Matches[1]
        if ($current -ne $RuntimeVersion -and ($Force -or (Compare-Version $current $RuntimeVersion) -gt 0)) {
          Write-Log "  compat manifest ${id}: .NET $current -> $RuntimeVersion"
          $text = $text -replace ('"' + [regex]::Escape($current) + '"'), "`"$RuntimeVersion`""
          Set-Content -Path $manifest.FullName -Value $text -NoNewline -Encoding utf8
        }
      }
    }
  }
}

# NuGet.config in the current directory, for restores with the SDK in FOLDER (the folder as global.json names it). Only a
# file this script wrote is replaced.
$NugetConfigMark = 'Written by dotnet-nightly-local'
function Get-NugetConfig { Get-ChildItem -Path (Get-Location).Path -File -Force | Where-Object { $_.Name -eq 'nuget.config' } | Select-Object -First 1 }
function ConvertTo-XmlText([string]$Text) { $Text.Replace('&', '&amp;').Replace('<', '&lt;').Replace('"', '&quot;') }
# A string as JSON string content: backslash, quote and control characters escaped (a folder name can hold any of them)
function ConvertTo-JsonText([string]$Text) { $j = ConvertTo-Json -InputObject $Text -Compress; $j.Substring(1, $j.Length - 2) }
function Write-NugetConfig([string]$Folder, $FeedList) {
  $have = Get-NugetConfig; $rel = ConvertTo-XmlText $Folder
  $sources = @($FeedList | ForEach-Object { "    <add key=`"$(ConvertTo-XmlText (Get-FeedName $_))`" value=`"$(ConvertTo-XmlText $_)`" />" }) -join "`n"
  if ($have -and -not ([string](Get-Content -Raw $have.FullName)).Contains($NugetConfigMark)) {
    Write-Log "$($have.Name) is yours and stays as it is. A restore with this SDK needs these in its <packageSources>:`n$sources"
    Write-Log "  and, to keep the packages of this build out of the machine's cache, in its <config>:"
    Write-Log "    <add key=`"globalPackagesFolder`" value=`"$rel/nuget-packages`" />"
    return
  }
  $xml = @"
<?xml version="1.0" encoding="utf-8"?>
<!-- ${NugetConfigMark}: every run writes it again, the clean option removes it -->
<configuration>
  <config>
    <add key="globalPackagesFolder" value="$rel/nuget-packages" />
  </config>
  <packageSources>
$sources
  </packageSources>
</configuration>
"@
  Set-Content -Path $(if ($have) { $have.FullName } else { Join-Path (Get-Location).Path 'NuGet.config' }) -Value $xml -Encoding utf8
  Write-Log "NuGet.config: $($FeedList.Count) feeds, packages in $Folder/nuget-packages"
}

# Highest version folder under PATH
function Get-NewestDir([string]$Path) {
  if (-not (Test-Path $Path)) { return '' }
  Select-HighestVersion @(Get-ChildItem -Path $Path -Directory | ForEach-Object Name)
}

# Follows redirects with a HEAD request and returns the final URL ('' on failure)
function Resolve-Url([string]$Url) {
  try {
    $r = Invoke-WebRequest -Uri $Url -Method Head -MaximumRedirection 10 -TimeoutSec $HttpTimeout -SkipHttpErrorCheck
    $r.BaseResponse.RequestMessage.RequestUri.AbsoluteUri
  } catch { '' }
}

# Channels. A channel is an aka.ms name that Arcade's publishing constants (dotnet/arcade, PublishingConstants.cs)
# assign to a build channel: X.Y.1xx for the X.Y.1xx SDK channel, X.Y.1xx-rc2 for its RC 2, X.Y.1xx-preview3 ... The
# .NET builds table (dotnet/dotnet, docs/builds-table.md) links the actively built ones, but it lags behind a branding
# change: when main moves to the next major its column keeps the old name for a while, so the old name serves the new
# major's alphas until the new release branch takes it over. So the candidates are the table's channels plus every SDK
# channel name Arcade declares for those majors and the next one, and each is probed; only the ones that resolve are
# shown (the table's own always are, with ? when they do not).
# A channel's current SDK version is read from the redirect of its archive link, which carries the version
# (.../Sdk/<version>/dotnet-sdk-<version>-<rid>.tar.gz). An unknown aka.ms path does not 404 but lands on a Microsoft
# search page, hence the pattern check.
function Get-ChannelUrl([string]$ChannelName, [string]$QualityName = 'daily', [string]$File = 'linux-x64.tar.gz') {
  $q = if ($QualityName -eq 'ga') { '' } else { "/$QualityName" }
  $url = Resolve-Url "https://aka.ms/dotnet/$ChannelName$q/dotnet-sdk-$File"
  if ($url -match ('/dotnet-sdk-.+-' + [regex]::Escape($File) + '$')) { $url } else { '' }
}
# The SDK version behind an archive URL; a build with a final version number carries only that in the file name, and its
# own build number in the folder: "11.0.102 (build 11.0.102-servicing.<build>)"
function Get-UrlVersion([string]$Url) {
  $null = $Url -match '/([^/]+)/dotnet-sdk-(.+)-linux-x64\.tar\.gz$'
  if ($Matches[1] -eq $Matches[2]) { $Matches[2] } else { "$($Matches[2]) (build $($Matches[1]))" }
}
function Get-ChannelVersion([string]$ChannelName, [string]$QualityName = 'daily') {
  $url = Get-ChannelUrl $ChannelName $QualityName
  if ($url) { Get-UrlVersion $url } else { '?' }
}
# The folder of an exact build: released ones are on builds.dotnet.microsoft.com, dailies on ci.dot.net
function Get-VersionUrl([string]$ExactVersion) {
  foreach ($base in $SdkHosts) { if (Get-Text "$base/Sdk/$ExactVersion/productCommit-linux-x64.txt") { return "$base/Sdk/$ExactVersion" } }
  ''
}
# The build in a folder of those hosts ({ Version; Commit } of the SDK, in dotnet/dotnet) or $null
function Get-Build([string]$Url) {
  if ((Get-Text "$Url/productCommit-linux-x64.txt") -match 'sdk_commit="([0-9a-f]+)"\s+sdk_version="([^"]+)"') {
    [pscustomobject]@{ Version = $Matches[2]; Commit = $Matches[1] }
  }
}
# The folder of the build asked for with -Channel or -Version
function Get-RequestedUrl {
  $url = if ($Version) { Get-VersionUrl $Version } else { (Get-ChannelUrl $Channel $Quality) -replace '/[^/]*$', '' }
  # a released final build: its workloads are on nuget.org, what dotnet<major> has besides is unreleased
  $script:Released = $url.StartsWith("$($SdkHosts[0])/") -and -not $url.Substring($SdkHosts[0].Length).Contains('-')
  if (-not $url) { Fail "no SDK archive behind $(if ($Version) { $Version } else { "https://aka.ms/dotnet/$Channel" }) (see -ListChannels)" }
  $url
}
function Get-TableChannels {
  @([regex]::Matches((Get-Text $BuildsTableUrl), 'aka\.ms/dotnet/([^/)" ]*)/daily') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
}
function Get-ChannelCandidates {
  $table = Get-TableChannels
  if ($table.Count -eq 0) { Fail "could not read the builds table at $BuildsTableUrl" }
  $majors = @($table | ForEach-Object { [int](($_ -split '\.')[0]) } | Sort-Object -Unique)
  $wanted = $majors + ($majors[-1] + 1)
  $names = @([regex]::Matches((Get-Text $AkamsChannelsUrl), '"(\d+\.\d+\.\dxx[^"]*)"') | ForEach-Object { $_.Groups[1].Value })
  @($table + ($names | Where-Object { $wanted -contains [int](($_ -split '\.')[0]) }) | Sort-Object -Unique)
}
function Show-Channels {
  $table = Get-TableChannels
  Write-Log ('{0,-20} {1}' -f 'channel', 'current daily SDK')
  foreach ($ch in Get-ChannelCandidates) {
    $v = Get-ChannelVersion $ch
    if ($v -eq '?' -and $table -notcontains $ch) { continue }
    Write-Log ('{0,-20} {1}' -f $ch, $v)
  }
}

# ---- feeds and manifests ------------------------------------------------------------------------------------------------
# Short name of a feed for the log: the dnceng feed name, or nuget.org
function Get-FeedName([string]$Feed) {
  if ($Feed -eq $NugetOrg) { 'nuget.org' } elseif ($Feed.StartsWith("$Dnceng/")) { $Feed.Substring($Dnceng.Length + 1).Split('/')[0] } else { $Feed }
}

function Get-FeedUrl([string]$Name) { "$Dnceng/$Name/nuget/v3/index.json" }
# `dotnet workload install` stops at a source that does not exist, so the feeds found by name are checked first
function Test-Feed([string]$Feed) { [bool](Get-Text $Feed) }

# The isolated feeds of a commit of REPO that exist: darc-pub-<owner>-<repo>-<first 8 digits>, then -1, -2 ... when the
# commit was published again
function Get-CommitFeeds([string]$Repo, [string]$Commit) {
  $name = "darc-pub-$($Repo -replace '/', '-')-$($Commit.Substring(0, 8))"
  $url = Get-FeedUrl $name
  for ($n = 1; Test-Feed $url; $n++) { $url; $url = Get-FeedUrl "$name-$n" }
}
# The dnceng feeds matching PATTERN that the NuGet.config of REPO at REF lists and that still exist
function Get-ConfigFeeds([string]$Repo, [string]$Ref, [string]$Pattern) {
  foreach ($m in [regex]::Matches((Get-Text "$RawGithub/$Repo/$Ref/NuGet.config"), 'value="[^"]*/_packaging/([^"/]*)/nuget/v3/index\.json"')) {
    $name = $m.Groups[1].Value
    if ($name -match "^($Pattern)`$" -and (Test-Feed (Get-FeedUrl $name))) { Get-FeedUrl $name }
  }
}
# The repository and commit a package was built from ({ Repo; Commit }), from its .nuspec, or $null when not stated
function Get-PackageSource([string]$Feed, [string]$PackageId, [string]$PackageVersion) {
  $element = [regex]::Match((Get-Text "$(Get-FlatUrl $Feed)/$PackageId/$PackageVersion/$PackageId.nuspec"), '<repository\s[^>]*>').Value
  $repo = [regex]::Match($element, 'url="https://github\.com/([^"]*?)(\.git)?"').Groups[1].Value
  $sha = [regex]::Match($element, 'commit="([0-9a-f]+)"').Groups[1].Value
  if ($repo -and $sha) { [pscustomobject]@{ Repo = $repo; Commit = $sha } }
}
function Add-Feed($FeedList, [string]$Feed) { if ($Feed -and -not $FeedList.Contains($Feed)) { $FeedList.Add($Feed) } }

# The Xcode this Mac builds with, "major.minor" ('' without one), and the one the manifest in FOLDER is made for
function Get-InstalledXcode {
  if (-not (Get-Command xcodebuild -ErrorAction SilentlyContinue)) { return '' }
  if ("$(& xcodebuild -version 2>$null)" -match 'Xcode (\d+\.\d+)') { $Matches[1] } else { '' }
}
function Get-RequiredXcode([string]$Folder) {
  $p = Join-Path $Folder 'WorkloadDependencies.json'
  if ((Test-Path $p) -and (Get-Content -Raw $p) -match '(?s)"xcode"\s*:\s*\{[^}]*"recommendedVersion"\s*:\s*"(\d+\.\d+)') { $Matches[1] } else { '' }
}

# -PlatformFixes. The builds of a release branch have final version numbers, so each is on the feed of its commit: the
# version of the manifest of ID and the feeds of the newest commit of REPO that has it ({ Version; Feeds } or $null), on the
# release branch of the first of the SDK's bands with one (release/11.0.1xx for 11.0.100); with XCODE, of the newest one
# made for it.
function Get-PlatformFeeds([string]$Repo, [string]$Id, [string]$Band, [string]$Xcode) {
  $other = @()
  foreach ($b in Get-BandsFor $Band) {
    $text = Get-Text "$GithubApi/repos/$Repo/commits?sha=release/$($b -replace '00$', 'xx')&per_page=100"
    if (-not $text) { continue }
    foreach ($sha in @($text | ConvertFrom-Json | ForEach-Object sha)) {
      $feed = Get-FeedUrl "darc-pub-$($Repo -replace '/', '-')-$($sha.Substring(0, 8))"
      $found = @(Get-PackageVersions $feed "$Id.manifest-$b")
      if ($found.Count -eq 0) { continue }
      $start = $found[-1] -replace '\.[^.]*$', ''
      if ($Xcode) {
        # builds that start alike (27.3.*) are made for the same Xcode: one look is enough
        if ($other -contains $start) { continue }
        $temp = Join-Path ([IO.Path]::GetTempPath()) ("dotnet-nightly-" + [Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Force -Path $temp | Out-Null
        try { $need = Get-RequiredXcode (Get-ManifestPackage $feed "$Id.manifest-$b" $found[-1] $temp) } finally { Remove-Item -Recurse -Force $temp }
        if ($need -ne $Xcode) { $other += $start; continue }
      }
      return [pscustomobject]@{ Version = $found[-1]; Feeds = @(Get-CommitFeeds $Repo $sha) }
    }
  }
}

# The feeds to search for manifests: nuget.org, and unless the SDK is a released final build dotnet<major> and the isolated
# feeds of the SDK's own commit, then -PlatformFixes, -MauiBranch and -Feeds. Logs them.
function Get-FeedList([int]$Major, [string]$Band, [string]$Commit) {
  $feedList = [System.Collections.Generic.List[string]]::new()
  if (-not $NoDefaultFeeds) {
    Add-Feed $feedList $NugetOrg   # first: of a version several feeds have, the public copy is taken
  }
  if (-not $NoDefaultFeeds -and -not $script:Released) {
    $f = Get-FeedUrl "dotnet$Major"; if (Test-Feed $f) { Add-Feed $feedList $f }
    if ($Commit) { foreach ($f in Get-CommitFeeds 'dotnet/dotnet' $Commit) { Add-Feed $feedList $f } }
  }
  if ($PlatformFixes -and (Get-Label $Band)) {
    Write-Log "-PlatformFixes: nothing to add, the builds of a prerelease band are all on dotnet$Major"
  } elseif ($PlatformFixes) {
    $xcode = Get-InstalledXcode
    $android = Get-PlatformFeeds 'dotnet/android' 'microsoft.net.sdk.android' $Band ''
    if (-not $android) { Write-Log "-PlatformFixes: no build of dotnet/android for band $Band" }
    $macios = Get-PlatformFeeds 'dotnet/macios' 'microsoft.net.sdk.ios' $Band $xcode
    if ($macios -and $xcode) { $script:AppleLike = $macios.Version -replace '[^.]*$', '' }
    if (-not $macios) { Write-Log "-PlatformFixes: no build of dotnet/macios for band $Band$(if ($xcode) { " and Xcode $xcode" })" }
    foreach ($x in $android, $macios) { if ($x) { foreach ($f in $x.Feeds) { Add-Feed $feedList $f } } }
  }
  if ($MauiBranch -notin 'none', 'auto', '') {
    $found = @(Get-ConfigFeeds 'dotnet/maui' $MauiBranch "dotnet$Major|dotnet$Major-transport|darc-pub-.*")
    if ($found.Count -eq 0) { Fail "no feeds in the NuGet.config of dotnet/maui's $MauiBranch (see -MauiBranch)" }
    foreach ($f in $found) { Add-Feed $feedList $f }
  }
  foreach ($f in ($Feeds -split ',')) { Add-Feed $feedList $f.Trim() }
  if ($feedList.Count -eq 0) { Fail 'no feeds to search (see -Feeds)' }
  Write-Log 'Feeds:'
  foreach ($f in $feedList) { Write-Log "  $f" }
  return ,$feedList
}

# The feed each manifest in the folder came from, DIR/manifest-feeds.txt, a "package version feed" per line. A later run may
# keep a manifest that no feed it searches has (one of -PlatformFixes): its packs are still on the feed noted here.
function Set-NotedFeed([string]$InstallDir, [string]$Pkg, [string]$PackageVersion, [string]$Feed) {
  $p = Join-Path $InstallDir 'manifest-feeds.txt'
  $lines = @(if (Test-Path $p) { Get-Content $p | Where-Object { -not $_.StartsWith("$Pkg ") } }) + "$Pkg $PackageVersion $Feed"
  Set-Content -Path $p -Value $lines -Encoding utf8
}
function Get-NotedFeed([string]$InstallDir, [string]$Pkg, [string]$PackageVersion) {
  $p = Join-Path $InstallDir 'manifest-feeds.txt'
  $line = @(if (Test-Path $p) { Get-Content $p | Where-Object { $_.StartsWith("$Pkg $PackageVersion ") } }) | Select-Object -Last 1
  if ($line) { ($line -split ' ')[2] } else { '' }
}

# The packages behind the packs of a WorkloadManifest.json ({ Id; Version }, lowercase); of a pack with one package per
# host, the first
function Get-ManifestPacks([string]$Path) {
  $d = Get-Content -Raw $Path | ConvertFrom-Json
  if (-not $d.PSObject.Properties['packs']) { return }
  foreach ($p in $d.packs.PSObject.Properties) {
    $id = $p.Name
    if ($p.Value.PSObject.Properties['alias-to']) { $id = @($p.Value.'alias-to'.PSObject.Properties | Sort-Object Name)[0].Value }
    [pscustomobject]@{ Id = $id.ToLowerInvariant(); Version = [string]$p.Value.version }
  }
}
# Add to FEEDLIST what the packs of manifest package PKG VERSION, found on FEED and placed in FOLDER, need: FEED itself,
# and for the packs on none of the feeds so far those of the isolated feeds that have them, among the feeds of the commit
# the manifest was built from and the ones the NuGet.config of that commit lists. A manifest on nuget.org is a released one:
# so are its packs.
function Add-ManifestFeeds($FeedList, [string]$Feed, [string]$Pkg, [string]$PackageVersion, [string]$Folder) {
  if ($Feed -eq $NugetOrg) { return }
  $before = $FeedList.Count
  Add-Feed $FeedList $Feed
  $missing = @()
  if (-not $NoDefaultFeeds) {
    $near = @($Feed) + @($FeedList | Where-Object { $_ -ne $Feed })
    foreach ($pack in Get-ManifestPacks (Join-Path $Folder 'WorkloadManifest.json')) {
      $on = $false
      foreach ($f in $near) { if (@(Get-PackageVersions $f $pack.Id) -contains $pack.Version) { $on = $true; break } }
      if (-not $on) { $missing += $pack }
    }
    $source = if ($missing.Count -gt 0) { Get-PackageSource $Feed $Pkg $PackageVersion }
    if ($source) {
      foreach ($f in @(Get-CommitFeeds $source.Repo $source.Commit) + @(Get-ConfigFeeds $source.Repo $source.Commit 'darc-pub-.*')) {
        $still = @($missing | Where-Object { @(Get-PackageVersions $f $_.Id) -notcontains $_.Version })
        if ($still.Count -lt $missing.Count) { Add-Feed $FeedList $f }
        $missing = $still
        if ($missing.Count -eq 0) { break }
      }
    }
  }
  for ($i = $before; $i -lt $FeedList.Count; $i++) { Write-Log "      + $(Get-FeedName $FeedList[$i])" }
  foreach ($pack in $missing) { Write-Log "      ! $($pack.Id) $($pack.Version) is on none of the feeds: a workload that needs it will not install" }
}

# The newest build of manifest package PKG ({ Version; Feed } or $null), across FEEDLIST and the versions already in the
# folder, HAVE (with '-' for their feed, unless one of the feeds has them too). Builds of the band's own prerelease lane
# come first: other lanes publish into the band too, and a preview build from main can outrank the band's rc build by
# version alone. With $AppleLike, only the Apple builds for the installed Xcode count, when there are any.
function Select-ManifestVersion([string]$Pkg, $FeedList, [string[]]$Have = @()) {
  $candidates = @()
  foreach ($f in $FeedList) { foreach ($v in Get-PackageVersions $f $Pkg) { $candidates += [pscustomobject]@{ Version = [string]$v; Feed = $f } } }
  foreach ($v in $Have) { if (@($candidates | Where-Object { $_.Version -eq $v }).Count -eq 0) { $candidates += [pscustomobject]@{ Version = $v; Feed = '-' } } }
  $lane = Get-LanePattern (Get-Label ($Pkg -replace '^.*\.manifest-', ''))
  if ($lane) {
    $ofLane = @($candidates | Where-Object { $_.Version -match $lane })
    if ($ofLane.Count -gt 0) { $candidates = $ofLane }
  }
  if ($script:AppleLike -and $Pkg -match '^microsoft\.net\.sdk\.(ios|maccatalyst|macos|tvos)\.') {
    $forXcode = @($candidates | Where-Object { $_.Version.StartsWith($script:AppleLike) })
    if ($forXcode.Count -gt 0) { $candidates = $forXcode }
  }
  Select-Highest $candidates
}

# The manifest of ID for an SDK of BAND ({ Band; Version; Feed } or $null): the first of the SDK's bands that has one, on
# the feeds or already under MANIFESTSROOT (an sdk-manifests folder, '' for none). When no feed has one for the SDK's own
# band, the CI feed is searched too.
function Find-Manifest([string]$Id, [string]$Band, $FeedList, [string]$ManifestsRoot) {
  foreach ($b in Get-BandsFor $Band) {
    $have = @(if ($ManifestsRoot) { Get-ChildItem (Join-Path $ManifestsRoot "$b/$Id") -Directory -ErrorAction SilentlyContinue | ForEach-Object Name })
    $best = Select-ManifestVersion "$Id.manifest-$b" $FeedList $have
    if (($null -eq $best -or $best.Feed -eq '-') -and -not $NoDefaultFeeds -and -not $script:Released -and $b -eq $Band) {
      $best = Select-ManifestVersion "$Id.manifest-$b" @(Get-FeedUrl $CiFeed) $have
    }
    if ($best) { return [pscustomobject]@{ Band = $b; Version = $best.Version; Feed = $best.Feed } }
  }
}

# Download manifest package PKG VERSION from FEED; returns its data folder, under WORK
function Get-ManifestPackage([string]$Feed, [string]$Pkg, [string]$PackageVersion, [string]$Work) {
  $zip = Join-Path $Work 'manifest.zip'; $extract = Join-Path $Work 'manifest'
  if (Test-Path $extract) { Remove-Item -Recurse -Force $extract }
  Invoke-WebRequest -Uri "$(Get-FlatUrl $Feed)/$Pkg/$PackageVersion/$Pkg.$PackageVersion.nupkg" -OutFile $zip -TimeoutSec $HttpTimeout -MaximumRetryCount 4 -RetryIntervalSec 2
  Expand-Archive -Path $zip -DestinationPath $extract
  Join-Path $extract 'data'
}

# The manifest ids to look for on the feeds, lowercase: every *.Manifest-<band> package the dnceng feeds list through
# their package search (a substring query), plus the ids an SDK of this major lists in its KnownWorkloadManifests.txt
# (nuget.org's search does not return these packages, its flat index does; each id is then probed on every feed and
# the absent ones are skipped).
function Find-ManifestIds($FeedList, [string]$Band, [int]$Major) {
  $names = @()
  foreach ($f in $FeedList) {
    if (-not $f.StartsWith($Dnceng)) { continue }
    $text = Get-Text "$FeedsApi/$(Get-FeedName $f)/packages?packageNameQuery=manifest-$Band&api-version=7.1&`$top=500"
    if ($text) { $names += @(($text | ConvertFrom-Json).value | ForEach-Object name) }
  }
  $suffix = ".manifest-$Band"
  $ids = @($names | ForEach-Object { $_.ToLowerInvariant() } | Where-Object { $_.EndsWith($suffix) -and -not $_.Contains('.msi.') } |
    ForEach-Object { $_.Substring(0, $_.Length - $suffix.Length) })
  $ids += @('android', 'ios', 'maccatalyst', 'macos', 'tvos', 'maui' | ForEach-Object { "microsoft.net.sdk.$_" })
  foreach ($n in @('current') + @(6..($Major - 1) | ForEach-Object { "net$_" })) {
    $ids += "microsoft.net.workload.mono.toolchain.$n"; $ids += "microsoft.net.workload.emscripten.$n"
  }
  @($ids | Sort-Object -Unique)
}

# The workload ids a WorkloadManifest.json defines, abstract ones excluded (ConvertFrom-Json takes the files' comments
# and trailing commas)
function Get-ManifestWorkloads([string]$Path) {
  $d = Get-Content -Raw $Path | ConvertFrom-Json
  if (-not $d.PSObject.Properties['workloads']) { return @() }
  @($d.workloads.PSObject.Properties | Where-Object { -not ($_.Value.PSObject.Properties['abstract'] -and $_.Value.abstract) } | ForEach-Object Name | Sort-Object)
}

# -ListWorkloads: the manifests of a channel's band on the feeds and the workload ids each defines, without downloading
# the SDK. The build (version and commit) comes from the channel's archive link (or -Version), the band from the version,
# the feeds as for an install.
function Show-Workloads {
  if (-not $Channel -and -not $Version) { Fail 'choose a channel with -Channel (or an exact SDK with -Version) to list its workloads' }
  $url = Get-RequestedUrl
  $build = Get-Build $url
  if (-not $build) { Fail "no build information in $url" }
  $band = Get-Band $build.Version; $major = Get-Major $build.Version
  Write-Log "SDK $($build.Version) (band $band)$(if ($Channel) { ", channel $Channel" })"
  $feedList = Get-FeedList $major $band $build.Commit
  Write-Log "Manifests ($band) and the workloads each defines:"
  $work = Join-Path ([IO.Path]::GetTempPath()) ("dotnet-nightly-" + [Guid]::NewGuid().ToString('N'))
  New-Item -ItemType Directory -Force -Path $work | Out-Null
  $found = @()
  try {
    foreach ($id in Find-ManifestIds $feedList $band $major) {
      $best = Find-Manifest $id $band $feedList ''
      if ($null -eq $best) { continue }
      $data = Get-ManifestPackage $best.Feed "$id.manifest-$($best.Band)" $best.Version $work
      Write-Log "  ${id}: $($best.Version)  ($(Get-FeedName $best.Feed))$(if ($best.Band -ne $band) { ", band $($best.Band)" })"
      $manifest = Join-Path $data 'WorkloadManifest.json'
      $workloads = @(if (Test-Path $manifest) { Get-ManifestWorkloads $manifest })
      Write-Log "      $(if ($workloads.Count -gt 0) { $workloads -join ' ' } else { '(abstract workloads only: extended by others)' })"
      $found += $id
    }
  } finally {
    Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue
  }
  if ($found.Count -eq 0) { Fail "no *.manifest-$band package on any of the feeds" }
  # the ids an SDK with the mobile workloads knows, so that a lane that lacks one says so
  $missing = @(@('microsoft.net.sdk.android', 'microsoft.net.sdk.ios', 'microsoft.net.sdk.maccatalyst', 'microsoft.net.sdk.macos', 'microsoft.net.sdk.tvos', 'microsoft.net.sdk.maui') | Where-Object { $found -notcontains $_ })
  if ($missing.Count -gt 0) { Write-Log "Not on any of the feeds for this band: $($missing -join ' ')" }
  Write-Log "Install: $PSCommandPath $(if ($Channel) { "-Channel $Channel " })$(if ($Version) { "-Version $Version " })-Workloads <id,id,...>"
}

# ---- SDK --------------------------------------------------------------------------------------------------------------
function Get-Rid {
  $arch = [System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString().ToLowerInvariant()
  $os = if ($IsWindows) { 'win' } elseif ($IsMacOS) { 'osx' } else { 'linux' }
  "$os-$arch"
}
function Get-DotnetExe([string]$InstallDir) {
  if ($IsWindows) {
    foreach ($name in 'dotnet.exe', 'dotnet.cmd', 'dotnet.bat') { $p = Join-Path $InstallDir $name; if (Test-Path $p) { return $p } }
    return Join-Path $InstallDir 'dotnet.exe'
  }
  Join-Path $InstallDir 'dotnet'
}
# The commit of dotnet/dotnet an installed SDK was built from: the first line of its .version file
function Get-InstalledCommit([string]$InstallDir, [string]$SdkVersion) {
  $p = Join-Path $InstallDir "sdk/$SdkVersion/.version"
  if (Test-Path $p) { "$(Get-Content $p -TotalCount 1)".Trim() } else { '' }
}
# Remove SDK VERSION and its runtime from DIR, with the packs and manifests of those versions: until its release day a
# servicing SDK is rebuilt under the same final number, and the workload installer does not replace what already has the
# version it looks for
function Remove-Build([string]$InstallDir, [string]$SdkVersion) {
  $names = @($SdkVersion)
  $props = Join-Path $InstallDir "sdk/$SdkVersion/Microsoft.NETCoreSdk.BundledVersions.props"
  if ((Test-Path $props) -and (Get-Content -Raw $props) -match '<BundledNETCoreAppPackageVersion>(.*?)<') { $names += $Matches[1] }
  foreach ($d in @(Get-ChildItem $InstallDir -Recurse -Directory -Force | Where-Object { $names -contains $_.Name })) {
    if (Test-Path $d.FullName) { Remove-Item -Recurse -Force $d.FullName }
  }
}
$script:InstalledSdkVersion = ''
function Install-Sdk([string]$InstallDir, [string]$Work) {
  $rid = Get-Rid; $ext = if ($IsWindows) { 'zip' } else { 'tar.gz' }
  $base = Get-RequestedUrl
  $build = Get-Build $base
  if (-not $build) { Fail "no build information in $base" }
  $sdkVersion = $build.Version
  $script:InstalledSdkVersion = $sdkVersion
  $installed = Get-InstalledCommit $InstallDir $sdkVersion
  if ($installed -eq $build.Commit -or ($installed -eq '' -and (Test-Path (Join-Path $InstallDir "sdk/$sdkVersion")))) { Write-Log "SDK $sdkVersion is already installed."; return }
  if ($installed) {
    Write-Log "SDK $sdkVersion in $InstallDir is the build of commit $($installed.Substring(0, [Math]::Min(8, $installed.Length))), today's is $($build.Commit.Substring(0, 8)): replacing it"
  }
  $url = "$base/dotnet-sdk-$sdkVersion-$rid.$ext"
  Write-Log "Downloading SDK $sdkVersion ($rid) from $url"
  $archive = Join-Path $Work "dotnet-sdk.$ext"
  Invoke-WebRequest -Uri $url -OutFile $archive -TimeoutSec 1800 -MaximumRetryCount 4 -RetryIntervalSec 2
  $expected = (Get-Text "$url.sha512") -split '\s+' | Select-Object -First 1
  if ($expected) {
    $actual = (Get-FileHash -Path $archive -Algorithm SHA512).Hash
    if ($actual -ne $expected.ToUpperInvariant()) { Fail "checksum mismatch for $url" }
  } else { Write-Log "  (no .sha512 next to the archive: checksum not verified)" }
  if (-not (Get-Command tar -ErrorAction SilentlyContinue)) { Fail 'tar is required to extract the SDK archive' }
  if ($installed) {
    # the old build goes only now that the new one is here and unpacks: a failed download leaves the folder as it was
    $trial = Join-Path $Work 'sdk'; New-Item -ItemType Directory -Force -Path $trial | Out-Null
    & tar -xf $archive -C $trial
    if ($LASTEXITCODE -ne 0 -or (Get-InstalledCommit $trial $sdkVersion) -ne $build.Commit) { Fail "the new build of SDK $sdkVersion did not arrive; $InstallDir is unchanged" }
    Remove-Item -Recurse -Force $trial
    Remove-Build $InstallDir $sdkVersion
  }
  New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null
  & tar -xf $archive -C $InstallDir
  if ($LASTEXITCODE -ne 0) { Fail "tar failed to extract $archive" }
}

# ---- main -------------------------------------------------------------------------------------------------------------
function Invoke-Main {
  if ($Clean) {
    if (-not (Test-Path $Dir)) { Fail "$Dir does not exist" }
    $dirAbs = (Resolve-Path $Dir).Path
    # only a folder this script could have made: a dotnet executable or an sdk/ folder inside
    $looksLikeDotnet = (Test-Path (Join-Path $dirAbs 'dotnet')) -or (Test-Path (Join-Path $dirAbs 'dotnet.exe')) -or (Test-Path (Join-Path $dirAbs 'sdk'))
    if (-not $looksLikeDotnet) { Fail "$dirAbs does not look like a .NET folder (no dotnet executable, no sdk/): not removing it" }
    Remove-Item -Recurse -Force $dirAbs
    Write-Log "Removed $dirAbs"
    $cwd = (Get-Location).Path
    $rel = $dirAbs
    if ($dirAbs.StartsWith($cwd + [IO.Path]::DirectorySeparatorChar)) { $rel = $dirAbs.Substring($cwd.Length + 1) }
    if ($IsWindows) { $rel = $rel -replace '\\', '/' }
    $globalJson = Join-Path $cwd 'global.json'
    if ((Test-Path $globalJson) -and ([string](Get-Content -Raw $globalJson)).Contains("`"$(ConvertTo-JsonText $rel)`"")) {
      Remove-Item -Force $globalJson
      Write-Log "Removed global.json (it pointed at $rel)"
    }
    $config = Get-NugetConfig
    $text = if ($config) { [string](Get-Content -Raw $config.FullName) } else { '' }
    if ($text.Contains($NugetConfigMark) -and $text.Contains("value=`"$(ConvertTo-XmlText $rel)/nuget-packages`"")) {
      Remove-Item -Force $config.FullName
      Write-Log "Removed $($config.Name) (written for $rel)"
    }
    return
  }
  if (-not $SkipSdk -and -not $Channel -and -not $Version) {
    Fail "choose a daily-build channel with -Channel (or an exact SDK with -Version). The channels with dailies: $PSCommandPath -ListChannels"
  }
  New-Item -ItemType Directory -Force -Path $Dir | Out-Null
  $dirAbs = (Resolve-Path $Dir).Path
  $work = Join-Path ([IO.Path]::GetTempPath()) ("dotnet-nightly-" + [Guid]::NewGuid().ToString('N'))
  New-Item -ItemType Directory -Force -Path $work | Out-Null
  try {
    # ---- 1. SDK ------------------------------------------------------------------------------------------------------
    if (-not $SkipSdk) { Install-Sdk $dirAbs $work }
    $dotnetExe = Get-DotnetExe $dirAbs
    if (-not (Test-Path $dotnetExe)) { Fail "no dotnet in $dirAbs" }
    # The SDK this run installed (an explicit -Version stays selected when a newer build is in the folder); with -SkipSdk
    # the newest one in the folder, read from the folder: `dotnet --version` would obey a global.json pinned to an older one
    $sdkVersion = if (-not $SkipSdk -and $script:InstalledSdkVersion) { $script:InstalledSdkVersion } else { Get-NewestDir (Join-Path $dirAbs 'sdk') }
    if (-not $sdkVersion) { Fail "no SDK in $dirAbs/sdk" }
    if (-not (Test-Path (Join-Path $dirAbs "sdk/$sdkVersion"))) { Fail "SDK $sdkVersion is not in $dirAbs/sdk" }
    $band = Get-Band $sdkVersion; $major = Get-Major $sdkVersion; $prev = $major - 1
    $manifestsRoot = Join-Path $dirAbs 'sdk-manifests'
    Write-Log "SDK $sdkVersion (band $band) in $dirAbs"
    # dotnet commands run from an empty directory: a global.json up the tree would select another SDK
    $runDir = Join-Path $work 'run'; New-Item -ItemType Directory -Force -Path $runDir | Out-Null
    # ... whose global.json selects this SDK: otherwise the newest SDK in the folder would answer
    Set-Content -Path (Join-Path $runDir 'global.json') -Value "{ `"sdk`": { `"version`": `"$sdkVersion`" } }" -Encoding utf8
    function Invoke-Dotnet([string[]]$Arguments, [switch]$IgnoreFailure) {
      Push-Location $runDir
      try {
        $env:DOTNET_ROOT = $dirAbs; $env:DOTNET_CLI_TELEMETRY_OPTOUT = '1'; $env:DOTNET_NOLOGO = '1'; $env:DOTNET_GENERATE_ASPNET_CERTIFICATE = 'false'
        & $dotnetExe @Arguments
        if ($LASTEXITCODE -ne 0 -and -not $IgnoreFailure) { Fail "dotnet $($Arguments -join ' ') failed with exit code $LASTEXITCODE" }
      } finally { Pop-Location }
    }

    # ---- 2. Feeds ----------------------------------------------------------------------------------------------------
    $feedList = Get-FeedList $major $band (Get-InstalledCommit $dirAbs $sdkVersion)

    # ---- 3. Manifests of this band -----------------------------------------------------------------------------------
    $manifestsChanged = $false
    $sdkDir = Join-Path (Join-Path $dirAbs 'sdk') $sdkVersion
    $ids = @()
    foreach ($name in 'KnownWorkloadManifests.txt', 'IncludedWorkloadManifests.txt') {
      $p = Join-Path $sdkDir $name
      if (Test-Path $p) { $ids = @(Get-Content $p); break }
    }
    if ($ids.Count -eq 0) {
      $ids = @(Get-ChildItem -Path $manifestsRoot -Directory | Get-ChildItem -Directory | ForEach-Object Name | Where-Object { $_ -ne 'workloadsets' } | Sort-Object -Unique)
    }
    Write-Log "Manifests ($band):"
    foreach ($rawId in $ids) {
      $id = $rawId.Trim().ToLowerInvariant()
      if (-not $id) { continue }
      $target = Join-Path $manifestsRoot "$band/$id"
      if (Test-Path (Join-Path $target $sdkVersion)) {
        # built together with this SDK (the runtime's manifests): a newer one would pair it with another build's packs
        $best = [pscustomobject]@{ Band = $band; Version = $sdkVersion; Feed = '-' }
        Write-Log "  ${id}: $sdkVersion (the SDK's own)"
      } else {
        $best = Find-Manifest $id $band $feedList $manifestsRoot
        if ($null -eq $best) {
          $have = @(Get-ChildItem -Path $manifestsRoot -Directory -ErrorAction SilentlyContinue |
            ForEach-Object { Join-Path $_.FullName $id } | Where-Object { Test-Path $_ } |
            ForEach-Object { Get-ChildItem $_ -Directory | ForEach-Object FullName }) | Select-Object -Last 1
          Write-Log "  ${id}: no $id.manifest-$band on any feed, keeping the SDK's $(if ($have) { $have } else { '<none>' })"
          continue
        }
        $target = Join-Path $manifestsRoot "$($best.Band)/$id"
        $dest = Join-Path $target $best.Version
        if (Test-Path $dest) { Write-Log "  ${id}: $($best.Version) (present)" }
        else {
          Write-Log "  ${id}: $($best.Version)  ($(Get-FeedName $best.Feed))"
          $data = Get-ManifestPackage $best.Feed "$id.manifest-$($best.Band)" $best.Version $work
          New-Item -ItemType Directory -Force -Path $dest | Out-Null
          Copy-Item -Path (Join-Path $data '*') -Destination $dest -Recurse -Force
          $manifestsChanged = $true
        }
      }
      # the resolver takes the highest version folder, so the chosen one must be the only one
      foreach ($d in Get-ChildItem $target -Directory) {
        if ($d.Name -ne $best.Version) { Remove-Item -Recurse -Force $d.FullName; $manifestsChanged = $true }
      }
      if ($id -eq 'microsoft.net.sdk.ios') {
        $need = Get-RequiredXcode (Join-Path $target $best.Version); $xcode = Get-InstalledXcode
        if ($need -and $xcode -and $need -ne $xcode) { Write-Log "      ! made for Xcode $need, this Mac has ${xcode}: Apple builds will ask for that one" }
      }
      $pkg = "$id.manifest-$($best.Band)"
      if ($best.Feed -eq '-' -and -not $NoDefaultFeeds) {
        $noted = Get-NotedFeed $dirAbs $pkg $best.Version
        if ($noted -and (Test-Feed $noted)) { $best.Feed = $noted }
      }
      if ($best.Feed -ne '-') {
        Set-NotedFeed $dirAbs $pkg $best.Version $best.Feed
        Add-ManifestFeeds $feedList $best.Feed $pkg $best.Version (Join-Path $target $best.Version)
      }
    }
    # manifest versions pinned by an earlier install would override the folders above; the SDK keeps that pin under
    # metadata/workloads/<ProcessArchitecture>/<band>/InstallState (Arm64, X64, ...), so glob over the architecture folder
    $pins = Join-Path $dirAbs "metadata/workloads/*/$band/InstallState/default.json"
    Remove-Item -Path $pins -Force -ErrorAction SilentlyContinue

    # ---- 4. Compat manifests of the previous major -------------------------------------------------------------------
    if ($CompatRuntime) { Update-CompatManifests $dirAbs $prev $CompatRuntime -Force }
    else {
      $compat = Get-NewestPublicRuntime $prev
      if ($compat) { Update-CompatManifests $dirAbs $prev $compat }
      else { Write-Log "  (no public .NET $prev runtime found on nuget.org: compat manifests left as they are)" }
    }

    # ---- 5. Packs ----------------------------------------------------------------------------------------------------
    if (-not $feedList.Contains($NugetOrg)) { $feedList.Add($NugetOrg) }   # packs of released runtimes and tools
    $sources = @(); foreach ($f in $feedList) { $sources += '--source'; $sources += $f }
    $workloadList = @(($Workloads -split ',') | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    # a workload that no manifest of the SDK's bands defines ends the run before anything is installed: the installer
    # would take it from an older manifest the SDK bundles, or leave it out of a run that looks successful
    $bandDirs = @(Get-BandsFor $band | ForEach-Object { Join-Path $manifestsRoot $_ } | Where-Object { Test-Path $_ })
    if ($workloadList.Count -gt 0) {
      $known = @($bandDirs | ForEach-Object { Get-ChildItem $_ -Recurse -Filter 'WorkloadManifest.json' -File } | ForEach-Object { Get-ManifestWorkloads $_.FullName } | Sort-Object -Unique)
      $undefined = @($workloadList | Where-Object { $known -notcontains $_ })
      if ($undefined.Count -gt 0) { Fail "no manifest of band $band defines: $($undefined -join ', '). Nothing was installed; the workloads it has: $($known -join ' ')" }
    }
    if ($ManifestsOnly -or $workloadList.Count -eq 0) {
      if (-not $Workloads) { Write-Log "No workloads requested (-Workloads). Later: $dotnetExe workload install <id> --skip-manifest-update --skip-sign-check $($sources -join ' ')" }
    } else {
      Invoke-Dotnet (@('workload', 'install') + $workloadList + @('--skip-manifest-update', '--skip-sign-check') + $sources)
      Invoke-Dotnet @('workload', 'clean') -IgnoreFailure | Out-Null
      Invoke-Dotnet @('workload', 'list')
    }
    # MSBuild nodes and compiler servers started by this SDK outlive a build and keep the manifests they loaded: a
    # build after a refresh would still import the targets of a manifest version that is gone
    if ($manifestsChanged -or (-not $ManifestsOnly -and $workloadList.Count -gt 0)) {
      Invoke-Dotnet @('build-server', 'shutdown') -IgnoreFailure | Out-Null
    }

    # ---- 6. Prune ----------------------------------------------------------------------------------------------------
    if ($Prune) {
      # SDKs older than the selected one; a newer one stays
      foreach ($d in Get-ChildItem -Path (Join-Path $dirAbs 'sdk') -Directory) {
        if ($d.Name -ne $sdkVersion -and (Compare-Version $d.Name $sdkVersion) -lt 0) {
          Write-Log "  pruning sdk/$($d.Name)"; Remove-Item -Recurse -Force $d.FullName
        }
      }
      # runtimes and hosts: the newest of each, but only when the selected SDK is the newest, as an older SDK runs on its own
      if ((Get-NewestDir (Join-Path $dirAbs 'sdk')) -eq $sdkVersion) {
        foreach ($sub in 'shared/Microsoft.NETCore.App', 'shared/Microsoft.AspNetCore.App', 'host/fxr') {
          $p = Join-Path $dirAbs $sub
          if (-not (Test-Path $p)) { continue }
          $keep = Get-NewestDir $p
          foreach ($d in Get-ChildItem -Path $p -Directory) {
            if ($d.Name -ne $keep) { Write-Log "  pruning $sub/$($d.Name)"; Remove-Item -Recurse -Force $d.FullName }
          }
        }
      } else {
        Write-Log "  runtimes kept: SDK $sdkVersion is not the newest in $dirAbs"
      }
    }

    # ---- 7. global.json, NuGet.config ----------------------------------------------------------------------------------------------
    if (-not $NoGlobalJson) {
      $cwd = (Get-Location).Path
      $rel = $dirAbs
      if ($dirAbs.StartsWith($cwd + [IO.Path]::DirectorySeparatorChar)) { $rel = $dirAbs.Substring($cwd.Length + 1) }
      # Windows separators as / (global.json accepts both); elsewhere a backslash is part of a folder name
      if ($IsWindows) { $rel = $rel -replace '\\', '/' }
      $relJson = ConvertTo-JsonText $rel; $sdkJson = ConvertTo-JsonText $sdkVersion
      $json = @"
{
  "sdk": {
    "version": "$sdkJson",
    "paths": [ "$relJson", "`$host`$" ],
    "errorMessage": "The .NET SDK $sdkJson was not found in ${relJson}: run the install script again."
  }
}
"@
      Set-Content -Path (Join-Path $cwd 'global.json') -Value $json -Encoding utf8
      Write-Log "global.json: SDK $sdkVersion from $rel"
      if (-not $NoNugetConfig) { Write-NugetConfig $rel $feedList }
    }
    Write-Log "Manifests in ${manifestsRoot}:"
    foreach ($b in $bandDirs) {
      foreach ($d in Get-ChildItem $b -Directory) {
        if ($d.Name -ne 'workloadsets') { Write-Log "  $(Split-Path $b -Leaf)/$($d.Name): $(((Get-ChildItem $d.FullName -Directory | ForEach-Object Name) -join ' ')) " }
      }
    }
    Write-Log "Workload commands look at the folder of the dotnet that runs them: use $dotnetExe workload list (builds need nothing)."
  } finally {
    Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue
  }
}

if ($DefineOnly) { return }
if ($Help) { Get-Help $PSCommandPath -Detailed | Out-String | Write-Host; return }
if ($ListChannels) { Show-Channels; return }
if ($ListWorkloads) { Show-Workloads; return }
Invoke-Main
