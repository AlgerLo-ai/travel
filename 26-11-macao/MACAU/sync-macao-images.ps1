$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
$logPath = Join-Path $root '.macao-image-sync.log'
$branch = 'main'
$gitDirectory = Join-Path $root '.macao-git'
$repoName = 'AlgerLo-ai/Macao'

function Write-Log([string]$Message) {
    $stamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    Add-Content -LiteralPath $logPath -Value "$stamp $Message" -Encoding utf8
}

function Get-Sha256([string]$Path) {
    $stream = [System.IO.File]::OpenRead($Path)
    try {
        $sha = [System.Security.Cryptography.SHA256]::Create()
        try { return [System.BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-', '') }
        finally { $sha.Dispose() }
    } finally { $stream.Dispose() }
}

function Invoke-Git([string[]]$GitArgs) {
    $allArgs = @('--git-dir', $gitDirectory, '--work-tree', $root, '-c', 'user.name=AlgerLo-ai', '-c', 'user.email=339479769+AlgerLo-ai@users.noreply.github.com', '-c', 'credential.interactive=never') + $GitArgs
    $output = & git @allArgs 2>&1
    if ($LASTEXITCODE -ne 0) {
        throw "git $($GitArgs -join ' ') failed: $($output -join ' ')"
    }
    return $output
}

Set-Location -LiteralPath $root
Write-Log "Started image sync for $repoName from $root"
while ($true) {
    try {
        Invoke-Git @('fetch', '--quiet', 'origin', $branch) | Out-Null
        $counts = (Invoke-Git @('rev-list', '--left-right', '--count', "origin/$branch...HEAD") | Out-String).Trim() -split '\s+'
        $behind = [int]$counts[0]
        $ahead = [int]$counts[1]
        if ($behind -gt 0 -and $ahead -gt 0) {
            Write-Log 'Remote and local history diverged; paused this cycle to avoid overwriting changes.'
            Start-Sleep -Seconds 60
            continue
        }
        if ($behind -gt 0) {
            Invoke-Git @('merge', '--ff-only', "origin/$branch") | Out-Null
        }

        $changed = $false
        $imageDirectory = Join-Path $root 'images'
        foreach ($source in Get-ChildItem -LiteralPath $root -File -Filter '*.jpg') {
            $destination = Join-Path $imageDirectory $source.Name
            $copyNeeded = -not (Test-Path -LiteralPath $destination)
            if (-not $copyNeeded) {
                $copyNeeded = (Get-Sha256 $source.FullName) -ne (Get-Sha256 $destination)
            }
            if ($copyNeeded) {
                Copy-Item -LiteralPath $source.FullName -Destination $destination -Force
                $changed = $true
                Write-Log "Copied $($source.Name) to images/"
            }
        }

        if ($changed) {
            Invoke-Git @('add', '--', 'images') | Out-Null
            & git --git-dir=$gitDirectory --work-tree=$root diff --cached --quiet -- images
            if ($LASTEXITCODE -eq 1) {
                Invoke-Git @('commit', '--only', '-m', 'Auto-sync local Macao itinerary images', '--', 'images') | Out-Null
                Write-Log 'Committed changed images.'
            }
        }

        $counts = (Invoke-Git @('rev-list', '--left-right', '--count', "origin/$branch...HEAD") | Out-String).Trim() -split '\s+'
        $behind = [int]$counts[0]
        $ahead = [int]$counts[1]
        if ($behind -eq 0 -and $ahead -gt 0) {
            Invoke-Git @('push', 'origin', $branch) | Out-Null
            Write-Log 'Pushed local image changes to GitHub.'
        }
    } catch {
        Write-Log "Sync cycle failed: $($_.Exception.Message)"
    }
    Start-Sleep -Seconds 60
}
