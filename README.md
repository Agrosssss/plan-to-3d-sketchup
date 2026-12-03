# SketchUp Scripts · AG

Scripts en Ruby para **SketchUp 2025** y en AutoLISP para **AutoCAD** que convierten líneas de una planta 2D en modelo 3D: muros por capas, losas, escaleras, puertas, ventanas, barandas y celosías.

La idea es simple: dibujas la planta en AutoCAD con capas `AG - ...`, la importas en SketchUp y cada script lee las líneas de su capa y construye el elemento.

*Ruby scripts for SketchUp 2025 (plus AutoLISP helpers for AutoCAD) that turn tagged 2D plan lines into 3D architectural elements: layered walls, slabs, stairs, doors, windows, railings and louvres.*

## Flujo de trabajo

1. En AutoCAD, carga `autocad/aglayers.lsp` y ejecuta `AGLAYERS` para crear las capas.
2. Dibuja cada elemento en su capa (ejes de muro, líneas de ventana, puertas…).
3. Opcional: `AGBLOQUES` agrupa cada capa de una planta en un bloque para que no se mezclen al importar.
4. Importa el DWG en SketchUp conservando el origen. No hace falta explotarlo.
5. Abre **Extensiones › Desarrollador › Consola Ruby**, selecciona las líneas o el DWG, pega el script y pulsa Enter.
6. Todo se deshace con un solo `Ctrl+Z`.

Orden recomendado: losa → ventanas, puertas y celosía → muros (así los muros abren sus huecos) → barandas y escalera.

## Scripts

| Script | Archivo | Grupo |
|---|---|---|
| Capas AG para AutoCAD | `autocad/aglayers.lsp` | CAD |
| Bloques AG para AutoCAD (AGBLOQUES / AGSOLTAR) | `autocad/agbloques.lsp` | CAD |
| Muros por capas | `sketchup/muros.rb` | Muros |
| Losa de 20 cm | `sketchup/losa.rb` | Estructura |
| Ranuras en losa hecha a mano | `sketchup/ranuras_correderas.rb` | Estructura |
| Escalera en U | `sketchup/escalera_u.rb` | Estructura |
| Puerta interior abatible | `sketchup/puerta_abatible_int.rb` | Carpinterías |
| Puerta de acceso | `sketchup/puerta_acceso.rb` | Carpinterías |
| Puerta corredera interior | `sketchup/puerta_corredera_int.rb` | Carpinterías |
| Ventanas | `sketchup/ventanas.rb` | Carpinterías |
| Celosía de lamas | `sketchup/celosia.rb` | Exterior |
| Barandas | `sketchup/barandas.rb` | Exterior |

## Detalle de cada script

### Capas AG para AutoCAD

Comando de AutoCAD que crea de una vez las 14 capas de líneas que leen los scripts, con su nombre exacto, su color y como no trazables. Si alguna ya existe, le corrige el color y el trazado.

**Archivo:** `autocad/aglayers.lsp`  
**Lee las capas:** `Comando AGLAYERS`  
**Genera en:** `AG - PUERTA ABATIBLE 90 INT`, `AG - PUERTA ABATIBLE ACCESO`, `AG - PUERTA CORREDERA 90 INT`, `AG - VENT FIJA`, `AG - VENT CORREDERA`, `AG - VENT ABATIBLE`, `AG - VENT BATIENTE`, `AG - MURO 10CM`, `AG - MURO 20CM`, `AG - MURO 30CM`, `AG - BARANDA`, `AG - ESCALERA`, `AG - LOSA 20CM`, `AG - CELOSIA`

**Paso a paso**

1. Guarda el código como aglayers.lsp.
2. En AutoCAD escribe APPLOAD y carga el archivo (o añádelo al Conjunto de inicio para que esté siempre).
3. Escribe AGLAYERS.
4. Dibuja las líneas en su capa, exporta e importa el DWG en SketchUp: las capas llegan como etiquetas con el mismo nombre.

| Parámetro | Valor por defecto |
|---|---|
| Puertas | verdes (3, 94, 112) |
| Ventanas | cian y azules (4, 140, 150, 170) |
| Muros | rojo y naranjas (1, 20, 30) |
| Baranda / escalera / losa / celosía | magenta (6) / amarillo (2) / violeta (200) / naranja (40) |
| Trazado | desactivado en todas |

