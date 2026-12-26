<p align="center">
<picture>
  <source media="(max-width: 640px)" srcset="images/banniere-mobile.png">
  <img src="images/banniere.png" alt="Diagnostic PC : la santé de ton PC, vérifiée depuis une clé USB. Windows et Linux, gratuit, sans compte.">
</picture>
</p>

<p align="center">
  <a href="https://github.com/NanaB007/diagnostic-pc/archive/refs/heads/main.zip"><img src="images/bouton-telecharger.png" height="46" alt="Télécharger le ZIP"></a>&nbsp;
  <a href="CHANGELOG.md"><img src="images/bouton-nouveautes.png" height="46" alt="Nouveautés de la version 10.3"></a>&nbsp;
  <a href="#english"><img src="images/bouton-english.png" height="46" alt="English guide"></a>
</p>

Ton PC chauffe, rame ou plante ? Lance l'appli : elle te dit **ce qui ne va pas**, **ce que ça veut dire** et **quoi faire**, avec des mots simples. En français ou en anglais.

<picture>
  <source media="(max-width: 640px)" srcset="images/guide-mobile.png">
  <img src="images/guide.png" alt="La vue d'ensemble expliquée : 1. les chiffres en direct, 2. le bilan en une phrase, 3. c'est quoi et que faire, 4. le bouton utile, 5. ce qui peut aller mieux">
</picture>

## Lancer l'appli

<picture>
  <source media="(max-width: 640px)" srcset="images/etapes-mobile.png">
  <img src="images/etapes.png" alt="Sous Windows : 1. télécharge et extrais le ZIP, 2. double-clique sur LANCER-DIAGNOSTIC.bat, 3. réponds Oui">
</picture>

**Windows 10 et 11** : [télécharge le ZIP](https://github.com/NanaB007/diagnostic-pc/archive/refs/heads/main.zip), extrais-le, double-clique sur `LANCER-DIAGNOSTIC.bat`, puis réponds **Oui**. [Mode d'emploi](LISEZ-MOI.txt)

<details>
<summary><b>Sous Linux (Ubuntu, Wubuntu, Mint, Debian)</b></summary>

1. Télécharge et extrais le même fichier ZIP.
2. Ouvre un terminal, écris `bash` puis un espace, et **glisse le fichier `linux/LANCER-DIAGNOSTIC.sh`** dedans.
3. Appuie sur Entrée, puis tape ton mot de passe. L'appli s'ouvre dans le navigateur.

[Mode d'emploi Linux](linux/LISEZ-MOI-LINUX.txt)

</details>

## En images

| Températures et ventilateurs en direct | La checklist |
|:---:|:---:|
| <img src="images/windows-ventilos.png" alt="Page Ventilos et températures, avec la courbe en direct"> | <img src="images/windows-checklist.png" alt="Page Checklist, chaque contrôle avec son résultat"> |
| **Les tests** : processeur, carte graphique, disque, connexion | **La version Linux** |
| <img src="images/windows-outils.png" alt="Page Outils et réglages, avec les tests"> | <img src="images/linux.png" alt="Version Linux, page En direct"> |
| **Les pilotes** : quelle pièce, quel problème, que faire | **La checklist Linux** : les problèmes d'abord |
| <img src="images/windows-pilotes.png" alt="Page Périphériques, pilotes à réparer et solutions"> | <img src="images/linux-checklist.png" alt="Checklist Linux, les problèmes en premier"> |

*Vraies captures de l'appli, avec un PC d'exemple.*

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

## Tes données restent chez toi

L'analyse, l'historique et les rapports restent sur ton PC ou ta clé. L'appli ne va sur Internet qu'avec ton accord.

**Avant de partager un rapport**, choisis la version « à partager », puis **relis-la** : elle cache beaucoup de choses, mais elle peut en oublier. Le rapport complet contient des infos privées, comme les numéros de série.

<details>
<summary><b>Tout le détail sur la sécurité</b></summary>

- **Test de connexion** : seulement si tu cliques, l'appli envoie quelques pings à ta box et à 1.1.1.1, et cherche l'adresse de wikipedia.org.
- **Recherche de pilotes** : seulement si tu cliques, l'appli ouvre une recherche Google avec le modèle du PC ou de la carte mère.
- **Pourquoi les droits administrateur ?** Pour lire la santé des disques, les capteurs et l'état du système.
- **Windows** : pour les capteurs, l'appli propose de télécharger [LibreHardwareMonitor](https://github.com/LibreHardwareMonitor/LibreHardwareMonitor) et le pilote [PawnIO](https://pawnio.eu/), toujours avec ton accord.
- **Le module de capteurs est vérifié** : une seule version est acceptée, et un fichier modifié est refusé.

</details>

## Aider le projet

Un bug, une idée, un PC mal reconnu ? [Ouvre une issue](https://github.com/NanaB007/diagnostic-pc/issues) avec le modèle du PC et le **résumé à copier**. Une issue est publique : n'y mets un rapport « à partager » qu'après l'avoir relu. Les corrections de code sont aussi les bienvenues.

<details>
<summary><b>Traduire l'appli ou lancer les tests</b></summary>

**Ajouter une langue :** les textes traduits sont dans [`langues/en.json`](langues/en.json). C'est le bon point de départ pour une nouvelle langue.

Lancer les tests : `python3 -m unittest discover -s tests` sous Linux, `powershell -STA -ExecutionPolicy Bypass -File tests\test_windows.ps1` sous Windows.

</details>

## English

**Check a PC's health from a USB stick, on Windows or Linux.** Free and open source, in English and French. The app follows your system language, and you can change it in *Tools & settings*.

- Hardware details, live temperatures and fan speeds, disk health, battery wear, and plain advice for each problem.
- Processor test (stops at 95 °C), graphics card test (stops at 88 °C), disk speed test, connection test, and history between scans.
- HTML report, with a version that hides serial numbers, network addresses and the PC name. Read it again before you share it.
- Your data stays on your PC. The optional connection test only pings your router and 1.1.1.1 and looks up wikipedia.org.

**Windows 10/11:** [download the ZIP](https://github.com/NanaB007/diagnostic-pc/archive/refs/heads/main.zip), extract it and run `LANCER-DIAGNOSTIC.bat`.
**Linux:** run `bash linux/LANCER-DIAGNOSTIC.sh`.
**Full guide:** [READ-ME.txt](READ-ME.txt).

Created by [NanaB007](https://github.com/NanaB007), with code written with the help of Claude. Bug reports, translations and pull requests are welcome.

## Auteur

**[NanaB007](https://github.com/NanaB007)**, créateur du projet : idée, choix et tests sur de vrais PC. Code écrit avec l'aide de Claude. [Tous les crédits](AUTEURS.md)

## Licence

[MIT](LICENSE) © 2026 NanaB007. Tu peux utiliser, modifier et partager ce projet en gardant cette mention.

<p align="center">
  <a href="https://github.com/NanaB007/diagnostic-pc/actions/workflows/tests.yml"><img src="https://github.com/NanaB007/diagnostic-pc/actions/workflows/tests.yml/badge.svg" alt="Tests"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/licence-MIT-black" alt="Licence MIT"></a>
</p>
