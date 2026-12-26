# Diagnostic PC

**Vérifie la santé d'un PC depuis une clé USB, sous Windows ou Linux.** Gratuit, en français et en anglais, sans compte.

[![Tests](https://github.com/NanaB007/diagnostic-pc/actions/workflows/tests.yml/badge.svg)](https://github.com/NanaB007/diagnostic-pc/actions/workflows/tests.yml)
[![Licence MIT](https://img.shields.io/badge/licence-MIT-black)](LICENSE)

[Télécharger](https://github.com/NanaB007/diagnostic-pc/archive/refs/heads/main.zip) · [Nouveautés](CHANGELOG.md) · [Signaler un problème](https://github.com/NanaB007/diagnostic-pc/issues) · [English](#english)

![La vue d'ensemble de la version Windows](images/windows.png)

*Version Windows, avec des données d'exemple.*

## À quoi ça sert

- **Trouver ce qui ne va pas** : un bilan clair, et **quoi faire** pour chaque problème.
- **Suivre l'évolution** : batterie, disques et espace libre, comparés à la dernière fois.
- **Tester** : le processeur et la carte graphique en plein effort, la vitesse du disque, et la connexion entre le PC, la box et internet.
- **Connaître le PC** : processeur, mémoire, carte graphique, disques, batterie, réseau.
- **Surveiller en direct** : températures, ventilateurs et charge, avec une courbe.
- **Demander de l'aide** : un résumé à coller sur Discord, ou un rapport complet, avec une version qui cache les infos privées.

![La checklist de la version Linux](images/checklist-linux.png)

*Version Linux, avec des données d'exemple.*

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

## Windows ou Linux : les différences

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

## Sécurité et vie privée

- **Tes infos ne quittent pas ton PC** : l'analyse, l'historique et les rapports restent sur ton PC ou ta clé.
- **Test de connexion** : seulement si tu cliques, l'appli envoie quelques pings à ta box et à 1.1.1.1, et cherche l'adresse de wikipedia.org.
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
