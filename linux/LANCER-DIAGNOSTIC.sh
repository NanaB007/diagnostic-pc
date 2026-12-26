#!/usr/bin/env bash
# Diagnostic PC - version Linux
# Utilisation : ouvre un terminal et tape  bash  puis glisse ce fichier dans le terminal, puis Entree.

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP="$DIR/diagnostic_linux.py"

echo "=========================================="
echo "   Diagnostic PC - version Linux"
echo "=========================================="

if ! command -v python3 >/dev/null 2>&1; then
  echo "ERREUR : Python 3 est introuvable."
  echo "Installe-le avec :  sudo apt install python3"
  read -r -p "Appuie sur Entree pour fermer..." _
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
  echo "Tape ton mot de passe (il ne s'affiche pas, c'est normal) puis Entree."
  echo "Il sert a lire la RAM, la sante des disques et le pare-feu."
  echo "(Si tu ne le connais pas, appuie 3 fois sur Entree : l'appli marchera quand meme.)"
  if sudo -v; then
    sudo DIAG_BUREAU="$BUREAU" python3 "$APP" --url-file "$URLFILE" --lanceur $$ &
  else
    echo "-> Lancement sans droits administrateur."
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
  echo "ERREUR : l'appli n'a pas demarre. Regarde le dossier Rapports (erreurs-linux.log)."
  read -r -p "Appuie sur Entree pour fermer..." _
  exit 1
fi

echo
echo "L'appli est ouverte dans ton navigateur."
echo "Si rien ne s'ouvre, copie cette adresse dans le navigateur :"
echo "  $URL"
echo
echo ">>> Laisse cette fenetre ouverte. Pour arreter : bouton Quitter dans l'appli, ou ferme cette fenetre."

if [ "$(id -u)" -eq 0 ] && [ -n "${SUDO_USER:-}" ]; then
  sudo -u "$SUDO_USER" xdg-open "$URL" >/dev/null 2>&1 &
else
  xdg-open "$URL" >/dev/null 2>&1 &
fi

wait "$PID" 2>/dev/null
PID=""
