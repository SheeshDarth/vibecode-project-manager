# vibecode-project-manager :: skill fit-ranking engine (Windows PowerShell)
#
# Windows-native port of select-skills.sh. Same two signals (lexical
# project-fit + usage history), same framework-token weighting, same output.
# Read-only; emits a ranked proposal and writes nothing.
#
#   .\select-skills.ps1 -ProjectDir . -PluginRoot "$env:USERPROFILE\.claude\plugins\marketplaces\ecc\skills"

param(
    [string]$SkillsRoot     = "$env:USERPROFILE\.claude\skills",
    [string]$PluginRoot     = "",
    [string]$ProjectDir     = ".",
    [string]$ClaudeProjects = "$env:USERPROFILE\.claude\projects",
    [int]$Top               = 25
)

if (-not (Test-Path $SkillsRoot))  { Write-Error "no skills dir at $SkillsRoot"; exit 1 }
if (-not (Test-Path $ProjectDir))  { Write-Error "no project dir at $ProjectDir"; exit 1 }

$Universal = @('ponytail','graphify','vibecode-orchestrator','brainstorming','systematic-debugging')
$Strong = @('react','next','nextjs','vue','svelte','angular','tailwind','vite','astro','express','nestjs',
    'remix','solid','electron','django','fastapi','flask','pytorch','tensorflow','celery','sqlalchemy',
    'rails','laravel','flutter','dart','terraform','docker','supabase','postgres','prisma','playwright',
    'vitest','jest','pandas','numpy')

# --- 1. detect project stack tokens ------------------------------------------
function Get-Stack {
    $d = $ProjectDir; $t = New-Object System.Collections.Generic.List[string]
    $pkg = Join-Path $d 'package.json'
    if (Test-Path $pkg) {
        'node javascript typescript js ts frontend'.Split(' ') | ForEach-Object { $t.Add($_) }
        $c = (Get-Content $pkg -Raw -EA SilentlyContinue).ToLower()
        foreach ($kw in 'react','next','nextjs','vue','svelte','angular','tailwind','vite','astro',
                        'express','nestjs','remix','solid','electron','webpack','playwright','jest','vitest') {
            if ($c -match [regex]::Escape($kw)) { $t.Add($kw) }
        }
    }
    if ((Test-Path (Join-Path $d 'pyproject.toml')) -or (Test-Path (Join-Path $d 'requirements.txt')) -or (Test-Path (Join-Path $d 'setup.py'))) {
        'python py backend'.Split(' ') | ForEach-Object { $t.Add($_) }
        $py = (@('pyproject.toml','requirements.txt','setup.py') | ForEach-Object { Join-Path $d $_ } |
              Where-Object { Test-Path $_ } | ForEach-Object { Get-Content $_ -Raw -EA SilentlyContinue } | Out-String).ToLower()
        foreach ($kw in 'django','fastapi','flask','pytorch','tensorflow','pandas','numpy','celery','sqlalchemy','pytest') {
            if ($py -match [regex]::Escape($kw)) { $t.Add($kw) }
        }
    }
    if (Test-Path (Join-Path $d 'Cargo.toml'))   { 'rust cargo'.Split(' ')  | ForEach-Object { $t.Add($_) } }
    if (Test-Path (Join-Path $d 'go.mod'))       { 'go golang'.Split(' ')   | ForEach-Object { $t.Add($_) } }
    if ((Test-Path (Join-Path $d 'pom.xml')) -or (Test-Path (Join-Path $d 'build.gradle')) -or (Test-Path (Join-Path $d 'build.gradle.kts'))) {
        'java kotlin jvm'.Split(' ') | ForEach-Object { $t.Add($_) } }
    if (Get-ChildItem $d -Filter *.csproj -EA SilentlyContinue) { 'csharp dotnet'.Split(' ') | ForEach-Object { $t.Add($_) } }
    if (Test-Path (Join-Path $d 'pubspec.yaml')) { 'flutter dart mobile'.Split(' ') | ForEach-Object { $t.Add($_) } }
    if (Test-Path (Join-Path $d 'Gemfile'))      { 'ruby rails'.Split(' ')   | ForEach-Object { $t.Add($_) } }
    if (Test-Path (Join-Path $d 'composer.json')){ 'php laravel'.Split(' ')  | ForEach-Object { $t.Add($_) } }
    if ((Test-Path (Join-Path $d 'Dockerfile')) -or (Test-Path (Join-Path $d 'docker-compose.yml'))) {
        'docker container deployment'.Split(' ') | ForEach-Object { $t.Add($_) } }
    if (Get-ChildItem $d -Filter *.tf -EA SilentlyContinue) { 'terraform infra'.Split(' ') | ForEach-Object { $t.Add($_) } }
    if (Test-Path (Join-Path $d '.github\workflows')) { 'ci github actions'.Split(' ') | ForEach-Object { $t.Add($_) } }
    if ((Test-Path (Join-Path $d 'SKILL.md')) -or (Test-Path (Join-Path $d '.claude'))) { 'skill claude agent'.Split(' ') | ForEach-Object { $t.Add($_) } }
    if (Test-Path (Join-Path $d '.git'))         { $t.Add('git') }
    if (Test-Path $pkg) { $c2 = (Get-Content $pkg -Raw -EA SilentlyContinue).ToLower()
        foreach ($kw in 'supabase','postgres','prisma') { if ($c2 -match $kw) { 'database sql postgres'.Split(' ') | ForEach-Object { $t.Add($_) } } } }
    $t | ForEach-Object { $_.ToLower() } | Sort-Object -Unique
}

