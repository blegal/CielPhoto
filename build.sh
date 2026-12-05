#!/bin/zsh
# Compile l'application et produit build/HorairesTrains.app
#   ./build.sh [release|debug] [--install]   --install copie l'app dans ~/Applications
#   SIGN_IDENTITY=…    identité de signature. Par défaut : le certificat « Local Code Signing », commun à toutes les apps,
#                      s'il existe (à créer une fois par Mac avec Tools/make-local-cert.sh,
#                      pour que macOS garde ses autorisations d'un build à l'autre), sinon ad hoc.
set -euo pipefail
cd "${0:A:h}"
CONFIG=release
INSTALL=0
for a in "$@"; do
    case $a in
        --install) INSTALL=1 ;;
        *) CONFIG=$a ;;
    esac
done
PRODUCT=CielPhoto
swift build -c "$CONFIG" --product "$PRODUCT"
BIN="$(swift build -c "$CONFIG" --show-bin-path)/$PRODUCT"
APP=build/$PRODUCT.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/$PRODUCT"
cp Resources/Info.plist "$APP/Contents/Info.plist"
if [[ -z "${SIGN_IDENTITY:-}" ]] && security find-certificate -c "Local Code Signing" >/dev/null 2>&1; then
    SIGN_IDENTITY="Local Code Signing"
fi
if ! codesign --force --timestamp=none --sign "${SIGN_IDENTITY:--}" "$APP" >/dev/null 2>&1; then
    # Trousseau verrouillé (session SSH…) : signature ad hoc pour ne pas bloquer le build.
    echo "Signature « ${SIGN_IDENTITY:--} » impossible, signature ad hoc." >&2
    codesign --force --timestamp=none --sign - "$APP" >/dev/null
fi
if (( INSTALL )); then
    mkdir -p ~/Applications
    rm -rf ~/Applications/$PRODUCT.app
    cp -R "$APP" ~/Applications/
    echo "Installée dans ~/Applications/$PRODUCT.app"
fi
echo "$APP"
