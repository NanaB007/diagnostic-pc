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
Copy-Item (Join-Path $PSScriptRoot '..\langues'), (Join-Path $PSScriptRoot '..\outils') $tmp -Recurse
if ($env:DIAG_CAPTURES) { New-Item -ItemType Directory (Join-Path $tmp 'Rapports') | Out-Null; [IO.File]::WriteAllText((Join-Path $tmp 'Rapports\reglages.json'), '{"Theme":"sombre","Couleur":"noir","Langue":"fr"}') }   # images en francais
. $copie
$ErrorActionPreference = 'SilentlyContinue'   # comme dans l'appli : une info absente n'arrete rien
function Capturer($nom) {
    if (-not $env:DIAG_CAPTURES) { return }
    $racineUI = $win.FindName('Racine'); $taille = New-Object Windows.Size 1250, 860
    foreach ($i in 1, 2) { $racineUI.Measure($taille); $racineUI.Arrange((New-Object Windows.Rect $taille)); $racineUI.UpdateLayout(); $win.Dispatcher.Invoke([action] {}, [Windows.Threading.DispatcherPriority]::ApplicationIdle) }
    $img = New-Object Windows.Media.Imaging.RenderTargetBitmap 2500, 1720, 192, 192, ([Windows.Media.PixelFormats]::Pbgra32)
    $img.Render($racineUI)
    $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder; $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($img))
    $flux = [IO.File]::Create((Join-Path $env:DIAG_CAPTURES "$nom.png")); $enc.Save($flux); $flux.Close()
}
$script:Langue = 'fr'; Charger-Langue
$script:DemandeFaite = $true
function Attendre([int]$secondes = 120) {
    # Laisse vivre l'interface et mesure le plus long moment ou elle ne repond pas
    $fin = (Get-Date).AddSeconds($secondes); $chrono = [Diagnostics.Stopwatch]::StartNew(); $script:Gel = 0; $dernier = 0
    while ($script:Fond -and (Get-Date) -lt $fin) {
        $win.Dispatcher.Invoke([action] {}, [Windows.Threading.DispatcherPriority]::ApplicationIdle)
        $la = $chrono.ElapsedMilliseconds; if ($script:Fond -and $la - $dernier -gt $script:Gel) { $script:Gel = $la - $dernier }; $dernier = $la
        Start-Sleep -Milliseconds 15
    }
    -not $script:Fond
}

# ---- Analyse en arriere-plan
Lancer-Analyse
Verifier 'fenetre utilisable pendant l analyse' ($null -ne $script:Fond -and $null -ne $script:TxtEtape)
$fini = Attendre
Verifier "analyse en arriere-plan finie, gel maximal $($script:Gel) ms" ($fini -and $script:Gel -lt 700)
Verifier 'resultats transmis' ($script:Pages[$P_Accueil].Count -ge 3 -and $script:Pages[$P_Check][0].Data.Count -ge 10 -and $script:InfoPC -and $BtnRescan.IsEnabled -and $Menu.Items.Count -eq $NomsPages.Count)
$timer.Stop()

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

# ---- Capteurs : noms et ordre reels de LibreHardwareMonitor
function Faux($type, $nom, $val, $genre = 'Temperature') { [pscustomobject]@{ Hw = $type; HwType = $type; S = [pscustomobject]@{ Name = $nom; Value = $val; SensorType = $genre; Identifier = "/$type/$nom"; Min = $val; Max = $val } } }
$script:Capt = @((Faux 'Cpu' 'Core Average' 71), (Faux 'Cpu' 'CPU Package' 100), (Faux 'Cpu' 'Core #1 Distance to TjMax' 105))
Verifier 'Intel : point le plus chaud, pas la moyenne' ((Temp-Cpu) -eq 100)
$script:Capt = @((Faux 'Cpu' 'Core (Tctl)' 90), (Faux 'Cpu' 'Core (Tdie)' 63), (Faux 'Cpu' 'CCD1 (Tdie)' 61))
Verifier 'AMD : Tdie plutot que Tctl decale' ((Temp-Cpu) -eq 63)
$script:Capt = @((Faux 'Cpu' 'Core (Tctl/Tdie)' 81))
Verifier 'AMD : Tctl/Tdie' ((Temp-Cpu) -eq 81)
$script:Capt = @((Faux 'GpuAmd' 'GPU Core' 45), (Faux 'GpuNvidia' 'GPU Core' 97))
Verifier 'deux cartes graphiques : la plus chaude' ((Temp-Gpu) -eq 97)
$script:Capt = @((Faux 'GpuNvidia' 'GPU Core' 68), (Faux 'GpuNvidia' 'GPU Hot Spot' 84), (Faux 'GpuNvidia' 'GPU Memory Junction' 92))
$script:Capt = @((Faux 'Cpu' 'CPU Package' 50)); $sansGpu = (Temp-Gpu); $sansPoint = (Temp-GpuPoint)
Verifier 'pas de carte graphique : pas de fausse valeur' ($null -eq $sansGpu -and $null -eq $sansPoint)
$script:Capt = @((Faux 'GpuNvidia' 'GPU Core' 68), (Faux 'GpuNvidia' 'GPU Hot Spot' 84), (Faux 'GpuNvidia' 'GPU Memory Junction' 92))
Verifier 'point chaud a part' ((Temp-Gpu) -eq 68 -and (Temp-GpuPoint) -eq 92)

