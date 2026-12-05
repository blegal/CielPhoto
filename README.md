# Ciel Photo

Application macOS (SwiftUI, macOS 14+) pour trouver où et quand photographier le ciel nocturne.

- **À gauche** : la Lune telle qu'on la voit depuis le lieu choisi (phase, éclairement, orientation zénith en haut),
  lever et coucher de la Lune avec azimut, coucher du Soleil, nuit astronomique, frise de la nuit à venir
  (crépuscule, Lune levée, indice photo heure par heure), prochaines phases et meilleurs créneaux des 3 nuits.
- **À droite** : carte MapKit sombre avec, au choix, le masque nuageux Meteosat en temps réel, la prévision
  de couverture nuageuse ou l'indice photo sur 48 h, et en option le radar de pluie. Un clic choisit le lieu.

## Données (sans clé)

| Source | Usage |
| --- | --- |
| EUMETSAT View (WMS `msg_fes:clm`) | masque nuageux Meteosat, toutes les 15 min |
| RainViewer | radar de précipitations (zoom natif ≤ 7, agrandi au-delà) |
| Open-Meteo | couverture nuageuse basse / moyenne / haute / totale, horaire |

Chaque point de la grille Open-Meteo compte comme un appel (600 par minute, 10 000 par jour) :
la grille fait 12 × 9 points et n'est rechargée qu'au plus une fois par minute.

## Indice photo

`100 × ciel dégagé × obscurité × gêne lunaire`, où le ciel dégagé est le plus pessimiste entre
les couches (bas > moyens > hauts) et la couverture totale (les modèles combinés d'Open-Meteo sont parfois incohérents).

## Construction

```sh
./build.sh            # build/CielPhoto.app, signé « Local Code Signing » (sinon ad hoc)
./build.sh --install  # copie aussi dans ~/Applications
```

Le certificat local se crée une fois avec `Tools/make-local-cert.sh`.

## Sobriété

- Fenêtre masquée : plus aucun calcul ni accès réseau ; après une minute, la carte MapKit est détruite
  (≈ 480 Mo → ≈ 110 Mo) et recréée à l'identique au retour.
- Les repères sont dessinés dans une couche : sur macOS, la moindre vue d'annotation MapKit fait redessiner
  la carte en continu (≈ 5 % de CPU fenêtre immobile).
- Caches de tuiles bornés (160 tuiles, 12 Mo), requêtes simultanées regroupées.
- `CIEL_LOG=1` affiche créneaux et grilles sur la sortie d'erreur (`open --env CIEL_LOG=1 --stderr log build/CielPhoto.app`).

## Crédits

Application écrite par Bertrand Le Gal avec l'aide de Claude (Anthropic), via Claude Code.
