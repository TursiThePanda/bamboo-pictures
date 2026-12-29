# Problèmes et réponses

## Une nouvelle image manque

- Un dossier réseau est relu toutes les cinq minutes. Patientez un peu.
- Vérifiez si un filtre est actif. Le panneau l’indique sous le champ de recherche.
- Vérifiez **Inclure les sous-dossiers** dans le menu aux flèches.
- Si la recherche automatique est désactivée dans Réglages > Dossiers, utilisez **Rechercher de nouvelles images**.

## Un dossier est gris

Son disque ou disque réseau n’est pas connecté. L’app garde ses images, étoiles et albums et les montre de nouveau à son retour.

## Une image a une mauvaise date

Quand un fichier n’a pas de date de l’appareil photo, l’app prend la date du fichier. Les détails indiquent alors « Date du fichier ».

## Illisible

Le fichier est endommagé ou dans un format inconnu de l’app. Les formats sont dans [Fichiers et corbeille](files.md).

## Où est la bibliothèque

- Mac : `~/Library/Application Support/Bamboo Pictures`
- Linux : `~/.local/share/bamboo-pictures`
- Windows : `%APPDATA%\bamboo-pictures`

Sauvegardez ce dossier pour garder vos étoiles et vos albums. Le fichier `albums.json` les contient sous forme de texte lisible. À côté se trouvent des copies des dix derniers jours avec des changements : `albums-<date>.json`.
