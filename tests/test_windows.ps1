# Tests de la version Windows (Windows PowerShell 5.1) :
#   powershell -STA -ExecutionPolicy Bypass -File tests\test_windows.ps1
# Charge l'appli SANS ouvrir la fenêtre, lance la vraie analyse, affiche toutes les pages et exporte 2 rapports.
$source = Join-Path $PSScriptRoot '..\Diagnostic-PC.ps1'
$echecs = 0
function Verifier($nom, $ok) { if ($ok) { Write-Host "OK     $nom" } else { Write-Host "ECHEC  $nom"; $script:echecs++ } }

$tmp = Join-Path ([IO.Path]::GetTempPath()) ('diag-' + [guid]::NewGuid())
New-Item -ItemType Directory $tmp | Out-Null
$code = [IO.File]::ReadAllText($source)
$code = $code -replace '\[void\]\$win\.ShowDialog\(\)', '' -replace '(?m)^    Start-Process \$f\r?$', '    $script:DernierRapport = $f'
$copie = Join-Path $tmp 'Diagnostic-PC.ps1'
[IO.File]::WriteAllText($copie, $code, (New-Object Text.UTF8Encoding($true)))
. $copie
$ErrorActionPreference = 'SilentlyContinue'   # comme dans l'appli : une info absente n'arrete rien

# ---- Un plantage = une ligne
$d0 = Get-Date '2026-01-01 10:00'
$ev = foreach ($x in @(41, 0), @(6008, 1), @(1001, 2), @(41, 600)) { [pscustomobject]@{ Id = $x[0]; TimeCreated = $d0.AddMinutes($x[1]) } }
$g = @(Grouper-Plantages $ev)
Verifier 'plantages regroupes' ($g.Count -eq 2 -and $g[1].Type -like '*BSOD*')
Verifier 'aucun plantage' (@(Grouper-Plantages $null).Count -eq 0)

# ---- Couleurs
Verifier 'batterie a 100 % en vert' ((Couleur-Pct 100 -Inverse) -eq $C.vert)
Verifier 'disque plein en rouge' ((Couleur-Pct 95) -eq $C.rouge)
function Textes($e) { if ($e -is [Windows.Controls.TextBlock]) { $e }; if ($e -is [Windows.Controls.Panel]) { foreach ($x in $e.Children) { Textes $x } } elseif ($e -is [Windows.Controls.Border]) { Textes $e.Child } }
$sp = New-Object Windows.Controls.StackPanel
Rendu-Table $sp @([pscustomobject]@{ A = 'x'; B = OK 'y' })
$t = @(Textes $sp)
Verifier 'texte des tableaux visible' ($t.Count -eq 4 -and -not @($t | Where-Object { $null -eq $_.Foreground }).Count)

# ---- Signature de l'installateur PawnIO
$exe = Join-Path $tmp 'PawnIO_setup.exe'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
Invoke-WebRequest 'https://github.com/namazso/PawnIO.Setup/releases/latest/download/PawnIO_setup.exe' -OutFile $exe -UseBasicParsing
$sig = Get-AuthenticodeSignature $exe
Verifier "signature PawnIO ($($sig.Status))" ($sig.Status -eq 'Valid' -and $sig.SignerCertificate.Subject -match 'namazso')

# ---- Analyse reelle + toutes les pages
Scan-Tout
Verifier 'analyse : toutes les pages existent' ($script:Pages.Count -eq $NomsPages.Count)
foreach ($p in $NomsPages) {
    $err = ''
    try { Afficher-Page $p } catch { $err = $_.Exception.Message }
    $vides = @(Textes $Contenu | Where-Object { $_.Text -and $null -eq $_.Foreground })
    Verifier "page $($p -replace '[^\p{L} &]', '') $err" (-not $err -and $Contenu.Children.Count -gt 0 -and -not $vides.Count)
}

# ---- Export
Exporter-Html
$complet = [IO.File]::ReadAllText($script:DernierRapport)
Verifier 'rapport complet' ($complet.Contains($env:COMPUTERNAME))
Exporter-Html -Partage
$partage = [IO.File]::ReadAllText($script:DernierRapport)
Verifier 'rapport partage sans nom du PC' ($partage.IndexOf($env:COMPUTERNAME, [StringComparison]::OrdinalIgnoreCase) -lt 0)
Verifier 'rapport partage : infos masquees' ([Net.WebUtility]::HtmlDecode($partage).Contains('[masqué]'))
$mac = @(Get-NetAdapter -Physical | ForEach-Object MacAddress) + @(Get-NetAdapter | ForEach-Object MacAddress) | Where-Object { $_ }
Verifier 'rapport partage sans adresse MAC' (-not @($mac | Where-Object { $partage.Contains($_) }).Count)

$log = Join-Path $tmp 'Rapports\erreurs.log'
if (Test-Path $log) { Write-Host '--- erreurs.log'; Get-Content $log }
Write-Host "$echecs echec(s)"
exit $echecs
