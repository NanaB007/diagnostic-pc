#!/usr/bin/env bash
# Diagnostic PC - version Linux
# Utilisation : ouvre un terminal et tape  bash  puis glisse ce fichier dans le terminal, puis Entree.

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP="$DIR/diagnostic_linux.py"

echo "=========================================="
echo "   Diagnostic PC - version Linux"
echo "=========================================="

# Messages en français, ou en anglais si le système n'est pas en français
case "${LC_ALL:-${LC_MESSAGES:-${LANG:-fr}}}" in fr*) FR=1 ;; *) FR="" ;; esac
dire() { if [ -n "$FR" ]; then echo "$1"; else echo "$2"; fi; }
attendre() { dire "Appuie sur Entree pour fermer..." "Press Enter to close..."; read -r _; }

if ! command -v python3 >/dev/null 2>&1; then
  dire "ERREUR : Python 3 est introuvable." "ERROR: Python 3 was not found."
  dire "Installe-le avec :  sudo apt install python3" "Install it with:  sudo apt install python3"
  attendre
  exit 1
fi

URLFILE="$(mktemp /tmp/diagpc-url.XXXXXX)"
BUREAU="${XDG_CURRENT_DESKTOP:-}"
PID=""
nettoyer() {
  [ -n "$PID" ] && kill "$PID" 2>/dev/null
  rm -f "$URLFILE"
}
trap nettoyer EXIT INT TERM HUP

if [ "$(id -u)" -eq 0 ]; then
  DIAG_BUREAU="$BUREAU" python3 "$APP" --url-file "$URLFILE" --lanceur $$ &
  PID=$!
else
  echo
  dire "Tape ton mot de passe (il ne s'affiche pas, c'est normal) puis Entree." "Type your password (it does not show, this is normal), then Enter."
  dire "Il sert a lire la RAM, la sante des disques et le pare-feu." "It is used to read the RAM, the disk health and the firewall."
  dire "(Si tu ne le connais pas, appuie 3 fois sur Entree : l'appli marchera quand meme.)" "(If you do not know it, press Enter 3 times: the app still works.)"
  if sudo -v; then
    sudo DIAG_BUREAU="$BUREAU" python3 "$APP" --url-file "$URLFILE" --lanceur $$ &
  else
    dire "-> Lancement sans droits administrateur." "-> Starting without administrator rights."
    DIAG_BUREAU="$BUREAU" python3 "$APP" --url-file "$URLFILE" --lanceur $$ &
  fi
  PID=$!
fi

# Attendre que l'appli donne son adresse
URL=""
for _ in $(seq 1 50); do
  URL="$(cat "$URLFILE" 2>/dev/null)"
  [ -n "$URL" ] && break
  sleep 0.2
done

if [ -z "$URL" ]; then
  dire "ERREUR : l'appli n'a pas demarre. Regarde le dossier Rapports (erreurs-linux.log)." "ERROR: the app did not start. See the Rapports folder (erreurs-linux.log)."
  attendre
  exit 1
fi

echo
dire "L'appli est ouverte dans ton navigateur." "The app is open in your browser."
dire "Si rien ne s'ouvre, copie cette adresse dans le navigateur :" "If nothing opens, copy this address into the browser:"
echo "  $URL"
echo
dire ">>> Laisse cette fenetre ouverte. Pour arreter : bouton Quitter dans l'appli, ou ferme cette fenetre." ">>> Keep this window open. To stop: Quit button in the app, or close this window."

if [ "$(id -u)" -eq 0 ] && [ -n "${SUDO_USER:-}" ]; then
  sudo -u "$SUDO_USER" xdg-open "$URL" >/dev/null 2>&1 &
else
  xdg-open "$URL" >/dev/null 2>&1 &
fi

wait "$PID" 2>/dev/null
PID=""
