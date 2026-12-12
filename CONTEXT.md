# Portapapeles: vocabulario del dominio

**Historial**: la lista de elementos y sus reglas: no duplicar, fijados primero, límite de elementos y caducidad. En el código, `HistoryStore`. No sabe dónde ni cómo se guarda nada.

**Elemento**: una copia guardada en el historial (`ClipItem`): título, tipo, app de origen y la lista de sus contenidos.

**Copia capturada**: lo que se ha leído del portapapeles de macOS en una copia, antes de guardarlo (`CapturedClip`).

**Contenido**: los datos de un tipo concreto de un elemento (texto, RTF, PNG…), más el texto largo para buscar (`search.bin`). Cada uno tiene un nombre dentro de su elemento.

**Almacén del historial**: donde se guardan el índice (la lista de elementos) y los contenidos. En el código, el protocolo `HistoryStorage`, con dos adaptadores:
- `EncryptedDiskStorage`: disco cifrado con la clave del Llavero. Se encarga también de las migraciones de formato y de la copia del historial dañado.
- `MemoryStorage`: solo en memoria. Se usa si el Llavero no responde, y en las pruebas.

Qué almacén se usa lo decide el arranque de la app (`makeHistoryStorage`), no el historial.

**Fijado**: elemento que no caduca ni se borra al recortar o al vaciar el historial.

**Fragmento con nombre**: elemento al que se le ha puesto nombre. Ponerle nombre lo fija.

**Caducidad**: borrado automático de los elementos no fijados pasadas las horas elegidas en Ajustes.
