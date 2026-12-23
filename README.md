# Refrain

Lecteur M4A natif pour macOS 13+, avec paroles, tags et renommage, pensé pour les exports Suno.

![Refrain en lecture : platine, vumètres, bac de disques et paroles](docs/screenshot.png)

## Installer

**[Dernière version](https://github.com/obareau/refrain/releases/latest)** : décompresser le zip et glisser **Refrain.app** dans Applications. Universelle, Apple Silicon et Intel.

L'app est signée « ad hoc », sans notarisation Apple : macOS bloque la première ouverture. Essayer de l'ouvrir une fois, puis aller dans Réglages Système → Confidentialité et sécurité → **Ouvrir quand même**. Sous macOS 13 et 14, clic droit → **Ouvrir** suffit.

Ou la construire soi-même, avec les seuls Command Line Tools d'Apple (pas besoin de Xcode) :

    bash build_app.sh --install    # → ~/Applications/Refrain.app

## Les objets

- **La platine** : chaque morceau est un 45 tours dont le sillon est gravé avec son vrai son. Le bras avance avec la lecture ; on pose l'aiguille où on veut, la sortir du disque met en pause. À côté du disque, le même sillon déroulé : clic ou glissé pour se déplacer.
- **Les vumètres** : gauche et droite du morceau, en crête, à l'instant exact de la lecture (avant le réglage de volume).
- **Les pochettes** : un motif tramé tiré du titre, toujours le même pour un titre donné. Celle du morceau en cours est orange, et vide : son disque est sur la platine. Cliquer la grande pochette le lance.
- **Le bac** : un set vu de face, une tranche par morceau, aussi large que le morceau est long. Clic pour choisir, double clic pour écouter.
- **La cassette** : la mixtape qui s'enregistre, sa bande passe d'un moyeu à l'autre à mesure de l'export. Son image part avec la mixtape.

![La cassette d'une mixtape](docs/cassette.png)

## Utiliser

- **Dossiers** : la racine choisie (par défaut `~/Downloads/RECUP SUNO`), un sous-dossier par ligne.
- **Ranger** : glisser un ou plusieurs morceaux vers un dossier, chacun part avec son texte. Un nom déjà pris est numéroté, jamais écrasé. Depuis le Finder, les morceaux sont copiés.
- **Créer, supprimer un dossier** : la suppression annonce le contenu, demande confirmation et passe par la corbeille.
- **Sets** (⌘N) : des listes ordonnées, sans déplacer les fichiers. Glisser des morceaux sur le set, puis les réordonner. Un set suit les morceaux renommés ou déplacés.
- **Mixtape** (⇧⌘M) : un set ou un dossier devient un zip prêt à envoyer : un seul fichier M4A, MP3 (320 kbit/s) ou FLAC, avec fondus enchaînés et volumes égalisés (−14 LUFS), l'image de la cassette comme visuel (à part, et en pochette dans le fichier audio), les paroles de tous les morceaux dans l'ordre de passage, et la tracklist minutée (`.txt` et `.cue`). À la fin, **Envoyer…** ouvre AirDrop, Mail ou Messages. L'automix mesure le vrai BPM de chaque morceau, peut les ranger par tempo, et cale les rythmes pendant les fondus quand les deux sont nets et à moins de 6 % d'écart (sinon, fondu simple). Pour fondre là où ça bat, il coupe jusqu'à 30 s d'intro ou de fin sans rythme ; l'option se décoche.
- **Pour Mixxx** (⌘E) : un dossier de FLAC numérotés et tagués, plus une playlist `.m3u8` dans l'ordre. Le BPM demandé à Suno va dans le commentaire ; Mixxx mesure le vrai.
- **Paroles** : section « Lyrics » de `X.m4a.txt` ; les doublons `X (1).m4a` vont avec `X.m4a (1).txt`.
- **Tags** : genre, voix et tempo tirés du style Suno. Le vocabulaire est dans `Sources/Refrain/Tags.swift`.
- **Étoiles** : une note de 1 à 5, en cliquant sous le titre, par clic droit ou avec ⌘1 à ⌘5 (⌘0 efface), sur un ou plusieurs morceaux. Au-dessus de la liste, les étoiles filtrent (« au moins 4 ») et **Tri ★** met les mieux notés en haut. La note suit le morceau renommé ou déplacé.
- **Renommer** (⌘R) : le morceau et son texte ensemble, sans jamais écraser un fichier. ⌥⌘Z annule.
- Espace : lecture / pause. ⌘← ⌘→ : précédent / suivant.

Tests : `bash scripts/check_design.sh` vérifie sillon, aiguilles et géométrie sans ouvrir l'app ; `Refrain --groove <morceau>` montre les niveaux lus ; `Refrain --scan <dossier>` lit seulement ; `Refrain --selftest <copie>` renomme, à lancer sur une copie. Pour essayer l'app sans toucher à ses réglages : `-root <copie> -setsFile <json> -exportFolder <dossier> -volume 0`.

Les sets sont dans `~/Library/Application Support/Refrain/sets.json`, les étoiles à côté dans `etoiles.json`.

## Licence

MIT, voir [LICENSE](LICENSE).

L'export MP3 utilise [LAME](https://lame.sourceforge.io) 3.100, sous licence LGPL, inclus sans modification dans [Sources/CLame](Sources/CLame).
