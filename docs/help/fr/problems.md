# Problèmes et réponses

## Une nouvelle image manque

- Un dossier réseau est relu toutes les cinq minutes. Patientez un peu.
- Vérifiez si un filtre est actif. Le panneau l’indique sous le champ de recherche.
- Vérifiez **Inclure les sous-dossiers** dans le menu aux flèches.
- Si la recherche automatique est désactivée dans Réglages > Dossiers, utilisez **Rechercher de nouvelles images**.
- Les fichiers SVG, ICO et ICNS n’apparaissent que sur le Mac, avec **Afficher les images vectorielles et les icônes** activé dans Réglages > Dossiers.

## Un dossier est gris

Son disque ou disque réseau n’est pas connecté. L’app garde ses images, étoiles et albums et les montre de nouveau à son retour.

## Une image a une mauvaise date

Quand un fichier n’a pas de date de l’appareil photo, l’app prend la date du fichier. Les détails indiquent alors « Date du fichier ».

## Illisible

Le fichier est endommagé ou dans un format inconnu de l’app. Les formats sont dans [Fichiers et corbeille](files.md).

## Une vidéo n’est pas lue

Le Mac ne sait pas lire tous les types de vidéos. Faites un clic droit, choisissez **Ouvrir dans une autre app** et essayez un autre lecteur.

## Où est la bibliothèque

- Mac : `~/Library/Application Support/Bamboo Pictures`
- Linux : `~/.local/share/bamboo-pictures`
- Windows : `%APPDATA%\bamboo-pictures`

Sauvegardez ce dossier pour garder vos étoiles et vos albums. Le fichier `albums.json` les contient sous forme de texte lisible. À côté se trouvent des copies des dix derniers jours avec des changements : `albums-<date>.json`.

## Place sur le disque et suppression de l’app

Sur Mac, Réglages > Stockage montre la place que prennent les miniatures et la bibliothèque. Elles se trouvent uniquement sur le disque de votre Mac. L’app prépare les miniatures à l’avance, dès qu’elle a lu les dossiers, pour que vous ne les attendiez pas ensuite. Les images que vous regardez passent d’abord, et en mode économie d’énergie elle attend. **Taille maximale du cache** fixe la place qu’elles peuvent prendre, de 500 Mo à 20 Go. La valeur par défaut est 2 Go, et 1 Go contient environ 10 000 miniatures. **Supprimer** efface les miniatures, et l’app les recrée quand il le faut.

**Retirer Bamboo Pictures…** au même endroit efface les miniatures et les réglages et met la bibliothèque et l’app à la corbeille. Si vous mettez seulement l’app à la corbeille, ses données restent sur le disque. Vos images et les fichiers `.bamboo` avec les modifications restent dans les deux cas. macOS garde un petit dossier vide dans `~/Library/Containers`, sans rien sur vos images.