---

### Bloques AG para AutoCAD (AGBLOQUES / AGSOLTAR)

Comando de AutoCAD que mete las líneas de cada capa AG de una planta en su propio bloque, con punto base 0,0 para que no se muevan. Al importar el DWG en SketchUp, cada capa llega como un componente aparte y sus líneas no se mezclan con las de otras capas.

**Archivo:** `autocad/agbloques.lsp`  
**Lee las capas:** `Comandos AGBLOQUES y AGSOLTAR`  
**Genera en:** `Un bloque por capa: P1 - AG - MURO 10CM, P1 - AG - VENT FIJA…`

**Paso a paso**

1. Carga agbloques.lsp con APPLOAD (o en el Conjunto de inicio).
2. Escribe AGBLOQUES y el nombre de la planta (p. ej. P1).
3. Selecciona con una ventana toda esa planta: solo usa las capas AG.
4. Repite por cada planta y exporta. En SketchUp importa con el origen conservado y no explotes el DWG.
5. Para corregir líneas: AGSOLTAR explota los bloques AG (los que selecciones, o todos con Enter) y vuelve a dejar las líneas sueltas en su capa.

| Parámetro | Valor por defecto |
|---|---|
| Ventanas | dibújalas como polilínea con Elevación = antepecho |
| Encuentros | cada muro termina sobre la línea del otro |
| Puertas | la línea empieza en el lado de las bisagras |

---

### Muros por capas

Levanta muros constructivos capa por capa (placa, lana, gero, mortero, monocapa) a 2,50 m. Abre huecos de puertas y ventanas con dintel, cierra con placa extremos libres y mochetas, resuelve encuentros en T y une ventanas que doblan esquinas.

**Archivo:** `sketchup/muros.rb`  
**Lee las capas:** `AG - MURO 10CM`, `AG - MURO 20CM`, `AG - MURO 30CM`  
**Genera en:** `AG - MURO 10CM 3D`, `AG - MURO 20CM 3D`, `AG - MURO 30CM 3D`

**Paso a paso**

1. Dibuja el eje del muro a nivel de suelo (el de 30 cm por su cara exterior).
2. Dibuja antes las líneas de ventana y coloca las puertas: así se abren sus huecos.
3. Selecciona las líneas de muro, pega el script y Enter.
4. Puedes seleccionar las líneas sueltas o el DWG importado entero, sin explotarlo: el script lee dentro de sus componentes.

| Parámetro | Valor por defecto |
|---|---|
| ALTO | 2,50 m |
| PUERTA_H | 2,10 m |
| VENT_H | 2,10 m |
| LINEA_EXTERIOR | :cara_exterior |
| 10 cm (A, S-10) | 2 placas + montante 48 con lana + 2 placas = 98 mm |
| 20 cm (F, G180-20) | placa + mortero 15 + gero 125 + lana 35 + placa = 200 mm |
| 30 cm (G, exterior) | monocapa 15 + gero 125 + mortero 15 + cámara 20 + lana 100 + 2 placas = 300 mm |

---

### Losa de 20 cm

Levanta la losa de hormigón de 20 cm a partir de su contorno: SketchUp arma las caras, el script deja abiertos los huecos (escalera, ascensor, patinillos), une la losa y talla las ranuras de 10 × 5 cm de las correderas que llegan al suelo.

**Archivo:** `sketchup/losa.rb`  
**Lee las capas:** `AG - LOSA 20CM`  
**Genera en:** `AG - LOSA 3D`

**Paso a paso**

1. Dibuja el contorno cerrado de la losa a nivel de suelo (cara superior).
2. Dibuja los huecos como contornos cerrados por dentro, en la misma capa.
3. Selecciona, pega el script y Enter.
4. Puedes seleccionar las líneas sueltas o el DWG importado entero, sin explotarlo: el script lee dentro de sus componentes.

| Parámetro | Valor por defecto |
|---|---|
| ESPESOR | 0,20 m hacia abajo |
| Ranuras | 10 × 5 cm bajo las correderas a nivel de suelo |

---

### Ranuras en losa hecha a mano

Sobre una losa que modelaste como grupo, talla la ranura de 10 × 5 cm donde va el marco embutido de cada ventana corredera.

