# tool/generate_development_google_services.ps1
# Generates the local-only development google-services.json from the committed template.
# The generated file targets offline project 'demo-chatup' and remains ignored by Git.

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$repoRoot = Split-Path -Parent $scriptDir
$templatePath = Join-Path $repoRoot "android\app\src\development\google-services.json.template"
$targetDir = Join-Path $repoRoot "android\app\src\development"
$targetPath = Join-Path $targetDir "google-services.json"

if (-not (Test-Path $templatePath)) {
    Write-Error "Template file not found at $templatePath"
    exit 1
}

if (-not (Test-Path $targetDir)) {
    New-Item -ItemType Directory -Path $targetDir -Force | Out-Null
}

Copy-Item -Path $templatePath -Destination $targetPath -Force
Write-Host "Successfully generated $targetPath for local demo development (demo-chatup)."
