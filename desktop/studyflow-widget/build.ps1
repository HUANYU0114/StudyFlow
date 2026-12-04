# 构建 StudyFlow 桌面抽屉（三个项目：抽屉本体 / 模拟服务 / 自检）
#
# 需要 .NET 10 SDK（不是运行时）。检查：
#   dotnet --list-sdks
# 没有的话装一个：
#   winget install Microsoft.DotNet.SDK.10
#
# 用法：
#   powershell -ExecutionPolicy Bypass -File build.ps1
#   powershell -ExecutionPolicy Bypass -File build.ps1 -Configuration Debug
#   powershell -ExecutionPolicy Bypass -File build.ps1 -SelfTest
#   powershell -ExecutionPolicy Bypass -File build.ps1 -Publish      # 单文件发布

param(
    [ValidateSet("Debug", "Release")][string]$Configuration = "Release",
    [switch]$SelfTest,
    [switch]$Publish
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
Set-Location $root

# dotnet / csc 的输出是 UTF-8；PS 5.1 默认按系统代码页解码，日志会变乱码。
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }

# ---- 环境检查 ----
$dotnet = Get-Command dotnet -ErrorAction SilentlyContinue
if (-not $dotnet) {
    Write-Output "找不到 dotnet。请先安装 .NET 10 SDK：winget install Microsoft.DotNet.SDK.10"
    exit 1
}

$sdks = & dotnet --list-sdks
if (-not ($sdks | Select-String -Pattern "^10\.")) {
    Write-Output "当前只有这些 SDK："
    $sdks | ForEach-Object { Write-Output "  $_" }
    Write-Output "本项目需要 .NET 10 SDK（TargetFramework=net10.0-windows）。"
    exit 1
}

$projects = @(
    "src\StudyFlow.Widget\StudyFlow.Widget.csproj",
    "src\StudyFlow.Widget.MockServer\StudyFlow.Widget.MockServer.csproj",
    "src\StudyFlow.Widget.SelfTest\StudyFlow.Widget.SelfTest.csproj"
)

# ---- 解决方案文件（首次构建时生成，方便编辑器一次打开三个项目）----
# .NET 10 的 `dotnet new sln` 默认产出 .slnx（不是 .sln），所以不能把文件名写死；
# 而且 `dotnet sln add` 对已存在的项目会直接报错，必须先看文件里有没有它。
# 解决方案只是一层索引，构建本身按 csproj 走，这里出问题也不该拦住构建。
$solution = if (Test-Path (Join-Path $root "StudyFlow.Widget.sln")) {
    Join-Path $root "StudyFlow.Widget.sln"
} else {
    Join-Path $root "StudyFlow.Widget.slnx"
}

if (-not (Test-Path $solution)) {
    & dotnet new sln --name "StudyFlow.Widget" --output $root | Out-Null
    if (-not (Test-Path $solution)) { $solution = Join-Path $root "StudyFlow.Widget.sln" }
    Write-Output "已生成解决方案：$solution"
}

if (Test-Path $solution) {
    $solutionText = Get-Content $solution -Raw
    foreach ($project in $projects) {
        $leaf = Split-Path $project -Leaf
        if ($solutionText -notmatch [regex]::Escape($leaf)) {
            & dotnet sln $solution add $project | Out-Null
            Write-Output "已加入解决方案：$leaf"
        }
    }
}

# ---- 构建 ----
foreach ($project in $projects) {
    Write-Output "构建 $project ..."
    & dotnet build (Join-Path $root $project) -c $Configuration --nologo
    if ($LASTEXITCODE -ne 0) {
        Write-Output "构建失败：$project"
        exit $LASTEXITCODE
    }
}

$widgetOut = Join-Path $root "src\StudyFlow.Widget\bin\$Configuration\net10.0-windows"
$selfTestOut = Join-Path $root "src\StudyFlow.Widget.SelfTest\bin\$Configuration\net10.0-windows"
$mockOut = Join-Path $root "src\StudyFlow.Widget.MockServer\bin\$Configuration\net10.0-windows"

Write-Output ""
Write-Output "构建完成（$Configuration）"
Write-Output "  抽屉        = $(Join-Path $widgetOut 'StudyFlow.Widget.exe')"
Write-Output "  模拟服务    = $(Join-Path $mockOut 'StudyFlow.Widget.MockServer.exe')"
Write-Output "  自检        = $(Join-Path $selfTestOut 'StudyFlow.Widget.SelfTest.exe')"

# ---- 自检 ----
if ($SelfTest) {
    Write-Output ""
    Write-Output "运行自检 ..."
    Push-Location $root
    try {
        & (Join-Path $selfTestOut "StudyFlow.Widget.SelfTest.exe") "fixtures"
        $code = $LASTEXITCODE
    }
    finally {
        Pop-Location
    }

    if ($code -ne 0) {
        Write-Output "自检未通过（exit=$code）"
        exit $code
    }
}

# ---- 单文件发布（可选）----
if ($Publish) {
    $publishDir = Join-Path $root "out\win-x64"
    Write-Output ""
    Write-Output "发布到 $publishDir ..."
    & dotnet publish (Join-Path $root "src\StudyFlow.Widget\StudyFlow.Widget.csproj") `
        -c $Configuration -r win-x64 --self-contained true `
        -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true `
        -o $publishDir --nologo
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    Write-Output "发布完成：$(Join-Path $publishDir 'StudyFlow.Widget.exe')"
}
