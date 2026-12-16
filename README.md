# dotnet-nightly-local

A .NET nightly SDK and any of its workloads in a folder of your repository, nothing installed system-wide.

`install.sh` (bash, macOS and Linux) and `install.ps1` (PowerShell 7, Windows, macOS and Linux) install a daily
build of the .NET SDK into a directory of your choice (default `./.dotnet`), place the newest workload manifests of
that SDK's version band next to it, install the workloads you ask for into the same directory, and write a
`global.json` so that the regular `dotnet` command picks that SDK up inside your project. Your machine-wide .NET
install is not touched. `--clean` deletes the folder and the `global.json` that points at it.

It exists because a nightly SDK alone is not enough to try a fix of .NET 11 before it ships, or .NET 12 with MAUI: the
workload manifests the SDK bundles can be stale, the real ones and the runtime packs live on several feeds, some of them
named after a commit, and some packages they reference are not public yet. The script works around each of these the way
the dotnet/maui and dotnet/macios repositories do in their own builds.

## Quick start

```bash
curl -sSL -o ~/install.sh https://raw.githubusercontent.com/danardelean/dotnet-nightly-local/main/install.sh
chmod +x ~/install.sh
cd ~/Projects/MyApp

~/install.sh --list-channels                       # which channels have daily builds right now
# the next .NET 11 servicing build, to test a fix of the runtime or the SDK before it ships
~/install.sh --channel 11.0.1xx --workloads maui
# the same with the unreleased iOS and Android builds too
~/install.sh --channel 11.0.1xx --platform-fixes --workloads maui
# the .NET 12 alpha with maui (iOS, Android, Mac Catalyst); without --workloads, the SDK only
~/install.sh --channel 12.0.1xx --workloads maui

dotnet --version                 # the nightly, through global.json, only inside this folder
./.dotnet/dotnet workload list   # workload commands must run through the folder's dotnet (see below)
```

A workload that no manifest for the SDK defines ends the run with an error before anything is installed, and so does a
feed that does not answer: a partial install that looks fine is worse than none. `--list-workloads` shows what a lane has
before you ask. The SDK itself is usable without any workload.

Read the script before running it. It downloads the official `dotnet-install.sh`, writes into the folder you name and
into `global.json` and `NuGet.config` in the current directory, and nothing else.

Run it again to update: a newer daily is installed next to the old one, the manifests are refreshed, `global.json` is
re-pinned. A servicing build keeps its final version number from one day to the next; the script compares the commits and
replaces it when it is another build. Add `--prune` to drop the older SDK, runtime and host versions. When you are done, `--clean` removes the
folder, the `global.json` and the `NuGet.config` it wrote; it refuses a folder that holds neither a `dotnet` executable nor an `sdk/` directory,
so a mistyped `--dir` cannot delete something else.

Add the folder and the two files to `.gitignore`:

```
.dotnet/
global.json
NuGet.config
```

If the project already has a `NuGet.config`, the script leaves it alone and prints the lines to add.

## Options

```
install.sh [options]
  -d, --dir DIR             install folder (default: ./.dotnet)
  -c, --channel CHANNEL     daily-build channel, a release/* branch of dotnet/dotnet without the prefix (see
                            --list-channels); required unless --version or --skip-sdk is given
  -q, --quality QUALITY     daily | preview | ga (default: daily)
  -v, --version VERSION     an exact SDK version instead of the newest build of the channel
  -w, --workloads LIST      workloads to install, comma-separated: maui, ios, android, maui-android, wasm-tools,
                            aspire ... (default: none, the SDK and the refreshed manifests only)
  -b, --maui-branch BRANCH  also search the feeds that the NuGet.config of this dotnet/maui branch lists (default: none)
      --platform-fixes      iOS, Mac Catalyst, macOS, tvOS and Android from the newest builds of the release branches of
                            dotnet/macios and dotnet/android; of the Apple builds, the newest for the Xcode on this Mac
  -f, --feeds LIST          extra NuGet v3 feeds to search for manifests and packs, comma-separated
      --no-default-feeds    search only --feeds and --maui-branch
      --compat-runtime VER  runtime version for the previous major's compat manifests (default: patch them only when the
                            runtime they reference is not public yet, to the newest one that is)
      --no-global-json      do not write global.json, nor NuGet.config, in the current directory
      --no-nuget-config     do not write NuGet.config in the current directory
      --skip-sdk            do not (re)install the SDK; use the newest one already in DIR
      --manifests-only      stop after placing the manifests (no workload install)
      --prune               remove older SDK, runtime and host versions from DIR
      --list-channels       show the channels that currently have daily builds, with today's SDK version, and exit
      --list-workloads      show the manifests of the channel's band on the feeds and the workload ids each defines,
                            without downloading the SDK (with --channel or --version), and exit
      --clean               remove DIR and the global.json and NuGet.config that point at it, and exit
  -h, --help
```