**Archivo:** `sketchup/ranuras_correderas.rb`  
**Lee las capas:** `Grupo de la losa (selección)`, `Usa las líneas AG - VENT CORREDERA del mismo contexto`  
**Genera en:** `Dentro del grupo de la losa`

**Paso a paso**

1. Modela la losa como grupo, con la cara superior a nivel del suelo.
2. Selecciona el grupo de la losa, pega el script y Enter.
3. Puedes seleccionar las líneas sueltas o el DWG importado entero, sin explotarlo: el script lee dentro de sus componentes.

| Parámetro | Valor por defecto |
|---|---|
| RANURA_A | 0,10 m |
| RANURA_P | 0,05 m |

---

### Escalera en U

Escalera de dos tramos en U con rellano al fondo, peldaños macizos sobre losa inclinada en hormigón claro y baranda de barrotes negros por el lado del ojo, apoyada sobre los peldaños. Calcula sola el número de peldaños, la contrahuella y la huella.

**Archivo:** `sketchup/escalera_u.rb`  
**Lee las capas:** `AG - ESCALERA (rectángulo + línea al lado de entrada)`  
**Genera en:** `AG - ESCALERA 3D`

**Paso a paso**

1. Dibuja a nivel de suelo el rectángulo cerrado que ocupa la escalera.
2. Dibuja una línea desde el centro del rectángulo hasta el lado por donde se entra y se sale.
3. Selecciona el rectángulo y la línea, pega el script y Enter.
4. Puedes seleccionar las líneas sueltas o el DWG importado entero, sin explotarlo: el script lee dentro de sus componentes.

| Parámetro | Valor por defecto |
|---|---|
| ALTURA | 2,70 m (suelo a suelo) |
| ANCHO | 1,00 m por tramo |
| Peldaños | 16 de 16,9 cm, 8 por tramo |
| Huella | máx. 30 cm, mín. 28 cm |
| SUBE_POR | :derecha |
| Baranda | 0,90 m sobre los peldaños, retirada 5 cm |

---

### Puerta interior abatible

Marco 90 × 210 (perfil 5 × 10), hoja lisa blanca 80 × 205 × 5, manilla de palanca inox, 3 bisagras. Abierta a 90°. Si lo corres sin selección, actualiza las puertas ya puestas.

**Archivo:** `sketchup/puerta_abatible_int.rb`  
**Lee las capas:** `AG - PUERTA ABATIBLE 90 INT`  
**Genera en:** `AG - PUERTAS 3D`

**Paso a paso**

1. Línea de 90 cm en el eje del muro.
2. En el extremo de la bisagra, pega una línea corta (10–30 cm) en la misma capa, apuntando hacia donde abre la hoja. Sin marca: bisagra al inicio de la línea y apertura según ABRE_HACIA.
3. Selecciona, pega el script y Enter.
4. Puedes seleccionar las líneas sueltas o el DWG importado entero, sin explotarlo: el script lee dentro de sus componentes.

| Parámetro | Valor por defecto |
|---|---|
| ABRE_HACIA | :izquierda |
| APERTURA_GRADOS | 90 |
| MANILLA_Z | 1,05 m |

---

### Puerta de acceso

Puerta de vivienda estilo seguridad: marco 100 × 210, hoja gris oscuro 90 × 205 × 5, placa larga con manilla, segundo cilindro y mirilla en negro mate.

**Archivo:** `sketchup/puerta_acceso.rb`  
**Lee las capas:** `AG - PUERTA ABATIBLE ACCESO`  
**Genera en:** `AG - PUERTAS 3D`

**Paso a paso**

1. Línea de 100 cm en el eje del muro.
2. En el extremo de la bisagra, pega una línea corta (10–30 cm) en la misma capa, apuntando hacia donde abre la hoja.
3. Selecciona, pega el script y Enter.
4. Puedes seleccionar las líneas sueltas o el DWG importado entero, sin explotarlo: el script lee dentro de sus componentes.

| Parámetro | Valor por defecto |
|---|---|
| ANCHO | 1,00 m |
| Manilla / cilindro / mirilla | 1,05 / 1,35 / 1,55 m |

---

### Puerta corredera interior

