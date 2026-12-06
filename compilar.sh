#!/bin/bash
# Compila Portapapeles.app. Uso:
#   bash compilar.sh            -> crea build/Portapapeles.app
#   bash compilar.sh --instalar -> además la copia a /Applications y la abre
#   bash compilar.sh --zip      -> además crea build/Portapapeles.zip (lo usa GitHub)
set -euo pipefail
cd "$(dirname "$0")"

NAME="Portapapeles"
APP="build/$NAME.app"
BUNDLE_ID="local.rafael.portapapeles"
IDENTITY="Portapapeles Firma Local"

if ! xcrun --find swiftc >/dev/null 2>&1; then
  echo "Faltan las herramientas de desarrollo de Apple."
  echo "Ejecuta:  xcode-select --install   y vuelve a lanzar este script."
  exit 1
fi

rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

# En GitHub se compila para Apple Silicon e Intel; en tu Mac, solo para el tuyo.
if [[ -n "${CI:-}" ]]; then
  ARCHS="arm64 x86_64"
else
  ARCHS="$(uname -m)"
fi

echo "Compilando para: $ARCHS"
BINARIES=()
for ARCH in $ARCHS; do
  OUT="build/$NAME-$ARCH"
  xcrun -sdk macosx swiftc -O \
    -target "$ARCH-apple-macos13.0" \
    Sources/*.swift \
    -o "$OUT"
  BINARIES+=("$OUT")
done
lipo -create "${BINARIES[@]}" -output "$APP/Contents/MacOS/$NAME"
rm -f "${BINARIES[@]}"

cp Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# ---------------------------------------------------------------------------
# Firma. Con un certificado propio la firma es siempre la misma, y macOS
# conserva el permiso de Accesibilidad y el acceso al Llavero entre versiones.
# Si no se puede crear o usar, se firma "ad hoc" (vale, pero cambia cada vez).
# ---------------------------------------------------------------------------
crear_certificado() {
  local tmp
  tmp="$(mktemp -d)"
  cat > "$tmp/cfg" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $IDENTITY
[ext]
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
basicConstraints = critical, CA:false
EOF
  openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
    -keyout "$tmp/key.pem" -out "$tmp/cert.pem" -config "$tmp/cfg" >/dev/null 2>&1 || return 1
  # OpenSSL 3 necesita -legacy para que el Llavero acepte el .p12; LibreSSL no lo conoce.
  openssl pkcs12 -export -legacy -inkey "$tmp/key.pem" -in "$tmp/cert.pem" \
      -out "$tmp/id.p12" -passout pass:portapapeles -name "$IDENTITY" >/dev/null 2>&1 \
    || openssl pkcs12 -export -inkey "$tmp/key.pem" -in "$tmp/cert.pem" \
      -out "$tmp/id.p12" -passout pass:portapapeles -name "$IDENTITY" >/dev/null 2>&1 \
    || return 1
  security import "$tmp/id.p12" -k "$HOME/Library/Keychains/login.keychain-db" \
    -P portapapeles -T /usr/bin/codesign >/dev/null 2>&1 || return 1
  rm -rf "$tmp"
}

FIRMA="ad hoc"
if [[ -z "${CI:-}" ]]; then
  if ! security find-certificate -c "$IDENTITY" >/dev/null 2>&1; then
    echo "Creando certificado de firma local (solo la primera vez)…"
    crear_certificado || echo "No se pudo crear el certificado; se firmará ad hoc."
  fi
  if security find-certificate -c "$IDENTITY" >/dev/null 2>&1 \
     && codesign --force --sign "$IDENTITY" "$APP" 2>/dev/null; then
    FIRMA="estable"
  fi
fi
if [[ "$FIRMA" == "ad hoc" ]]; then
  codesign --force --sign - "$APP"
fi
echo "Listo: $APP (firma $FIRMA)"

if [[ "${1:-}" == "--zip" ]]; then
  ditto -c -k --keepParent "$APP" "build/$NAME.zip"
  echo "Creado build/$NAME.zip"
fi

if [[ "${1:-}" == "--instalar" ]]; then
  pkill -x "$NAME" 2>/dev/null || true
  sleep 0.5
  # Si la firma cambia (siempre con ad hoc, una sola vez al pasar a firma estable),
  # el permiso de Accesibilidad anterior deja de valer aunque se vea activado.
  # En ese caso se borra para que macOS lo pida de nuevo.
  OLD_REQ="$(codesign -d -r- "/Applications/$NAME.app" 2>&1 | grep designated || true)"
  NEW_REQ="$(codesign -d -r- "$APP" 2>&1 | grep designated || true)"
  rm -rf "/Applications/$NAME.app"
  cp -R "$APP" /Applications/
  if [[ "$OLD_REQ" != "$NEW_REQ" ]]; then
    tccutil reset Accessibility "$BUNDLE_ID" >/dev/null 2>&1 || true
    echo "La firma ha cambiado: macOS volverá a pedir el permiso de Accesibilidad."
  fi
  open "/Applications/$NAME.app"
  echo "Instalada en /Applications y en marcha. Busca el icono en la barra de menús."
fi
