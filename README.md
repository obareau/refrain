# Refrain

Lecteur M4A natif pour macOS 13+, avec paroles, tags et renommage, pensé pour les exports Suno.

![Refrain en lecture, paroles affichées](docs/screenshot.png)

## Installer

**[Dernière version](https://github.com/obareau/refrain/releases/latest)** : décompresser le zip et glisser **Refrain.app** dans Applications. Universelle, Apple Silicon et Intel.

L'app est signée « ad hoc », sans notarisation Apple : macOS bloque la première ouverture. Essayer de l'ouvrir une fois, puis aller dans Réglages Système → Confidentialité et sécurité → **Ouvrir quand même**. Sous macOS 13 et 14, clic droit → **Ouvrir** suffit.

Ou la construire soi-même, avec les seuls Command Line Tools d'Apple (pas besoin de Xcode) :

    bash build_app.sh --install    # → ~/Applications/Refrain.app

## Utiliser

- **Dossiers** : la racine choisie (par défaut `~/Downloads/RECUP SUNO`), un sous-dossier par ligne.
- **Ranger** : glisser un ou plusieurs morceaux vers un dossier, chacun part avec son texte. Un nom déjà pris est numéroté, jamais écrasé. Depuis le Finder, les morceaux sont copiés.
- **Créer, supprimer un dossier** : la suppression annonce le contenu, demande confirmation et passe par la corbeille.
- **Paroles** : section « Lyrics » de `X.m4a.txt` ; les doublons `X (1).m4a` vont avec `X.m4a (1).txt`.
- **Tags** : genre, voix et tempo tirés du style Suno. Le vocabulaire est dans `Sources/Refrain/Tags.swift`.
- **Renommer** (⌘R) : le morceau et son texte ensemble, sans jamais écraser un fichier. ⌥⌘Z annule.
- Espace : lecture / pause. ⌘← ⌘→ : précédent / suivant.

Tests : `Refrain --scan <dossier>` lit seulement ; `Refrain --selftest <copie>` renomme, à lancer sur une copie.

## Licence

MIT, voir [LICENSE](LICENSE).