Corredera empotrada en el muro, abierta al 80 %: marco 90 × 210 con la jamba del cajón partida, hoja blanca 80 × 205 × 4, uñero embutido inox y tirador de canto.

**Archivo:** `sketchup/puerta_corredera_int.rb`  
**Lee las capas:** `AG - PUERTA CORREDERA 90 INT`  
**Genera en:** `AG - PUERTAS 3D`

**Paso a paso**

1. Línea de 90 cm en el eje del muro, empezando por el lado donde se esconde la hoja.
2. Selecciona, pega el script y Enter.
3. Puedes seleccionar las líneas sueltas o el DWG importado entero, sin explotarlo: el script lee dentro de sus componentes.

| Parámetro | Valor por defecto |
|---|---|
| APERTURA | 0,80 |
| MONTAJE | :empotrada (o :superficie) |

---

### Ventanas

Carpintería de aluminio negro con perfiles de 50 mm: fija, corredera de 2 hojas (marco embutido 5 cm en la losa), abatible y batiente de eje inferior. Esquinas a inglete con montante en cada quiebre.

**Archivo:** `sketchup/ventanas.rb`  
**Lee las capas:** `AG - VENT FIJA`, `AG - VENT CORREDERA`, `AG - VENT ABATIBLE`, `AG - VENT BATIENTE`  
**Genera en:** `AG - VENTANAS 3D`

**Paso a paso**

1. Dibuja la línea en el plano del vidrio, a la altura del antepecho (en CAD: polilínea con Elevación = antepecho).
2. Cada quiebre o división de la línea es un montante.
3. Selecciona (puedes mezclar tipos), pega el script y Enter.
4. Puedes seleccionar las líneas sueltas o el DWG importado entero, sin explotarlo: el script lee dentro de sus componentes.

| Parámetro | Valor por defecto |
|---|---|
| VENT_H | 2,10 m |
| Perfiles | 50 mm (marco, montante, hoja) |
| Corredera | marco 10 cm, cruce 5 cm, embutido 5 cm |
| INCLINACION | 10° (batiente) |
| MANILLA_Z | 1,10 m |

---

### Celosía de lamas

Celosía de lamas verticales de aluminio negro de losa a losa (2,50 m), con perfil inferior y superior de 40 × 40 y montantes en los quiebres. El script de muros deja ese tramo abierto en toda su altura.

**Archivo:** `sketchup/celosia.rb`  
**Lee las capas:** `AG - CELOSIA`  
**Genera en:** `AG - CELOSIA 3D`

**Paso a paso**

1. Dibuja la línea a nivel de suelo, en el plano donde van las lamas (como una ventana fija).
2. Córrelo antes que los muros, o al menos ten la línea dibujada, para que el muro deje el hueco.
3. Selecciona, pega el script y Enter.
4. Puedes seleccionar las líneas sueltas o el DWG importado entero, sin explotarlo: el script lee dentro de sus componentes.

| Parámetro | Valor por defecto |
|---|---|
| H | 2,50 m |
| Lamas | 20 × 40 mm cada 8 cm |
| Perfiles | 40 × 40 mm arriba y abajo |
| MAX_SPAN | 3,00 m entre montantes |

---

### Barandas

Baranda de barrotes verticales en aluminio negro de 1,10 m. Barrotes y montantes como componentes para que pese poco.

**Archivo:** `sketchup/barandas.rb`  
**Lee las capas:** `AG - BARANDA`  
**Genera en:** `AG - BARANDA 3D`

**Paso a paso**

1. Línea a nivel de suelo terminado, puede tener quiebres y curvas.
2. Selecciona, pega el script y Enter.
3. Puedes seleccionar las líneas sueltas o el DWG importado entero, sin explotarlo: el script lee dentro de sus componentes.

| Parámetro | Valor por defecto |
|---|---|
| H | 1,10 m |
| Pasamanos | 30 × 30 mm |
| Travesaño inferior | 25 × 25 mm a 4 cm |
| Barrotes | 15 × 15 mm cada 11 cm |
| Montantes | 30 × 30 mm cada ≤ 1,80 m |

## Requisitos

- SketchUp 2025 (probado en la versión en español).
- AutoCAD con soporte AutoLISP (para los `.lsp`).
- Unidades del modelo en metros o centímetros.

## Licencia

MIT. Ver [LICENSE](LICENSE).
