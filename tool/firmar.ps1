# Firma un APK con la clave propia de la app. La primera vez crea la clave y pide una contraseña.
#   powershell -ExecutionPolicy Bypass -File tool\firmar.ps1 [-Apk <archivo>]
#
# La clave vive fuera del proyecto, que es público. Quien la pierde no puede volver a actualizar
# la app, y quien la consigue puede hacerse pasar por ella: hay que tener copia, y no compartirla.
param(
  [string]$Apk,
  [string]$Carpeta = "$env:USERPROFILE\Eme Rep firma",
  # La de pruebas, con la que se firmó hasta la 0.15.0.
  [string]$Antigua = "$env:USERPROFILE\.android\debug.keystore"
)
$ErrorActionPreference = 'Stop'

$clave = Join-Path $Carpeta 'emerep.p12'
$historial = Join-Path $Carpeta 'historial'
$recordada = Join-Path $Carpeta 'recordada.txt'

$sdk = Get-Content "$PSScriptRoot\..\android\local.properties" |
  Where-Object { $_ -match '^sdk\.dir=(.+)$' } |
  ForEach-Object { $Matches[1] -replace '\\(.)', '$1' }
$tools = Get-ChildItem "$sdk\build-tools" | Sort-Object { [version]($_.Name -replace '-.*') } | Select-Object -Last 1
$java = Split-Path (Get-Command keytool).Source

function Invoke-Signer { & "$java\java" -jar "$($tools.FullName)\lib\apksigner.jar" @args; if ($LASTEXITCODE) { throw 'apksigner ha fallado.' } }
function Get-Plain([securestring]$s) { [Net.NetworkCredential]::new('', $s).Password }

try {
  $nueva = -not (Test-Path $clave)
  if ($nueva) {
    if (-not $env:EMEREP_CLAVE) {
      Write-Host "Voy a crear la clave de la app en $Carpeta"
      $una = Read-Host 'Inventa una contraseña, de 12 letras o más' -AsSecureString
      $otra = Read-Host 'Repítela' -AsSecureString
      if ((Get-Plain $una) -cne (Get-Plain $otra)) { throw 'No coinciden. No se ha creado nada: vuelve a empezar.' }
      $env:EMEREP_CLAVE = Get-Plain $una
    }
    if ($env:EMEREP_CLAVE.Length -lt 12) { throw 'Es muy corta: tiene que ser de 12 letras o más. No se ha creado nada.' }
    $null = New-Item -ItemType Directory -Force $Carpeta
    # Este nombre va en cada APK, a la vista de todos.
    & "$java\keytool" -genkeypair -keystore $clave -storetype PKCS12 -alias emerep -keyalg RSA -keysize 4096 `
      -validity 10950 -dname 'CN=Eme Rep' -storepass:env EMEREP_CLAVE
    if ($LASTEXITCODE) { throw 'No se ha podido crear la clave.' }
  } elseif (-not $env:EMEREP_CLAVE) {
    # Solo la entiende este usuario de Windows, en este equipo.
    $s = if (Test-Path $recordada) { Get-Content $recordada | ConvertTo-SecureString } else { Read-Host 'Contraseña de la clave' -AsSecureString }
    $env:EMEREP_CLAVE = Get-Plain $s
  }
  $null = & "$java\keytool" -list -keystore $clave -storepass:env EMEREP_CLAVE
  if ($LASTEXITCODE) { throw 'La contraseña no es la de esta clave.' }
  $con = '--ks', $clave, '--ks-key-alias', 'emerep', '--ks-pass', 'env:EMEREP_CLAVE'

  # La clave de antes da paso a esta: así Android la acepta como actualización y no se pierde
  # nada. Van los permisos que da apksigner: sin el de "permission", Android la rechaza con un
  # «conflicto con un paquete», porque la app declara un permiso propio. No deja volver a la de antes.
  if (-not (Test-Path $historial)) {
    Invoke-Signer rotate --out $historial `
      --old-signer --ks $Antigua --ks-key-alias androiddebugkey --ks-pass pass:android `
      --new-signer @con
  }
  ConvertTo-SecureString $env:EMEREP_CLAVE -AsPlainText -Force | ConvertFrom-SecureString | Set-Content $recordada
  if ($nueva) {
    Write-Host "`nClave creada. Guarda una copia de esta carpeta fuera del PC, y apunta la contraseña en otro sitio:`n  $Carpeta"
  }

  if ($Apk) {
    # Con Android 11 como mínimo basta la firma v3, la única que entiende el cambio de clave.
    Invoke-Signer sign @con --lineage $historial --rotation-min-sdk-version 28 `
      --v1-signing-enabled false --v2-signing-enabled false --v3-signing-enabled true --v4-signing-enabled false $Apk
    Invoke-Signer verify --print-certs $Apk
  }
} finally {
  $env:EMEREP_CLAVE = $null
}
