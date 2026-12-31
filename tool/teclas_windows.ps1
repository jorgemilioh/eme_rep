# Manda pausa, seguir y siguiente a la sesión multimedia de la app, y solo a esa.
Add-Type -AssemblyName System.Runtime.WindowsRuntime
$null = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager, Windows.Media.Control, ContentType = WindowsRuntime]
$null = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionMediaProperties, Windows.Media.Control, ContentType = WindowsRuntime]
$asTask = [WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
    $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' } | Select-Object -First 1
function Wait-Op($op, $type) { $t = $asTask.MakeGenericMethod($type).Invoke($null, @($op)); $null = $t.Wait(5000); $t.Result }

$manager = Wait-Op ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager]::RequestAsync()) ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager])
$end = (Get-Date).AddMinutes(4)
while ((Get-Date) -lt $end) {
    foreach ($s in $manager.GetSessions()) {
        $p = Wait-Op $s.TryGetMediaPropertiesAsync() ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionMediaProperties])
        if ($s.SourceAppUserModelId -ne 'EmeRep' -or -not $p.Title) { continue }
        "sesion: $($s.SourceAppUserModelId) | $($p.Title) | $($p.Artist)"
        Start-Sleep -Milliseconds 700
        "pausa: $(Wait-Op $s.TryPauseAsync() ([bool]))"; Start-Sleep -Milliseconds 700
        "estado: $($s.GetPlaybackInfo().PlaybackStatus)"
        "seguir: $(Wait-Op $s.TryPlayAsync() ([bool]))"; Start-Sleep -Milliseconds 700
        "siguiente: $(Wait-Op $s.TrySkipNextAsync() ([bool]))"; exit 0
    }
    Start-Sleep -Milliseconds 250
}
'no aparecio la sesion'; exit 1
