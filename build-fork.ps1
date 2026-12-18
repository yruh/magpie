param(
    [switch]$Sync,
    [switch]$Install,
    [string]$Proxy = "http://127.0.0.1:7890"
)

$ErrorActionPreference = "Stop"
Set-Location $PSScriptRoot

if ($Proxy) {
    $env:HTTP_PROXY = $Proxy
    $env:HTTPS_PROXY = $Proxy
}

if ($Sync) {
    Write-Host "==> 拉取上游 yetone/magpie 并变基..." -ForegroundColor Cyan
    git -c http.proxy=$Proxy -c https.proxy=$Proxy fetch upstream main --depth=50
    git rebase upstream/main
    if ($LASTEXITCODE -ne 0) { throw "git rebase upstream/main 存在冲突，请先解决后再编译。" }
}

$sha = (git rev-parse --short=7 HEAD).Trim()
$baseVer = "0.1.6651"
$ver = "v$baseVer-1-g$sha-fork"

Write-Host "==> 1/4 打包前端与静态数据资源 ($ver)..." -ForegroundColor Cyan
go run ./build/assetpack internal/gui/assets internal/gui/assets.zip
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
go run ./build/datapack
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
go run ./build/chatpack internal/gateway/chatpage/chat-demo-v0.1.1.zip internal/gateway/chatpage/chat-demo.packed.zip
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

Write-Host "==> 2/4 生成 Windows 图标资源与控制台启动器..." -ForegroundColor Cyan
New-Item -ItemType Directory -Force -Path dist | Out-Null
go run github.com/tc-hib/go-winres@v0.3.3 make --in build/windows/winres.json --arch amd64 --out rsrc `
    --file-version $baseVer --product-version $baseVer
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

$env:CGO_ENABLED = "0"
$env:GOOS = "windows"
$env:GOARCH = "amd64"
go build -trimpath -buildvcs=false -ldflags="-s -w" -o internal/update/launcher-amd64.com ./internal/update/launcher
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

Write-Host "==> 3/4 编译 Windows 桌面版 dist\magpie-windows-amd64.exe..." -ForegroundColor Cyan
go build -tags "production,comlauncher,packedassets,grpcnotrace" -trimpath `
    -ldflags="-s -w -X main.version=$ver -H windowsgui" `
    -o dist/magpie-windows-amd64.exe .
$rc = $LASTEXITCODE

# 清理构建中间文件，保持工作区干净
Remove-Item -Force -ErrorAction SilentlyContinue rsrc_windows_*.syso, internal/update/launcher-*.com, internal/gui/assets.zip, internal/gateway/chatpage/chat-demo.packed.zip
git clean -fd -- internal/ | Out-Null

if ($rc -ne 0) { exit $rc }
Write-Host "==> 编译完成: $(Resolve-Path dist\magpie-windows-amd64.exe)" -ForegroundColor Green

if ($Install) {
    $targetDir = Join-Path $env:LOCALAPPDATA "Programs\magpie"
    $targetExe = Join-Path $targetDir "magpie.exe"
    $bakExe = Join-Path $targetDir ("magpie.exe.bak-" + (Get-Date -Format "yyyyMMdd-HHmmss"))

    Write-Host "==> 4/4 备份并替换本机 $targetExe..." -ForegroundColor Cyan
    Get-Process magpie -ErrorAction SilentlyContinue | Stop-Process -Force
    Start-Sleep -Seconds 2
    if (Test-Path $targetExe) {
        Copy-Item $targetExe $bakExe -Force
        Write-Host "    旧版已备份至: $bakExe"
    }
    Copy-Item (Join-Path $PSScriptRoot "dist\magpie-windows-amd64.exe") $targetExe -Force
    Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{ CommandLine = "`"$targetExe`" app" } | Out-Null
    Start-Sleep -Seconds 4
    & (Join-Path $targetDir "magpie.com") status
}
