param(
    [Parameter(Mandatory)] [string[]] $InstanceId
)

$ErrorActionPreference = 'Stop'
$group = '/aws/k3s/ci-iassin-zinulla-0337/app'
$assets = @(
    @{ Source = 'ship_app_logs.py'; Destination = 'ship-app-logs.py' }
    @{ Source = 'install_app_log_shipper.sh'; Destination = 'install-app-log-shipper.sh' }
)
$commands = @('set -eu', 'umask 022', 'install -d -m 0755 /opt/bike-sharing')
foreach ($asset in $assets) {
    $source = Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot "../$($asset.Source)")
    $source = $source.Replace("`r`n", "`n")
    $destination = "/opt/bike-sharing/$($asset.Destination)"
    $commands += "cat > $destination <<'M6_ASSET'`n$source`nM6_ASSET"
}
$commands += "bash /opt/bike-sharing/install-app-log-shipper.sh eu-central-1 $group"
$commands += 'systemctl is-active bike-sharing-logs.service'
& (Join-Path $PSScriptRoot 'M6-Ssm.ps1') -InstanceId $InstanceId -Script ($commands -join "`n")
