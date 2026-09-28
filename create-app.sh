#!/bin/bash
# ============================================================
# create-app.sh — Crée une application macOS pour le Dock
#   ./create-app.sh          → « Auto Multiple Choice »      (GTK)
#   ./create-app.sh web      → « Auto Multiple Choice Web »  (navigateur)
#   ./create-app-web.sh      → raccourci pour le mode web
# À exécuter depuis le dossier amc-docker/
# ============================================================

set -e

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

# Répertoire absolu du projet amc-docker (là où se trouve ce script)
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# ── Mode : gtk (défaut) ou web ───────────────────────────────
MODE="${1:-gtk}"
case "$MODE" in
    gtk)
        APP_NAME="Auto Multiple Choice"
        LAUNCH_SCRIPT="$SCRIPT_DIR/launch-gtk.sh"
        BUNDLE_ID="net.auto-multiple-choice.docker"
        ;;
    web)
        APP_NAME="Auto Multiple Choice Web"
        LAUNCH_SCRIPT="$SCRIPT_DIR/launch-web.sh"
        BUNDLE_ID="net.auto-multiple-choice.docker.web"
        ;;
    *)
        echo "Usage: $0 [gtk|web]"
        exit 1
        ;;
esac
LAUNCH_BASENAME="$(basename "$LAUNCH_SCRIPT")"

# Destination de l'application
APP_PATH="$HOME/Applications/$APP_NAME.app"

echo -e "${BLUE}=== Création de « $APP_NAME.app » ===${NC}"
echo ""

# ── Vérifications ────────────────────────────────────────────
if [ ! -f "$LAUNCH_SCRIPT" ]; then
    echo -e "${RED}✗ $LAUNCH_BASENAME introuvable dans $SCRIPT_DIR${NC}"
    echo "  Exécutez ce script depuis le dossier amc-docker/"
    exit 1
fi

if [ ! -x "$LAUNCH_SCRIPT" ]; then
    chmod +x "$LAUNCH_SCRIPT"
fi

# ── Création de l'application ────────────────────────────────
# On passe par `osacompile`, qui produit un vrai exécutable Mach-O
# signé (ad hoc). Depuis macOS 15.1 (Sequoia/Tahoe), un bundle dont
# l'exécutable est un simple script shell est refusé au lancement :
# « Finder n'est pas autorisé à ouvrir "(null)" » (LS error -54,
# puis échec launchd 162).
echo -e "${GREEN}→ Création de l'application (osacompile)...${NC}"
rm -rf "$APP_PATH"
mkdir -p "$HOME/Applications"

# Commande shell exécutée dans le Terminal (logs visibles au 1er lancement)
RUN_CMD="echo ''; echo '🚀  Démarrage de ${APP_NAME}…'; echo ''; cd \"${SCRIPT_DIR}\" && ./${LAUNCH_BASENAME}; echo ''; echo '✅  ${APP_NAME} terminé.'"

