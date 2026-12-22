# Builds dox_client.dll: BoringSSL (TLS), zlib-ng (gzip), the decoder of
# google/brotli and tool/native/dox_client.cc in one DLL, for the Dart engine
# on Windows x64. The Windows twin of tool/build_native.sh: the same pinned
# sources. Only the doxc_* functions are exported.
#
# Needs git, cmake, ninja, NASM (the x64 assembly of BoringSSL) and Visual
# Studio 2022 or later with the C++ tools. When cl.exe is not on the PATH, the
# script loads the MSVC environment itself (vswhere, vcvars64.bat).
#
# The C runtime is linked in (/MT): the DLL needs only DLLs of Windows itself,
# no Visual C++ Redistributable. The script checks that, and the exports.
#
# Usage: pwsh tool/build_native.ps1 [<out dir>]   (default build/native)
param([string]$Out = (Join-Path $PSScriptRoot '..\build\native'))
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

# Keep them the same as in tool/build_native.sh.
$SslTag = '0.20261105.0'
$SslSha = '3dc4b63808921e914a3fb1fa61869abc3938781b'
$ZlibTag = '2.3.3'
$ZlibSha = '12731092979c6d07f42da27da673a9f6c7b13586'
$BrotliTag = 'v1.2.1'
$BrotliSha = 'db24a98aed38a16de78cc05ca15cdd8dc2a0d92d'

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
$src = Join-Path ([IO.Path]::GetTempPath()) ('dox_client_' + [IO.Path]::GetRandomFileName())

# Static libraries with the static C runtime (/MT). cl by name: the runner
# also has gcc and clang on the PATH.
$cmakeArgs = @('-G', 'Ninja', '-DCMAKE_BUILD_TYPE=Release',
  '-DBUILD_SHARED_LIBS=OFF', '-DCMAKE_C_COMPILER=cl', '-DCMAKE_CXX_COMPILER=cl',
  '-DCMAKE_POLICY_DEFAULT_CMP0091=NEW', '-DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreaded')
try {
  Get-Source 'https://boringssl.googlesource.com/boringssl' $SslTag $SslSha "$src\ssl"
  Invoke-Tool cmake (@('-S', "$src\ssl", '-B', "$src\ssl\build") + $cmakeArgs)
  Invoke-Tool ninja @('-C', "$src\ssl\build", 'ssl', 'crypto')

  Get-Source 'https://github.com/zlib-ng/zlib-ng' $ZlibTag $ZlibSha "$src\zlib"
  Invoke-Tool cmake (@('-S', "$src\zlib", '-B', "$src\zlib\build") + $cmakeArgs +
    @('-DBUILD_TESTING=OFF', '-DWITH_GZFILEOP=OFF'))
  Invoke-Tool ninja @('-C', "$src\zlib\build")
  # its name is another one in each release (zlibstatic-ng.lib, zs-ng.lib)
  $zlib = @(Get-ChildItem "$src\zlib\build" -Filter '*.lib')
  if ($zlib.Count -ne 1) { throw "zlib-ng made these libraries: $zlib" }

  Get-Source 'https://github.com/google/brotli' $BrotliTag $BrotliSha "$src\brotli"
  Invoke-Tool cmake (@('-S', "$src\brotli", '-B', "$src\brotli\build") + $cmakeArgs +
    @('-DBROTLI_DISABLE_TESTS=ON'))
  Invoke-Tool ninja @('-C', "$src\brotli\build", 'brotlicommon', 'brotlidec')

  # WIN32_LEAN_AND_MEAN and NOMINMAX: no old winsock.h, no min and max macros
  Invoke-Tool cl @('/nologo', '/c', '/O2', '/MT', '/std:c++17', '/utf-8', '/W3',
    '/DNDEBUG', '/DWIN32_LEAN_AND_MEAN', '/DNOMINMAX', '/D_CRT_SECURE_NO_WARNINGS',
    "/I$src\ssl\include", "/I$src\zlib\build", "/I$src\brotli\c\include",
    (Join-Path $PSScriptRoot 'native\dox_client.cc'), "/Fo$src\dox_client.obj")

  $dll = Join-Path $outDir 'dox_client.dll'
  Invoke-Tool $link @('/NOLOGO', '/DLL', "/OUT:$dll", '/OPT:REF', '/OPT:ICF',
    "/IMPLIB:$src\dox_client.lib", "$src\dox_client.obj",
    "$src\ssl\build\ssl.lib", "$src\ssl\build\crypto.lib", $zlib[0].FullName,
    "$src\brotli\build\brotlidec.lib", "$src\brotli\build\brotlicommon.lib",
    'ws2_32.lib', 'bcrypt.lib', 'advapi32.lib', 'kernel32.lib')
} finally {
  Remove-Item -Recurse -Force -ErrorAction SilentlyContinue $src
}

# every symbol that the Dart code looks up must be exported, and no other one
$exports = @((& $dumpbin /NOLOGO /EXPORTS $dll) |
  Where-Object { $_ -match '^\s+\d+\s+[0-9A-F]+\s+[0-9A-F]{8}\s+(\S+)' } |
  ForEach-Object { $Matches[1] })
$wanted = @(Select-String -Path (Join-Path $PSScriptRoot '..\lib\src\native.dart') -Pattern "symbol: '(\w+)'" |
  ForEach-Object { $_.Matches[0].Groups[1].Value } | Sort-Object -Unique)
$missing = @($wanted | Where-Object { $exports -notcontains $_ })
if ($missing.Count -gt 0) { throw "dox_client.dll does not export: $($missing -join ', ')" }
$other = @($exports | Where-Object { $_ -notmatch '^doxc_' })
if ($other.Count -gt 0) { throw "dox_client.dll exports: $($other -join ', ')" }

# no Visual C++ runtime: a clean Windows has none
$deps = (& $dumpbin /NOLOGO /DEPENDENTS $dll | Out-String)
if ($deps -match '(?i)(vcruntime|msvcp|api-ms-win-crt|ucrtbase)\S*\.dll') {
  throw "dox_client.dll needs $($Matches[0]): it must link the C runtime in (/MT)"
}
Write-Output $deps
Write-Output "$dll (BoringSSL $SslTag, zlib-ng $ZlibTag, brotli $BrotliTag, $($exports.Count) exports)"
