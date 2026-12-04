#!/bin/bash
# Compila Portapapeles.app. Uso:
#   bash compilar.sh            -> crea build/Portapapeles.app
#   bash compilar.sh --instalar -> además la copia a /Applications y la abre
set -euo pipefail
cd "$(dirname "$0")"

NAME="Portapapeles"
APP="build/$NAME.app"

if ! xcrun --find swiftc >/dev/null 2>&1; then
  echo "Faltan las herramientas de desarrollo de Apple."
  echo "Ejecuta:  xcode-select --install   y vuelve a lanzar este script."
  exit 1
fi

rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "Compilando…"
xcrun -sdk macosx swiftc -O \
  -target "$(uname -m)-apple-macos13.0" \
  Sources/*.swift \
  -o "$APP/Contents/MacOS/$NAME"

cp Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# Firma local (ad hoc), suficiente para usarla en tu propio Mac
codesign --force --sign - "$APP"
echo "Listo: $APP"

if [[ "${1:-}" == "--instalar" ]]; then
  pkill -x "$NAME" 2>/dev/null || true
  sleep 0.5
  rm -rf "/Applications/$NAME.app"
  cp -R "$APP" /Applications/
  # Cada compilación cambia la firma y el permiso anterior deja de valer aunque
  # se vea activado. Se borra para que macOS lo vuelva a pedir limpio.
  tccutil reset Accessibility local.rafael.portapapeles >/dev/null 2>&1 || true
  open "/Applications/$NAME.app"
  echo "Instalada en /Applications y en marcha. Busca el icono en la barra de menús."
fi
