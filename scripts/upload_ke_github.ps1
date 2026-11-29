<#
.SYNOPSIS
    Helper sederhana untuk upload source code RustDesk Pro ke repository GitHub Anda
    agar GitHub Actions otomatis membangun file Rustdesk.exe (Windows x64).
#>
Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$RepoRoot = Split-Path -Parent $PSScriptRoot
Push-Location $RepoRoot

try {
    Write-Host "=== Upload RustDesk Pro ke GitHub & Mulai Cloud Build ===" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "Pastikan Anda sudah membuat 1 repository KOSONG di https://github.com/new" -ForegroundColor Yellow
    Write-Host "Contoh URL: https://github.com/nama-anda/rustdesk-pro.git" -ForegroundColor Yellow
    Write-Host ""

    $repoUrl = Read-Host "Tempel (Paste) URL repository GitHub Anda lalu tekan Enter"
    $repoUrl = $repoUrl.Trim()
    if ([string]::IsNullOrWhiteSpace($repoUrl) -or ($repoUrl -notmatch "^https://|^git@")) {
        throw "URL repository tidak valid. Contoh yang benar: https://github.com/nama-anda/rustdesk-pro.git"
    }

    if (-not (git config user.name)) {
        git config user.name "RustDesk Pro Builder"
    }
    if (-not (git config user.email)) {
        git config user.email "builder@users.noreply.github.com"
    }

    Write-Host "Menyiapkan branch 'main' dan menyimpan seluruh kustomisasi Pro..." -ForegroundColor Yellow
    git checkout -B main
    if ($LASTEXITCODE -ne 0) { throw "Gagal membuat branch main." }

    $pathsToAdd = @(
        ".github/patches/pro-hbb_common.patch",
        ".github/workflows/build-windows-x64-pro.yml",
        "libs/base/src/fs.rs",
        "libs/scrap/src/common/codec.rs",
        "libs/scrap/src/common/vpxcodec.rs",
        "libs/scrap/src/dxgi/mod.rs",
        "scripts",
        "src/client.rs",
        "src/client/io_loop.rs",
        "src/platform/windows.rs",
        "src/server/audio_service.rs",
        "src/server/input_service.rs",
        "src/server/video_service.rs"
    )
    git add -- @pathsToAdd
    if ($LASTEXITCODE -ne 0) { throw "Gagal men-stage file perubahan." }

    $staged = git diff --cached --name-only
    if ($staged) {
        git commit -m "Customize RustDesk Pro (performance + Windows x64 cloud build)"
        if ($LASTEXITCODE -ne 0) { throw "Gagal melakukan git commit." }
    }

    git remote set-url origin $repoUrl
    if ($LASTEXITCODE -ne 0) { throw "Gagal mengatur remote origin." }
    Write-Host "Mengupload ke $repoUrl (jika diminta login GitHub, silakan login di jendela browser)..." -ForegroundColor Yellow
    $treeSha = (git rev-parse "HEAD^{tree}").Trim()
    $cleanCommit = (git commit-tree $treeSha -m "RustDesk Pro (Windows x64 + Performance Edition)").Trim()
    git reset --soft $cleanCommit
    git -c credential.helper= -c credential.helper=manager push -u origin main --force
    if ($LASTEXITCODE -ne 0) { throw "Upload (git push) gagal. Pastikan URL repo benar dan Anda sudah login ke GitHub." }

    Write-Host ""
    Write-Host "BERHASIL! Cloud build sedang berjalan." -ForegroundColor Green
    Write-Host "Buka repository GitHub Anda -> klik tab 'Actions' -> tunggu centang hijau (~30-45 menit)." -ForegroundColor Cyan
    Write-Host "Setelah selesai, download 'Rustdesk-Pro-Windows-x64-Exe' dan letakkan Rustdesk.exe di D:\Project\rustdesk" -ForegroundColor Cyan
}
catch {
    Write-Host "Terjadi kendala: $($_.Exception.Message)" -ForegroundColor Red
}
finally {
    Pop-Location
}

Write-Host ""
Read-Host "Tekan Enter untuk menutup jendela ini"
