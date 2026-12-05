# Portapapeles

Gestor de historial del portapapeles para macOS, inspirado en Maccy. Vive en la barra de menús, guarda lo que copias (texto e imágenes) y te deja buscarlo y pegarlo con el teclado.

## Plataformas

| Sistema | ¿Funciona? |
|---|---|
| macOS 13 Ventura o posterior | Sí, en Mac con Apple Silicon o Intel |
| Windows | No. Es una app nativa de macOS (Swift, AppKit y SwiftUI) |
| Linux | No |
| iOS / iPadOS | No. iOS no deja a las apps leer el portapapeles en segundo plano ni pegar en otras apps |
| Android | No |

En Windows hay un historial del portapapeles integrado: actívalo en Configuración > Sistema > Portapapeles y ábrelo con ⊞ Win + V. En Linux, la mayoría de escritorios tienen un gestor parecido (por ejemplo, el de KDE o la extensión Clipboard Indicator de GNOME).

## Instalar en macOS

Requisitos: macOS 13 o posterior y las herramientas de línea de comandos de Apple. El script compila para la arquitectura del Mac donde se ejecuta, así que la app resultante sirve para ese tipo de Mac.

Descarga el proyecto (botón verde **Code** > **Download ZIP**) y descomprímelo. También puedes hacer doble clic en `Compilar.command`, que hace lo mismo que el paso 2.

1. Si nunca has compilado nada en este Mac, instala las herramientas de Apple (no hace falta Xcode completo):
   ```
   xcode-select --install
   ```
2. Abre Terminal en esta carpeta y ejecuta:
   ```
   bash compilar.sh --instalar
   ```
   La app queda en /Applications y aparece un icono de portapapeles en la barra de menús.
3. La primera vez que elijas un elemento, macOS pedirá permiso de **Accesibilidad**. Es lo que permite pegar automáticamente en la app donde estabas. Actívalo en Ajustes del Sistema > Privacidad y seguridad > Accesibilidad > Portapapeles. Sin ese permiso la app funciona igual, pero solo copia y tienes que pegar tú con ⌘V.

Cada vez que recompilas, la firma de la app cambia y el permiso anterior deja de valer. El script lo borra solo y macOS lo vuelve a pedir: actívalo de nuevo.

## Uso

| Tecla | Acción |
|---|---|
| ⇧⌘C | Abrir o cerrar el historial (desde cualquier app) |
| Escribir | Buscar |
| ↑ ↓ | Moverse por la lista |
| ↩ | Pegar en la app anterior |
| ⌥↩ | Solo copiar, sin pegar |
| ⌘1 … ⌘9 | Pegar directamente ese elemento |
| ⌥P | Fijar o desfijar (los fijados salen arriba y no se borran) |
| ⌥⌫ | Borrar el elemento |
| Esc | Cerrar |

Clic izquierdo en el icono abre el historial. Clic derecho abre las opciones: pausar la captura, tamaño del historial, pegado automático, abrir al iniciar sesión y borrar el historial.

## Privacidad

Todo se guarda en tu Mac, en `~/Library/Application Support/Portapapeles`. No hay conexión a internet. Se ignora lo que los gestores de contraseñas marcan como oculto o temporal.

El texto se guarda y se pega sin formato.

## Estructura

- `Sources/AppDelegate.swift`: icono de la barra de menús, menú de opciones y atajo global
- `Sources/ClipboardMonitor.swift`: vigila el portapapeles
- `Sources/HistoryStore.swift`: historial, guardado en disco y filtros
- `Sources/PanelController.swift`: ventana flotante y teclado
- `Sources/HistoryView.swift`: interfaz (SwiftUI)
- `Sources/HotKey.swift`: atajo ⇧⌘C
- `Sources/Paster.swift`: simula ⌘V
