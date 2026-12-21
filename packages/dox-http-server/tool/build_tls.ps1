# Builds dox_tls.dll: BoringSSL (libssl and libcrypto), libdeflate (gzip) and
# the text functions of tool/dox_text.cpp (simdutf) in one DLL, for the TLS,
# the gzip and the text of DoxHttpServer on Windows x64. The
# Windows twin of tool/build_tls.sh: the same pinned sources.
#
# Needs git, cmake, ninja, NASM (BoringSSL's x64 assembly) and Visual Studio
# 2022 or later with the C++ tools. When cl.exe is not on the PATH, the script
# loads the MSVC environment itself (vswhere, vcvars64.bat).
#
# The C runtime is linked in (/MT): the DLL needs only DLLs of Windows itself,
# no Visual C++ Redistributable. The script checks that, and that the DLL
# exports every symbol of lib/src/tls.dart, gzip.dart and text.dart.
#
# Usage: pwsh tool/build_tls.ps1 [<out dir>]   (default build/tls)
param([string]$Out = 'build/tls')
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

# a BoringSSL, a libdeflate and a simdutf release, and the commits of the tags
# (a moved tag stops the build). Keep them the same as in tool/build_tls.sh.
$Tag = '0.20261105.0'
$DeflateTag = 'v1.27'
$SimdutfTag = 'v9.6.0'
$Sha = '3dc4b63808921e914a3fb1fa61869abc3938781b'
$DeflateSha = 'd168ceba9e89e6db03f463dfb0b05e1cf5dd2cf3'
$SimdutfSha = '63c6779587cefaf043442fb248c594b71557336c'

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
# the NASM installer does not add itself to the PATH
$nasmDir = Join-Path $env:ProgramFiles 'NASM'
if (-not (Get-Command nasm.exe -ErrorAction SilentlyContinue) -and (Test-Path $nasmDir)) {
  $env:PATH = "$nasmDir;$env:PATH"
}
foreach ($tool in 'git', 'cmake', 'ninja', 'nasm', 'cl') {
  if (-not (Get-Command "$tool.exe" -ErrorAction SilentlyContinue)) {
    throw "$tool is not on the PATH"
  }
}
$binDir = Split-Path (Get-Command cl.exe).Source
# by full path: Git's usr\bin has another link.exe
$link = Join-Path $binDir 'link.exe'
$dumpbin = Join-Path $binDir 'dumpbin.exe'

New-Item -ItemType Directory -Force -Path $Out | Out-Null
$outDir = (Resolve-Path $Out).Path
# a short folder: deep object paths must stay under 260 characters
$src = Join-Path ([IO.Path]::GetTempPath()) ('dox_tls_' + [IO.Path]::GetRandomFileName())

# Static libraries with the static C runtime (/MT). cl by name: the runner
# also has gcc and clang on the PATH.
$cmakeArgs = @('-G', 'Ninja', '-DCMAKE_BUILD_TYPE=Release',
  '-DBUILD_SHARED_LIBS=OFF', '-DCMAKE_C_COMPILER=cl', '-DCMAKE_CXX_COMPILER=cl',
  '-DCMAKE_POLICY_DEFAULT_CMP0091=NEW', '-DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreaded')
try {
  Get-Source 'https://boringssl.googlesource.com/boringssl' $Tag $Sha "$src\ssl"
  # BORINGSSL_SHARED_LIBRARY: the public API gets __declspec(dllexport).
  # CFLAGS and CXXFLAGS come before the defaults of CMake, they do not replace
  # them.
  $env:CFLAGS = '/DBORINGSSL_SHARED_LIBRARY'
  $env:CXXFLAGS = '/DBORINGSSL_SHARED_LIBRARY'
  Invoke-Tool cmake (@('-S', "$src\ssl", '-B', "$src\ssl\build") + $cmakeArgs)
  Invoke-Tool ninja @('-C', "$src\ssl\build", 'ssl', 'crypto')

  Get-Source 'https://github.com/ebiggers/libdeflate' $DeflateTag $DeflateSha "$src\deflate"
  # LIBDEFLATE_DLL: the API gets __declspec(dllexport) (lib/lib_common.h)
  $env:CFLAGS = '/DLIBDEFLATE_DLL'
  $env:CXXFLAGS = ''
  Invoke-Tool cmake (@('-S', "$src\deflate", '-B', "$src\deflate\build") + $cmakeArgs +
    @('-DLIBDEFLATE_BUILD_SHARED_LIB=OFF', '-DLIBDEFLATE_BUILD_GZIP=OFF'))
  Invoke-Tool ninja @('-C', "$src\deflate\build")

  # One object with all of simdutf in it. It picks the vector code for the CPU
  # at run time.
  Get-Source 'https://github.com/simdutf/simdutf' $SimdutfTag $SimdutfSha "$src\simdutf"
  $env:CFLAGS = ''
  Invoke-Tool cl @('/nologo', '/c', '/O2', '/MT', '/EHsc', '/std:c++17', '/utf-8', '/DNDEBUG',
    "/I$src\simdutf\include", "/I$src\simdutf\src",
    (Join-Path $PSScriptRoot 'dox_text.cpp'), "/Fo$src\dox_text.obj")

  # One DLL. /WHOLEARCHIVE: every object, so every dllexport is in it.
  $dll = Join-Path $outDir 'dox_tls.dll'
  Invoke-Tool $link @('/NOLOGO', '/DLL', "/OUT:$dll", '/OPT:REF', '/OPT:ICF',
    "/WHOLEARCHIVE:$src\ssl\build\ssl.lib",
    "/WHOLEARCHIVE:$src\ssl\build\crypto.lib",
    "/WHOLEARCHIVE:$src\deflate\build\deflatestatic.lib",
    "$src\dox_text.obj",
    'ws2_32.lib', 'bcrypt.lib', 'advapi32.lib', 'kernel32.lib')
  Remove-Item -Force -ErrorAction SilentlyContinue (Join-Path $outDir 'dox_tls.lib'), (Join-Path $outDir 'dox_tls.exp')
} finally {
  Remove-Item Env:CFLAGS, Env:CXXFLAGS -ErrorAction SilentlyContinue
  Remove-Item -Recurse -Force -ErrorAction SilentlyContinue $src
}

# every symbol that the Dart code looks up must be exported
$exports = (& $dumpbin /NOLOGO /EXPORTS $dll | Out-String)
$lib = Join-Path $PSScriptRoot '..\lib\src'
$wanted = Select-String -Path "$lib\tls.dart", "$lib\gzip.dart", "$lib\text.dart" -Pattern "symbol: '(\w+)'" |
  ForEach-Object { $_.Matches[0].Groups[1].Value } | Sort-Object -Unique
$missing = @($wanted | Where-Object { $exports -notmatch "(?m)\s$_\s*$" })
if ($missing.Count -gt 0) { throw "dox_tls.dll does not export: $($missing -join ', ')" }

# no Visual C++ runtime: a clean Windows has none
$deps = (& $dumpbin /NOLOGO /DEPENDENTS $dll | Out-String)
if ($deps -match '(?i)(vcruntime|msvcp|api-ms-win-crt|ucrtbase)\S*\.dll') {
  throw "dox_tls.dll needs $($Matches[0]): it must link the C runtime in (/MT)"
}
Write-Output $deps
Write-Output "$dll ($Tag, libdeflate $DeflateTag, simdutf $SimdutfTag, $($wanted.Count) symbols checked)"
