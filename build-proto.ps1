$ErrorActionPreference = "Stop"
# 从 .superdesign 的分片文件重建原型：合并成单文件 + 拆成每页独立文件
# 用法：powershell -File project-docs\build-proto.ps1
$root    = Split-Path -Parent $PSScriptRoot
$parts   = Join-Path $root ".superdesign\tmp\_parts"
$outHtml = Join-Path $PSScriptRoot "design\prototype.html"
$preview = Join-Path $PSScriptRoot "design\prototype"

$order = @(
  "proto-00-shell.html",
  "proto-01-home.html",
  "proto-02-docs-reader.html",
  "proto-03-chat-review-stats.html",
  "proto-04-settings-onboard.html",
  "proto-06-states.html",
  "proto-05-login-script.html"
)

$sb = New-Object System.Text.StringBuilder
foreach ($p in $order) {
  $fp = Join-Path $parts $p
  if (-not (Test-Path $fp)) { throw "missing part: $p" }
  [void]$sb.Append([System.IO.File]::ReadAllText($fp))
}
$html = $sb.ToString().Replace("<!--@@PAGES@@-->", "")
[System.IO.File]::WriteAllText($outHtml, $html, (New-Object System.Text.UTF8Encoding $false))

$pages = [ordered]@{
  "01-home" = "home";           "02-docs" = "docs"
  "03-reader" = "reader";       "04-chat" = "chat"
  "05-review" = "review";       "06-stats" = "stats"
  "07-settings-model" = "settings"; "08-settings-prefs" = "prefs"
  "09-onboarding" = "onboarding"; "10-login" = "login"
  "11-empty" = "empty";         "12-loading" = "loading"
  "13-error" = "error";         "14-upload" = "upload"
}

$pattern = "(?s)const qs = new URLSearchParams\(location\.search\)\.get\('page'\);\s*if \(qs && PAGES\[qs\]\) render\(qs\);\s*else fromHash\(\);"

if (Test-Path $preview) { Get-ChildItem $preview -File | Remove-Item -Force }
New-Item -ItemType Directory -Force -Path $preview | Out-Null

$n = 0
foreach ($k in $pages.Keys) {
  $h = [regex]::Replace($html, $pattern, "render('$($pages[$k])');")
  if ($h -eq $html) { throw "replace failed for $k" }
  [System.IO.File]::WriteAllText((Join-Path $preview ($k + ".html")), $h, (New-Object System.Text.UTF8Encoding $false))
  $n++
}
Write-Output ("OK html=" + [math]::Round($html.Length/1024) + "KB pages=$n")
