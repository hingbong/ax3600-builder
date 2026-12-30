# Flash Xiaomi AX3600 from Windows via OpenSSH + `sysupgrade -f`.
#
# Uploads a clean firmware image and a minimal local config package to /tmp/
# (RAM) on the router, validates the image, previews the archive contents, and
# runs `sysupgrade -v -f` (replacing old config with only the injected package).
#
# -LocalConfigPath accepts either:
#   1. A prebuilt .tar.gz / .tgz archive (relative paths, no leading '/'), OR
#   2. A local directory (e.g. containing etc\uci-defaults\zz-local-secrets,
#      etc\ssh\ssh_host_*_key*, root\.ssh\authorized_keys). Files under
#      etc\uci-defaults\ are automatically normalized to Unix LF (UTF-8 no BOM)
#      before packing with Windows built-in tar.exe.
#
# Usage:
#   Edit the placeholder defaults below, or pass parameters on the command line:
#   .\scripts\flash-ax3600.ps1 -RouterHost "root@10.0.0.1" `
#       -FirmwarePath "C:\Downloads\openwrt-...-sysupgrade.bin" `
#       -LocalConfigPath "C:\path\to\local-overlay"

[CmdletBinding()]
param(
    [string]$RouterHost = "root@<ROUTER_IP_OR_SSH_HOST>",
    [string]$FirmwarePath = "C:\path\to\openwrt-qualcommax-ipq807x-xiaomi_ax3600-squashfs-nand-sysupgrade.bin",
    [string]$LocalConfigPath = "C:\path\to\local-secrets.tar.gz",
    [switch]$Yes
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Invoke-Native {
    param(
        [Parameter(Mandatory)][string]$Command,
        [Parameter(Mandatory)][string[]]$Arguments,
        [int[]]$AllowedExitCodes = @(0)
    )
    & $Command @Arguments
    $code = $LASTEXITCODE
    if ($AllowedExitCodes -notcontains $code) {
        throw "Command failed (exit $code): $Command $($Arguments -join ' ')"
    }
    return $code
}

if ($RouterHost -match "<.*>" -or $FirmwarePath -like "C:\path\to\*" -or $LocalConfigPath -like "C:\path\to\*") {
    throw "Please replace the placeholder values in the script or pass -RouterHost, -FirmwarePath, and -LocalConfigPath."
}

if (-not (Test-Path -LiteralPath $FirmwarePath -PathType Leaf)) {
    throw "Firmware file not found: $FirmwarePath"
}
if (-not (Test-Path -LiteralPath $LocalConfigPath)) {
    throw "Local config path not found: $LocalConfigPath"
}

foreach ($cmd in @("ssh", "scp")) {
    if (-not (Get-Command $cmd -ErrorAction SilentlyContinue)) {
        throw "Required command '$cmd' not found. Enable the Windows OpenSSH Client feature."
    }
}

$remoteFw = "/tmp/firmware.bin"
$remoteCfg = "/tmp/local-secrets.tar.gz"
$tempRoot = $null
$tarToUpload = $null

try {
    if (Test-Path -LiteralPath $LocalConfigPath -PathType Container) {
        if (-not (Get-Command "tar.exe" -ErrorAction SilentlyContinue)) {
            throw "Required command 'tar.exe' not found (built into Windows 10/11)."
        }

        $tempRoot = Join-Path $env:TEMP ("ax3600-flash-" + [Guid]::NewGuid().ToString("N"))
        $stageDir = Join-Path $tempRoot "overlay"
        New-Item -ItemType Directory -Path $stageDir -Force | Out-Null

        Copy-Item -Path (Join-Path $LocalConfigPath "*") -Destination $stageDir -Recurse -Force

        # Normalize etc/uci-defaults/* to Unix LF (UTF-8 without BOM)
        $uciDefaultsDir = Join-Path $stageDir "etc\uci-defaults"
        if (Test-Path -LiteralPath $uciDefaultsDir -PathType Container) {
            $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
            Get-ChildItem -LiteralPath $uciDefaultsDir -File | ForEach-Object {
                $raw = [System.IO.File]::ReadAllText($_.FullName)
                $normalized = ($raw -replace "`r`n", "`n") -replace "`r", "`n"
                [System.IO.File]::WriteAllText($_.FullName, $normalized, $utf8NoBom)
            }
        }

        $topItems = @(Get-ChildItem -LiteralPath $stageDir -Force | Select-Object -ExpandProperty Name)
        if ($topItems.Count -eq 0) {
            throw "Local config directory is empty: $LocalConfigPath"
        }

        $tarToUpload = Join-Path $tempRoot "local-secrets.tar.gz"
        Write-Host "Packing local overlay directory into $tarToUpload ..."
        $tarArgs = @("-C", $stageDir, "-czf", $tarToUpload) + $topItems
        Invoke-Native -Command "tar.exe" -Arguments $tarArgs | Out-Null
    }
    elseif (Test-Path -LiteralPath $LocalConfigPath -PathType Leaf) {
        $tarToUpload = (Resolve-Path -LiteralPath $LocalConfigPath).Path
    }
    else {
        throw "Unsupported local config path: $LocalConfigPath"
    }

    $fwFullPath = (Resolve-Path -LiteralPath $FirmwarePath).Path

    Write-Host "Uploading firmware to ${RouterHost}:${remoteFw} ..."
    Invoke-Native -Command "scp" -Arguments @($fwFullPath, "${RouterHost}:${remoteFw}") | Out-Null

    Write-Host "Uploading local config archive to ${RouterHost}:${remoteCfg} ..."
    Invoke-Native -Command "scp" -Arguments @($tarToUpload, "${RouterHost}:${remoteCfg}") | Out-Null

    Write-Host "Validating firmware image on router (sysupgrade -T) ..."
    Invoke-Native -Command "ssh" -Arguments @($RouterHost, "sysupgrade -T $remoteFw") | Out-Null

    Write-Host "Contents of uploaded local config archive:"
    Invoke-Native -Command "ssh" -Arguments @($RouterHost, "tar -tzf $remoteCfg") | Out-Null

    if (-not $Yes) {
        $reply = Read-Host "Proceed with 'sysupgrade -v -f $remoteCfg $remoteFw' on $RouterHost? [y/N]"
        if ($reply -notmatch "^[Yy]$") {
            Write-Host "Aborted. Cleaning up temporary files on router ..."
            & ssh $RouterHost "rm -f $remoteFw $remoteCfg"
            exit 0
        }
    }

    Write-Host "Starting sysupgrade (SSH disconnect is expected as the router reboots) ..."
    $exitCode = Invoke-Native -Command "ssh" -Arguments @($RouterHost, "sysupgrade -v -f $remoteCfg $remoteFw") -AllowedExitCodes @(0, 255)
    if ($exitCode -eq 255) {
        Write-Host "SSH connection closed during sysupgrade (expected while flashing/rebooting)."
    }
    Write-Host "Done. Wait 1-2 minutes for the router to finish flashing and boot."
}
finally {
    if ($tempRoot -and (Test-Path -LiteralPath $tempRoot)) {
        Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}