### Finding a channel

A channel is an aka.ms name that Arcade's publishing constants
([PublishingConstants.cs](https://github.com/dotnet/arcade/blob/main/src/Microsoft.DotNet.Build.Tasks.Feed/src/model/PublishingConstants.cs))
assign to a build channel: `11.0.1xx` for the 11.0.1xx SDK channel, `11.0.1xx-rc2` for its RC 2, `11.0.1xx-preview7`,
`12.0.1xx` for the next major. Roughly, a `release/*` branch of [dotnet/dotnet](https://github.com/dotnet/dotnet)
without the prefix, with `main` publishing under the channel of the major it is being branded for.

The [.NET builds table](https://github.com/dotnet/dotnet/blob/main/docs/builds-table.md) links the actively built
channels, but it lags behind a branding change: in October 2026 its "main" column still said `11.0.1xx` while
`main` was already branded 12.0 and publishing under `12.0.1xx`, a name the table did not list, and `11.0.1xx` had
become the RTM release branch. `--list-channels` therefore takes the table's channels plus every SDK channel name
Arcade declares for those majors and the next one, probes each, and shows the ones that resolve with their current
SDK version. Read the version column, not the name, to know which lane you are looking at. A build with a final version
number shows its build number too. On December 16, 2026 (abridged):

```
$ ./install.sh --list-channels
channel              current daily SDK
11.0.1xx             11.0.102 (build 11.0.102-servicing.26579.107)
11.0.2xx             11.0.200-preview.26610.126
12.0.1xx             12.0.100-alpha.1.26615.120
```

Older release branches keep their channel name (`10.0.1xx`, `9.0.1xx`) but no longer produce dailies; use them with
`-q preview` or `-q ga` to get the released SDK. Any channel can be probed by hand the way the script does it: the
archive link redirects to a URL that carries the version, and an unknown channel lands on a Microsoft search page
instead of a 404:

```bash
curl -sIL -o /dev/null -w '%{url_effective}\n' https://aka.ms/dotnet/12.0.1xx/daily/dotnet-sdk-osx-arm64.tar.gz
```

### Which workloads a channel has today

`--list-workloads` resolves the channel's SDK version the same way, derives the band, assembles the feeds as an
install would, and lists every `*.Manifest-<band>` package found on them (the dnceng feeds through their package
search, nuget.org by probing the ids an SDK knows) with the workload ids each manifest defines. Nothing is
downloaded but the manifest packages, a few kilobytes each. On December 16, 2026 (abridged):

```
$ ./install.sh --list-workloads --channel 12.0.1xx
SDK 12.0.100-alpha.1.26615.120 (band 12.0.100-alpha.1), channel 12.0.1xx
Feeds:
  ...
Manifests (12.0.100-alpha.1) and the workloads each defines:
  microsoft.net.sdk.android: 37.99.0-preview.1.879  (dotnet12)
      android
  microsoft.net.sdk.ios: 27.2.12273-net12-p1  (dotnet12)
      ios
  microsoft.net.sdk.maui: 12.0.0-ci.main.26607.2  (general-testing)
      maui maui-android maui-desktop maui-ios maui-maccatalyst maui-mobile maui-windows
  microsoft.net.workload.mono.toolchain.current: 12.0.100-alpha.1.26615.120  (dotnet12)
      mobile-librarybuilder wasi-experimental wasm-experimental wasm-tools
  ...
Install: ./install.sh --channel 12.0.1xx --workloads <id,id,...>
```

A manifest of an earlier band says so: `11.0.2xx` uses the `11.0.100` ones until it has its own. A manifest whose
workloads are all abstract (the emscripten ones, extended by `wasm-tools`) says that too. `--quality ga` with a release
channel (`-c 11.0`) lists the released manifests, from nuget.org.

Examples:

```bash
install.sh --list-workloads -c 12.0.1xx              # what the .NET 12 lane offers today, no download
install.sh -c 11.0.1xx -w maui                       # the next .NET 11 servicing build, MAUI
install.sh -c 11.0.1xx -w maui --platform-fixes      # and the unreleased iOS and Android builds
install.sh -c 11.0.2xx -w wasm-tools                 # the next .NET 11 feature band, WebAssembly tools
install.sh -c 12.0.1xx -w android --dir ~/sdks/net12 # a .NET 12 alpha, Android only, outside the project
install.sh -v 11.0.102-servicing.26579.107 -w ios    # an exact daily (only builds on the public host work)
install.sh --skip-sdk --prune                        # refresh manifests and drop older SDKs, no download
install.sh -c 11.0 -q ga -w maui                     # the released SDK and workloads instead of a daily
install.sh --clean                                   # remove ./.dotnet and the two files that point at it
```

Requirements, `install.sh`: bash 3.2 or newer (macOS ships 3.2), curl, unzip, perl; macOS or Linux. The Apple
workloads need macOS on either script.

### Windows, or PowerShell anywhere: `install.ps1`

`install.ps1` is the same tool for PowerShell 7, with the same options spelled the PowerShell way, and it is what to
use on Windows:

```powershell
Invoke-WebRequest https://raw.githubusercontent.com/danardelean/dotnet-nightly-local/main/install.ps1 -OutFile $HOME\install.ps1
cd C:\Projects\MyApp
& $HOME\install.ps1 -ListChannels
& $HOME\install.ps1 -Channel 12.0.1xx -Workloads maui   # on Windows: maui-windows plus Android
dotnet --version
.\.dotnet\dotnet.exe workload list
```

| install.sh | install.ps1 |
|---|---|
| `-d, --dir` | `-Dir` |
| `-c, --channel` | `-Channel` |
| `-q, --quality` | `-Quality` |
| `-v, --version` | `-Version` |
| `-w, --workloads` | `-Workloads` |
| `-b, --maui-branch` | `-MauiBranch` |
| `--platform-fixes` | `-PlatformFixes` |
| `-f, --feeds` | `-Feeds` |
| `--no-default-feeds` | `-NoDefaultFeeds` |
| `--compat-runtime` | `-CompatRuntime` |
| `--no-global-json` | `-NoGlobalJson` |
| `--no-nuget-config` | `-NoNugetConfig` |
| `--skip-sdk` | `-SkipSdk` |
| `--manifests-only` | `-ManifestsOnly` |
| `--prune` | `-Prune` |
| `--list-channels` | `-ListChannels` |
| `--list-workloads` | `-ListWorkloads` |
| `--clean` | `-Clean` |
| `-h, --help` | `-Help` |

Two differences in the mechanics. It does not call Microsoft's `dotnet-install` scripts, since the `.ps1` one is
Windows-only and the `.sh` one is Unix-only: it follows the aka.ms redirect of the SDK archive itself, downloads the
`.zip` (Windows) or `.tar.gz`, checks the `.sha512` published next to it and extracts with `tar`, which Windows 10
and later ship too. And manifest packages are unpacked with `Expand-Archive` instead of `unzip`. Everything else,
feeds, lane selection, compat patch, `--skip-manifest-update`, `global.json`, `NuGet.config`, is the same code path in another
language, and `test.ps1` runs the same checks as `test.sh`.

Requirements: PowerShell 7.0 or newer (`pwsh`), `tar`. On macOS and Linux pwsh is an extra install
(`brew install powershell`), which is why `install.sh` stays the default there. On Windows, the workloads of a
`dotnet.exe` run from a folder are installed by the SDK's file-based installer, so nothing goes through MSI or the
registry.

## How it works

1. **SDK.** The official `dotnet-install.sh` with `--install-dir DIR --no-path`. With `--quality daily` it resolves
   `https://aka.ms/dotnet/<channel>/daily/dotnet-sdk-<os>-<arch>.tar.gz`; with `--version` it fetches that exact build.

   Until its release day a servicing SDK is built again and again as, say, `11.0.102`. Neither `dotnet-install` nor the
   workload installer replaces a version it finds, so the script compares the commit of the installed build (the first line
   of `sdk/<version>/.version`) with today's, and removes the old build with its runtime, packs and records first.

2. **Feeds.** `dotnet<major>` on dnceng and nuget.org hold the prerelease builds and the released ones. The rest is on
   isolated feeds, and the builds themselves say which:

   - A build with a final version number goes to a feed named after its commit,
     `darc-pub-<owner>-<repo>-<first 8 digits>`. The SDK's commit is in its `.version` file, so the feed with the runtime
     packs of `11.0.102` follows from the SDK.
   - A manifest package names the repository and commit it was built from in its `.nuspec`. The iOS and Android workloads
     carry packs of the previous .NET, often from a servicing build that has not shipped; the `NuGet.config` of that commit
     lists the feeds they are on. Each is used only if it has a pack the other feeds lack.
   - `maui` for an alpha only exists as a CI build of dotnet/maui's `main`, on the `general-testing` feed, which is
     searched for what the others do not have.

   Up to October 2026 the script read the `NuGet.config` of the dotnet/maui branch that the band's name suggested. Those
   names change with every phase (`release/11.0.1xx-rc2`, `net11.0`, `release/11.0.1xx-sr2`; `main` was .NET 10, then 12),
   and each change broke a lane. `--maui-branch` still adds the feeds of a branch you name. A released final SDK
   (`-q ga`) uses nuget.org alone.

3. **Manifests.** A daily SDK bundles baseline workload manifests that can be months old. The usual fix, letting
   `dotnet workload install` update them, runs into step 4. So, for every manifest id the SDK lists in
   `sdk/<version>/KnownWorkloadManifests.txt`, the script downloads the newest `<id>.Manifest-<band>` package from the
   feeds and extracts its `data/` folder into `sdk-manifests/<band>/<id>/<version>/`. That is what dotnet/maui's own
   build does. Three rules on "newest": versions are compared with Semantic Versioning precedence, and builds of the band's
   prerelease lane (`rc.2`) win over other lanes that publish into the same band; a manifest the SDK brought is not replaced
   by an older one; and the runtime's own manifests, built together with the SDK, stay as they are.

4. **Compat manifests.** The `*-net<previous>` workloads (pulled in by `maui`, `ios`, `android`, `wasm-tools` so the
   new SDK can still build apps for the previous .NET) reference the previous runtime the SDK was built with, often a
   servicing release that reaches nuget.org only on Patch Tuesday. When the referenced runtime is not public yet, the
   script points them at the newest one that is; a runtime that is on nuget.org is left alone. They are not used when
   you build for the new .NET. It is a local edit of a throwaway SDK, and it is the one real hack here.

5. **Packs.** `dotnet workload install <ids> --skip-manifest-update --skip-sign-check`, from the folder's own `dotnet`,
   with the same feeds plus nuget.org. `--skip-manifest-update` means "use exactly the manifests placed in step 3".
   `dotnet workload clean` afterwards drops packs of manifests that were replaced. Then `dotnet build-server shutdown`:
   MSBuild nodes and the compiler server started by this SDK outlive a build and keep the manifests they loaded, and a
   build after a refresh would otherwise import the targets of a manifest version that is gone.

6. **global.json.** Since the .NET 10 SDK host, `global.json` accepts `sdk.paths`:

   ```json
   { "sdk": { "version": "12.0.100-alpha.1.26615.120", "paths": [ ".dotnet", "$host$" ] } }
   ```

   Inside the project the system `dotnet` resolves to the SDK in `.dotnet`; anywhere else `$host$` means the system
   install and nothing changes. The script reads the SDK version from the folder rather than from `dotnet --version`,
   which would obey a `global.json` pinned to the previous build, and runs every `dotnet` command from an empty
   temporary directory for the same reason.

7. **NuGet.config.** A project built with a nightly restores runtime packages of that nightly's version, so a restore needs
   the same feeds; without them it fails with NU1102. The script writes them next to `global.json`, with
   `globalPackagesFolder` set to `.dotnet/nuget-packages`. The second part matters for servicing builds: their packages
   already carry the number of the release (`Microsoft.NETCore.App.Ref 11.0.2`), and a copy in the machine's cache would be
   used instead of the released one, in every project, after release day.

## Things to know

- **`dotnet workload list` through the system `dotnet` shows nothing.** The `dotnet workload` commands take their root
  from the folder of the `dotnet` executable that runs them, so through the system one they look at the system
  install, where the nightly band does not exist (workload version `...manifests.e3b0c442`, the hash of nothing). Builds
  are fine: the MSBuild resolver derives the root from the SDK directory. Run workload commands as
  `./.dotnet/dotnet workload ...`, or put the folder first on `PATH`.
- **Multiple lanes.** On December 16, 2026: `11.0.1xx` is the servicing branch (the next 11.0.10x), `11.0.2xx` the next
  feature band, `12.0.1xx` main. Each installs `maui`. Check what the script prints under `Manifests`.
- **What "the newest" MAUI is.** On `11.0.1xx` the script takes the newest build on `dotnet11`, today one of dotnet/maui's
  `inflight/current` branch, where the fixes of the next service release are collected. For the released MAUI with a
  nightly runtime, set `MauiVersion` in the project.
- **Xcode.** An iOS build works with the Xcode its manifest names. The script points out a mismatch, and `--platform-fixes`
  walks past the builds for another Xcode: in December 2026 `release/11.0.1xx` of dotnet/macios had moved on to 27.3.
- **.NET 12 moves away from workloads.** Since the Android builds of December 2026 a `net12.0-android` project needs a
  package reference, `<PackageReference Include="Microsoft.Android" Version="..." />`, or the build stops with XA1052,
  which names the version. The `android` template has it, the `maui` one of the last CI build not yet. dotnet/android and
  dotnet/maui both have an open pull request that removes the need for their workload.
- `--skip-sign-check` and hand-placed manifests bypass the installer's own checks, as the dotnet/maui build does.
- `global.json`, `NuGet.config` and the install folder belong in your `.gitignore` (see Quick start).
- When the release you are chasing ships, `-q ga -c 11.0` gives you the released SDK instead, and the released workloads
  come from nuget.org without any of this.

## Tests

```bash
./test.sh      # bash
./test.ps1     # PowerShell 7
```

About 160 checks each, the same list in both, that need no Microsoft download: the version-band, lane and SemVer functions,
the compat patch, and end-to-end runs on fake SDK folders with a fake `dotnet` that logs its calls. One set uses the real
RC1-band manifests from nuget.org; the other a local server that stands for the feeds, GitHub and the SDK hosts, and covers
the provenance of the feeds, a feed that is down, a missing workload, the 2xx band, an alpha, a version built again,
`--platform-fixes` and `NuGet.config`. Nothing depends on which channels exist or what they publish on the day. `test.sh`
needs curl, unzip, perl, python3; both need access to nuget.org and GitHub. The PowerShell suite has been run on Linux and
macOS; Windows, where the SDK download and the `dotnet.exe` path differ, still wants a first real run.

## Manual validation

[docs/validation.md](docs/validation.md) lists the runs the suites cannot do (real downloads, a real `dotnet`,
Windows) with their expected output: update in place, a released preview in another folder and `--clean`, the
Windows path, the lane check.

## Background

Written while moving [Maui.NativeStyles](https://github.com/danardelean/Maui.NativeStyles) to .NET 11 ahead of RC2,
on a Mac that already had Xcode 27. The accompanying write-up on dev.to goes through each pitfall in order. Both the
scripts and the write-up were written together with Claude, Anthropic's AI assistant, in Claude Code.

## License

MIT.
