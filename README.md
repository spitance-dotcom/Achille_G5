# Boomer

Assistant de dépannage local pour postes Windows 11 : il guide l'opérateur pour les petites pannes (souris débranchée, écran dupliqué, clavier en QWERTY, Outlook hors connexion…) et évite de déplacer un technicien.

## Deux versions

| Version | Fichier | Usage |
|---|---|---|
| Mobile (iPhone) | `index.html` | Application téléphone : scanner un message, l'expliquer à la voix, glisser l'appareil en panne, registre des incidents exportable en CSV |
| Poste Windows | `poste/index.html` | Fichier HTML local à ouvrir dans Edge, sans connexion ni droits administrateur |

## Fonctions de la version mobile

| Onglet | Ce que fait l'opérateur |
|---|---|
| Signaler | Ouvre l'appareil photo sur le message d'erreur, ou explique le problème à la voix |
| Appareils | Glisse l'appareil en panne sur Boomer, ou cherche par mots-clés |
| Fiche | Coche les étapes, puis glisse la pastille vers « Résolu » ou « Pas résolu » |
| Registre | Unité et poste saisis une fois ; historique, taux de résolution, export CSV, fiche technicien |

Sur iPhone : ouvrir la page dans Safari, puis Partager > Sur l'écran d'accueil.

## Limites connues

- La lecture automatique du texte photographié n'est pas encore branchée : l'opérateur tape le texte lu. Un vrai scan en direct demandera une application iPhone native.
- La dictée dépend du navigateur ; à défaut, utiliser le micro du clavier iPhone.
- Le registre reste sur le téléphone (stockage local) ; il remonte au service informatique par export CSV.
- Base : 56 incidents. Les marches à suivre marquées « à valider » doivent être vérifiées sur les postes réels avant déploiement.
