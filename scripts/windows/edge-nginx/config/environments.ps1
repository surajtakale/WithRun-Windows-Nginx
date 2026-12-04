# Presets for edge nginx (same-origin /webapi/ → NAS, / → app).
# Override NAS or app targets on the setup command line when needed.

$script:WithrunEdgeEnvironments = @{
    Production = @{
        DisplayName = 'Production (palmonas-wms.elastic.run)'
        ServerName  = 'palmonas-wms.elastic.run'
        # DSM File Station — set your production NAS host:port
        NasHost     = 'http://14.99.243.70:5000/'
        # Non-/webapi/ traffic → production WMS (adjust if your edge uses an internal upstream)
        AppUpstream = 'https://palmonas-wms.elastic.run'
    }
    Testing = @{
        DisplayName = 'Testing (beta-withrun.elastic.run)'
        ServerName  = 'beta-withrun.elastic.run'
        NasHost     = 'http://14.99.243.70:5000/'
        AppUpstream = 'https://beta-withrun.elastic.run'
    }
}

function Get-WithrunEdgeEnvironment {
    param(
        [Parameter(Mandatory)]
        [ValidateSet('Production', 'Testing')]
        [string] $Name
    )
    $cfg = $script:WithrunEdgeEnvironments[$Name]
    if (-not $cfg) {
        throw "Unknown environment: $Name"
    }
    return [PSCustomObject]@{
        Name        = $Name
        DisplayName = $cfg.DisplayName
        ServerName  = $cfg.ServerName
        NasHost     = $cfg.NasHost
        AppUpstream = $cfg.AppUpstream
    }
}