# --- 2. usage counts from transcripts ----------------------------------------
$Usage = @{}
if (Test-Path $ClaudeProjects) {
    Get-ChildItem $ClaudeProjects -Recurse -Filter *.jsonl -EA SilentlyContinue | ForEach-Object {
        foreach ($line in [System.IO.File]::ReadLines($_.FullName)) {
            if ($line -match '"attributionSkill":"([^"]+)"') {
                $s = $Matches[1]
                if ($Usage.ContainsKey($s)) { $Usage[$s]++ } else { $Usage[$s] = 1 }
            }
        }
    }
}

$Stack = @(Get-Stack)
[Console]::Error.WriteLine("# project: $ProjectDir")
[Console]::Error.WriteLine("# detected stack: " + $(if ($Stack) { $Stack -join ' ' } else { '<none - generic project>' }))
[Console]::Error.WriteLine("")

# --- 3. score every skill ----------------------------------------------------
function Score-Root($root, $label, $prefix) {
    if (-not (Test-Path $root)) { return }
    Get-ChildItem $root -Directory | ForEach-Object {
        $name = $_.Name
        $f = Join-Path $_.FullName 'SKILL.md'
        if (-not (Test-Path $f)) { return }
        $m = [regex]::Match([System.IO.File]::ReadAllText($f), '(?ms)^---\s*$(.*?)^---\s*$')
        $fm = if ($m.Success) { $m.Groups[1].Value } else { '' }
        $hay = ("$name " + $fm).ToLower()

        $fit = 0; $stronghits = 0; $matched = New-Object System.Collections.Generic.List[string]
        foreach ($tok in $Stack) {
            if ($hay.Contains($tok)) {
                $matched.Add($tok)
                if ($Strong -contains $tok) { $fit += 3; $stronghits++ } else { $fit += 1 }
            }
        }
        $u = 0; if ($Usage.ContainsKey("$prefix$name")) { $u = $Usage["$prefix$name"] }
        $uw = [Math]::Min($u, 6)
        $uni = if ($Universal -contains $name) { 1 } else { 0 }

        if ($stronghits -eq 0 -and $u -eq 0 -and $uni -eq 0) { return }
        $score = $fit + $uw + $uni * 4
        if ($score -le 0) { return }

        $reason = @()
        if ($matched.Count) { $reason += "fit:" + ($matched -join ' ') }
        if ($u -gt 0) { $reason += "used:${u}x" }
        if ($uni) { $reason += "universal" }

        [pscustomobject]@{ Score=$score; Source=$label; Skill="$prefix$name"; Why=($reason -join ' ') }
    }
}

$rows = @()
$rows += Score-Root $SkillsRoot 'personal' ''
if ($PluginRoot) { $rows += Score-Root $PluginRoot 'plugin' 'ecc:' }

$rows | Sort-Object @{e='Score';Descending=$true}, @{e='Skill';Descending=$false} |
    Select-Object -First $Top |
    Format-Table @{n='SCORE';e={$_.Score};w=6}, @{n='SOURCE';e={$_.Source};w=9},
                 @{n='SKILL';e={$_.Skill};w=34}, @{n='WHY';e={$_.Why}} -AutoSize
