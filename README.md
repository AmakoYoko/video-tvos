# Video pour Apple TV

Appli tvOS (SwiftUI) de [video.lamas.one](https://video.lamas.one) : YouTube perso façon Apple TV.
**Interface pilotée par le serveur** : onglets, rangées, ordre et contenus viennent de `/api/tv/*` (mise en page modifiable
dans `data/tv-layout.json` sur le serveur, sans réinstaller l'appli). L'appli ne contient que les briques d'affichage.

- Lecture : lecteur Apple natif (`AVPlayerViewController`) sur des listes HLS fabriquées par le serveur à partir des flux
  YouTube, sans réencodage (1080p H.264 max : l'Apple TV ne décode ni VP9 ni AV1), chapitres dans la barre de lecture,
  langues audio, reprise et positions partagées avec le site et l'iPhone, enchaînement automatique.
- Connexion : QR code à scanner avec l'iPhone (Lamas ID), session conservée.
- Télécommande : la PWA Video pilote l'Apple TV (canal `/api/live`).

Code : `Sources/` (Core : API, modèles, état, canal en direct ; UI : composants, écrans, lecteur). Icône : `Resources/icon/*.svg`
(calques tvOS générés dans `Resources/Assets.xcassets`). Compilation de contrôle sur GitHub Actions à chaque poussée.

Installation sur l'Apple TV (compte Apple gratuit, renouvelée tous les 4 jours depuis le Mac) : voir `renew/`.
