<#
.SYNOPSIS
    EDH — Event log source catalogue loader.

    Loads $Script:EventLogSources from config.json for the EDH Event Viewer tab.
#>

# ---------------------------------------------------------------------------
# Event log source catalogue  (grouped for tree-style navigation)
# Loaded from config.json (eventLogSources section) — fall back to a minimal
# default if the file is missing.
# ---------------------------------------------------------------------------
function ConvertTo-OrderedHashtable {
    param($obj)
    if ($obj -is [string]) { return $obj }
    $ht = [ordered]@{}
    foreach ($prop in $obj.PSObject.Properties) {
        $ht[$prop.Name] = ConvertTo-OrderedHashtable $prop.Value
    }
    return $ht
}

$Script:_cfgPath = Join-Path (Split-Path $PSScriptRoot -Parent) 'config.json'
if (Test-Path -LiteralPath $Script:_cfgPath) {
    try {
        $cfg = Get-Content -LiteralPath $Script:_cfgPath -Raw | ConvertFrom-Json
        if ($cfg.eventLogSources) {
            $Script:EventLogSources = ConvertTo-OrderedHashtable $cfg.eventLogSources
        } else {
            $Script:EventLogSources = [ordered]@{
                'System Logs' = [ordered]@{
                    'System'      = 'System'
                    'Application' = 'Application'
                }
            }
        }
    } catch {
        Write-Warning "config.json could not be parsed: $($_.Exception.Message). Using default event log sources."
        $Script:EventLogSources = [ordered]@{
            'System Logs' = [ordered]@{
                'System'      = 'System'
                'Application' = 'Application'
            }
        }
    }
} else {
    # Minimal fallback if config file is missing
    $Script:EventLogSources = [ordered]@{
        'System Logs' = [ordered]@{
            'System'      = 'System'
            'Application' = 'Application'
        }
    }
}
