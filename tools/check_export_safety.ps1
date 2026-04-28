param(
    [string]$Root = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
)

$ErrorActionPreference = "Stop"

function Add-Issue {
    param(
        [System.Collections.Generic.List[string]]$Issues,
        [string]$Message
    )
    $Issues.Add($Message) | Out-Null
}

$issues = [System.Collections.Generic.List[string]]::new()

$exportPresetPath = Join-Path $Root "export_presets.cfg"
$projectPath = Join-Path $Root "project.godot"
$scriptRoot = Join-Path $Root "Scripts"

$exportText = ""
if (Test-Path $exportPresetPath) {
    $exportText = Get-Content -LiteralPath $exportPresetPath -Raw -Encoding UTF8
}

$usesAllResources = $exportText -match 'export_filter="all_resources"'
$includeFilterLine = ""
if ($exportText -match 'include_filter="([^"]*)"') {
    $includeFilterLine = $Matches[1]
}

$runtimeFiles = @()
Get-ChildItem -Path $scriptRoot -Recurse -Filter *.gd | ForEach-Object {
    $path = $_.FullName
    $content = Get-Content -LiteralPath $path -Raw -Encoding UTF8

    [regex]::Matches($content, 'FileAccess\.open\("(?<path>res://[^"]+)"') | ForEach-Object {
        $runtimeFiles += [pscustomobject]@{
            File = $path
            Path = $_.Groups['path'].Value
            Kind = "FileAccess.open"
        }
    }

    [regex]::Matches($content, 'Image\.load(?:_from_file)?\("(?<path>res://[^"]+)"') | ForEach-Object {
        Add-Issue -Issues $issues -Message ("禁止直接用 Image.load 读取 res:// 原始文件：{0} -> {1}" -f $path, $_.Groups['path'].Value)
    }
}

foreach ($entry in $runtimeFiles) {
    $ext = [IO.Path]::GetExtension($entry.Path).ToLowerInvariant()
    if ($ext -notin @(".json", ".txt", ".db", ".md", ".log")) {
        continue
    }
    $leaf = Split-Path -Path $entry.Path -Leaf
    $included = $usesAllResources -or ($includeFilterLine -split "," | ForEach-Object { $_.Trim() }) -contains $leaf
    if (-not $included) {
        Add-Issue -Issues $issues -Message ("运行时读取 {0}，但导出预设未保证包含该文件：{1}" -f $entry.Path, $entry.File)
    }
}

if (Test-Path $projectPath) {
    $projectText = Get-Content -LiteralPath $projectPath -Raw -Encoding UTF8
    if ($projectText -match 'file_logging/log_path="([^"]+)"') {
        $logPath = $Matches[1]
        if ($logPath -notmatch '^(user|res)://') {
            Add-Issue -Issues $issues -Message ("日志路径应使用 user:// 或 res://，当前为：{0}" -f $logPath)
        }
    }
}

if ($issues.Count -gt 0) {
    $issues | ForEach-Object { Write-Host $_ -ForegroundColor Red }
    exit 1
}

Write-Host "Export safety check passed." -ForegroundColor Green