# ---- Securite des ventilateurs
$ctl = New-Object psobject -Property @{ Vitesse = $null; Auto = 0 }
$ctl | Add-Member ScriptMethod SetSoftware { param($v) $this.Vitesse = $v }
$ctl | Add-Member ScriptMethod SetDefault { $this.Auto++ }
$tagV = @{ Ctrl = $ctl; Lbl = (New-Object Windows.Controls.TextBlock); Id = 'f1' }
function Manuel { $ctl.Auto = 0; $script:Capt = @((Faux 'Cpu' 'CPU Package' 50), (Faux 'GpuNvidia' 'GPU Core' 50)); Regler-Ventilo $tagV 5 }
Manuel; Verif-Securite
Verifier 'ventilateur : jamais moins de 30 %' ($ctl.Vitesse -eq 30 -and $ctl.Auto -eq 0 -and (Test-Path $FichierVentilos))
$script:Capt = @((Faux 'Cpu' 'Core Average' 71), (Faux 'Cpu' 'CPU Package' 91)); Verif-Securite
Verifier 'trop chaud : retour en automatique' ($ctl.Auto -eq 1 -and -not $script:ControlesManuels.Count -and -not (Test-Path $FichierVentilos))
Manuel; Verif-Securite; $script:Capt = @((Faux 'Cpu' 'CPU Package' 50)); Verif-Securite; $un = $ctl.Auto; Verif-Securite
Verifier 'temperature GPU perdue : retour en automatique' ($un -eq 0 -and $ctl.Auto -eq 1)
Manuel; $script:Capt += Faux 'Cpu' 'CPU Total' 90 'Load'; foreach ($i in 1..45) { Verif-Securite }
Verifier 'capteur bloque : retour en automatique' ($ctl.Auto -eq 1)
$hwKo = New-Object psobject -Property @{ Name = 'CPU'; HardwareType = 'Cpu'; SubHardware = @(); Sensors = @((Faux 'Cpu' 'CPU Package' 50).S) }
$hwKo | Add-Member ScriptMethod Update { throw 'capteur en panne' }
$hwOk = New-Object psobject -Property @{ Name = 'GPU'; HardwareType = 'GpuNvidia'; SubHardware = @(); Sensors = @((Faux 'GpuNvidia' 'GPU Core' 97).S) }
$hwOk | Add-Member ScriptMethod Update { }
Manuel; $script:PC = [pscustomobject]@{ Hardware = @($hwKo, $hwOk) }; Lire-EtVerifier
Verifier 'un capteur en panne ne coupe pas la securite des autres' ($ctl.Auto -eq 1)
Manuel; $script:PC = [pscustomobject]@{ Hardware = @($hwKo) }; Lire-EtVerifier; Lire-EtVerifier
Verifier 'capteur en panne : vieille valeur ignoree' ($ctl.Auto -eq 1)
$script:PC = $null; $script:Capt = @()
[IO.File]::WriteAllText($FichierVentilos, (Demarrage-PC)); $a1 = Verifier-ArretBrutal
[IO.File]::WriteAllText($FichierVentilos, '2020-01-01 00:00'); $a2 = Verifier-ArretBrutal
Verifier 'coupure pendant un reglage manuel detectee' ($a1 -and -not $a2 -and -not (Verifier-ArretBrutal))
$err = ''; try { Surveiller-Veille } catch { $err = $_.Exception.Message }
Verifier "surveillance de la mise en veille $err" (-not $err)

# ---- Vrai module capteurs : telechargement, empreinte, chargement
$err = ''; try { Installer-ModuleCapteurs } catch { $err = $_.Exception.Message }
if ($LHM.Zip -like '@@*' -or $err) {
    $z = Join-Path $tmp 'lhm.zip'; Invoke-WebRequest "https://github.com/LibreHardwareMonitor/LibreHardwareMonitor/releases/download/$($LHM.Version)/LibreHardwareMonitor.zip" -OutFile $z -UseBasicParsing
    Expand-Archive $z (Join-Path $tmp 'lhm'); $dl = Get-ChildItem (Join-Path $tmp 'lhm') -Recurse -Filter 'LibreHardwareMonitorLib.dll' | Select-Object -First 1
    Write-Host "ECHEC  empreintes : zip $((Get-FileHash $z).Hash) dll $(Empreinte-Dll $dl.DirectoryName) dossier $($dl.DirectoryName) fichiers $((Get-ChildItem $dl.DirectoryName).Name -join ' ')"
}
Init-Capteurs
Verifier "module capteurs verifie et charge ($(@($script:Capt).Count) capteurs) $err $($script:ErreurLHM)" ($script:PC -and @($script:Capt).Count -gt 0)
if ($script:PC) {
    $lib = Trouver-LibLHM; [IO.File]::WriteAllText((Join-Path $lib.DirectoryName 'intrus.dll'), 'x')
    Verifier 'module modifie refuse' ($null -eq (Trouver-LibLHM))
    Remove-Item (Join-Path $lib.DirectoryName 'intrus.dll')
}

