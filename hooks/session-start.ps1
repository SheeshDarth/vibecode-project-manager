# vibecode-project-manager :: SessionStart drift detector (Windows PowerShell)
#
# Windows counterpart of session-start.sh. Same contract:
#   1. SILENT unless there is real drift AND the project was configured.
#   2. FAILS OPEN — any error exits 0 with no output. Never blocks a session.
#
# Recomputes the skill-inventory hash with the SAME ordinal sort as
# gen-manifest-skeleton.ps1, so a hash written on this platform matches. (A hash
# written on POSIX and checked here — or vice versa — can differ for hyphen-prefix
# name collisions; the only cost is a spurious "re-run" nudge, never a wrong action.)
#
# Disable without editing settings.json:  $env:VCO_PM_HOOK_OFF = '1'

try {
    if ($env:VCO_PM_HOOK_OFF) { exit 0 }

    $meta = Join-Path (Get-Location) '.claude\metadata.json'
    if (-not (Test-Path $meta)) { exit 0 }   # project not configured

    $m = [regex]::Match((Get-Content $meta -Raw), '"inventory_hash"\s*:\s*"([0-9a-f]{16})"')
    if (-not $m.Success) { exit 0 }
    $stored = $m.Groups[1].Value

    $root = if ($env:VCO_PM_SKILLS_ROOT) { $env:VCO_PM_SKILLS_ROOT } else { "$env:USERPROFILE\.claude\skills" }
    if (-not (Test-Path $root)) { exit 0 }
    $names = @(Get-ChildItem $root -Directory -EA SilentlyContinue | Select-Object -ExpandProperty Name)
    if (-not $names) { exit 0 }
    [Array]::Sort($names, [StringComparer]::Ordinal)
    $sha = [System.Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($names -join "`n"))
    $cur = (($sha | ForEach-Object { $_.ToString('x2') }) -join '').Substring(0, 16)

    if ($cur -ne $stored) {
        Write-Output "[vibecode] Your skill library changed since this project was configured. Re-run /vibecode-project-manager to refresh which skills are active for this project."
    }
    exit 0
}
catch { exit 0 }
