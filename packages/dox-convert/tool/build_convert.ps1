# Builds dox_convert.dll: the text functions of tool/dox_text.cpp (simdutf),
# for Windows x64. The Windows twin of tool/build_convert.sh: the same pinned
# source.
#
# Needs git and Visual Studio 2022 or later with the C++ tools. When cl.exe is
# not on the PATH, the script loads the MSVC environment itself (vswhere,
# vcvars64.bat).
#
# The C runtime is linked in (/MT): the DLL needs only DLLs of Windows itself,
# no Visual C++ Redistributable. The script checks that, and that the DLL
# exports every symbol of lib/src/native_text.dart.
#
# Usage: pwsh tool/build_convert.ps1 [<out dir>]   (default build/convert)
param([string]$Out = 'build/convert')
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

# a simdutf release and the commit of the tag (a moved tag stops the build).
# Keep them the same as in tool/build_convert.sh.
$Tag = 'v9.6.0'
$Sha = '63c6779587cefaf043442fb248c594b71557336c'

# runs a program, and stops when it fails
function Invoke-Tool([string]$Exe, [string[]]$Arguments) {
  & $Exe @Arguments
  if ($LASTEXITCODE -ne 0) { throw "$Exe failed with exit code $LASTEXITCODE" }
}

# a shallow clone of <tag>, which must be <commit>
function Get-Source([string]$Repo, [string]$Ref, [string]$Commit, [string]$Dir) {
  Invoke-Tool git @('-c', 'advice.detachedHead=false', 'clone', '--quiet',
    '--depth', '1', '--branch', $Ref, $Repo, $Dir)
  $got = (& git -C $Dir rev-parse HEAD).Trim()
  if ($got -ne $Commit) { throw "tag $Ref of $Repo is $got, expected $Commit" }
}

if (-not (Get-Command cl.exe -ErrorAction SilentlyContinue)) {
  $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
  $vs = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
  if (-not $vs) { throw 'no Visual Studio with the C++ tools (MSVC)' }
  $vcvars = Join-Path $vs 'VC\Auxiliary\Build\vcvars64.bat'
  # the environment that vcvars64.bat makes, into this process
  foreach ($line in (& cmd.exe /c "`"$vcvars`" >nul && set")) {
    if ($line -match '^([^=]+)=(.*)$') {
      [Environment]::SetEnvironmentVariable($Matches[1], $Matches[2])
    }
  }
}
$binDir = Split-Path (Get-Command cl.exe).Source
# by full path: Git's usr\bin has another link.exe
$link = Join-Path $binDir 'link.exe'
$dumpbin = Join-Path $binDir 'dumpbin.exe'

New-Item -ItemType Directory -Force -Path $Out | Out-Null
$outDir = (Resolve-Path $Out).Path
$src = Join-Path ([IO.Path]::GetTempPath()) ('dox_convert_' + [IO.Path]::GetRandomFileName())
$dll = Join-Path $outDir 'dox_convert.dll'
try {
  # One object with all of simdutf in it. It picks the vector code for the CPU
  # at run time.
  Get-Source 'https://github.com/simdutf/simdutf' $Tag $Sha "$src\simdutf"
  Invoke-Tool cl @('/nologo', '/c', '/O2', '/MT', '/EHsc', '/std:c++17', '/utf-8', '/DNDEBUG',
    "/I$src\simdutf\include", "/I$src\simdutf\src",
    (Join-Path $PSScriptRoot 'dox_text.cpp'), "/Fo$src\dox_text.obj")
  Invoke-Tool $link @('/NOLOGO', '/DLL', "/OUT:$dll", '/OPT:REF', '/OPT:ICF', "$src\dox_text.obj")
  Remove-Item -Force -ErrorAction SilentlyContinue (Join-Path $outDir 'dox_convert.lib'), (Join-Path $outDir 'dox_convert.exp')
} finally {
  Remove-Item -Recurse -Force -ErrorAction SilentlyContinue $src
}

# every symbol that the Dart code looks up must be exported
$exports = (& $dumpbin /NOLOGO /EXPORTS $dll | Out-String)
$lib = Join-Path $PSScriptRoot '..\lib\src'
$wanted = Select-String -Path "$lib\native_text.dart" -Pattern "symbol: '(\w+)'" |
  ForEach-Object { $_.Matches[0].Groups[1].Value } | Sort-Object -Unique
$missing = @($wanted | Where-Object { $exports -notmatch "(?m)\s$_\s*$" })
if ($missing.Count -gt 0) { throw "dox_convert.dll does not export: $($missing -join ', ')" }

# no Visual C++ runtime: a clean Windows has none
$deps = (& $dumpbin /NOLOGO /DEPENDENTS $dll | Out-String)
if ($deps -match '(?i)(vcruntime|msvcp|api-ms-win-crt|ucrtbase)\S*\.dll') {
  throw "dox_convert.dll needs $($Matches[0]): it must link the C runtime in (/MT)"
}
Write-Output $deps
Write-Output "$dll (simdutf $Tag, $($wanted.Count) symbols checked)"
