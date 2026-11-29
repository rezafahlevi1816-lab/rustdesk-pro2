<#
.SYNOPSIS
    Build & test helper for RustDesk Pro (Performance Edition) targeting Windows x64 (x86_64-pc-windows-msvc).

.DESCRIPTION
    Validates required Windows x64 toolchain dependencies (MSVC Build Tools, Rust 1.75+,
    LLVM/libclang, vcpkg x64-windows-static, Python, Flutter 3.24.5 + flutter_rust_bridge),
    generates FRB bridge files if needed, configures static CRT & optional x64 SIMD target CPU flags,
    and executes build.py / cargo test.

.PARAMETER TargetCpu
    Optional LLVM/rustc -Ctarget-cpu value (e.g. "x86-64-v2" for SSE4.2/POPCNT or "x86-64-v3" for AVX2).
    Leave empty for baseline x86-64 compatibility across all Windows x64 CPUs.

.PARAMETER SkipBridge
    Skip checking/generating flutter_rust_bridge files.

.PARAMETER SkipVcpkg
    Skip running `vcpkg install --triplet x64-windows-static`.

.PARAMETER SkipPortablePack
    Pass `--skip-portable-pack` to `build.py` (produces unpacked Release folder under flutter\build\windows\x64\runner\Release).

.PARAMETER Sciter
    Build Sciter UI executable instead of Flutter UI (no Flutter SDK required).

.PARAMETER TestOnly
    Run release unit tests (hbb_common, base, scrap, clipboard, and main crate lib tests) without packaging.
