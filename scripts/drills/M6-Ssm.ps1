param(
    [Parameter(Mandatory)] [string[]] $InstanceId,
    [Parameter(Mandatory)] [string] $Script,
    [ValidateRange(15, 600)] [int] $TimeoutSeconds = 120,
    [switch] $NoWait
)

$ErrorActionPreference = 'Stop'
$region = 'eu-central-1'
$request = [IO.Path]::GetTempFileName()
$priorEncoding = $env:PYTHONIOENCODING
$env:PYTHONIOENCODING = 'utf-8'
try {
    @{
        InstanceIds = $InstanceId
        DocumentName = 'AWS-RunShellScript'
        Parameters = @{
            commands = @($Script.Replace("`r`n", "`n"))
            executionTimeout = @("$TimeoutSeconds")
        }
    } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $request -Encoding utf8NoBOM
    $commandId = aws ssm send-command --region $region --cli-input-json "file://$request" `
        --query Command.CommandId --output text
    if ($LASTEXITCODE -ne 0) { throw 'SSM command submission failed.' }
    if ($NoWait) { return $commandId }

    $deadline = [DateTimeOffset]::UtcNow.AddSeconds($TimeoutSeconds + 30)
    foreach ($id in $InstanceId) {
        $invocation = $null
        do {
            Start-Sleep -Seconds 3
            $raw = aws ssm get-command-invocation --region $region --command-id $commandId --instance-id $id `
                --output json 2>&1
            if ($LASTEXITCODE -eq 0) {
                $invocation = $raw | ConvertFrom-Json
                if ($invocation.Status -notin 'Pending', 'InProgress', 'Delayed') { break }
            } elseif ("$raw" -notmatch 'InvocationDoesNotExist') {
                throw "SSM invocation $commandId on $id failed to return: $raw"
            }
        } while ([DateTimeOffset]::UtcNow -lt $deadline)
        Write-Output "$id $($invocation.Status) ($commandId)"
        Write-Output $invocation.StandardOutputContent
        if ($invocation.Status -ne 'Success') {
            throw "SSM $commandId on ${id}: $($invocation.Status) $($invocation.StandardErrorContent)"
        }
    }
} finally {
    Remove-Item -LiteralPath $request
    $env:PYTHONIOENCODING = $priorEncoding
}
