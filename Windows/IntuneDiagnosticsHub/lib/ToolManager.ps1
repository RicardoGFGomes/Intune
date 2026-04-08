<#
.SYNOPSIS
    EDH ToolManager - Download, verify, and launch external tool binaries.

.DESCRIPTION
    Functions to download, verify, and update tools stored in the Bin folder,
    plus launchers for built-in tools (e.g. SyncMLViewer).
#>

# ─────────────────────────────────────────────────────────────────────────────
# Load trusted SHA-256 hashes from config.json.
# To update a hash, edit config.json in the EDH root folder.
# ─────────────────────────────────────────────────────────────────────────────

$Script:TrustedHashes = @{}
$configPath = Join-Path $Script:RootPath 'config.json'
if (Test-Path -LiteralPath $configPath) {
    try {
        $cfg = Get-Content -LiteralPath $configPath -Raw | ConvertFrom-Json
        foreach ($prop in $cfg.tools.builtIn.PSObject.Properties) {
            if ($prop.Name -like '_*') { continue }   # skip metadata keys
            $Script:TrustedHashes[$prop.Name] = $prop.Value.hash
        }
    } catch {
        Write-Warning "config.json could not be parsed: $($_.Exception.Message). Trusted hashes will not be loaded."
    }
}

function Get-ToolPath {
    <#
    .SYNOPSIS
        Returns the full path for a tool binary inside the Bin folder.
    #>
    param(
        [Parameter(Mandatory)]
        [string]$FileName
    )
    return (Join-Path $Script:BinPath $FileName)
}

function Test-ToolExists {
    <#
    .SYNOPSIS
        Checks whether a tool binary exists in the Bin folder.
    #>
    param(
        [Parameter(Mandatory)]
        [string]$FileName
    )
    return (Test-Path (Get-ToolPath -FileName $FileName))
}