#>
[CmdletBinding()]
param(
    [string]$TargetCpu = "",
    [switch]$SkipBridge,
    [switch]$SkipVcpkg,
    [switch]$SkipPortablePack,
    [switch]$Sciter,
    [switch]$TestOnly
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

if (-not [Environment]::Is64BitOperatingSystem) {
    throw "Windows x64 operating system is required."
}

$RepoRoot = Split-Path -Parent $PSScriptRoot
Push-Location $RepoRoot

function Require-Command {
    param([string]$Name, [string]$Hint)
    $cmd = Get-Command $Name -ErrorAction SilentlyContinue
    if (-not $cmd) {
        throw "Required tool '$Name' was not found in PATH. $Hint"
    }
    return $cmd
}

try {
    Write-Host "=== RustDesk Pro - Windows x64 (x86_64-pc-windows-msvc) Build ===" -ForegroundColor Cyan

    # 1. Core CLI prerequisites
    $null = Require-Command "git" "Install Git for Windows."
    $pyCmd = Get-Command python -ErrorAction SilentlyContinue
    if (-not $pyCmd) { $pyCmd = Get-Command python3 -ErrorAction SilentlyContinue }
    if (-not $pyCmd) { throw "Python 3 was not found in PATH." }

    $null = Require-Command "cargo" "Install Rustup (recommended toolchain: 1.75 for x86_64-pc-windows-msvc)."
    $null = Require-Command "rustc" "Install Rustup (recommended toolchain: 1.75 for x86_64-pc-windows-msvc)."

    $rustcInfo = (& rustc -vV | Out-String)
    if ($rustcInfo -notmatch "host:\s*x86_64-pc-windows-msvc") {
        Write-Warning "rustc host is not x86_64-pc-windows-msvc:`n$rustcInfo"
        Write-Warning "Run: rustup target add x86_64-pc-windows-msvc"
    }

    # 2. MSVC C++ Build Tools (x64)
    $clCmd = Get-Command cl.exe -ErrorAction SilentlyContinue
    if (-not $clCmd) {
        $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
        if (Test-Path $vswhere) {
            $vsPath = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
            if ($vsPath) {
                $vcvars = Join-Path $vsPath "VC\Auxiliary\Build\vcvars64.bat"
                throw "MSVC cl.exe is not in PATH. Initialize x64 environment first: `"$vcvars`""
            }
        }
        throw "Visual Studio 2022 C++ x64 Build Tools (cl.exe) not found. Install VS Build Tools with 'Desktop development with C++'."
    }

    # 3. LLVM / libclang (required by bindgen for libvpx/libyuv/aom/ffmpeg)
    if (-not $env:LIBCLANG_PATH) {
        $clangCmd = Get-Command clang.exe -ErrorAction SilentlyContinue
        if ($clangCmd) {
            $env:LIBCLANG_PATH = Split-Path -Parent $clangCmd.Source
        } elseif (Test-Path "C:\Program Files\LLVM\bin\libclang.dll") {
            $env:LIBCLANG_PATH = "C:\Program Files\LLVM\bin"
        } else {
            throw "LIBCLANG_PATH is not set and LLVM (libclang.dll) was not found. Install LLVM 15+."
        }
    }
    Write-Host "LIBCLANG_PATH = $($env:LIBCLANG_PATH)"

    # 4. vcpkg static x64 triplet
    if (-not $env:VCPKG_ROOT) {
        if (Test-Path "C:\vcpkg\vcpkg.exe") {
            $env:VCPKG_ROOT = "C:\vcpkg"
        } else {
            throw "VCPKG_ROOT is not set and C:\vcpkg\vcpkg.exe was not found."
        }
    }
    $env:VCPKG_DEFAULT_TRIPLET = "x64-windows-static"
    $env:VCPKG_DEFAULT_HOST_TRIPLET = "x64-windows-static"

    if (-not $SkipVcpkg) {
        Write-Host "Installing/verifying vcpkg x64-windows-static dependencies..." -ForegroundColor Yellow
        & (Join-Path $env:VCPKG_ROOT "vcpkg.exe") install --triplet x64-windows-static --x-install-root (Join-Path $env:VCPKG_ROOT "installed")
        if ($LASTEXITCODE -ne 0) { throw "vcpkg install failed with exit code $LASTEXITCODE." }
    }

    # 5. Rust compiler flags (+crt-static + optional x64 SIMD tuning)
    $rustFlags = "-Ctarget-feature=+crt-static"
    if (-not [string]::IsNullOrWhiteSpace($TargetCpu)) {
        $rustFlags = "$rustFlags -Ctarget-cpu=$TargetCpu"
        Write-Host "Using Windows x64 TargetCpu tuning: $TargetCpu" -ForegroundColor Green
    }
    $env:RUSTFLAGS = $rustFlags

    # 6. Flutter & flutter_rust_bridge check (when building Flutter UI)
    $buildArgs = @("build.py", "--portable", "--hwcodec", "--vram")
    if (-not $Sciter) {
        $null = Require-Command "flutter" "Install Flutter 3.24.5 (x64) with custom rustdesk/engine windows-x64-release artifacts, or pass -Sciter."
        $buildArgs += "--flutter"
        if ($SkipPortablePack) {
            $buildArgs += "--skip-portable-pack"
        }

        if (-not $SkipBridge) {
            $needBridge = (-not (Test-Path "src\bridge_generated.rs")) -or (-not (Test-Path "flutter\lib\generated_bridge.dart"))
            if ($needBridge) {
                $null = Require-Command "flutter_rust_bridge_codegen" "Install with: cargo install flutter_rust_bridge_codegen --version 1.80.1 --features uuid --locked"
                Write-Host "Generating flutter_rust_bridge bindings..." -ForegroundColor Yellow
                Push-Location flutter
                & flutter pub get
                if ($LASTEXITCODE -ne 0) { throw "flutter pub get failed." }
                Pop-Location
                & flutter_rust_bridge_codegen --rust-input ./src/flutter_ffi.rs --dart-output ./flutter/lib/generated_bridge.dart --c-output ./flutter/macos/Runner/bridge_generated.h
                if ($LASTEXITCODE -ne 0) { throw "flutter_rust_bridge_codegen failed." }
            }
        }
    }

    $features = (& $pyCmd.Source @buildArgs --print-features | Out-String).Trim()
    if ($LASTEXITCODE -ne 0) { throw "Failed to resolve Cargo feature flags via build.py." }
    Write-Host "Resolved Cargo features: $features" -ForegroundColor Cyan

    if ($TestOnly) {
        Write-Host "Running release unit test suites..." -ForegroundColor Yellow
        & cargo test --locked --release -p hbb_common --lib
        if ($LASTEXITCODE -ne 0) { throw "hbb_common tests failed." }
        & cargo test --locked --release -p base --lib
        if ($LASTEXITCODE -ne 0) { throw "base tests failed." }
        & cargo test --locked --release -p scrap --lib --features hwcodec,vram
        if ($LASTEXITCODE -ne 0) { throw "scrap tests failed." }
        & cargo test --locked --release -p clipboard
        if ($LASTEXITCODE -ne 0) { throw "clipboard tests failed." }
        & cargo test --locked --release --lib --features $features
        if ($LASTEXITCODE -ne 0) { throw "rustdesk lib tests failed." }
        Write-Host "All Windows x64 Pro test suites passed." -ForegroundColor Green
        return
    }

    Write-Host "Starting Windows x64 Pro build..." -ForegroundColor Yellow
    & $pyCmd.Source @buildArgs
    if ($LASTEXITCODE -ne 0) { throw "build.py failed with exit code $LASTEXITCODE." }

    Write-Host "Windows x64 Pro build completed successfully." -ForegroundColor Green
}
finally {
    Pop-Location
}
