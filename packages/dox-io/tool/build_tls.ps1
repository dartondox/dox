# Builds dox_tls.dll: BoringSSL (TLS), libdeflate (gzip) and
# tool/native/dox_tls.cc in one DLL, for all Dox packages on Windows x64. The
# Windows twin of tool/build_tls.sh: the same pinned sources.
#
# Needs git, cmake, ninja, NASM (BoringSSL's x64 assembly) and Visual Studio
# 2022 or later with the C++ tools. When cl.exe is not on the PATH, the script
# loads the MSVC environment itself (vswhere, vcvars64.bat).
#
# The C runtime is linked in (/MT): the DLL needs only DLLs of Windows itself,
# no Visual C++ Redistributable. The script checks that, and that the DLL
# exports every symbol of lib/tls.dart and gzip.dart of dox_http_server, and
# no other one.
#
# Usage: pwsh tool/build_tls.ps1 [<out dir>]   (default build/tls)
param([string]$Out = 'build/tls')
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

# The releases, and the commits of their tags (a moved tag stops the build).
# Keep them the same as in tool/build_tls.sh.
$Tag = '0.20261105.0'
$Sha = '3dc4b63808921e914a3fb1fa61869abc3938781b'
$DeflateTag = 'v1.27'
$DeflateSha = 'd168ceba9e89e6db03f463dfb0b05e1cf5dd2cf3'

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

# THIRD_PARTY_NOTICES has the copy in tool/native/licenses. Git can change the
# line ends of both.
function Test-License([string]$File, [string]$Name) {
  $copy = Join-Path $PSScriptRoot "native\licenses\$Name"
  $texts = $File, $copy | ForEach-Object { [IO.File]::ReadAllText($_).Replace("`r`n", "`n") }
  if ($texts[0] -cne $texts[1]) {
    throw "the license of $Name changed: copy it and run tool/third_party_notices.dart"
  }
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
  Test-License "$src\ssl\LICENSE" 'boringssl'
  Test-License "$src\ssl\third_party\fiat\LICENSE" 'fiat'
  Invoke-Tool cmake (@('-S', "$src\ssl", '-B', "$src\ssl\build") + $cmakeArgs)
  Invoke-Tool ninja @('-C', "$src\ssl\build", 'ssl', 'crypto')

  Get-Source 'https://github.com/ebiggers/libdeflate' $DeflateTag $DeflateSha "$src\deflate"
  Test-License "$src\deflate\COPYING" 'libdeflate'
  Invoke-Tool cmake (@('-S', "$src\deflate", '-B', "$src\deflate\build") + $cmakeArgs +
    @('-DLIBDEFLATE_BUILD_SHARED_LIB=OFF', '-DLIBDEFLATE_BUILD_GZIP=OFF'))
  Invoke-Tool ninja @('-C', "$src\deflate\build")

  $native = Join-Path $PSScriptRoot 'native'
  Invoke-Tool cl @('/nologo', '/std:c++17', '/O2', '/MT', '/W3', '/WX', '/EHsc', '/GR-',
    '/D_CRT_SECURE_NO_WARNINGS', '/DWIN32_LEAN_AND_MEAN', '/DNOMINMAX',
    "/I$src\ssl\include", '/c',
    "$native\dox_tls.cc", "/Fo$src\dox_tls.obj")

  # one DLL; dox_tls.cc has __declspec(dllexport) on its functions
  $dll = Join-Path $outDir 'dox_tls.dll'
  Invoke-Tool $link @('/NOLOGO', '/DLL', "/OUT:$dll", '/OPT:REF', '/OPT:ICF',
    '/EXPORT:libdeflate_alloc_compressor',
    '/EXPORT:libdeflate_gzip_compress_bound', '/EXPORT:libdeflate_gzip_compress',
    "$src\dox_tls.obj", "$src\ssl\build\ssl.lib", "$src\ssl\build\crypto.lib",
    "$src\deflate\build\deflatestatic.lib",
    'crypt32.lib', 'ws2_32.lib', 'bcrypt.lib', 'advapi32.lib', 'kernel32.lib')
  Remove-Item -Force -ErrorAction SilentlyContinue (Join-Path $outDir 'dox_tls.lib'), (Join-Path $outDir 'dox_tls.exp')
} finally {
  Remove-Item -Recurse -Force -ErrorAction SilentlyContinue $src
}

# every symbol that the Dart code looks up must be exported
$exports = (& $dumpbin /NOLOGO /EXPORTS $dll | Out-String)
$packages = Join-Path $PSScriptRoot '..\..'
$wanted = Select-String -Path "$packages\dox-io\lib\tls.dart", "$packages\dox-http-server\lib\src\gzip.dart" -Pattern "symbol: '(\w+)'" |
  ForEach-Object { $_.Matches[0].Groups[1].Value } | Sort-Object -Unique
$missing = @($wanted | Where-Object { $exports -notmatch "(?m)\s$_\s*$" })
if ($missing.Count -gt 0) { throw "dox_tls.dll does not export: $($missing -join ', ')" }
# and no name of BoringSSL
if ($exports -match '(?m)\s(SSL_|BIO_|EVP_|X509_)\w+\s*$') {
  throw "dox_tls.dll exports $($Matches[0].Trim())"
}

# no Visual C++ runtime: a clean Windows has none
$deps = (& $dumpbin /NOLOGO /DEPENDENTS $dll | Out-String)
if ($deps -match '(?i)(vcruntime|msvcp|api-ms-win-crt|ucrtbase)\S*\.dll') {
  throw "dox_tls.dll needs $($Matches[0]): it must link the C runtime in (/MT)"
}
Write-Output $deps
Write-Output "$dll ($Tag, libdeflate $DeflateTag, $($wanted.Count) symbols checked)"
