# Publishes a new version of Forever Craft Order.
#
#   .\release.ps1 0.3.0          -> release on CurseForge and GitHub
#   .\release.ps1 0.3.0-beta1    -> beta (CurseForge marks it "Beta")
#
# Checks that everything is committed and the offline tests pass, then pushes main and
# the tag. GitHub Actions does the rest (.github/workflows/release.yml): zip, changelog,
# GitHub release, CurseForge upload. The version only lives in the tag.
param(
  [Parameter(Mandatory = $true)][string]$Version
)
$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot

if ($Version -notmatch '^\d+\.\d+\.\d+(-(alpha|beta)\d*)?$') {
  throw "Version attendue : 1.2.3, 1.2.3-beta1 ou 1.2.3-alpha1 (reçu : $Version)"
}
if (git status --porcelain) {
  throw "Des modifications ne sont pas commitées : commit d'abord (git status)."
}
if (git tag --list $Version) {
  throw "Le tag $Version existe déjà."
}

$lua = 'C:\Program Files (x86)\Lua\5.1\lua.exe'
if (Test-Path $lua) {
  & $lua tests\sim.lua | Select-Object -Last 1
  if ($LASTEXITCODE -ne 0) { throw "Les tests échouent : rien n'est publié." }
} else {
  Write-Host "Lua 5.1 absent : les tests tourneront seulement sur GitHub."
}

git push origin main
if ($LASTEXITCODE -ne 0) { throw "git push main a échoué." }
git tag -a $Version -m "Forever Craft Order $Version"
git push origin $Version
if ($LASTEXITCODE -ne 0) { throw "git push du tag a échoué." }

Write-Host ""
Write-Host "Version $Version envoyée. Suivi de la publication :"
Write-Host "  https://github.com/xpdemon/ForeverCraftOrder/actions"
