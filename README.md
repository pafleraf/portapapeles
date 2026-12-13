# Portapapeles

Gestor de historial del portapapeles para macOS, inspirado en [Maccy](https://maccy.app). Vive en la barra de menús, guarda lo que copias con su formato (texto, texto con formato, imágenes y archivos) y te deja buscarlo y pegarlo con el teclado donde tenías el cursor.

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

### Opción 1: descargar la app compilada

En la página [Releases](../../releases) descarga `Portapapeles.zip`, descomprímelo y mueve la app a Aplicaciones. Como no está firmada por Apple, la primera vez ábrela con **clic derecho > Abrir** y confirma.

### Opción 2: compilarla tú

Necesitas las herramientas de línea de comandos de Apple. El script compila para el tipo de Mac donde se ejecuta (Apple Silicon o Intel).

1. Si nunca has compilado nada en este Mac, instala las herramientas de Apple (no hace falta Xcode completo):
   ```
   xcode-select --install
   ```
2. Descarga el proyecto (botón verde **Code** > **Download ZIP**), descomprímelo y haz doble clic en `Compilar.command`. También puedes ejecutar en Terminal, dentro de la carpeta:
   ```
   bash compilar.sh --instalar
   ```
   La app queda en Aplicaciones y aparece un icono de portapapeles en la barra de menús.

La primera vez, el script crea en tu Llavero un certificado llamado "Portapapeles Firma Local" para firmar la app siempre igual. Así macOS no vuelve a pedir permisos en cada compilación. Puede que te pida la contraseña de tu Mac para permitir que `codesign` lo use: elige **Permitir siempre**.

### Permisos

- **Accesibilidad**: necesario para pegar automáticamente en la app donde estabas. Ajustes del Sistema > Privacidad y seguridad > Accesibilidad > Portapapeles. Sin él, la app solo copia y pegas tú con ⌘V.
- **Llavero**: la clave que cifra el historial se guarda ahí. Si macOS pregunta si Portapapeles puede usarla, elige **Permitir siempre**.

## Uso

| Tecla | Acción |
|---|---|
| ⇧⌘C | Abrir o cerrar el historial (se puede cambiar en Ajustes) |
| Escribir | Buscar en el texto, el nombre o la app de origen |
| ↑ ↓ | Moverse por la lista |
| ↩ | Pegar (con formato, o sin él si lo cambias en Ajustes) |
| ⇧↩ | Pegar al revés: sin formato, o con formato |
| ⌥↩ | Solo copiar, sin pegar |
| ⌘1 … ⌘9 | Pegar directamente ese elemento |
| ⇥ o ⌘clic | Marcar varios elementos; ↩ y ⇧↩ los pegan juntos, uno por línea y en el orden marcado (las imágenes se omiten) |
| ⌥R | Poner nombre (se convierte en fragmento fijado) |
| ⌥P | Fijar o desfijar |
| ⌥⌫ | Borrar el elemento |
| ⌘, | Ajustes |
| Esc | Quitar las marcas o cerrar |

Clic izquierdo en el icono de la barra de menús abre el historial. Clic derecho abre el menú: pausar la captura, ajustes, borrar el historial y salir.

En la lista, "Aa" indica que el elemento tiene formato. El panel derecho muestra la vista previa completa, con su formato.

### Fragmentos

Pon nombre a un elemento (⌥R o clic derecho > Poner nombre) para tenerlo siempre a mano: queda fijado arriba, no caduca y lo encuentras buscando por su nombre. Útil para textos que pegas a menudo.

## Ajustes

- Atajo para abrir el historial.
- Abrir al iniciar sesión.
- Pegar automáticamente, y si ↩ pega con o sin formato.
- Número de elementos guardados, tamaño máximo por elemento y borrado automático de lo no fijado (1 hora a 30 días).
- Apps ignoradas: lo que copies en ellas no se guarda. Vienen incluidos los gestores de contraseñas más comunes.
- Guardar solo formatos comunes (desactivado por defecto): ocupa menos, pero puede perder formatos propios de algunas apps, como las tablas de Word al pegarlas en PowerPoint.

## Consumo en segundo plano

Con el historial cerrado, la app mantiene en memoria solo la lista con los títulos. La interfaz, las miniaturas, las vistas previas y el texto completo para buscar se cargan al abrir el historial y se liberan al cerrarlo. El portapapeles se revisa cada medio segundo mientras usas el Mac y cada dos segundos cuando llevas un minuto sin tocarlo, con margen para que macOS agrupe esos despertares.

## Privacidad

- Todo se queda en tu Mac, en `~/Library/Application Support/Portapapeles`. La app no se conecta a internet.
- El historial está cifrado (AES-GCM) con una clave guardada en el Llavero.
- No guarda lo que los gestores de contraseñas marcan como oculto o temporal, ni lo que copies en las apps ignoradas.
- Si trabajas con datos sensibles (por ejemplo, de pacientes), añade el programa correspondiente a las apps ignoradas o activa el borrado automático.

## Publicar una versión

Al publicar una versión nueva en la página Releases de GitHub (o al subir una etiqueta como `v2.2`), GitHub compila la app para Apple Silicon e Intel y la publica en Releases.

## Pruebas

```
swift test
```

Necesita Xcode (no basta con las herramientas de línea de comandos). `Package.swift` existe solo para las pruebas; la app se sigue compilando con `compilar.sh`. GitHub las ejecuta en cada push a `main` y en cada pull request. El vocabulario del proyecto está en `CONTEXT.md`.

## Estructura

| Archivo | Qué hace |
|---|---|
| `Sources/AppDelegate.swift` | Icono de la barra de menús, menú y arranque |
| `Sources/ClipboardMonitor.swift` | Vigila si el portapapeles ha cambiado |
| `Sources/ClipCapture.swift` | Decide qué se guarda de cada copia: formatos, tamaño, contraseñas, apps ignoradas |
| `Sources/HistoryStore.swift` | Historial: duplicados, fijados, límite y caducidad |
| `Sources/HistoryStorage.swift` | Guardado del historial: disco cifrado (con migraciones) o memoria |
| `Sources/ClipDelivery.swift` | Pone lo elegido en el portapapeles y lo pega |
| `Sources/Vault.swift` | Cifrado y clave en el Llavero |
| `Sources/Models.swift` | Estructuras de datos |
| `Sources/AppSettings.swift` | Preferencias |
| `Sources/PanelController.swift` | Ventana flotante y teclado |
| `Sources/HistoryView.swift` | Lista y vista previa (SwiftUI) |
| `Sources/SettingsView.swift` | Ventana de ajustes y grabador de atajos |
| `Sources/HotKey.swift` | Atajo global |
| `Sources/Paster.swift` | Devuelve el foco y simula ⌘V |
| `Tests/` | Pruebas (`swift test`) |
