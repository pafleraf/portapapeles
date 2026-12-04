#!/bin/bash
# Doble clic para compilar e instalar Portapapeles.
cd "$(dirname "$0")"
if ! xcrun --find swiftc >/dev/null 2>&1; then
  echo "Faltan las herramientas de desarrollo de Apple. Se abrirá el instalador."
  echo "FALTAN_HERRAMIENTAS" > build.log
  xcode-select --install
  exit 1
fi
bash compilar.sh --instalar > build.log 2>&1
STATUS=$?
cat build.log
echo "EXIT=$STATUS" >> build.log
echo
echo "Terminado (código $STATUS). Puedes cerrar esta ventana."
