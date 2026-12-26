<p align="center"><img src="images/banniere.png" alt="Diagnostic PC : la santé de ton PC, vérifiée depuis une clé USB. Windows et Linux, gratuit, sans compte."></p>

<p align="center">
  <a href="https://github.com/NanaB007/diagnostic-pc/archive/refs/heads/main.zip"><img src="https://img.shields.io/badge/T%C3%A9l%C3%A9charger-ZIP-white?style=for-the-badge&labelColor=09090b" alt="Télécharger le ZIP"></a>
  <a href="CHANGELOG.md"><img src="https://img.shields.io/badge/Nouveaut%C3%A9s-10.3-white?style=for-the-badge&labelColor=09090b" alt="Nouveautés de la version 10.2"></a>
  <a href="#english"><img src="https://img.shields.io/badge/English-guide-white?style=for-the-badge&labelColor=09090b" alt="English guide"></a>
</p>

<p align="center">
  <a href="https://github.com/NanaB007/diagnostic-pc/actions/workflows/tests.yml"><img src="https://github.com/NanaB007/diagnostic-pc/actions/workflows/tests.yml/badge.svg" alt="Tests"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/licence-MIT-black" alt="Licence MIT"></a>
</p>

Ton PC chauffe, rame ou plante ? Lance l'appli : elle te dit **ce qui ne va pas**, **ce que ça veut dire** et **quoi faire**, avec des mots simples. En français ou en anglais.

![La vue d'ensemble expliquée : 1. les chiffres en direct, 2. le bilan en une phrase, 3. c'est quoi et que faire, 4. le bouton utile, 5. ce qui peut aller mieux](images/guide.png)

## En images

| Températures et ventilateurs en direct | La checklist |
|:---:|:---:|
| <img src="images/windows-ventilos.png" alt="Page Ventilos et températures, avec la courbe en direct"> | <img src="images/windows-checklist.png" alt="Page Checklist, chaque contrôle avec son résultat"> |
| **Les tests** : processeur, carte graphique, disque, connexion | **La version Linux** |
| <img src="images/windows-outils.png" alt="Page Outils et réglages, avec les tests"> | <img src="images/linux.png" alt="Version Linux, page En direct"> |
| **Les pilotes** : quelle pièce, quel problème, que faire | **La checklist Linux** : les problèmes d'abord |
| <img src="images/windows-pilotes.png" alt="Page Périphériques, pilotes à réparer et solutions"> | <img src="images/linux-checklist.png" alt="Checklist Linux, les problèmes en premier"> |

*Vraies captures de l'appli, avec un PC d'exemple.*

## Lancer l'appli

### Windows 10 et 11

1. [Télécharge le fichier ZIP](https://github.com/NanaB007/diagnostic-pc/archive/refs/heads/main.zip) et **extrais-le** sur une clé USB ou dans un dossier.
2. Double-clique sur **`LANCER-DIAGNOSTIC.bat`**.
3. Réponds **Oui** quand Windows demande les droits administrateur.

### Linux (Ubuntu, Wubuntu, Mint, Debian)

1. Télécharge et extrais le même fichier ZIP.
2. Ouvre un terminal, écris `bash` puis un espace, et **glisse le fichier `linux/LANCER-DIAGNOSTIC.sh`** dedans.
3. Appuie sur Entrée, puis tape ton mot de passe. L'appli s'ouvre dans le navigateur.

Modes d'emploi complets : [Windows](LISEZ-MOI.txt) · [Linux](linux/LISEZ-MOI-LINUX.txt)

<details>
<summary><b>Windows ou Linux : les différences</b></summary>

| | Windows | Linux |
|---|:---:|:---:|
| Analyse complète et checklist | ✔ | ✔ |
| Températures et ventilateurs en direct | ✔ (module à installer) | ✔ |
| Régler la vitesse des ventilateurs (30 % minimum) | ✔ (surtout PC fixes) | non |
| Test du processeur (arrêt à 95 °C) | ✔ | ✔ |
| Test de la carte graphique (arrêt à 88 °C) | ✔ | ✔ si sa température est lisible |
| Test de vitesse du disque | ✔ | ✔ |
| Français et anglais | ✔ | ✔ |
| Test de connexion | ✔ | ✔ |
| Évolution dans le temps | ✔ | ✔ |
| Thème sombre ou clair | ✔ | ✔ |
| Aide pour les pilotes | ✔ Windows Update | ✔ ubuntu-drivers |
| Rapport à partager | ✔ | ✔ |

Beaucoup de PC portables ne transmettent pas la vitesse de leur ventilateur. L'appli te le dit quand c'est le cas.

</details>

## Sécurité et vie privée

- **Tes infos ne quittent pas ton PC** : l'analyse, l'historique et les rapports restent sur ton PC ou ta clé.
- **Test de connexion** : seulement si tu cliques, l'appli envoie quelques pings à ta box et à 1.1.1.1, et cherche l'adresse de wikipedia.org.
- **Recherche de pilotes** : seulement si tu cliques, l'appli ouvre une recherche Google avec le modèle du PC ou de la carte mère.
- **Pourquoi les droits administrateur ?** Pour lire la santé des disques, les capteurs et l'état du système.
- **Windows** : pour les capteurs, l'appli propose de télécharger [LibreHardwareMonitor](https://github.com/LibreHardwareMonitor/LibreHardwareMonitor) et le pilote [PawnIO](https://pawnio.eu/), toujours avec ton accord.
- **Le module de capteurs est vérifié** : une seule version est acceptée, et un fichier modifié est refusé.
- **Avant de partager un rapport**, choisis la version « à partager », puis **relis-la** : elle cache beaucoup de choses, mais elle peut en oublier. Le rapport complet contient des infos privées, comme les numéros de série.

## Aider le projet

Un bug, une idée, un PC mal reconnu ? [Ouvre une issue](https://github.com/NanaB007/diagnostic-pc/issues) avec le modèle du PC et le **résumé à copier**. Une issue est publique : n'y mets un rapport « à partager » qu'après l'avoir relu. Les corrections de code sont aussi les bienvenues.

**Ajouter une langue :** les textes traduits sont dans [`langues/en.json`](langues/en.json). C'est le bon point de départ pour une nouvelle langue.

Lancer les tests : `python3 -m unittest discover -s tests` sous Linux, `powershell -STA -ExecutionPolicy Bypass -File tests\test_windows.ps1` sous Windows.

## English

**Check a PC's health from a USB stick, on Windows or Linux.** Free and open source, in English and French. The app follows your system language, and you can change it in *Tools & settings*.

- Hardware details, live temperatures and fan speeds, disk health, battery wear, and plain advice for each problem.
- Processor test (stops at 95 °C), graphics card test (stops at 88 °C), disk speed test, connection test, and history between scans.
- HTML report, with a version that hides serial numbers, network addresses and the PC name. Read it again before you share it.
- Your data stays on your PC. The optional connection test only pings your router and 1.1.1.1 and looks up wikipedia.org.

**Windows 10/11:** [download the ZIP](https://github.com/NanaB007/diagnostic-pc/archive/refs/heads/main.zip), extract it and run `LANCER-DIAGNOSTIC.bat`.
**Linux:** run `bash linux/LANCER-DIAGNOSTIC.sh`.
**Full guide:** [READ-ME.txt](READ-ME.txt).

Bug reports, translations and pull requests are welcome.

## Licence

[MIT](LICENSE) © 2026 NanaB007. Tu peux utiliser, modifier et partager ce projet en gardant cette mention.