# Échappement pour une chaîne AppleScript
escape_as() { printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g'; }
RUN_CMD_AS="$(escape_as "$RUN_CMD")"
APP_NAME_AS="$(escape_as "$APP_NAME")"

TMP_APPLESCRIPT="$(mktemp -t amc-launcher).applescript"
cat > "$TMP_APPLESCRIPT" << APPLESCRIPT
tell application "Terminal"
	activate
	set newTab to do script "${RUN_CMD_AS}"
	set custom title of newTab to "${APP_NAME_AS}"
end tell
APPLESCRIPT

osacompile -o "$APP_PATH" "$TMP_APPLESCRIPT"
rm -f "$TMP_APPLESCRIPT"

# ── Info.plist ───────────────────────────────────────────────
PLIST="$APP_PATH/Contents/Info.plist"
PB=/usr/libexec/PlistBuddy
plist_set() { # clé valeur [type]
    "$PB" -c "Set :$1 $2" "$PLIST" 2>/dev/null \
        || "$PB" -c "Add :$1 ${3:-string} $2" "$PLIST"
}
plist_set CFBundleIdentifier "$BUNDLE_ID"
plist_set CFBundleName "$APP_NAME"
plist_set CFBundleDisplayName "$APP_NAME"
plist_set CFBundleIconFile amc
plist_set CFBundleShortVersionString 1.0
plist_set CFBundleVersion 1
plist_set NSAppleEventsUsageDescription \
    "Lance le conteneur AMC dans le Terminal."

# ── Icône ────────────────────────────────────────────────────
echo -e "${GREEN}→ Création de l'icône...${NC}"

AMC_ICON_URL="https://gitlab.com/auto-multiple-choice/auto-multiple-choice/-/raw/master/icons/auto-multiple-choice.svg"
TMP_SVG="/tmp/amc_icon.svg"
TMP_PNG="/tmp/amc_icon.png"
ICONSET_DIR="/tmp/amc.iconset"

ICON_OK=false

if curl -fsSL --max-time 15 "$AMC_ICON_URL" -o "$TMP_SVG" 2>/dev/null; then
    if command -v magick &>/dev/null; then
        magick -background none "$TMP_SVG" -resize 820x820 \
            -gravity center -extent 1024x1024 "$TMP_PNG" 2>/dev/null || true
    else
        qlmanage -t -s 1024 -o /tmp "$TMP_SVG" >/dev/null 2>&1
        [ -f "$TMP_SVG.png" ] && mv -f "$TMP_SVG.png" "$TMP_PNG"
    fi
    if file "$TMP_PNG" 2>/dev/null | grep -q "PNG"; then
        echo -e "${GREEN}  ✓ Icône AMC téléchargée${NC}"

        mkdir -p "$ICONSET_DIR"
        for SIZE in 16 32 64 128 256 512; do
            sips -z $SIZE $SIZE "$TMP_PNG" \
                --out "$ICONSET_DIR/icon_${SIZE}x${SIZE}.png"       &>/dev/null
            DOUBLE=$((SIZE * 2))
            sips -z $DOUBLE $DOUBLE "$TMP_PNG" \
                --out "$ICONSET_DIR/icon_${SIZE}x${SIZE}@2x.png"    &>/dev/null
        done

        iconutil -c icns "$ICONSET_DIR" -o "$APP_PATH/Contents/Resources/amc.icns" 2>/dev/null \
            && ICON_OK=true \
            || echo -e "${YELLOW}  ⚠ iconutil a échoué — icône par défaut${NC}"

        rm -rf "$ICONSET_DIR" "$TMP_SVG" "$TMP_PNG"
    fi
fi

if [ "$ICON_OK" = false ]; then
    echo -e "${YELLOW}  ⚠ Icône AMC non disponible — utilisation de l'icône Terminal${NC}"
    TERMINAL_ICON="/System/Applications/Utilities/Terminal.app/Contents/Resources/Terminal.icns"
    [ -f "$TERMINAL_ICON" ] && cp "$TERMINAL_ICON" "$APP_PATH/Contents/Resources/amc.icns"
fi

# ── Signature (ad hoc) ───────────────────────────────────────
# Obligatoire pour que le bundle soit lançable depuis le Finder.
# À refaire après toute modif du contenu (icône, Info.plist…).
echo -e "${GREEN}→ Signature de l'application...${NC}"
codesign --force --deep --sign - "$APP_PATH" 2>/dev/null \
    && codesign --verify --deep "$APP_PATH" 2>/dev/null \
    && echo -e "${GREEN}  ✓ Application signée${NC}" \
    || echo -e "${YELLOW}  ⚠ Signature échouée — l'app pourrait ne pas se lancer${NC}"

# Retire l'éventuel attribut de quarantaine
xattr -dr com.apple.quarantine "$APP_PATH" 2>/dev/null || true

# ── Finalisation ─────────────────────────────────────────────

echo ""
echo -e "${GREEN}✅  $APP_NAME.app créé avec succès !${NC}"
echo ""
echo -e "  Emplacement : ${BLUE}$APP_PATH${NC}"
echo -e "  Lance       : ${BLUE}./$LAUNCH_BASENAME${NC}"
echo ""
echo -e "  Pour l'ajouter au Dock : ouvrez le Finder > Applications"
echo -e "  (Shift+Cmd+A) et glissez « $APP_NAME » dans le Dock."
echo ""

# Ouvre le dossier Applications (désactivable : AMC_NO_OPEN=1)
if [ -z "$AMC_NO_OPEN" ]; then
    open "$HOME/Applications"
fi
