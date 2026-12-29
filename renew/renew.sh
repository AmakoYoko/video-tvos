#!/bin/zsh
# Re-signe et réinstalle Video sur l'Apple TV (compte Apple gratuit : profil valable 7 jours).
# Lancé deux fois par jour par launchd ; ne fait rien si la dernière réussite date de moins de RENEW_EVERY_DAYS.
# Met aussi à jour l'appli : git pull du dépôt avant de compiler. À distance : ssh <mac> ~/video-tvos/renew/renew.sh --force
set -u
HERE=${0:A:h}; REPO=${HERE:h}; STATE=~/Library/Application\ Support/lamas-video-renew
mkdir -p "$STATE"; LOG="$STATE/last.log"; OK="$STATE/last-ok"
source "$HERE/renew.env"
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
notify() { # $1 titre, $2 message, $3 priorité (3 normal, 4 haute)
  [[ -n ${CHIME_TOKEN:-} ]] || return 0
  curl -fsS -m 15 -H "Authorization: Bearer $CHIME_TOKEN" -H 'Content-Type: application/json' \
    -d "$(jq -n --arg t "$CHIME_TOPIC" --arg ti "$1" --arg m "$2" --argjson p "${3:-3}" '{topic:$t,title:$ti,message:$m,priority:$p}')" \
    "$CHIME_URL/" >/dev/null || true
}
if [[ ${1:-} != --force && -f $OK ]]; then
  age=$(( ( $(date +%s) - $(stat -f %m "$OK") ) / 86400 ))
  (( age < RENEW_EVERY_DAYS )) && { echo "à jour ($age j)"; exit 0; }
fi
{
  set -e
  cd "$REPO"
  git pull --ff-only -q || echo "git pull ignoré"
  xcodegen generate --quiet
  xcodebuild -project VideoTV.xcodeproj -scheme VideoTV -configuration Release \
    -destination "id=$DEVICE_ID" -derivedDataPath build \
    -allowProvisioningUpdates -allowProvisioningDeviceRegistration \
    DEVELOPMENT_TEAM="$TEAM_ID" CODE_SIGNING_ALLOWED=YES CODE_SIGN_STYLE=Automatic -quiet build
  xcrun devicectl device install app --device "$DEVICE_ID" build/Build/Products/Release-appletvos/Video.app
} >"$LOG" 2>&1
rc=$?
if (( rc == 0 )); then
  touch "$OK"; echo "réinstallée"
  [[ ${1:-} == --force ]] && notify "Video Apple TV" "Réinstallée et re-signée (7 jours)."
  exit 0
fi
# Échec : on dit pourquoi, au mieux.
reason="voir $LOG"
grep -qi "device.*\(not\|un\)\(available\|reachable\|connected\|paired\)\|sleep" "$LOG" && reason="Apple TV injoignable : allume-la (pas en veille profonde), même Wi-Fi que le Mac."
grep -qi "account\|sign in\|authenticat" "$LOG" && reason="session Apple expirée : ouvre Xcode > Settings > Accounts sur le Mac."
grep -qi "maximum number\|limit.*app" "$LOG" && reason="limite du compte gratuit (3 applis par appareil) : supprime une appli de test de l'Apple TV."
left=""
[[ -f $OK ]] && left=" (dernière réussite il y a $(( ( $(date +%s) - $(stat -f %m "$OK") ) / 86400 )) j, expiration à 7 j)"
notify "Video Apple TV : renouvellement raté" "$reason$left" 4
echo "échec : $reason"; tail -5 "$LOG"; exit $rc
