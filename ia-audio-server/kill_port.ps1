# Script para liberar un puerto en Windows (PowerShell)
param(
    [int]$Port = 8000
)

Write-Host "Buscando proceso que está usando el puerto $Port..."
$connection = Get-NetTCPConnection -LocalPort $Port -ErrorAction SilentlyContinue

if ($connection) {
    $processId = $connection.OwningProcess
    $process = Get-Process -Id $processId -ErrorAction SilentlyContinue

    if ($process) {
        Write-Host "El proceso '$($process.ProcessName)' (ID: $processId) está usando el puerto $Port."
        $confirm = Read-Host "¿Quieres terminarlo? (S/N)"
        if ($confirm -eq "S" -or $confirm -eq "s") {
            Stop-Process -Id $processId -Force
            Write-Host "✅ Proceso terminado correctamente!"
        }
    } else {
        Write-Host "No se encontró el proceso que usa el puerto $Port."
    }
} else {
    Write-Host "El puerto $Port no está ocupado!"
}
