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

# ---- Conseils, verdict, evolution
$sans = @([regex]::Matches($code, "Alerte '(?:rouge|orange)' \(?(?:'((?:[^']|'')+)'|""([^""]+))") | ForEach-Object { ($_.Groups[1].Value + $_.Groups[2].Value) -replace '\$\([^)]*\)+|\{0[^}]*\}', 'X' } | Where-Object { -not (Conseil $_) })
Verifier "un conseil pour chaque alerte $($sans -join ' | ')" (-not $sans.Count)
$m1 = '{"Batterie":90,"Libre":40,"Usure":[{"Nom":"SSD A","Val":3}],"Plantages":0,"Alertes":1}' | ConvertFrom-Json
$m2 = '{"Batterie":85,"Libre":40,"Usure":[{"Nom":"SSD A","Val":4}],"Plantages":0,"Alertes":0}' | ConvertFrom-Json
$cmp = @(Comparer-Mesures $m1 $m2)
Verifier 'evolution calculee' ($cmp.Count -eq 5 -and $cmp[0].'Évolution' -eq (Warn '-5 %') -and $cmp[4].'Évolution' -eq (OK '-1'))
$hist = Get-ChildItem $DossRap -Filter 'historique-*.jsonl' | Select-Object -First 1
$vieux = [IO.File]::ReadAllText($hist.FullName) -replace '"Jour":"[^"]+"', '"Jour":"2026-01-02"'
[IO.File]::WriteAllText($hist.FullName, $vieux)
Scan-Tout
Verifier 'evolution affichee' (@($script:Pages[$P_Accueil] | Where-Object { $_.Titre -like '*depuis le 02/01/2026' }).Count -eq 1)
Scan-Tout
Verifier 'une mesure par jour' ([IO.File]::ReadAllLines($hist.FullName).Count -eq 2)

# ---- Test de refroidissement (fausse temperature)
$script:fausse = 50.0
function Temp-Cpu { $script:fausse }
Demarrer-Stress 4; Start-Sleep 1
$proc = [Diagnostics.Process]::GetCurrentProcess(); $avantCpu = $proc.TotalProcessorTime.TotalSeconds
Start-Sleep 2; $proc.Refresh()
Verifier 'le processeur travaille' (($proc.TotalProcessorTime.TotalSeconds - $avantCpu) -gt 1)
$script:fausse = 72.0; Suivre-Stress; Start-Sleep 2; Suivre-Stress
Verifier 'test termine : tres bon' (-not $script:Stress -and (@($script:Pages[$P_Outils])[0].Data[2].'Résultat' -eq '✔ Très bon'))
Demarrer-Stress 30; $script:fausse = 96.0; Suivre-Stress
Verifier 'arret de securite a 95' (-not $script:Stress -and @($script:Alertes | Where-Object { $_.Msg -like 'Refroidissement insuffisant*' }).Count -eq 1)
Demarrer-Stress 30; $script:fausse = $null; Suivre-Stress
Verifier 'arret si temperature perdue' (-not $script:Stress)
$script:fausse = 52.0

# ---- Connexion
Tester-Connexion
Verifier 'test de connexion' (@($script:Pages[$P_Outils] | Where-Object { $_.Titre -like '*connexion' }).Count -eq 1)

# ---- Resume et themes
$res = Texte-Resume
Verifier 'resume sans nom du PC' ($res -match 'Processeur' -and $res.IndexOf($env:COMPUTERNAME, [StringComparison]::OrdinalIgnoreCase) -lt 0)
foreach ($p in $NomsPages) { [void]$Menu.Items.Add($p) }
function Capturer($nom) {
    if (-not $env:DIAG_CAPTURES) { return }
    $racineUI = $win.FindName('Racine'); $taille = New-Object Windows.Size 1250, 860
    foreach ($i in 1, 2) { $racineUI.Measure($taille); $racineUI.Arrange((New-Object Windows.Rect $taille)); $racineUI.UpdateLayout(); $win.Dispatcher.Invoke([action] {}, [Windows.Threading.DispatcherPriority]::ApplicationIdle) }
    $img = New-Object Windows.Media.Imaging.RenderTargetBitmap 1250, 860, 96, 96, ([Windows.Media.PixelFormats]::Pbgra32)
    $img.Render($racineUI)
    $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder; $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($img))
    $flux = [IO.File]::Create((Join-Path $env:DIAG_CAPTURES "$nom.png")); $enc.Save($flux); $flux.Close()
}
foreach ($th in 'sombre', 'clair') {
    $Menu.SelectedItem = $P_Outils
    Changer-Reglage 'Theme' $th; Changer-Reglage 'Couleur' $(if ($th -eq 'clair') { 'violet' } else { 'noir' })
    foreach ($duo in @($P_Accueil, 'accueil'), @($P_Check, 'checklist'), @($P_Outils, 'outils')) {
        $Menu.SelectedItem = $duo[0]; Afficher-Page $duo[0]
        Capturer "windows-$($duo[1])-$th"
        $vides = @(Textes $Contenu | Where-Object { $_.Text -and $null -eq $_.Foreground })
        Verifier "theme $th, $($duo[1])" (-not $vides.Count)
    }
}
# Image de la page d'accueil du projet, avec des donnees d'exemple
if ($env:DIAG_CAPTURES) {
    Changer-Reglage 'Theme' 'sombre'; Changer-Reglage 'Couleur' 'noir'
    $script:Alertes.Clear(); Alerte 'orange' 'Le lecteur C: est plein à 91 %.'
    $script:Pages[$P_Accueil].Clear()
    TabB $P_Accueil '📈 Évolution depuis le 12/11/2026' (Comparer-Mesures $m1 $m2)
    $Menu.SelectedItem = $P_Accueil; Afficher-Page $P_Accueil; Statut 'Analyse terminée'
    Capturer 'windows'
    Changer-Reglage 'Couleur' 'violet'
}
Verifier 'reglages enregistres' (([IO.File]::ReadAllText($FichierReglages) | ConvertFrom-Json).Couleur -eq 'violet')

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