function Test-TrustedHash {
    <#
    .SYNOPSIS
        Validates a file's SHA-256 hash against the trusted hash in config.json.
        Returns $true if valid (or no hash is configured), $false if mismatch.
        Shows an error dialog on mismatch.
    #>
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [Parameter(Mandatory)][string]$ToolName
    )

    $knownHash = $Script:TrustedHashes[$ToolName]
    if (-not $knownHash) { return $true }

    $actualHash = (Get-FileHash -LiteralPath $FilePath -Algorithm SHA256).Hash
    if ($actualHash -eq $knownHash) { return $true }

    Show-WpfDialog -Heading "Integrity check failed for $ToolName" `
                   -Message ("SHA-256 hash mismatch — the file may have been modified or corrupted.`n`n" +
                             "Expected : $knownHash`n" +
                             "Actual   : $actualHash`n`n" +
                             "The tool will not be launched.") `
                   -Type 'Error'
    return $false
}

function Install-Tool {
    <#
    .SYNOPSIS
        Downloads a tool from a URL into the Bin folder.
    #>
    param(
        [Parameter(Mandatory)]
        [string]$Url,

        [Parameter(Mandatory)]
        [string]$FileName
    )

    $destination = Get-ToolPath -FileName $FileName

    if (-not (Test-Path $Script:BinPath)) {
        New-Item -Path $Script:BinPath -ItemType Directory -Force | Out-Null
    }

    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        Invoke-WebRequest -Uri $Url -OutFile $destination -UseBasicParsing -ErrorAction Stop
        return $true
    }
    catch {
        Show-WpfDialog -Heading "Failed to download '$FileName'" `
                       -Message $_.Exception.Message `
                       -Type    'Error'
        return $false
    }
}

# ─────────────────────────────────────────────────────────────────────────────
# Built-in tool launchers
# ─────────────────────────────────────────────────────────────────────────────

function Invoke-SyncMLViewer {
    <#
    .SYNOPSIS
        Launches SyncMLViewer.exe from the bin folder.
        If the binary is missing, warns the user and offers to download the latest
        release from GitHub (https://github.com/okieselbach/SyncMLViewer).
        The release zip is downloaded, SyncMLViewer.exe is extracted from it and
        placed in the bin folder — all other files in the zip are discarded.
    #>

    $exePath = Get-ToolPath -FileName 'SyncMLViewer.exe'

    # ── Binary present: verify hash and launch it ───────────────────────────────
    if (Test-ToolExists -FileName 'SyncMLViewer.exe') {
        if (-not (Test-TrustedHash -FilePath $exePath -ToolName 'SyncMLViewer')) { return }
        try {
            Unblock-File -LiteralPath $exePath -ErrorAction SilentlyContinue
            Start-Process -FilePath $exePath -ErrorAction Stop
        }
        catch {
            Show-WpfDialog -Heading 'Failed to launch SyncMLViewer' `
                           -Message $_.Exception.Message `
                           -Type    'Error'
        }
        return
    }

    # ── Binary missing: prompt the user ─────────────────────────────────────────
    $confirmed = Show-WpfConfirm `
        -Title   'SyncMLViewer Not Found' `
        -Heading 'SyncMLViewer.exe was not found' `
        -Message ("SyncMLViewer.exe is not present in the bin folder.`n`n" +
                  "You can download the latest version manually from:`n" +
                  "https://github.com/okieselbach/SyncMLViewer`n`n" +
                  "Would you like EDH to download and install it now?") `
        -Type    'Warning'

    if (-not $confirmed) { return }

    # ── Download latest release from GitHub ─────────────────────────────────────
    Show-WpfProgress `
        -Title          'Downloading SyncMLViewer' `
        -SuccessMessage 'SyncMLViewer downloaded successfully.' `
        -AutoCloseDelay 2000 `
        -Variables      @{ binPath = $Script:BinPath } `
        -Stages         @(
            @{ Label = 'Fetching latest release info from GitHub...'; Weight = 20 }
            @{ Label = 'Downloading release zip...';                  Weight = 60 }
            @{ Label = 'Extracting SyncMLViewer.exe...';              Weight = 20 }
        ) `
        -ScriptBlock {
            $result = @{ Success = $false; Error = '' }
            try {
                [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]::Tls12

                $sharedState.StageIndex = 0
                $apiUrl   = 'https://api.github.com/repos/okieselbach/SyncMLViewer/releases/latest'
                $headers  = @{ 'User-Agent' = 'EDH' }
                $response = Invoke-RestMethod -Uri $apiUrl -Headers $headers -ErrorAction Stop

                $zipAsset = $response.assets | Where-Object { $_.name -like '*.zip' } | Select-Object -First 1
                if (-not $zipAsset) {
                    throw 'No zip asset found in the latest SyncMLViewer GitHub release.'
                }
                $zipUrl = $zipAsset.browser_download_url

                $sharedState.StageIndex = 1
                $tmpZip = Join-Path $env:TEMP 'SyncMLViewer-latest.zip'
                $tmpDir = Join-Path $env:TEMP 'SyncMLViewer-extract'
                Invoke-SecureDownload -Uri $zipUrl -OutFile $tmpZip -MinBytes 512000 -ErrorAction Stop

                $sharedState.StageIndex = 2
                if (Test-Path $tmpDir) { Remove-Item $tmpDir -Recurse -Force }
                Expand-Archive -LiteralPath $tmpZip -DestinationPath $tmpDir -Force -ErrorAction Stop

                $exeFile = Get-ChildItem -Path $tmpDir -Filter 'SyncMLViewer.exe' -Recurse -ErrorAction Stop |
                               Select-Object -First 1
                if (-not $exeFile) {
                    throw 'SyncMLViewer.exe was not found inside the downloaded zip.'
                }

                if ($exeFile.Length -lt 512000) {
                    throw "SyncMLViewer.exe extracted from the zip is suspiciously small ($($exeFile.Length) bytes). Aborting."
                }

                if (-not (Test-Path -LiteralPath $binPath)) {
                    New-Item -ItemType Directory -Path $binPath -Force | Out-Null
                }
                $destExe = Join-Path $binPath 'SyncMLViewer.exe'
                Copy-Item -LiteralPath $exeFile.FullName -Destination $destExe -Force -ErrorAction Stop

                $knownHash = $Script:TrustedHashes['SyncMLViewer']
                if ($knownHash) {
                    $actualHash = (Get-FileHash -LiteralPath $destExe -Algorithm SHA256).Hash
                    if ($actualHash -ne $knownHash) {
                        Remove-Item $destExe -Force -ErrorAction SilentlyContinue
                        throw ("SHA-256 hash mismatch on SyncMLViewer.exe.`n`n" +
                               "Expected : $knownHash`n" +
                               "Actual   : $actualHash`n`n" +
                               "The binary will not be installed. This may mean the release was " +
                               "updated or tampered with. Review the change at:`n" +
                               "https://github.com/okieselbach/SyncMLViewer")
                    }
                }

                Unblock-File -LiteralPath $destExe -ErrorAction SilentlyContinue

                Remove-Item $tmpZip -Force -ErrorAction SilentlyContinue
                Remove-Item $tmpDir -Recurse -Force -ErrorAction SilentlyContinue

                $result.Success = $true
            }
            catch {
                $result.Error = $_.Exception.Message
            }
            return $result
        }

    # ── Launch after successful download ────────────────────────────────────────
    if (Test-ToolExists -FileName 'SyncMLViewer.exe') {
        if (-not (Test-TrustedHash -FilePath $exePath -ToolName 'SyncMLViewer')) { return }
        try {
            Unblock-File -LiteralPath $exePath -ErrorAction SilentlyContinue
            Start-Process -FilePath $exePath -ErrorAction Stop
        }
        catch {
            Show-WpfDialog -Heading 'Failed to launch SyncMLViewer' `
                           -Message $_.Exception.Message `
                           -Type    'Error'
        }
    }
}
