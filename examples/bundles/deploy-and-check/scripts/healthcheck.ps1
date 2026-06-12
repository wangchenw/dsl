# 示例 Windows 健康检查脚本。健康返回 0,异常返回非 0。
$ErrorActionPreference = "Stop"
try {
    $resp = Invoke-WebRequest -UseBasicParsing -Uri "http://localhost:8080/health" -TimeoutSec 10
    if ($resp.StatusCode -eq 200) {
        Write-Output "healthy"
        exit 0
    }
    Write-Output "unexpected status: $($resp.StatusCode)"
    exit 1
} catch {
    Write-Output "healthcheck failed: $($_.Exception.Message)"
    exit 1
}