# ---- Disque vise, antivirus, infos privees
$dd = @([pscustomobject]@{ PNPDeviceID = 'SCSI\DISK&VEN_WD\4&1A&0&000100'; Model = 'WD Blue'; Size = 1TB; Index = 1 }, [pscustomobject]@{ PNPDeviceID = 'SCSI\DISK&VEN_WD\4&1A&0&000200'; Model = 'Autre'; Size = 1TB; Index = 2 })
Verifier 'SMART : le bon disque est nomme' ((Nommer-Disque 'SCSI\Disk&Ven_WD\4&1a&0&000100_0' $dd @{ '1' = 'D: E:' }) -match '^le disque WD Blue \(.*, D: E:\)$')
Verifier 'antivirus actif ou non' ((Antivirus-Actif 397568) -and -not (Antivirus-Actif 393472))
$script:Masquer = $true
$fuites = 'Erreur de 192.168.1.20 vers fe80::1c2:3d4 et 2001:db8:0:1:2:3:4:5, carte AA-BB-CC-DD-EE-FF ou aa:bb:cc:dd:ee:ff'
$net = Valeur-Export 'Détail' $fuites
Verifier "adresses masquees : $net" ($net -eq 'Erreur de [masqué] vers [masqué] et [masqué], carte [masqué] ou [masqué]')
Verifier 'versions et heures gardees' ((Valeur-Export 'Version' '10.0.1.4') -eq '10.0.1.4' -and (Valeur-Export 'Date' '01/02/2026 10:20:30') -eq '01/02/2026 10:20:30')
Verifier 'dossier d un autre utilisateur masque' ((Masquer-Noms 'C:\Users\Marie Dupont\app.exe /x') -eq 'C:\Users\[masqué]\app.exe /x')
Verifier 'colonnes privees masquees' ((Valeur-Export 'Bluetooth' 'AirPods de Marie') -eq '[masqué]' -and (Valeur-Export 'Lecteur' 'E: PHOTOS MARIE') -eq 'E:' -and (Valeur-Export 'Commande' 'x') -eq '[masqué]')
$script:Masquer = $false

# ---- Explications simples : le vrai PC du test du 26/12/2026 (B650, Ryzen, Linux a cote)
function Pnp($id, $classe, $nom, $code) { [pscustomobject]@{ PNPDeviceID = $id; HardwareID = @($id); CompatibleID = @(); PNPClass = $classe; Name = $nom; ConfigManagerErrorCode = $code } }
$w = Decrire-Peripherique (Pnp 'PCI\VEN_14C3&DEV_0616&CC_028000' '' 'Contrôleur de réseau' 28); $ch = Decrire-Peripherique (Pnp 'PCI\VEN_1022&DEV_1649&CC_108000' '' 'Contrôleur de codage/décodage PCI' 28); $bl = Decrire-Peripherique (Pnp 'USB\VID_0A12&PID_0001' 'Bluetooth' 'Generic Bluetooth Adapter' 31)
Verifier 'pilotes : la bonne piece et la bonne marque' ($w.Piece -eq 'Carte Wi-Fi' -and $w.Marque -eq 'MediaTek' -and $ch.Famille -eq 'chipset' -and $ch.Marque -eq 'AMD' -and $bl.Famille -eq 'Bluetooth' -and (Decrire-Peripherique (Pnp 'ACPI\AMDI0030\0' '' '' 28)).Famille -eq 'chipset')
Verifier 'code en mots simples' ((Texte-Code 28) -eq 'pilote manquant' -and (Texte-Code 999) -eq 'problème de pilote')
Verifier 'RAM : vitesse annoncee' ((Vitesse-Annoncee 'DDR5' '6400 Series') -eq 6400 -and (Vitesse-Annoncee 'DDR5' 'F5-6000J3038F16G') -eq 6000 -and (Vitesse-Annoncee 'DDR4' 'KF432C16BB/8') -eq 3200 -and (Vitesse-Annoncee 'DDR4' 'CMK16GX4M2B3200C16') -eq 3200 -and $null -eq (Vitesse-Annoncee 'DDR4' 'M471A1K43DB1-CWE'))
$go = 1GB
$parts = @([pscustomobject]@{ GptType = '{ebd0a0a2-b9e5-4433-87c0-68b6b72699c7}'; DriveLetter = 'C'; Size = 450 * $go; DiskNumber = 0 }, [pscustomobject]@{ GptType = '{0fc63daf-8483-4772-8e79-3d69d8477de4}'; DriveLetter = [char]0; Size = 480 * $go; DiskNumber = 0 }, [pscustomobject]@{ GptType = '{de94bba4-06d1-4d40-a16a-bfd50179d6ac}'; DriveLetter = [char]0; Size = 1 * $go; DiskNumber = 0 })
$aut = @(Autres-Systemes $parts @([pscustomobject]@{ Number = 0; LargestFreeExtent = 1MB }))
Verifier 'double demarrage reconnu' ($aut.Count -eq 1 -and $aut[0].Genre -eq 'linux')
$fr2 = @(Lire-Frequences)
Verifier "frequence des ecrans ($($fr2.Count) : $($fr2[0].L)x$($fr2[0].H) $($fr2[0].Hz)/$($fr2[0].HzMax) Hz)" ($fr2.Count -gt 0 -and $fr2[0].L -gt 0 -and $fr2[0].HzMax -ge $fr2[0].Hz)
$sansFiche = @($Conseils | Where-Object { -not $_.Quoi -or -not $_.Texte -or -not (Get-Variable $_.Page -ValueOnly) })
Verifier 'chaque conseil explique le probleme et mene a une page' (-not $sansFiche.Count)
$faux2 = [pscustomobject]@{ Hardware = @([pscustomobject]@{ Name = 'RAM'; HardwareType = 'Memory'; SubHardware = @(); Sensors = @((Faux 'Memory' 'DIMM #1' 46).S, (Faux 'Memory' 'Thermal Sensor Critical High Limit' 85).S, (Faux 'Memory' 'Temperature Sensor Resolution' 0).S) }) }
$script:PC = $faux2; [void](Lire-Capteurs); $script:PC = $null
Verifier 'les limites ne sont plus des temperatures' (@($script:Capt).Count -eq 1); $script:Capt = @()

