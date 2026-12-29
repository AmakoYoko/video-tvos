# Installer Video sur l'Apple TV (une seule fois, au Mac)

Le Mac doit avoir Xcode, connecté à ton compte Apple (le même que pour Music iOS).

1. **Outils** (Terminal) : `brew install xcodegen jq` (déjà faits si Music iOS est installée).
2. **Récupérer l'appli** : `git clone https://github.com/AmakoYoko/video-tvos.git ~/video-tvos`
3. **Appairer l'Apple TV avec le Mac** (même Wi-Fi) :
   - Apple TV : Réglages › Télécommandes et appareils › **Télécommande et appareils** (elle reste sur cet écran) ;
   - Mac : Xcode › Window › **Devices and Simulators** : l'Apple TV apparaît, clique **Pair**, tape le code affiché sur la TV.
4. **Réglages** : `cd ~/video-tvos/renew && cp renew.env.example renew.env`, puis remplir `renew.env` :
   - `TEAM_ID` : le même que dans `~/music/ios/renew/renew.env` ;
   - `DEVICE_ID` : identifiant de l'Apple TV donné par `xcrun devicectl list devices`.
5. **Première installation** : `~/video-tvos/renew/renew.sh --force` (2 à 4 minutes). Video apparaît sur l'Apple TV.
6. **Renouvellement automatique** (tous les 4 jours, le profil gratuit dure 7 jours) :
   `cp ~/video-tvos/renew/one.lamas.video-renew.plist ~/Library/LaunchAgents/ && launchctl load ~/Library/LaunchAgents/one.lamas.video-renew.plist`

Conditions : Mac allumé (pas en veille), Apple TV sur le même réseau. Un échec arrive sur Chime avec la cause.
Journal : `~/Library/Application Support/lamas-video-renew/last.log`. Le script fait aussi `git pull` : chaque renouvellement installe la dernière version.
