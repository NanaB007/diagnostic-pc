# Nouveautés

## Windows 10.3 et Linux 3.3 (26 décembre 2026)

**Windows**

- Page Périphériques : les pilotes en erreur passent avant les boutons de réparation.
- Traduction anglaise de la RAM corrigée.
- Nouvel essai automatique qui imite un vrai PC à problèmes (pilotes manquants, RAM et écran bridés, Linux à côté).

**Linux** : la version rattrape celle de Windows.

- Checklist : les problèmes passent en premier, avec la solution et un bouton « Voir le détail ».
- Réglages à améliorer : RAM plus lente que prévu (EXPO / XMP).
- Windows à côté (double démarrage) : sa place est reconnue, avec un avertissement avant de formater.
- Appareils sans pilote : l'appli dit ce que c'est et quoi faire.
- Écrans : modèle et fréquence maximale.
- Résultats des tests gardés 7 jours, avec leur date.

## Windows 10.2 et Linux 3.2 (26 décembre 2026)

Version faite après le premier test sur un vrai PC.

- **Chaque problème est expliqué** : c'est quoi, que faire, et sous Windows un bouton qui ouvre le bon réglage ou le détail.
- **Checklist** : une phrase simple explique à quoi sert chaque contrôle.
- **Pilotes** (Windows) : l'appli dit quelle pièce est touchée (chipset, Wi-Fi, Bluetooth…), sa marque et la solution, au lieu d'un « Code 28 ».
- **Réglages à améliorer** (Windows) : RAM plus lente que prévu (EXPO / XMP) et écran sous sa fréquence maximale.
- **Double démarrage** (Windows) : la place prise par Linux est reconnue, avec un avertissement avant de toucher à Secure Boot.
- **Résultats des tests gardés 7 jours** (Windows), même si on relance l'analyse ou l'appli.
- Corrigé : les limites de la RAM (55 °C, 85 °C) s'affichaient comme des températures, et une clé USB montrait une usure de 0 %.

## Windows 10.1 et Linux 3.1 (26 décembre 2026)

Version de sécurité et de fiabilité, après une relecture critique complète du code.

### Sécurité
- Corrigé : sur les PC Intel, l'arrêt automatique suivait la température **moyenne** des cœurs. Il suit maintenant le point le plus chaud.
- Corrigé : avec deux cartes graphiques, l'appli pouvait surveiller la mauvaise.
- Corrigé : un seul capteur en panne coupait la sécurité des ventilateurs.
- Réglage des ventilateurs : minimum 30 %, retour en automatique à la mise en veille, si une température n'est plus lue ou si elle reste bloquée. Après un plantage, l'appli demande de redémarrer le PC.
- Module de capteurs : version fixe, et refusée si le fichier a été modifié.
- Linux : fermer le terminal n'interrompt plus l'installation d'un pilote.

### Bilan plus honnête
- « Bon état » ne s'affiche plus si l'analyse a échoué ou si un contrôle important n'a pas pu être fait : c'est « Analyse incomplète ».
- Le bilan et la checklist disent maintenant la même chose. Antivirus désactivé et pare-feu désactivé sont signalés.
- L'alerte de panne dit **quel** disque est touché.
- Moins de fausses alertes : point chaud de la carte graphique, appareils désactivés exprès, petite baisse d'espace libre.
- Les tests sont « non valables » si le processeur n'a pas travaillé ou si le capteur est bloqué.

### Le reste
- Corrigé (Windows) : la courbe en direct sautait de 0 à 100 au lieu de suivre les températures.
- Rapport à partager : cache aussi les adresses IPv6, les dossiers personnels, les appareils Bluetooth et le nom des disques.
- Si la clé est pleine, protégée ou débranchée, le rapport est enregistré ailleurs, ou l'erreur s'affiche.
- Windows : l'installation des capteurs se fait en arrière-plan, et une analyse bloquée peut être passée.
- Lanceur Windows : message clair si le ZIP n'est pas extrait, et marche avec une apostrophe dans le dossier.
- Le bouton choisi au clavier est bien visible.

## Windows 10.0 et Linux 3.0 (26 décembre 2026)

- **Anglais** : l'appli, les rapports et le résumé existent en français et en anglais. La langue suit celle du PC, ou se choisit dans les réglages.
- **Test du disque** : vitesse de lecture, d'écriture et des petits fichiers, avec un verdict.
- **Test de la carte graphique** : une minute à fond dans le navigateur, arrêt automatique à 88 °C.
- **Windows plus fluide** : l'analyse et les tests tournent en arrière-plan, la fenêtre ne se fige plus.

## Windows 9.0 et Linux 2.0 (26 décembre 2026)

### Nouveau, sur Windows et Linux
- **Bilan clair** : Bon état, À surveiller ou Problème à régler, avec « Que faire » pour chaque point.
- **Évolution** : compare avec la dernière analyse faite un autre jour (batterie, disques, espace libre).
- **Test de refroidissement** : une minute à fond, arrêt automatique à 95 °C.
- **Test de connexion** : dit si le souci vient du Wi-Fi, de la box ou d'internet.
- **Résumé à copier** : un texte court à coller sur Discord, sans nom du PC.
- **Apparence** : noir et blanc, thème sombre, clair ou comme le PC, bleu ou violet au choix.

## Windows 8.0 et Linux 1.1 (26 décembre 2026)

### Windows
- Corrigé : dans les tableaux, une couleur se perdait et le texte pouvait devenir invisible.
- Corrigé : une batterie ou un signal Wi-Fi à 100 % s'affichait en rouge.
- Corrigé : un seul plantage pouvait être compté 3 fois et déclencher une fausse alerte.
- Corrigé : « Connecté à internet » s'affichait même quand la box n'avait pas internet.
- Sécurité : les ventilateurs repassent en automatique pendant une analyse, et si la température du processeur n'est plus lue.
- Sécurité : la signature de l'installateur PawnIO est vérifiée avant de le lancer.
- Nouveau : rapport « à partager », sans numéros de série, adresses réseau ni nom du PC.

### Linux
- Corrigé : sur Ubuntu, l'appli pouvait refuser de démarrer avec le mot de passe administrateur.
- Corrigé : l'appli pouvait rester ouverte en administrateur après la fermeture du terminal.
- Corrigé : la charge du processeur était faussée quand la checklist se mettait à jour.
- Corrigé : fausse alerte de ventilateur quand une prise de la carte mère est vide.
- Corrigé : l'alerte de chaleur restait affichée une fois le PC refroidi.
- Corrigé : « Tout est OK » s'affichait parfois alors que la vérification était impossible.
- Sécurité : impossible de quitter pendant l'installation d'un pilote.
- Nouveau : signes d'usure des disques (secteurs abîmés, SSD en fin de vie).
- Nouveau : rapport « à partager », sans nom du PC, adresses ni nom du Wi-Fi.