# ---- Lanceur hors du dossier (fichier ZIP pas extrait)
$seul = Join-Path $tmp "zip d'essai"; New-Item -ItemType Directory $seul | Out-Null; Copy-Item (Join-Path $PSScriptRoot '..\LANCER-DIAGNOSTIC.bat') $seul
$sortie = '' | & cmd.exe /c "`"$seul\LANCER-DIAGNOSTIC.bat`"" 2>&1 | Out-String
Verifier 'lanceur : message si le ZIP n est pas extrait' ($sortie -match 'ZIP')

# ---- Analyse reelle + toutes les pages
Scan-Tout
Verifier 'analyse : toutes les pages existent' ($script:Pages.Count -eq $NomsPages.Count)
foreach ($p in $NomsPages) {
    $err = ''
    try { Afficher-Page $p } catch { $err = $_.Exception.Message }
    $vides = @(Textes $Contenu | Where-Object { $_.Text -and $null -eq $_.Foreground })
    Verifier "page $($p -replace '[^\p{L} &]', '') $err" (-not $err -and $Contenu.Children.Count -gt 0 -and -not $vides.Count)
}

if ($script:PC) { try { $script:PC.Close() } catch { }; $script:PC = $null; $script:Capt = @() }

# ---- Bilan honnete
$vraies = $script:Pages; $vAl = $script:Alertes
$script:Alertes = New-Object System.Collections.ArrayList
$script:Pages = @{ $P_Check = @() }
Verifier 'sans analyse : pas de bon etat' ((Verdict).Titre -eq 'Analyse incomplète')
$script:Pages = @{ $P_Check = @([pscustomobject]@{ Data = @((Ligne-Etat 'Antivirus' 'NV' 'x'), (Ligne-Etat 'Pare-feu' 'OK' 'x')) }) }
Verifier 'controle non verifie : pas de bon etat' ((Verdict).Titre -eq 'Analyse incomplète')
$script:Pages = @{ $P_Check = @([pscustomobject]@{ Data = @((Ligne-Etat 'Antivirus' 'OK' 'x'), (Ligne-Etat 'SMART' 'Info' 'x')) }) }
Verifier 'tout verifie : bon etat' ((Verdict).Titre -eq 'Bon état')
$script:Pages = $vraies; $script:Alertes = $vAl
$mauvais = @($script:Pages[$P_Check][0].Data | Where-Object { $_.'Résultat' -match '^[⚠✖]' })
Verifier "la checklist et le bilan sont d accord ($($mauvais.Count) / $($vAl.Count) / $((Verdict).Titre))" (-not $mauvais.Count -or $vAl.Count)

# ---- Etape bloquee : on peut passer
$vraies = $script:Pages; $vAl = $script:Alertes
[void](Demarrer-Fond '$Partage.Pages = @{ $P_Cpu = @(1) }; Start-Sleep 60' { })
Start-Sleep 2; Passer-Analyse; $timer.Stop()
Verifier 'etape bloquee : resultats partiels, bilan incomplet' (-not $script:Fond -and $script:Pages[$P_Cpu].Count -eq 1 -and (Verdict).Titre -eq 'Analyse incomplète' -and $BtnRescan.IsEnabled)
$script:Pages = $vraies; $script:Alertes = $vAl
if ($script:PC) { try { $script:PC.Close() } catch { }; $script:PC = $null; $script:Capt = @() }

# ---- Analyse complete d'un PC qui imite celui du 26/12/2026 : 8 pilotes, RAM a 4800, ecran a 60 Hz, Linux a cote
function Get-CimInstance {
    [CmdletBinding()] param([Parameter(Position = 0)]$ClassName, $Namespace, $Filter)
    switch ($ClassName) {
        'Win32_SystemEnclosure' { return [pscustomobject]@{ ChassisTypes = @(3) } }
        'Win32_PhysicalMemory' { return @(foreach ($n in 'A', 'B') { [pscustomobject]@{ DeviceLocator = 'DIMM 1'; BankLabel = "P0 CHANNEL $n"; Capacity = 16GB; SMBIOSMemoryType = 34; ConfiguredClockSpeed = 4800; Speed = 4800; Manufacturer = 'Patriot'; PartNumber = '6400 Series'; SerialNumber = '1' } }) }
        'WmiMonitorID' { return [pscustomobject]@{ InstanceName = 'DISPLAY\IVM7A1B\5&1&0&UID1_0'; ManufacturerName = [int[]][char[]]'IVM'; UserFriendlyName = [int[]][char[]]'PL3272Q'; YearOfManufacture = 2025 } }
        'Win32_PnPEntity' { return @((Pnp 'PCI\VEN_14C3&DEV_0616&CC_028000' $null 'Contrôleur de réseau' 28), (Pnp 'USB\VID_0A12&PID_0001' 'Bluetooth' 'Generic Bluetooth Adapter' 31), (Pnp 'PCI\VEN_1022&CC_030000' 'Display' 'Test Display' 22), (Pnp 'PCI\VEN_1022&CC_060000' 'System' 'Pont' 0)) + @(foreach ($n in 1..6) { Pnp "PCI\VEN_1022&DEV_164$n&CC_108000" $null 'Périphérique PCI' 28 }) }
    }
    CimCmdlets\Get-CimInstance @PSBoundParameters
}
function Get-Partition { $parts }
function Get-Disk { [pscustomobject]@{ Number = 0; LargestFreeExtent = 1MB } }
function Confirm-SecureBootUEFI { $false }
$vraieFreq = ${function:Lire-Frequences}
function Lire-Frequences { [pscustomobject]@{ Id = 'IVM7A1B'; L = 2560; H = 1440; Hz = 60; HzMax = 180 } }
$err = ''; try { Scan-Tout } catch { $err = "$($_.Exception.Message) $($_.InvocationInfo.PositionMessage)" }
$al = @($script:Alertes | Where-Object { $_.Msg -like '*pilote(s)*' })
Verifier "faux PC : alerte pilotes ($($al.Msg)) $err" ($al.Count -eq 1 -and $al[0].Msg -eq '8 pilote(s) manquant(s) ou en erreur : chipset, Bluetooth, Wi-Fi.' -or $al[0].Msg -eq '8 pilote(s) manquant(s) ou en erreur : chipset, Wi-Fi, Bluetooth.')
$tp = @($script:Pages[$P_Peri] | Where-Object { $_.Titre -eq 'Pilotes à installer ou à réparer' })[0].Data
Verifier "faux PC : pilotes regroupes ($(($tp | ForEach-Object { "$($_.Appareil) $($_.Marque) $($_.'Problème')" }) -join ' | '))" ($tp.Count -eq 3 -and $tp[0].Appareil -eq 'Pièce de la carte mère (chipset) × 6' -and $tp[0].Marque -eq 'AMD')
$as = @(@($script:Pages[$P_Accueil] | Where-Object { $_.Titre -like '💡*' })[0].Data | ForEach-Object { $_.'Réglage' })
Verifier "faux PC : reglages a ameliorer ($($as -join ' | '))" ($as -contains 'RAM à 4800 MT/s au lieu de 6400' -and $as -contains 'Écran PL3272Q à 60 Hz au lieu de 180')
$ce = @($script:Pages[$P_Accueil] | Where-Object { $_.Titre -eq 'Ce PC' })[0].Data
Verifier "faux PC : Linux reconnu ($($ce.'Autre système'))" ($ce.'Autre système' -like 'Linux, sur 480*' -and @($script:Pages[$P_Disk] | Where-Object { $_.Titre -eq 'Place que Windows ne montre pas' }).Count -eq 1)
$sb = @($script:Pages[$P_Mb] | Where-Object { $_.Titre -eq 'BIOS / UEFI' })[0].Data.'Secure Boot'
Verifier "faux PC : Secure Boot prudent avec Linux ($sb)" ($sb -like '*Linux*')
Verifier "faux PC : recherche de pilotes ($(Modele-Pilotes))" ((Modele-Pilotes).Length -gt 3)
$rs = Texte-Resume
Verifier 'faux PC : resume complet' ($rs -match '8 pilote' -and $rs -match '4800' -and $rs -match '180')
foreach ($p in $P_Accueil, $P_Check, $P_Ram, $P_Gpu, $P_Mb, $P_Disk, $P_Peri) { $err = ''; try { Afficher-Page $p } catch { $err = $_.Exception.Message }; Verifier "faux PC : page $($p -replace '[^\p{L} &]', '') $err" (-not $err -and $Contenu.Children.Count) }
if ($env:DIAG_CAPTURES) { $cc = [Threading.Thread]::CurrentThread.CurrentCulture; [Threading.Thread]::CurrentThread.CurrentCulture = 'fr-FR'; Changer-Reglage 'Couleur' 'noir'; $TxtPc.Text = "PC d'exemple"; $Menu.SelectedItem = $P_Peri; Afficher-Page $P_Peri; Statut 'Analyse terminée'; Capturer 'windows-pilotes'; [Threading.Thread]::CurrentThread.CurrentCulture = $cc }
Afficher-Page $P_Peri; $tx = @(Textes $Contenu | ForEach-Object { $_.Text }); $iPb = [array]::IndexOf($tx, 'Pilotes à installer ou à réparer'); $iRep = [array]::IndexOf($tx, '🔧 Réparer les pilotes')
Verifier "faux PC : pilotes en erreur avant les boutons ($iPb, $iRep)" ($iPb -ge 0 -and $iRep -gt $iPb -and @($tx -eq '🔧 Réparer les pilotes').Count -eq 1)
$script:Langue = 'en'; Charger-Langue; $frF = '[éèêàçùœÉÀ«]|\b(le|la|les|des|du|une|est|pas|sur|pour|avec|dans|et|ou|ton|disque|installe|pilotes?)\b'; $resteF = @()
foreach ($p in $P_Accueil, $P_Check, $P_Ram, $P_Gpu, $P_Mb, $P_Disk, $P_Peri) { Afficher-Page $p; $resteF += @(Textes $Contenu | Where-Object { $_.Text -match $frF -and $_.Text -notmatch 'Français|PC d.exemple' } | ForEach-Object { $_.Text }) }
Verifier "faux PC : anglais complet $(($resteF | Select-Object -Unique) -join ' || ')" (-not $resteF.Count)
$script:Langue = 'fr'; Charger-Langue
Remove-Item function:Get-CimInstance, function:Get-Partition, function:Get-Disk, function:Confirm-SecureBootUEFI; ${function:Lire-Frequences} = $vraieFreq
Get-ChildItem $DossRap -Filter 'historique-*.jsonl' | Remove-Item; Scan-Tout

# ---- Conseils, verdict, evolution
$sans = @([regex]::Matches($code, "Alerte '(?:rouge|orange)' \(?(?:'((?:[^']|'')+)'|""([^""]+))") | ForEach-Object { ($_.Groups[1].Value + $_.Groups[2].Value) -replace '\$\([^)]*\)+|\{0[^}]*\}', 'X' } | Where-Object { -not (Conseil $_) })
Verifier "un conseil pour chaque alerte $($sans -join ' | ')" (-not $sans.Count)
$m1 = '{"Batterie":90,"Libre":40,"Usure":[{"Nom":"SSD A","Val":3}],"Plantages":0,"Alertes":1}' | ConvertFrom-Json
$m2 = '{"Batterie":85,"Libre":40,"Usure":[{"Nom":"SSD A","Val":4}],"Plantages":0,"Alertes":0}' | ConvertFrom-Json
$cmp = @(Comparer-Mesures $m1 $m2)
Verifier 'evolution calculee' ($cmp.Count -eq 5 -and $cmp[0].'Évolution' -eq (Warn '-5 %') -and $cmp[4].'Évolution' -eq (OK '-1'))
$fichierHist = Get-ChildItem $DossRap -Filter 'historique-*.jsonl' | Select-Object -First 1
$vieux = [IO.File]::ReadAllText($fichierHist.FullName) -replace '"Jour":"[^"]+"', '"Jour":"2026-01-02"'
[IO.File]::WriteAllText($fichierHist.FullName, $vieux)
Scan-Tout
Verifier 'evolution affichee' (@($script:Pages[$P_Accueil] | Where-Object { $_.Titre -like '*depuis le 02/01/2026' }).Count -eq 1)
Scan-Tout
Verifier 'une mesure par jour' ([IO.File]::ReadAllLines($fichierHist.FullName).Count -eq 2)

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

Demarrer-Stress 60; foreach ($n in 1..12) { Suivre-Stress }; $script:Stress.Fin = [DateTime]::UtcNow; Suivre-Stress
Verifier 'temperature qui ne bouge pas : test non valable' (@($script:Pages[$P_Outils] | Where-Object { $_.Titre -like '*refroidissement' })[0].Data[2].'Résultat' -like '⚠ Test non valable*')

Bloc-Outils 'Résultat du test de refroidissement' @(Ligne-Etat 'Verdict' 'OK' 'Très bon'); $script:Alertes.Clear(); Alerte 'orange' 'Disque lent : 40 Mo/s en lecture.'; Garder-Tests
$gp = $script:Pages[$P_Outils]; $script:Pages[$P_Outils] = New-Object System.Collections.ArrayList; $script:Alertes.Clear(); Reprendre-Tests
Verifier 'les resultats des tests survivent a une nouvelle analyse' (@($script:Pages[$P_Outils]).Count -ge 1 -and @($script:Pages[$P_Outils])[-1].Data[0].'Résultat' -eq '✔ Très bon' -and $script:Alertes.Count -eq 1)
$script:Pages[$P_Outils] = $gp; $script:Alertes.Clear()

# ---- Connexion
$ok = Demarrer-Fond 'Mesurer-Connexion' { param($rows) Bloc-Outils 'Résultat du test de connexion' $rows }
Verifier 'un seul travail a la fois' ($ok -and -not (Demarrer-Fond '1' { }))
[void](Attendre)
Verifier 'test de connexion : 3 lignes' (@($script:Pages[$P_Outils] | Where-Object { $_.Titre -like '*connexion' })[0].Data.Count -ge 3)

# ---- Disque
$script:MesureD = $null
[void](Demarrer-Fond "Mesurer-Disque '$tmp'" { param($m) $script:MesureD = $m; Finir-Disque $m })
[void](Attendre)
Verifier "disque : $([int]$script:MesureD.Lecture) / $([int]$script:MesureD.Ecriture) / $([math]::Round($script:MesureD.Petits, 1)) Mo/s $($script:MesureD.Erreur)" ($script:MesureD.Lecture -gt 1 -and $script:MesureD.Ecriture -gt 1 -and $script:MesureD.Petits -gt 0)
Verifier 'fichier temporaire efface' (-not @(Get-ChildItem $tmp -Filter 'diagnostic-pc-*.tmp').Count)
Verifier 'verdict disque' ((Juger-Disque @{ Lecture = 40; Ecriture = 30; Petits = 0.5 })[-1].'Résultat' -eq '⚠ Lent' -and (Juger-Disque @{ Lecture = 3000; Ecriture = 1; Petits = 1 })[-1].'Résultat' -like '✔*NVMe*')

# ---- Carte graphique (fausses mesures)
$script:tg = 60.0; $script:chg = 99.0
function Temp-Gpu { $script:tg }
function Charge-Gpu { $script:chg }
function Verdict-Gpu { @($script:Pages[$P_Outils] | Where-Object { $_.Titre -like '*graphique' })[0].Data[-2].'Résultat' }
Demarrer-TestGpu 2; $script:TestGpu.Fin = [DateTime]::UtcNow.AddSeconds(2)
Verifier 'fichier pour la page GPU' ([IO.File]::ReadAllText((Join-Path $DossRap 'gpu-etat.js')) -match '^recevoir\(\{.*"fini":false.*\}\);$')
Start-Sleep -Milliseconds 1300; $script:tg = 72.0; Suivre-TestGpu; Start-Sleep 1; Suivre-TestGpu
Verifier 'GPU : tres bon' ((Verdict-Gpu) -eq '✔ Très bon')
$script:chg = 5.0; Demarrer-TestGpu 2; $script:TestGpu.Fin = [DateTime]::UtcNow; Suivre-TestGpu
Verifier 'GPU : pas assez travaille' ((Verdict-Gpu) -like '⚠ Test non valable*')
$script:chg = 99.0; Demarrer-TestGpu 60; $script:tg = 89.0; Suivre-TestGpu
Verifier 'GPU : arret a 88' (-not $script:TestGpu -and (Verdict-Gpu) -like '✖*' -and [IO.File]::ReadAllText((Join-Path $DossRap 'gpu-etat.js')) -match '"fini":true')
Retirer-Alerte 'Carte graphique * chaude*'; $script:tg = 55.0
Verifier 'test de connexion' (@($script:Pages[$P_Outils] | Where-Object { $_.Titre -like '*connexion' }).Count -eq 1)

# ---- Courbe : PowerShell 5.1 arrondissait chaque point a 0 ou 100 %
$script:Hist.Clear(); foreach ($i in 0..20) { [void]$script:Hist.Add(@{ Cpu = 40 + $i; Gpu = 50; Load = 30; Fan = 900 }) }
$script:Canvas = New-Object Windows.Controls.Canvas; $script:Canvas.Width = 860; $script:Canvas.Height = 180; Dessiner-Courbe
$hauteurs = @($script:Canvas.Children | Where-Object { $_ -is [Windows.Shapes.Polyline] } | ForEach-Object { $_.Points } | ForEach-Object { [math]::Round($_.Y, 1) } | Select-Object -Unique)
Verifier "la courbe suit les valeurs ($($hauteurs.Count) hauteurs)" ($hauteurs.Count -gt 15)
$script:Canvas = $null; $script:Hist.Clear()

# ---- Resume et themes
$res = Texte-Resume
Verifier 'resume sans nom du PC' ($res -match 'Processeur' -and $res.IndexOf($env:COMPUTERNAME, [StringComparison]::OrdinalIgnoreCase) -lt 0)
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
# Images de la page d'accueil du projet, avec un PC d'exemple
if ($env:DIAG_CAPTURES) {
    Changer-Reglage 'Theme' 'sombre'; Changer-Reglage 'Couleur' 'noir'
    [Threading.Thread]::CurrentThread.CurrentCulture = 'fr-FR'; $script:MsgSecurite = ''
    function Exemple($nom, $type, $capteurs) {
        $l = foreach ($cap in $capteurs) {
            $p = @{ Name = $cap[1]; SensorType = $cap[0]; Value = [double]$cap[2]; Min = [double]$cap[3]; Max = [double]$cap[4]; Identifier = "/$type/$($cap[0])/$($cap[1])"; Control = $null }
            if ($cap[0] -eq 'Control') { $p.Control = [pscustomobject]@{ MinSoftwareValue = 0; MaxSoftwareValue = 100; ControlMode = 'Default'; SoftwareValue = 0 } }
            [pscustomobject]$p
        }
        $h = New-Object psobject -Property @{ Name = $nom; HardwareType = $type; SubHardware = @(); Sensors = @($l) }
        $h | Add-Member ScriptMethod Update { }; $h
    }
    $script:PC = [pscustomobject]@{ Hardware = @(
        (Exemple 'Processeur' 'Cpu' @(@('Temperature', 'CPU Package', 58, 34, 71), @('Load', 'CPU Total', 27, 2, 88))),
        (Exemple 'Carte graphique' 'GpuNvidia' @(@('Temperature', 'GPU Core', 54, 36, 67), @('Fan', 'GPU Fan', 1240, 0, 1580))),
        (Exemple 'Carte mère' 'SuperIO' @(@('Fan', 'CPU Fan', 1180, 720, 1490), @('Fan', 'Boîtier avant', 860, 610, 1050), @('Fan', 'Boîtier arrière', 790, 580, 990), @('Control', 'CPU Fan', 52, 30, 78), @('Control', 'Boîtier avant', 45, 30, 60)))
    ) }
    [void](Lire-Capteurs); $script:fausse = 58.0; $script:tg = 54.0; $script:Portable = $false
    $script:Hist.Clear()
    foreach ($i in 0..199) {
        $ch = 26 + 13 * [math]::Sin($i / 17) + 7 * [math]::Sin($i / 5.3); if ($i -gt 90 -and $i -lt 140) { $ch += 42 * [math]::Sin(($i - 90) / 50 * [math]::PI) }
        [void]$script:Hist.Add(@{ Load = $ch; Cpu = 46 + 0.32 * $ch + 3 * [math]::Sin($i / 29); Gpu = 48 + 6 * [math]::Sin($i / 41); Fan = 900 + 9 * $ch })
    }
    $TxtPc.Text = "PC d'exemple"
    $script:Alertes.Clear(); Alerte 'orange' '8 pilote(s) manquant(s) ou en erreur : chipset, Wi-Fi, Bluetooth.'
    $script:Pages[$P_Accueil].Clear()
    TabB $P_Accueil '💡 Réglages à améliorer (rien de cassé)' @([pscustomobject]@{ 'Réglage' = 'RAM à 4800 MT/s au lieu de 6400'; 'C''est quoi ?' = 'D''après sa référence, ta RAM peut aller plus vite. Certains jeux y gagnent un peu de fluidité.'; 'Que faire ?' = 'Dans le BIOS, active EXPO (AMD) ou XMP (Intel). Si le PC devient instable, remets comme avant.' })
    TabB $P_Accueil '📈 Évolution depuis le 12/11/2026' (Comparer-Mesures ('{"Batterie":91,"Libre":17,"Usure":[{"Nom":"SSD","Val":3}],"Plantages":2,"Alertes":2}' | ConvertFrom-Json) ('{"Batterie":90,"Libre":16,"Usure":[{"Nom":"SSD","Val":3}],"Plantages":0,"Alertes":1}' | ConvertFrom-Json))
    $script:Pages[$P_Check].Clear()
    TabB $P_Check 'Contrôles automatiques' (Avec-Explication @(
        (Ligne-Etat 'Windows activé' 'OK' 'Oui'), (Ligne-Etat 'Antivirus' 'OK' 'Windows Defender'), (Ligne-Etat 'Pare-feu' 'OK' '3/3 profils actifs'),
        (Ligne-Etat 'Santé des disques' 'OK' 'Bonne sur tous les disques'), (Ligne-Etat 'Prédiction de panne (SMART)' 'OK' 'Aucune panne annoncée'),
        (Ligne-Etat 'Mémoire RAM' 'OK' '41 % utilisée'), (Ligne-Etat 'Espace libre (Windows)' 'OK' '22 % libre sur C:'), (Ligne-Etat 'Pilotes' 'Warn' '8 à installer ou à réparer'),
        (Ligne-Etat 'Plantages (30 jours)' 'OK' '0 relevé(s)'), (Ligne-Etat 'Mises à jour Windows' 'OK' 'Dernière le 15/12/2026'), (Ligne-Etat 'Wi-Fi / réseau' 'OK' 'Connecté à internet')))
    $gardes = $script:Pages[$P_Outils]; $script:Pages[$P_Outils] = New-Object System.Collections.ArrayList
    Verifier 'la courbe a ses donnees' ($script:Hist.Count -eq 200)
    foreach ($duo in @($P_Accueil, 'windows'), @($P_Live, 'windows-ventilos'), @($P_Check, 'windows-checklist'), @($P_Outils, 'windows-outils')) {
        $Menu.SelectedItem = $duo[0]; Afficher-Page $duo[0]; Statut 'Analyse terminée'; Capturer $duo[1]
    }
    $script:Pages[$P_Outils] = $gardes; $script:PC = $null; $script:Capt = @(); $script:Hist.Clear(); [Threading.Thread]::CurrentThread.CurrentCulture = 'en-US'
    Changer-Reglage 'Couleur' 'violet'
}
Verifier 'reglages enregistres' (([IO.File]::ReadAllText($FichierReglages) | ConvertFrom-Json).Couleur -eq 'violet')

# ---- Anglais : aucun mot francais ne doit rester a l'ecran
$script:Langue = 'en'; Charger-Langue
$fr = '[éèêàçùœÉÀ«]|\b(le|la|les|des|du|une|est|pas|sur|pour|avec|dans|aucune?|et|ou|ton|carte|disque|mise|processeur|libre|lancer|tester|ventilateurs?|erreurs?)\b'
$reste = New-Object Collections.Generic.HashSet[string]
$script:Alertes.Clear(); foreach ($x in 'Batterie usée : 45 % de sa capacité d''origine.', 'SSD X usé à 85 %.', 'Refroidissement insuffisant : 96 °C en plein effort.') { Alerte 'rouge' $x }
foreach ($p in $NomsPages) {
    Afficher-Page $p
    foreach ($x in Textes $Contenu) { if ($x.Text -match $fr -and $x.Text -notmatch 'Français|HWiNFO\\') { [void]$reste.Add($x.Text) } }
}
foreach ($x in Textes $Contenu) { }
Verifier "anglais complet $($reste -join ' || ')" (-not $reste.Count)
Verifier 'unites' ((T '12,5 Go') -eq '12,5 GB' -and (T 'Le test de la RAM') -and (T '⚠ À surveiller') -eq '⚠ Keep an eye on it')
$Menu.SelectedItem = $P_Outils; Afficher-Page $P_Outils; Capturer 'windows-outils-en'
$resEn = Texte-Resume
Verifier 'resume en anglais' ($resEn -match 'PC Diagnostic of' -and $resEn -notmatch $fr)
Exporter-Html
$htmlEn = [Net.WebUtility]::HtmlDecode([regex]::Replace([IO.File]::ReadAllText($script:DernierRapport), '<style>.*?</style>|<[^>]+>', "`n"))
$resteH = @($htmlEn -split "`n" | Where-Object { $_ -match $fr } | Select-Object -Unique)
Verifier "rapport anglais $($resteH -join ' || ')" (-not $resteH.Count)
$script:Langue = 'fr'; Charger-Langue

# ---- Export
$vraiDoss = $DossRap; $DossRap = 'Q:\absent'
Exporter-Html
Verifier "cle illisible : rapport enregistre ailleurs ($($script:DernierRapport))" ((Test-Path $script:DernierRapport) -and $script:DernierRapport -notlike 'Q:*')
Remove-Item $script:DernierRapport; $DossRap = $vraiDoss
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
