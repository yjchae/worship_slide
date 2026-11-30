#!/usr/bin/env pwsh
Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Definition
Set-Location (Join-Path $scriptDir "..")

function Invoke-Checked {
    param(
        [Parameter(Mandatory = $true)]
        [string] $FilePath,
        [string[]] $ArgumentList = @()
    )

    & $FilePath @ArgumentList
    if ($LASTEXITCODE -ne 0) {
        throw "$FilePath failed with exit code $LASTEXITCODE."
    }
}

Write-Host "=== 1. Build Python binary ===" -ForegroundColor Cyan

if (-not (Test-Path ".venv\Scripts\python.exe")) {
    Write-Host "  -> .venv not found. Creating it now." -ForegroundColor Yellow
    if (Get-Command py -ErrorAction SilentlyContinue) {
        & py -3 -m venv .venv
    } elseif (Get-Command python -ErrorAction SilentlyContinue) {
        & python -m venv .venv
    } else {
        throw "Python 3 was not found. Install Python and add it to PATH, then run this script again."
    }
}

Invoke-Checked ".venv\Scripts\python.exe" @("-m", "pip", "install", "-q", "-r", "python\requirements.txt")

$projectRoot = (Get-Location).Path
$pyinstallerWorkDir = Join-Path $projectRoot "build\pyinstaller_windows"

if (Test-Path "python\ppt_tool.exe") { Remove-Item -Force "python\ppt_tool.exe" }
if (Test-Path "python\ppt_tool") { Remove-Item -Recurse -Force "python\ppt_tool" }
if (Test-Path $pyinstallerWorkDir) { Remove-Item -Recurse -Force $pyinstallerWorkDir }
New-Item -ItemType Directory -Force -Path $pyinstallerWorkDir | Out-Null

# onefile이 아니라 onedir: onefile은 호출마다 아카이브를 임시폴더에 풀어 실행이 크게 느려진다.
Invoke-Checked ".venv\Scripts\python.exe" @(
    "-m",
    "PyInstaller",
    "--noconfirm",
    "--clean",
    "python\ppt_tool.py",
    "--distpath",
    "python",
    "--workpath",
    $pyinstallerWorkDir,
    "--specpath",
    $pyinstallerWorkDir,
    "--name",
    "ppt_tool",
    "--add-data=$projectRoot\assets\fonts\Pretendard-Bold.ttf;fonts",
    "--add-data=$projectRoot\assets\fonts\Pretendard-Regular.ttf;fonts"
)

if (-not (Test-Path "python\ppt_tool\ppt_tool.exe")) {
    throw "PyInstaller completed but python\ppt_tool\ppt_tool.exe was not created."
}
Write-Host "  -> Created python\ppt_tool\ppt_tool.exe" -ForegroundColor Green

Write-Host ""
Write-Host "=== 2. Build Flutter Windows release ===" -ForegroundColor Cyan
if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
    throw "Flutter was not found. Add the Flutter SDK bin folder to PATH, then run this script again."
}
Invoke-Checked "flutter" @("build", "windows", "--release")
Write-Host "  -> Created build\windows\x64\runner\Release" -ForegroundColor Green

Write-Host ""
Write-Host "=== 3. Create distribution folder ===" -ForegroundColor Cyan
$distDir = "dist\worship_slides"
if (Test-Path $distDir) { Remove-Item -Recurse -Force $distDir }
New-Item -ItemType Directory -Force -Path "$distDir\python" | Out-Null

Copy-Item -Recurse "build\windows\x64\runner\Release\*" "$distDir\"
Copy-Item -Recurse "python\ppt_tool" "$distDir\python\"

# 실행 파일 이름: 빌드는 hana_slide.exe(CMake 대상 이름은 영문만), 배포는 '하나슬라이드.exe'.
# 한글을 글자 그대로 쓰지 않고 코드로 만든다 — Windows PowerShell 5.1 은 BOM 없는 UTF-8 스크립트를
# ANSI 로 읽어 한글이 깨진다.
$appExeName = (-join ([char[]](0xD558, 0xB098, 0xC2AC, 0xB77C, 0xC774, 0xB4DC))) + ".exe"
Rename-Item -Path "$distDir\hana_slide.exe" -NewName $appExeName
# 옛 이름 사본: 이미 깔린 옛 판의 업데이터는 새 파일을 덮어쓴 뒤 worship_slides.exe 를 다시 띄운다.
# 이 사본이 없으면 옛 exe(옛 네이티브 코드)가 새 앱 데이터로 뜬다. 바탕 화면 바로 가기도 이 이름을 가리킨다.
Copy-Item -Path "$distDir\$appExeName" -Destination "$distDir\worship_slides.exe"

Write-Host "  -> Created $distDir" -ForegroundColor Green
Write-Host ""
Write-Host "Distribution layout:"
Get-ChildItem $distDir -Depth 2 | ForEach-Object { Write-Host $_.FullName }
