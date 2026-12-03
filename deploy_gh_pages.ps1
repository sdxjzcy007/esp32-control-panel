#requires -Version 5.1
<#
.SYNOPSIS
  Deploy the ESP32-CAM MQTT control page to GitHub Pages.

.DESCRIPTION
  Copies mqtt_control.html into a clean site folder as index.html, initializes a
  Git repository, commits, and pushes to the GitHub repo you created.
  No GitHub CLI (gh) required - only Git.

  Usage:
    .\deploy_gh_pages.ps1 -RepoUrl https://github.com/YOURNAME/REPO.git

  Optional:
    .\deploy_gh_pages.ps1 -RepoUrl https://github.com/YOURNAME/REPO.git -SiteDir site

  Steps:
    1. Create an EMPTY repository at https://github.com/new
       (do NOT add README, .gitignore or license - keep it completely empty).
    2. Run this script with -RepoUrl pointing to that repo.
    3. In GitHub: repo Settings -> Pages -> Source = Deploy from a branch
       -> Branch: main, Folder: / (root) -> Save.
    4. Open https://YOURNAME.github.io/REPO/ after 1-2 minutes.

.NOTES
  The page does NOT contain your MQTT credentials - they are typed in the
  browser and stored in localStorage only, so a public repo is fine.
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory = $true, Position = 0)]
  [string]$RepoUrl,

  [string]$SiteDir = "gh-pages-site"
)

$ErrorActionPreference = "Stop"

# ---------- preflight ----------
if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
  throw "Git not found. Install Git for Windows first: https://git-scm.com/download/win"
}

$scriptDir  = Split-Path -Parent $MyInvocation.MyCommand.Path
$sourceHtml = Join-Path $scriptDir "mqtt_control.html"
if (-not (Test-Path $sourceHtml)) {
  throw "mqtt_control.html not found next to this script: $sourceHtml"
}

if ($RepoUrl -notmatch '^https?://github\.com/.+\.git$') {
  throw "RepoUrl must look like https://github.com/USERNAME/REPO.git (got: $RepoUrl)"
}

# derive Pages URL from repo URL
$trimmed  = $RepoUrl -replace '\.git$', ''
$parts    = $trimmed -split '/'
$repoName = $parts[-1]
$userName = $parts[-2]
$pagesUrl = "https://$userName.github.io/$repoName/"

$sitePath = Join-Path $scriptDir $SiteDir

# ---------- prepare site folder ----------
Write-Host "[1/4] Preparing site folder: $sitePath" -ForegroundColor Cyan
New-Item -ItemType Directory -Path $sitePath -Force | Out-Null
Copy-Item -Path $sourceHtml -Destination (Join-Path $sitePath "index.html") -Force
# also publish under the original filename so /mqtt_control.html keeps working
Copy-Item -Path $sourceHtml -Destination (Join-Path $sitePath "mqtt_control.html") -Force
# tell GitHub Pages to skip Jekyll processing
New-Item -ItemType File -Path (Join-Path $sitePath ".nojekyll") -Force | Out-Null

Push-Location $sitePath
try {
  # ---------- git init / commit ----------
  Write-Host "[2/4] Initializing repository and committing..." -ForegroundColor Cyan
  $insideRepo = $false
  try {
    $null = git rev-parse --is-inside-work-tree 2>$null
    $insideRepo = $LASTEXITCODE -eq 0
  } catch { $insideRepo = $false }

  if (-not $insideRepo) {
    git init -b main
  } else {
    Write-Host "      existing Git repo detected, reusing it"
  }

  # make sure commits work even when global git identity is missing
  $userNameCfg = git config user.name 2>$null
  $userMailCfg = git config user.email 2>$null
  if (-not $userNameCfg) { git config user.name  "ESP32-CAM Deploy" }
  if (-not $userMailCfg) { git config user.email "deploy@localhost" }

  git add index.html mqtt_control.html .nojekyll
  $status = git status --porcelain
  if ($status) {
    git commit -m "Deploy ESP32-CAM MQTT control page"
  } else {
    Write-Host "      nothing new to commit"
  }

  # ---------- remote / push ----------
  Write-Host "[3/4] Setting remote and pushing to $RepoUrl ..." -ForegroundColor Cyan
  $existingRemote = $null
  try { $existingRemote = git remote get-url origin 2>$null } catch { }

  if ($existingRemote) {
    git remote set-url origin $RepoUrl
  } else {
    git remote add origin $RepoUrl
  }

  git push -u origin main
}
finally {
  Pop-Location
}

# ---------- done ----------
Write-Host ""
Write-Host "[4/4] Done. Now enable GitHub Pages in the browser:" -ForegroundColor Green
Write-Host "      1. Open  https://github.com/$userName/$repoName/settings/pages"
Write-Host "      2. Source: Deploy from a branch"
Write-Host "      3. Branch: main   Folder: / (root)   -> Save"
Write-Host "      4. Wait 1-2 minutes, then open:"
Write-Host "         $pagesUrl" -ForegroundColor Yellow
Write-Host ""
Write-Host "Tip: if 'git push' asks for credentials, use a Personal Access Token"
Write-Host "     (repo scope) as the password, or switch the remote to SSH."
