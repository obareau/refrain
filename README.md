# Refrain

Lecteur M4A natif pour macOS 13+, avec paroles, tags et renommage, pensé pour les exports Suno.

![Refrain en lecture, paroles affichées](docs/screenshot.png)

À construire soi-même, avec les seuls Command Line Tools d'Apple (pas besoin de Xcode) :

    bash build_app.sh --install    # → ~/Applications/Refrain.app

- **Dossiers** : la racine choisie (par défaut `~/Downloads/RECUP SUNO`), un sous-dossier par ligne.
- **Paroles** : section « Lyrics » de `X.m4a.txt` ; les doublons `X (1).m4a` vont avec `X.m4a (1).txt`.
- **Tags** : genre, voix et tempo tirés du style Suno. Le vocabulaire est dans `Sources/Refrain/Tags.swift`.
- **Renommer** (⌘R) : le morceau et son texte ensemble, sans jamais écraser un fichier. ⌥⌘Z annule.
- Espace : lecture / pause. ⌘← ⌘→ : précédent / suivant.

Tests : `Refrain --scan <dossier>` lit seulement ; `Refrain --selftest <copie>` renomme, à lancer sur une copie.

## Licence

MIT, voir [LICENSE](LICENSE).
