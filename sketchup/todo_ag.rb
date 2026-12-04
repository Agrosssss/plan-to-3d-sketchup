# TODO AG - corre todos los scripts AG seguidos, en el orden correcto
# Uso: importa el DWG, entra en el, Ctrl+A y pega este archivo en la Consola Ruby
# (o guardalo y escribe en la consola:  load 'C:/ruta/todo_ag.rb'  ).
# Cada paso usa la misma seleccion. Los avisos se juntan en un solo resumen al final.
# Cada paso es una operacion aparte: para deshacerlo todo hay que pulsar Ctrl+Z varias veces.
module UI
  class << self
    alias_method :ag_mb_orig, :messagebox unless method_defined?(:ag_mb_orig)
    def messagebox(*a)
      if $AG_LOG
        $AG_LOG << "#{$AG_PASO}: #{a[0]}"
        1
      else
        ag_mb_orig(*a)
      end
    end
  end
end
module AGTodo
  def self.paso(nombre)
    $AG_PASO = nombre
    sel = Sketchup.active_model.selection
    sel.clear
    sel.add($AG_SEL.select(&:valid?))
    Sketchup.status_text = "TODO AG: #{nombre}..."
  end
end
$AG_SEL = Sketchup.active_model.selection.to_a.dup
$AG_LOG = []

# ======================= Puerta abatible 90 interior (puerta_abatible_int.rb) =======================
AGTodo.paso('Puerta abatible 90 interior')
begin
# Puerta abatible interior AG - puerta interior abatible con marco y manilla
# Uso: dibuja una linea en el suelo, de un lado al otro del vano, en el eje
# del muro (etiqueta 'AG - PUERTA ABATIBLE 90 INT'). EMPIEZA la linea en el lado de las bisagras.
# Seleccionala(s), pega este script en la Consola Ruby y pulsa Enter.
# Todo se deshace con un solo Ctrl+Z.

# ---- AGLineas: lee lineas por etiqueta, tambien dentro de grupos y componentes
# (por ejemplo los bloques de un DWG importado), y las copia a un grupo temporal
# para que las de una etiqueta no se mezclen con las de otra.
module AGLineas
  def self.tmp?(e)
    e.respond_to?(:get_attribute) && e.get_attribute('AG', 'tmp')
  end

  # recorre entidades con su transformacion acumulada
  def self.visitar(ents, tr, filtro, &blk)
    ents.each do |e|
      next unless e.valid?
      if e.is_a?(Sketchup::Edge)
        blk.call(e, tr) if filtro.call(e.layer.name.upcase)
      elsif e.is_a?(Sketchup::Group) || e.is_a?(Sketchup::ComponentInstance)
        next if tmp?(e)
        next if e.layer.name.upcase.include?(' 3D')
        sub = e.is_a?(Sketchup::Group) ? e.entities : e.definition.entities
        visitar(sub, tr * e.transformation, filtro, &blk)
      end
    end
  end

  # segmentos [a, b] (en coordenadas del contexto activo) de las lineas que pasan el filtro
  def self.segmentos(fuentes, &filtro)
    out = []
    visitar(fuentes, Geom::Transformation.new, filtro) do |e, tr|
      out << [e.start.position.transform(tr), e.end.position.transform(tr), e.layer]
    end
    out
  end

  # parte cada segmento donde le llega el extremo de otro (encuentros en T),
  # para que las lineas compartan vertice aunque en el DWG no estuvieran divididas
  def self.partir(segs)
    pts = segs.flat_map { |a, b, _l| [a, b] }
    out = []
    segs.each do |a, b, l|
      d = Geom::Vector3d.new(b.x - a.x, b.y - a.y, b.z - a.z)
      len = d.length
      if len < 0.0005.m
        next
      end
      ts = pts.map do |p|
        t = ((p.x - a.x) * d.x + (p.y - a.y) * d.y + (p.z - a.z) * d.z) / (len * len)
        next nil if t <= 0.0005 || t >= 0.9995
        q = Geom::Point3d.new(a.x + d.x * t, a.y + d.y * t, a.z + d.z * t)
        q.distance(p) < 0.001.m ? t : nil
      end.compact.uniq.sort
      cortes = [0.0] + ts + [1.0]
      cortes.each_cons(2) do |t0, t1|
        next if (t1 - t0) * len < 0.0005.m
        out << [Geom::Point3d.new(a.x + d.x * t0, a.y + d.y * t0, a.z + d.z * t0),
                Geom::Point3d.new(a.x + d.x * t1, a.y + d.y * t1, a.z + d.z * t1), l]
      end
    end
    out
  end

  # copia las lineas a un grupo temporal en el contexto activo; devuelve [grupo, aristas]
  def self.recoger(model, fuentes, &filtro)
    segs = partir(segmentos(fuentes, &filtro))
    tmp = model.active_entities.add_group
    tmp.set_attribute('AG', 'tmp', true)
    segs.each do |a, b, layer|
      next if a.distance(b) < 0.0005.m
      r = tmp.entities.add_line(a, b)
      r.layer = layer if r
    end
    # al cruzarse, SketchUp parte las aristas: cada trozo recupera la etiqueta de su linea
    edges = tmp.entities.grep(Sketchup::Edge)
    edges.each do |e|
      m = Geom::Point3d.linear_combination(0.5, e.start.position, 0.5, e.end.position)
      s = segs.find do |a, b, _l|
        d = Geom::Vector3d.new(b.x - a.x, b.y - a.y, b.z - a.z)
        d.length > 0 && m.distance_to_line([a, d]) < 0.001.m &&
          (m.x - a.x) * d.x + (m.y - a.y) * d.y + (m.z - a.z) * d.z >= -0.001.m &&
          (m.x - b.x) * d.x + (m.y - b.y) * d.y + (m.z - b.z) * d.z <= 0.001.m
      end
      e.layer = s[2] if s
    end
    [tmp, edges]
  end

  def self.borrar(*grupos)
    grupos.flatten.each { |g| g.erase! if g && g.valid? }
  end
end



module Puerta1AG
  # ---- medidas (puedes cambiarlas) ----
  ANCHO       = 0.90.m   # ancho exterior del marco
  ALTO        = 2.10.m   # alto exterior del marco
  MARCO_ANCHO = 0.05.m   # marco 5 cm (en la cara)
  MARCO_PROF  = 0.10.m   # marco 10 cm (profundidad)
  HOJA_ESP    = 0.05.m   # espesor de la hoja
  MANILLA_Z   = 1.05.m   # altura de la manilla
  MANILLA_X   = 0.06.m   # distancia de la manilla al canto de la hoja
  ABRE_HACIA  = :izquierda  # :izquierda o :derecha, mirando desde el inicio de la linea
  APERTURA_GRADOS = 90      # 0 = cerrada, 90 = abierta en angulo recto
  BISAGRAS_Z  = [0.20.m, 1.00.m, 1.80.m]  # altura de la base de cada bisagra (10 cm de alto)
  COLOR_HOJA  = [244, 243, 239]  # blanco (cambia el material Puerta1_Hoja por madera si quieres)
  COLOR_MARCO = [244, 243, 239]
  COLOR_METAL = [185, 186, 188]  # acero inox satinado

  def self.material(model, name, rgb)
    m = model.materials[name] || model.materials.add(name)
    m.color = Sketchup::Color.new(*rgb) unless m.texture
    m
  end

  # caja alineada a ejes, de p0 a p1 (esquinas opuestas)
  def self.cube(ents, p0, p1, mat, name)
    x0, x1 = [p0[0], p1[0]].minmax
    y0, y1 = [p0[1], p1[1]].minmax
    z0, z1 = [p0[2], p1[2]].minmax
    g = ents.add_group
    g.name = name
    f = g.entities.add_face([x0, y0, z0], [x1, y0, z0], [x1, y1, z0], [x0, y1, z0])
    f.reverse! if f.normal.z < 0
    f.pushpull(z1 - z0)
    g.material = mat
    g
  end

  def self.cyl(ents, center, normal, r, len, mat, name, segs = 16)
    g = ents.add_group
    g.name = name
    edges = g.entities.add_circle(center, normal, r, segs)
    f = g.entities.add_face(edges)
    f.reverse! if f.normal.dot(normal) < 0
    f.pushpull(len)
    g.material = mat
    g
  end

  def self.build_definition(model, side)
    name = "Puerta_1_#{side}"
    d = model.definitions[name] || model.definitions.add(name)
    d.entities.clear!
    e = d.entities
    hoja_m  = material(model, 'Puerta1_Hoja', COLOR_HOJA)
    marco_m = material(model, 'Puerta1_Marco', COLOR_MARCO)
    metal   = material(model, 'Puerta1_Manilla', COLOR_METAL)
    s  = side == :izquierda ? 1 : -1   # lado hacia donde abre (+Y local = izquierda)
    pm = MARCO_PROF / 2.0
    # marco: dos jambas y cabecero, centrado en el eje del muro
    cube(e, [0, -pm, 0], [MARCO_ANCHO, pm, ALTO], marco_m, 'Jamba')
    cube(e, [ANCHO - MARCO_ANCHO, -pm, 0], [ANCHO, pm, ALTO], marco_m, 'Jamba')
    cube(e, [MARCO_ANCHO, -pm, ALTO - MARCO_ANCHO], [ANCHO - MARCO_ANCHO, pm, ALTO], marco_m, 'Cabecero')
    # hoja: enrasada con la cara del marco del lado hacia donde abre
    hx0 = MARCO_ANCHO
    hx1 = ANCHO - MARCO_ANCHO
    hz1 = ALTO - MARCO_ANCHO
    yf  = s * pm               # cara exterior (lado de apertura)
    yb  = s * (pm - HOJA_ESP)  # cara interior
    hoja = e.add_group
    hoja.name = 'Hoja'
    he = hoja.entities
    cube(he, [hx0, yb, 0.005.m], [hx1, yf, hz1], hoja_m, 'Hoja_panel')
    # manillas a ambos lados (palanca hacia las bisagras)
    mx = hx1 - MANILLA_X
    [[yf, s], [yb, -s]].each do |face_y, dir|
      n = Geom::Vector3d.new(0, dir, 0)
      cyl(he, Geom::Point3d.new(mx, face_y, MANILLA_Z), n, 0.026.m, 0.008.m, metal, 'Roseta')
      cyl(he, Geom::Point3d.new(mx, face_y, MANILLA_Z), n, 0.009.m, 0.064.m, metal, 'Cuello')
      y_l = face_y + dir * 0.055.m
      cyl(he, Geom::Point3d.new(mx + 0.009.m, y_l, MANILLA_Z), Geom::Vector3d.new(-1, 0, 0),
          0.009.m, 0.13.m, metal, 'Palanca')
    end
    # bisagras: 3 canutos en el eje de giro (no giran con la hoja)
    BISAGRAS_Z.each do |bz|
      cyl(e, Geom::Point3d.new(hx0, yf, bz), Z_AXIS, 0.008.m, 0.10.m, metal, 'Bisagra', 12)
    end
    # abrir la hoja girando sobre el canto de las bisagras
    if APERTURA_GRADOS != 0
      eje = Geom::Point3d.new(hx0, yf, 0)
      hoja.transform!(Geom::Transformation.rotation(eje, Z_AXIS, s * APERTURA_GRADOS.degrees))
    end
    d
  end

  # puertas a partir de los segmentos: una linea larga es el vano; si en un extremo
  # tiene pegada una linea corta (la "marca"), ese extremo es la bisagra y la marca
  # apunta hacia donde abre la hoja. Sin marca: bisagra al inicio y ABRE_HACIA.
  def self.puertas_de(segs)
    tol = 0.002.m
    len = lambda { |s| Math.hypot(s[1].x - s[0].x, s[1].y - s[0].y) }
    largos = segs.select { |s| len.call(s) >= 0.40.m }
    cortos = segs - largos
    out = []
    largos.each do |a, b, _l|
      marca = nil
      bis = nil
      cortos.each do |c|
        [a, b].each do |p|
          q = [c[0], c[1]].find { |x| x.distance(p) < tol }
          next unless q
          otro = q.equal?(c[0]) ? c[1] : c[0]
          marca = otro
          bis = p
        end
        break if marca
      end
      if marca
        lat = bis.equal?(a) ? b : a
        cz = (lat.x - bis.x) * (marca.y - bis.y) - (lat.y - bis.y) * (marca.x - bis.x)
        out << [bis, lat, cz > 0 ? :izquierda : :derecha]
      else
        out << [a, b, ABRE_HACIA]
      end
    end
    out
  end

  def self.run
    model = Sketchup.active_model
    edges = AGLineas.segmentos(model.selection.to_a) { |n| n.include?('PUERTA ABATIBLE 90') && !n.include?('3D') }
    if edges.empty?
      # sin lineas seleccionadas: solo actualiza las puertas que ya existen
      model.start_operation('Actualizar Puerta 1', true)
      n = 0
      [:izquierda, :derecha].each do |side|
        next unless model.definitions["Puerta_1_#{side}"]
        build_definition(model, side)
        n += model.definitions["Puerta_1_#{side}"].instances.size
      end
      model.commit_operation
      UI.messagebox(n > 0 ? "Actualizadas #{n} puertas existentes (apertura #{APERTURA_GRADOS} grados)." : 'Selecciona las lineas de las puertas primero.')
      return
    end
    model.start_operation('Puerta abatible interior AG', true)
    defs = {}
    puertas = puertas_de(edges)
    tag = model.layers['AG - PUERTAS 3D'] || model.layers.add('AG - PUERTAS 3D')
    avisos = []
    puertas.each do |a, b, lado|
      defn = (defs[lado] ||= build_definition(model, lado))
      v = Geom::Vector3d.new(b.x - a.x, b.y - a.y, 0)
      next if v.length < 0.01.m
      d = v.normalize
      t = Geom::Transformation.axes(Geom::Point3d.new(a.x, a.y, a.z), d, Z_AXIS * d, Z_AXIS)
      inst = model.active_entities.add_instance(defn, t)
      inst.layer = tag
      dl = (v.length - ANCHO).abs
      avisos << format('%.1f cm', v.length.to_m * 100) if dl > 0.01.m
    end
    model.commit_operation
    msg = "Listo: #{puertas.size} puerta(s) en la etiqueta AG - PUERTAS 3D."
    msg += "\nOjo: hay lineas que no miden 90 cm (#{avisos.join(', ')}). La puerta se puso igual, desde el inicio de la linea." unless avisos.empty?
    UI.messagebox(msg)
  rescue => err
    model.abort_operation if model
    UI.messagebox("Error: #{err.message}")
  end
end

Puerta1AG.run

rescue Exception => e
  $AG_LOG << "Puerta abatible 90 interior: ERROR #{e.message}"
end

# ======================= Puerta de acceso (puerta_acceso.rb) =======================
AGTodo.paso('Puerta de acceso')
begin
# Puerta de acceso AG - puerta de acceso a vivienda (seguridad): gris oscuro, placa con
# manilla, segundo cilindro de seguridad y mirilla
# Uso: dibuja una linea de 100 cm en el suelo, de un lado al otro del vano, en el eje
# del muro (etiqueta 'AG - PUERTA ABATIBLE ACCESO'). EMPIEZA la linea en el lado de las bisagras.
# Seleccionala(s), pega este script en la Consola Ruby y pulsa Enter.
# Todo se deshace con un solo Ctrl+Z.

# ---- AGLineas: lee lineas por etiqueta, tambien dentro de grupos y componentes
# (por ejemplo los bloques de un DWG importado), y las copia a un grupo temporal
# para que las de una etiqueta no se mezclen con las de otra.
module AGLineas
  def self.tmp?(e)
    e.respond_to?(:get_attribute) && e.get_attribute('AG', 'tmp')
  end

  # recorre entidades con su transformacion acumulada
  def self.visitar(ents, tr, filtro, &blk)
    ents.each do |e|
      next unless e.valid?
      if e.is_a?(Sketchup::Edge)
        blk.call(e, tr) if filtro.call(e.layer.name.upcase)
      elsif e.is_a?(Sketchup::Group) || e.is_a?(Sketchup::ComponentInstance)
        next if tmp?(e)
        next if e.layer.name.upcase.include?(' 3D')
        sub = e.is_a?(Sketchup::Group) ? e.entities : e.definition.entities
        visitar(sub, tr * e.transformation, filtro, &blk)
      end
    end
  end

  # segmentos [a, b] (en coordenadas del contexto activo) de las lineas que pasan el filtro
  def self.segmentos(fuentes, &filtro)
    out = []
    visitar(fuentes, Geom::Transformation.new, filtro) do |e, tr|
      out << [e.start.position.transform(tr), e.end.position.transform(tr), e.layer]
    end
    out
  end

  # parte cada segmento donde le llega el extremo de otro (encuentros en T),
  # para que las lineas compartan vertice aunque en el DWG no estuvieran divididas
  def self.partir(segs)
    pts = segs.flat_map { |a, b, _l| [a, b] }
    out = []
    segs.each do |a, b, l|
      d = Geom::Vector3d.new(b.x - a.x, b.y - a.y, b.z - a.z)
      len = d.length
      if len < 0.0005.m
        next
      end
      ts = pts.map do |p|
        t = ((p.x - a.x) * d.x + (p.y - a.y) * d.y + (p.z - a.z) * d.z) / (len * len)
        next nil if t <= 0.0005 || t >= 0.9995
        q = Geom::Point3d.new(a.x + d.x * t, a.y + d.y * t, a.z + d.z * t)
        q.distance(p) < 0.001.m ? t : nil
      end.compact.uniq.sort
      cortes = [0.0] + ts + [1.0]
      cortes.each_cons(2) do |t0, t1|
        next if (t1 - t0) * len < 0.0005.m
        out << [Geom::Point3d.new(a.x + d.x * t0, a.y + d.y * t0, a.z + d.z * t0),
                Geom::Point3d.new(a.x + d.x * t1, a.y + d.y * t1, a.z + d.z * t1), l]
      end
    end
    out
  end

  # copia las lineas a un grupo temporal en el contexto activo; devuelve [grupo, aristas]
  def self.recoger(model, fuentes, &filtro)
    segs = partir(segmentos(fuentes, &filtro))
    tmp = model.active_entities.add_group
    tmp.set_attribute('AG', 'tmp', true)
    segs.each do |a, b, layer|
      next if a.distance(b) < 0.0005.m
      r = tmp.entities.add_line(a, b)
      r.layer = layer if r
    end
    # al cruzarse, SketchUp parte las aristas: cada trozo recupera la etiqueta de su linea
    edges = tmp.entities.grep(Sketchup::Edge)
    edges.each do |e|
      m = Geom::Point3d.linear_combination(0.5, e.start.position, 0.5, e.end.position)
      s = segs.find do |a, b, _l|
        d = Geom::Vector3d.new(b.x - a.x, b.y - a.y, b.z - a.z)
        d.length > 0 && m.distance_to_line([a, d]) < 0.001.m &&
          (m.x - a.x) * d.x + (m.y - a.y) * d.y + (m.z - a.z) * d.z >= -0.001.m &&
          (m.x - b.x) * d.x + (m.y - b.y) * d.y + (m.z - b.z) * d.z <= 0.001.m
      end
      e.layer = s[2] if s
    end
    [tmp, edges]
  end

  def self.borrar(*grupos)
    grupos.flatten.each { |g| g.erase! if g && g.valid? }
  end
end



module Puerta2AG
  # ---- medidas (puedes cambiarlas) ----
  ANCHO       = 1.00.m   # ancho exterior del marco
  ALTO        = 2.10.m   # alto exterior del marco
  MARCO_ANCHO = 0.05.m   # marco 5 cm (en la cara)
  MARCO_PROF  = 0.10.m   # marco 10 cm (profundidad)
  HOJA_ESP    = 0.05.m   # espesor de la hoja
  MANILLA_Z   = 1.05.m   # altura de la manilla
  MANILLA_X   = 0.06.m   # distancia de la manilla al canto de la hoja
  ABRE_HACIA  = :izquierda  # :izquierda o :derecha, mirando desde el inicio de la linea
  COLOR_HOJA  = [62, 64, 67]    # gris oscuro
  COLOR_MARCO = [52, 54, 57]    # gris oscuro, un tono mas
  COLOR_METAL = [24, 24, 25]    # herrajes negro mate
  CILINDRO_Z  = 1.35.m          # segundo seguro (cerradura superior)
  MIRILLA_Z   = 1.55.m          # altura de la mirilla
  ETIQUETA    = 'PUERTA ABATIBLE ACCESO' # la etiqueta de las lineas debe contener este texto

  def self.material(model, name, rgb)
    m = model.materials[name] || model.materials.add(name)
    m.color = Sketchup::Color.new(*rgb) unless m.texture
    m
  end

  # caja alineada a ejes, de p0 a p1 (esquinas opuestas)
  def self.cube(ents, p0, p1, mat, name)
    x0, x1 = [p0[0], p1[0]].minmax
    y0, y1 = [p0[1], p1[1]].minmax
    z0, z1 = [p0[2], p1[2]].minmax
    g = ents.add_group
    g.name = name
    f = g.entities.add_face([x0, y0, z0], [x1, y0, z0], [x1, y1, z0], [x0, y1, z0])
    f.reverse! if f.normal.z < 0
    f.pushpull(z1 - z0)
    g.material = mat
    g
  end

  def self.cyl(ents, center, normal, r, len, mat, name, segs = 16)
    g = ents.add_group
    g.name = name
    edges = g.entities.add_circle(center, normal, r, segs)
    f = g.entities.add_face(edges)
    f.reverse! if f.normal.dot(normal) < 0
    f.pushpull(len)
    g.material = mat
    g
  end

  def self.build_definition(model, side)
    name = "Puerta_2_#{side}"
    d = model.definitions[name] || model.definitions.add(name)
    d.entities.clear!
    e = d.entities
    hoja_m  = material(model, 'Puerta2_Hoja', COLOR_HOJA)
    marco_m = material(model, 'Puerta2_Marco', COLOR_MARCO)
    metal   = material(model, 'Puerta2_Herraje', COLOR_METAL)
    s  = side == :izquierda ? 1 : -1   # lado hacia donde abre (+Y local = izquierda)
    pm = MARCO_PROF / 2.0
    # marco: dos jambas y cabecero, centrado en el eje del muro
    cube(e, [0, -pm, 0], [MARCO_ANCHO, pm, ALTO], marco_m, 'Jamba')
    cube(e, [ANCHO - MARCO_ANCHO, -pm, 0], [ANCHO, pm, ALTO], marco_m, 'Jamba')
    cube(e, [MARCO_ANCHO, -pm, ALTO - MARCO_ANCHO], [ANCHO - MARCO_ANCHO, pm, ALTO], marco_m, 'Cabecero')
    # hoja: enrasada con la cara del marco del lado hacia donde abre
    hx0 = MARCO_ANCHO
    hx1 = ANCHO - MARCO_ANCHO
    hz1 = ALTO - MARCO_ANCHO
    yf  = s * pm               # cara exterior (lado de apertura)
    yb  = s * (pm - HOJA_ESP)  # cara interior
    hoja = e.add_group
    hoja.name = 'Hoja'
    he = hoja.entities
    cube(he, [hx0, yb, 0.005.m], [hx1, yf, hz1], hoja_m, 'Hoja_panel')
    # herrajes a ambos lados: placa larga + manilla, cilindro superior y mirilla
    mx = hx1 - MANILLA_X
    cx = (hx0 + hx1) / 2.0
    [[yf, s], [yb, -s]].each do |face_y, dir|
      n = Geom::Vector3d.new(0, dir, 0)
      y1 = face_y + dir * 0.010.m
      cube(he, [mx - 0.018.m, face_y, MANILLA_Z - 0.13.m], [mx + 0.018.m, y1, MANILLA_Z + 0.11.m], metal, 'Placa')
      cyl(he, Geom::Point3d.new(mx, y1, MANILLA_Z), n, 0.009.m, 0.054.m, metal, 'Cuello')
      y_l = face_y + dir * 0.055.m
      cyl(he, Geom::Point3d.new(mx + 0.009.m, y_l, MANILLA_Z), Geom::Vector3d.new(-1, 0, 0),
          0.009.m, 0.13.m, metal, 'Palanca')
      cyl(he, Geom::Point3d.new(mx, face_y, CILINDRO_Z), n, 0.022.m, 0.008.m, metal, 'Roseta_cilindro')
      cyl(he, Geom::Point3d.new(cx, face_y, MIRILLA_Z), n, 0.012.m, 0.006.m, metal, 'Mirilla')
    end
    d
  end

  # puertas a partir de los segmentos: una linea larga es el vano; si en un extremo
  # tiene pegada una linea corta (la "marca"), ese extremo es la bisagra y la marca
  # apunta hacia donde abre la hoja. Sin marca: bisagra al inicio y ABRE_HACIA.
  def self.puertas_de(segs)
    tol = 0.002.m
    len = lambda { |s| Math.hypot(s[1].x - s[0].x, s[1].y - s[0].y) }
    largos = segs.select { |s| len.call(s) >= 0.40.m }
    cortos = segs - largos
    out = []
    largos.each do |a, b, _l|
      marca = nil
      bis = nil
      cortos.each do |c|
        [a, b].each do |p|
          q = [c[0], c[1]].find { |x| x.distance(p) < tol }
          next unless q
          otro = q.equal?(c[0]) ? c[1] : c[0]
          marca = otro
          bis = p
        end
        break if marca
      end
      if marca
        lat = bis.equal?(a) ? b : a
        cz = (lat.x - bis.x) * (marca.y - bis.y) - (lat.y - bis.y) * (marca.x - bis.x)
        out << [bis, lat, cz > 0 ? :izquierda : :derecha]
      else
        out << [a, b, ABRE_HACIA]
      end
    end
    out
  end

  def self.run
    model = Sketchup.active_model
    edges = AGLineas.segmentos(model.selection.to_a) { |n| n.include?(ETIQUETA) && !n.include?('3D') }
    if edges.empty?
      UI.messagebox('Selecciona las lineas de las puertas primero.')
      return
    end
    model.start_operation('Puerta de acceso AG', true)
    defs = {}
    puertas = puertas_de(edges)
    tag = model.layers['AG - PUERTAS 3D'] || model.layers.add('AG - PUERTAS 3D')
    avisos = []
    puertas.each do |a, b, lado|
      defn = (defs[lado] ||= build_definition(model, lado))
      v = Geom::Vector3d.new(b.x - a.x, b.y - a.y, 0)
      next if v.length < 0.01.m
      d = v.normalize
      t = Geom::Transformation.axes(Geom::Point3d.new(a.x, a.y, a.z), d, Z_AXIS * d, Z_AXIS)
      inst = model.active_entities.add_instance(defn, t)
      inst.layer = tag
      dl = (v.length - ANCHO).abs
      avisos << format('%.1f cm', v.length.to_m * 100) if dl > 0.01.m
    end
    model.commit_operation
    msg = "Listo: #{puertas.size} puerta(s) de acceso en la etiqueta AG - PUERTAS 3D."
    msg += "\nOjo: hay lineas que no miden 100 cm (#{avisos.join(', ')}). La puerta se puso igual, desde el inicio de la linea." unless avisos.empty?
    UI.messagebox(msg)
  rescue => err
    model.abort_operation if model
    UI.messagebox("Error: #{err.message}")
  end
end

Puerta2AG.run

rescue Exception => e
  $AG_LOG << "Puerta de acceso: ERROR #{e.message}"
end

# ======================= Puerta corredera (puerta_corredera_int.rb) =======================
AGTodo.paso('Puerta corredera')
begin
# Puerta corredera interior AG - puerta interior corredera (empotrada en el muro), abierta al 80 %
# Uso: dibuja una linea de 90 cm en el suelo, de un lado al otro del vano, en el eje
# del muro (etiqueta 'AG - PUERTA CORREDERA 90'). EMPIEZA la linea en el lado
# hacia donde se esconde la puerta. Seleccionala(s), pega este script en la
# Consola Ruby y pulsa Enter. Todo se deshace con un solo Ctrl+Z.

# ---- AGLineas: lee lineas por etiqueta, tambien dentro de grupos y componentes
# (por ejemplo los bloques de un DWG importado), y las copia a un grupo temporal
# para que las de una etiqueta no se mezclen con las de otra.
module AGLineas
  def self.tmp?(e)
    e.respond_to?(:get_attribute) && e.get_attribute('AG', 'tmp')
  end

  # recorre entidades con su transformacion acumulada
  def self.visitar(ents, tr, filtro, &blk)
    ents.each do |e|
      next unless e.valid?
      if e.is_a?(Sketchup::Edge)
        blk.call(e, tr) if filtro.call(e.layer.name.upcase)
      elsif e.is_a?(Sketchup::Group) || e.is_a?(Sketchup::ComponentInstance)
        next if tmp?(e)
        next if e.layer.name.upcase.include?(' 3D')
        sub = e.is_a?(Sketchup::Group) ? e.entities : e.definition.entities
        visitar(sub, tr * e.transformation, filtro, &blk)
      end
    end
  end

  # segmentos [a, b] (en coordenadas del contexto activo) de las lineas que pasan el filtro
  def self.segmentos(fuentes, &filtro)
    out = []
    visitar(fuentes, Geom::Transformation.new, filtro) do |e, tr|
      out << [e.start.position.transform(tr), e.end.position.transform(tr), e.layer]
    end
    out
  end

  # parte cada segmento donde le llega el extremo de otro (encuentros en T),
  # para que las lineas compartan vertice aunque en el DWG no estuvieran divididas
  def self.partir(segs)
    pts = segs.flat_map { |a, b, _l| [a, b] }
    out = []
    segs.each do |a, b, l|
      d = Geom::Vector3d.new(b.x - a.x, b.y - a.y, b.z - a.z)
      len = d.length
      if len < 0.0005.m
        next
      end
      ts = pts.map do |p|
        t = ((p.x - a.x) * d.x + (p.y - a.y) * d.y + (p.z - a.z) * d.z) / (len * len)
        next nil if t <= 0.0005 || t >= 0.9995
        q = Geom::Point3d.new(a.x + d.x * t, a.y + d.y * t, a.z + d.z * t)
        q.distance(p) < 0.001.m ? t : nil
      end.compact.uniq.sort
      cortes = [0.0] + ts + [1.0]
      cortes.each_cons(2) do |t0, t1|
        next if (t1 - t0) * len < 0.0005.m
        out << [Geom::Point3d.new(a.x + d.x * t0, a.y + d.y * t0, a.z + d.z * t0),
                Geom::Point3d.new(a.x + d.x * t1, a.y + d.y * t1, a.z + d.z * t1), l]
      end
    end
    out
  end

  # copia las lineas a un grupo temporal en el contexto activo; devuelve [grupo, aristas]
  def self.recoger(model, fuentes, &filtro)
    segs = partir(segmentos(fuentes, &filtro))
    tmp = model.active_entities.add_group
    tmp.set_attribute('AG', 'tmp', true)
    segs.each do |a, b, layer|
      next if a.distance(b) < 0.0005.m
      r = tmp.entities.add_line(a, b)
      r.layer = layer if r
    end
    # al cruzarse, SketchUp parte las aristas: cada trozo recupera la etiqueta de su linea
    edges = tmp.entities.grep(Sketchup::Edge)
    edges.each do |e|
      m = Geom::Point3d.linear_combination(0.5, e.start.position, 0.5, e.end.position)
      s = segs.find do |a, b, _l|
        d = Geom::Vector3d.new(b.x - a.x, b.y - a.y, b.z - a.z)
        d.length > 0 && m.distance_to_line([a, d]) < 0.001.m &&
          (m.x - a.x) * d.x + (m.y - a.y) * d.y + (m.z - a.z) * d.z >= -0.001.m &&
          (m.x - b.x) * d.x + (m.y - b.y) * d.y + (m.z - b.z) * d.z <= 0.001.m
      end
      e.layer = s[2] if s
    end
    [tmp, edges]
  end

  def self.borrar(*grupos)
    grupos.flatten.each { |g| g.erase! if g && g.valid? }
  end
end



module Puerta3AG
  # ---- medidas (puedes cambiarlas) ----
  ANCHO       = 0.90.m   # ancho exterior del marco
  ALTO        = 2.10.m   # alto exterior del marco
  MARCO_ANCHO = 0.05.m   # marco 5 cm (en la cara)
  MARCO_PROF  = 0.10.m   # marco 10 cm (profundidad)
  HOJA_ESP    = 0.04.m   # espesor de la hoja corredera
  APERTURA    = 0.80     # 0 = cerrada, 1 = totalmente abierta
  TIRADOR_Z   = 1.05.m   # altura del tirador
  TIRADOR_X   = 0.05.m   # distancia del tirador al canto de la hoja
  MONTAJE     = :empotrada  # :empotrada (dentro del muro) o :superficie (por delante, con guia)
  COLOR_HOJA  = [244, 243, 239]
  COLOR_MARCO = [244, 243, 239]
  COLOR_METAL = [185, 186, 188]  # acero inox satinado
  COLOR_HUECO = [70, 70, 72]     # fondo del tirador embutido
  ETIQUETA    = 'PUERTA CORREDERA 90'

  def self.material(model, name, rgb)
    m = model.materials[name] || model.materials.add(name)
    m.color = Sketchup::Color.new(*rgb) unless m.texture
    m
  end

  def self.cube(ents, p0, p1, mat, name)
    x0, x1 = [p0[0], p1[0]].minmax
    y0, y1 = [p0[1], p1[1]].minmax
    z0, z1 = [p0[2], p1[2]].minmax
    return nil if (x1 - x0) < 0.0005.m || (y1 - y0) < 0.0005.m || (z1 - z0) < 0.0005.m
    g = ents.add_group
    g.name = name
    f = g.entities.add_face([x0, y0, z0], [x1, y0, z0], [x1, y1, z0], [x0, y1, z0])
    f.reverse! if f.normal.z < 0
    f.pushpull(z1 - z0)
    g.material = mat
    g
  end

  def self.build_definition(model)
    name = "Puerta_3_corredera_#{MONTAJE}_#{(APERTURA * 100).round}"
    d = model.definitions[name] || model.definitions.add(name)
    d.entities.clear!
    e = d.entities
    hoja_m  = material(model, 'Puerta3_Hoja', COLOR_HOJA)
    marco_m = material(model, 'Puerta3_Marco', COLOR_MARCO)
    metal   = material(model, 'Puerta3_Tirador', COLOR_METAL)
    hueco   = material(model, 'Puerta3_Tirador_fondo', COLOR_HUECO)
    pm = MARCO_PROF / 2.0
    ht = HOJA_ESP / 2.0
    hx0 = MARCO_ANCHO
    hx1 = ANCHO - MARCO_ANCHO
    hz1 = ALTO - MARCO_ANCHO
    lw  = hx1 - hx0                     # ancho de la hoja (80 cm)
    if MONTAJE == :empotrada
      # jamba del lado del cajon partida para que pase la hoja
      cube(e, [0, -pm, 0], [MARCO_ANCHO, -ht - 0.003.m, ALTO], marco_m, 'Jamba_cajon')
      cube(e, [0, ht + 0.003.m, 0], [MARCO_ANCHO, pm, ALTO], marco_m, 'Jamba_cajon')
      cube(e, [ANCHO - MARCO_ANCHO, -pm, 0], [ANCHO, pm, ALTO], marco_m, 'Jamba')
      cube(e, [MARCO_ANCHO, -pm, ALTO - MARCO_ANCHO], [ANCHO - MARCO_ANCHO, pm, ALTO], marco_m, 'Cabecero')
      y0 = -ht
      y1 = ht
      hoja_x0 = hx0 - lw * APERTURA
      hoja_z1 = hz1
    else
      # marco completo y hoja por delante del muro (lado izquierdo de la linea), con guia
      cube(e, [0, -pm, 0], [MARCO_ANCHO, pm, ALTO], marco_m, 'Jamba')
      cube(e, [ANCHO - MARCO_ANCHO, -pm, 0], [ANCHO, pm, ALTO], marco_m, 'Jamba')
      cube(e, [MARCO_ANCHO, -pm, ALTO - MARCO_ANCHO], [ANCHO - MARCO_ANCHO, pm, ALTO], marco_m, 'Cabecero')
      lw = ANCHO + 0.06.m               # en superficie la hoja solapa 3 cm por lado
      y0 = pm + 0.01.m
      y1 = y0 + HOJA_ESP
      hoja_x0 = -0.03.m - lw * APERTURA
      hoja_z1 = ALTO + 0.02.m
      cube(e, [-lw - 0.05.m, y0, ALTO + 0.03.m], [ANCHO + 0.08.m, y1 + 0.01.m, ALTO + 0.09.m], metal, 'Guia')
    end
    hoja_x1 = hoja_x0 + lw
    hoja = e.add_group
    hoja.name = 'Hoja'
    he = hoja.entities
    cube(he, [hoja_x0, y0, 0.01.m], [hoja_x1, y1, hoja_z1], hoja_m, 'Hoja_panel')
    # tirador embutido rectangular en ambas caras, cerca del canto que cierra
    tx = hoja_x1 - TIRADOR_X
    [[y1, 1], [y0, -1]].each do |fy, dir|
      cube(he, [tx - 0.018.m, fy, TIRADOR_Z - 0.09.m], [tx + 0.018.m, fy + dir * 0.002.m, TIRADOR_Z + 0.09.m], metal, 'Tirador_marco')
      cube(he, [tx - 0.011.m, fy + dir * 0.002.m, TIRADOR_Z - 0.075.m], [tx + 0.011.m, fy + dir * 0.0025.m, TIRADOR_Z + 0.075.m], hueco, 'Tirador_fondo')
    end
    # tirador de canto (para sacar la hoja del cajon)
    cube(he, [hoja_x1, -0.008.m + (y0 + y1) / 2.0, TIRADOR_Z - 0.04.m], [hoja_x1 + 0.003.m, 0.008.m + (y0 + y1) / 2.0, TIRADOR_Z + 0.04.m], metal, 'Tirador_canto')
    d
  end

  def self.run
    model = Sketchup.active_model
    edges = AGLineas.segmentos(model.selection.to_a) { |n| n.include?(ETIQUETA) && !n.include?('3D') }
    if edges.empty?
      UI.messagebox('Selecciona las lineas de las puertas correderas primero.')
      return
    end
    model.start_operation('Puerta corredera interior AG', true)
    defn = build_definition(model)
    tag = model.layers['AG - PUERTAS 3D'] || model.layers.add('AG - PUERTAS 3D')
    avisos = []
    edges.each do |a, b, _capa|
      v = Geom::Vector3d.new(b.x - a.x, b.y - a.y, 0)
      next if v.length < 0.01.m
      d = v.normalize
      t = Geom::Transformation.axes(Geom::Point3d.new(a.x, a.y, a.z), d, Z_AXIS * d, Z_AXIS)
      inst = model.active_entities.add_instance(defn, t)
      inst.layer = tag
      avisos << format('%.1f cm', v.length.to_m * 100) if (v.length - ANCHO).abs > 0.01.m
    end
    model.commit_operation
    msg = "Listo: #{edges.size} puerta(s) corredera(s) en la etiqueta AG - PUERTAS 3D."
    msg += "\nOjo: hay lineas que no miden 90 cm (#{avisos.join(', ')}). La puerta se puso igual, desde el inicio de la linea." unless avisos.empty?
    UI.messagebox(msg)
  rescue => err
    model.abort_operation if model
    UI.messagebox("Error: #{err.message}")
  end
end

Puerta3AG.run

rescue Exception => e
  $AG_LOG << "Puerta corredera: ERROR #{e.message}"
end

# ======================= Ventanas (ventanas.rb) =======================
AGTodo.paso('Ventanas')
begin
# Ventanas AG - carpinteria de aluminio negro a partir de lineas
# Uso: dibuja la linea de cada ventana en el plano del vidrio, a la altura del
# ANTEPECHO (o del suelo si llega abajo). Cada quiebre o division de la linea es
# un montante. Etiquetas:
#   'AG - VENT FIJA'       -> vidrio fijo
#   'AG - VENT CORREDERA'  -> 2 hojas correderas por tramo, cerradas
#   'AG - VENT ABATIBLE'   -> 1 hoja abatible por tramo
#   'AG - VENT BATIENTE'   -> 1 hoja con eje abajo que se abre por arriba hacia dentro
# Seleccionalas (puedes mezclar tipos), pega este script en la Consola Ruby y
# pulsa Enter. Todo se deshace con un solo Ctrl+Z.

# ---- AGLineas: lee lineas por etiqueta, tambien dentro de grupos y componentes
# (por ejemplo los bloques de un DWG importado), y las copia a un grupo temporal
# para que las de una etiqueta no se mezclen con las de otra.
module AGLineas
  def self.tmp?(e)
    e.respond_to?(:get_attribute) && e.get_attribute('AG', 'tmp')
  end

  # recorre entidades con su transformacion acumulada
  def self.visitar(ents, tr, filtro, &blk)
    ents.each do |e|
      next unless e.valid?
      if e.is_a?(Sketchup::Edge)
        blk.call(e, tr) if filtro.call(e.layer.name.upcase)
      elsif e.is_a?(Sketchup::Group) || e.is_a?(Sketchup::ComponentInstance)
        next if tmp?(e)
        next if e.layer.name.upcase.include?(' 3D')
        sub = e.is_a?(Sketchup::Group) ? e.entities : e.definition.entities
        visitar(sub, tr * e.transformation, filtro, &blk)
      end
    end
  end

  # segmentos [a, b] (en coordenadas del contexto activo) de las lineas que pasan el filtro
  def self.segmentos(fuentes, &filtro)
    out = []
    visitar(fuentes, Geom::Transformation.new, filtro) do |e, tr|
      out << [e.start.position.transform(tr), e.end.position.transform(tr), e.layer]
    end
    out
  end

  # parte cada segmento donde le llega el extremo de otro (encuentros en T),
  # para que las lineas compartan vertice aunque en el DWG no estuvieran divididas
  def self.partir(segs)
    pts = segs.flat_map { |a, b, _l| [a, b] }
    out = []
    segs.each do |a, b, l|
      d = Geom::Vector3d.new(b.x - a.x, b.y - a.y, b.z - a.z)
      len = d.length
      if len < 0.0005.m
        next
      end
      ts = pts.map do |p|
        t = ((p.x - a.x) * d.x + (p.y - a.y) * d.y + (p.z - a.z) * d.z) / (len * len)
        next nil if t <= 0.0005 || t >= 0.9995
        q = Geom::Point3d.new(a.x + d.x * t, a.y + d.y * t, a.z + d.z * t)
        q.distance(p) < 0.001.m ? t : nil
      end.compact.uniq.sort
      cortes = [0.0] + ts + [1.0]
      cortes.each_cons(2) do |t0, t1|
        next if (t1 - t0) * len < 0.0005.m
        out << [Geom::Point3d.new(a.x + d.x * t0, a.y + d.y * t0, a.z + d.z * t0),
                Geom::Point3d.new(a.x + d.x * t1, a.y + d.y * t1, a.z + d.z * t1), l]
      end
    end
    out
  end

  # copia las lineas a un grupo temporal en el contexto activo; devuelve [grupo, aristas]
  def self.recoger(model, fuentes, &filtro)
    segs = partir(segmentos(fuentes, &filtro))
    tmp = model.active_entities.add_group
    tmp.set_attribute('AG', 'tmp', true)
    segs.each do |a, b, layer|
      next if a.distance(b) < 0.0005.m
      r = tmp.entities.add_line(a, b)
      r.layer = layer if r
    end
    # al cruzarse, SketchUp parte las aristas: cada trozo recupera la etiqueta de su linea
    edges = tmp.entities.grep(Sketchup::Edge)
    edges.each do |e|
      m = Geom::Point3d.linear_combination(0.5, e.start.position, 0.5, e.end.position)
      s = segs.find do |a, b, _l|
        d = Geom::Vector3d.new(b.x - a.x, b.y - a.y, b.z - a.z)
        d.length > 0 && m.distance_to_line([a, d]) < 0.001.m &&
          (m.x - a.x) * d.x + (m.y - a.y) * d.y + (m.z - a.z) * d.z >= -0.001.m &&
          (m.x - b.x) * d.x + (m.y - b.y) * d.y + (m.z - b.z) * d.z <= 0.001.m
      end
      e.layer = s[2] if s
    end
    [tmp, edges]
  end

  def self.borrar(*grupos)
    grupos.flatten.each { |g| g.erase! if g && g.valid? }
  end
end



module VentanasAG
  VENT_H      = 2.10.m   # altura del dintel sobre el suelo de la planta
  MARCO_W     = 0.050.m  # marco perimetral: ancho visto
  MARCO_D     = 0.070.m  # marco perimetral: profundidad (fija, abatible, batiente)
  MARCO_D_C   = 0.100.m  # marco perimetral: profundidad (corredera, doble carril)
  EMBUTIDO    = 0.050.m  # corredera: el marco baja 5 cm dentro de la losa
  MONT_W      = 0.050.m  # montante intermedio: ancho visto
  HOJA_W      = 0.050.m  # perfil de hoja: ancho visto
  SOLAPE      = 0.050.m  # cruce de las dos hojas correderas
  VIDRIO_T    = 0.024.m  # espesor del vidrio (doble acristalamiento)
  MANILLA_Z   = 1.10.m   # altura de las manillas sobre el suelo
  INCLINACION = 10       # grados que se abre la batiente hacia dentro (0 = cerrada)
  COLOR_ALU   = [28, 28, 30]
  COLOR_VID   = [178, 198, 204]
  ALPHA_VID   = 0.25

  TIPOS = { 'VENT FIJA' => :fija, 'VENT CORREDERA' => :corredera, 'VENT ABATIBLE' => :abatible, 'VENT BATIENTE' => :batiente }

  def self.tipo_de(e)
    n = e.layer.name.upcase
    return nil if n.include?(' 3D')
    TIPOS.each { |k, v| return v if n.include?(k) }
    nil
  end

  def self.material(model, name, rgb, alpha = 1.0)
    m = model.materials[name] || model.materials.add(name)
    unless m.texture
      m.color = Sketchup::Color.new(*rgb)
      m.alpha = alpha
    end
    m
  end

  def self.dir2(a, b)
    dx = b.x - a.x
    dy = b.y - a.y
    l = Math.sqrt(dx * dx + dy * dy)
    l > 0 ? [dx / l, dy / l] : [1.0, 0.0]
  end

  def self.left(d)
    [-d[1], d[0]]
  end

  def self.dot(a, b)
    a[0] * b[0] + a[1] * b[1]
  end

  # prisma vertical de un poligono 2D (lista de [x, y]) entre z0 y z1
  def self.poly_prism(mesh, q, z0, z1, xf3 = nil)
    area = 0.0
    q.each_with_index { |p, i| r = q[(i + 1) % q.size]; area += p[0] * r[1] - r[0] * p[1] }
    return if area.abs < 1e-6
    q = q.reverse if area < 0
    mk = lambda { |p, z| xf3 ? xf3.call(p, z) : Geom::Point3d.new(p[0], p[1], z) }
    bot = q.map { |p| mk.call(p, z0) }
    top = q.map { |p| mk.call(p, z1) }
    mesh.add_polygon(bot.reverse)
    mesh.add_polygon(top)
    q.size.times { |i| j = (i + 1) % q.size; mesh.add_polygon([bot[i], bot[j], top[j], top[i]]) }
  end

  # caja en el sistema del tramo: t a lo largo de d, y a lo largo de n, z absoluto.
  # t0 y t1 pueden ser numeros o funciones de y (para los extremos en inglete)
  def self.box(mesh, o, d, n, t0, t1, y0, y1, z0, z1, xf = nil)
    return if (y1 - y0).abs < 0.0005.m || (z1 - z0).abs < 0.0005.m
    tv = lambda { |t, y| t.respond_to?(:call) ? t.call(y) : t }
    return if tv.call(t1, (y0 + y1) / 2.0) - tv.call(t0, (y0 + y1) / 2.0) < 0.0005.m
    q = [[tv.call(t0, y0), y0], [tv.call(t1, y0), y0], [tv.call(t1, y1), y1], [tv.call(t0, y1), y1]]
    xf3 = lambda do |p, z|
      t, y = p
      t, y, z = xf.call(t, y, z) if xf
      Geom::Point3d.new(o[0] + d[0] * t + n[0] * y, o[1] + d[1] * t + n[1] * y, z)
    end
    # q esta en (t, y); el sentido (t, y) coincide con (d, n), asi que el area local sirve
    poly_prism(mesh, q, z0, z1, xf3)
  end

  def self.chains(edges)
    set = {}
    edges.each { |e| set[e] = true }
    deg = lambda { |v| v.edges.count { |x| set[x] } }
    visited = {}
    out = []
    edges.each do |seed|
      next if visited[seed]
      v = seed.start
      e = seed
      guard = { seed => true }
      loop do
        break if deg.call(v) != 2
        nb = v.edges.select { |x| set[x] && !visited[x] && x != e }
        break if nb.size != 1 || guard[nb[0]]
        e = nb[0]
        guard[e] = true
        v = e.other_vertex(v)
      end
      pts = [v.position]
      cur_v = v
      cur_e = e
      loop do
        visited[cur_e] = true
        cur_v = cur_e.other_vertex(cur_v)
        pts << cur_v.position
        break if deg.call(cur_v) != 2
        nxt = cur_v.edges.find { |x| set[x] && !visited[x] }
        break unless nxt
        cur_e = nxt
      end
      out << pts
    end
    out
  end

  def self.run
    model = Sketchup.active_model
    model.start_operation('Ventanas AG', true)
    # cada tipo de ventana en su propio grupo temporal, para que no se mezclen
    tmps = []
    edges = []
    TIPOS.keys.each do |k|
      t, es = AGLineas.recoger(model, model.selection.to_a) { |n| n.include?(k) && !n.include?(' 3D') }
      tmps << t
      edges.concat(es)
    end
    if edges.empty?
      model.abort_operation
      UI.messagebox("Selecciona lineas en 'AG - VENT FIJA', 'AG - VENT CORREDERA', 'AG - VENT ABATIBLE' o 'AG - VENT BATIENTE' (o el DWG que las contiene).")
      return
    end
    alu = material(model, 'Aluminio_Negro', COLOR_ALU)
    vid = material(model, 'Ventana_Vidrio', COLOR_VID, ALPHA_VID)
    tag = model.layers['AG - VENTANAS 3D'] || model.layers.add('AG - VENTANAS 3D')
    parent = model.active_entities
    # lineas de muro de todo el contexto (sueltas o dentro del DWG): suelo y lado interior
    mseg = AGLineas.segmentos(model.active_entities.to_a) { |n| n.include?('MURO') && !n.include?(' 3D') }
    # contorno de la losa (AG - LOSA ...) convertido en caras: lo que cae dentro es interior
    tl, _le = AGLineas.recoger(model, model.active_entities.to_a) { |n| n.include?('LOSA') && !n.include?(' 3D') }
    tmps << tl
    tl.entities.grep(Sketchup::Edge).each { |e| e.find_faces if e.valid? }
    caras_losa = tl.entities.grep(Sketchup::Face)
    ok_pt = [Sketchup::Face::PointInside, Sketchup::Face::PointOnEdge, Sketchup::Face::PointOnVertex]
    dentro_losa = lambda do |x, y, z|
      pt = Geom::Point3d.new(x, y, z)
      caras_losa.any? do |f|
        pp = pt.project_to_plane(f.plane)
        (pp.z - z).abs < 0.30.m && ok_pt.include?(f.classify_point(pp))
      end
    end
    # suelo: la cota de muro mas alta que no supere la linea, entre los muros cercanos (40 m)
    suelo_de = lambda do |p|
      zs = mseg.select { |a, b, _l| Math.hypot((a.x + b.x) / 2 - p.x, (a.y + b.y) / 2 - p.y) < 40.m }
               .map { |a, b, _l| [a.z, b.z].min }.select { |z| z <= p.z + 0.01.m }
      zs.empty? ? 0.0 : zs.max
    end
    # lado interior: el que cae dentro del contorno del muro de 30; si no, hacia el centro de los muros cercanos
    interior = lambda do |mx, my, n, z|
      pin = dentro_losa.call(mx + n[0] * 0.30.m, my + n[1] * 0.30.m, z)
      pout = dentro_losa.call(mx - n[0] * 0.30.m, my - n[1] * 0.30.m, z)
      return 1.0 if pin && !pout
      return -1.0 if pout && !pin
      # sin losa: hacia el centro de los muros cercanos (misma planta, 15 m)
      cerca = mseg.select { |a, b, _l| Math.hypot((a.x + b.x) / 2 - mx, (a.y + b.y) / 2 - my) < 15.m }
      return 1.0 if cerca.empty?
      cx = cerca.sum { |a, b, _l| (a.x + b.x) / 2 } / cerca.size
      cy = cerca.sum { |a, b, _l| (a.y + b.y) / 2 } / cerca.size
      dp = (mx + n[0] - cx)**2 + (my + n[1] - cy)**2
      dm = (mx - n[0] - cx)**2 + (my - n[1] - cy)**2
      dp < dm ? 1.0 : -1.0
    end
    total = 0
    avisos = 0
    edges.group_by { |e| tipo_de(e) }.each do |tipo, es|
      chains(es).each do |raw|
        next if raw.size < 2
        closed = raw.first.distance(raw.last) < 0.001.m
        pts = closed ? raw[0..-2] : raw
        z0 = raw.map(&:z).min
        suelo = suelo_de.call(raw.min_by(&:z))
        zh = suelo + VENT_H
        if zh - z0 < 0.30.m
          avisos += 1
          next
        end
        ma = Geom::PolygonMesh.new
        mv = Geom::PolygonMesh.new
        fd = (tipo == :corredera ? MARCO_D_C : MARCO_D) / 2.0
        mw = MARCO_W
        zf = tipo == :corredera ? z0 - EMBUTIDO : z0
        np_ = pts.size
        nseg = closed ? np_ : np_ - 1
        seg = (0...nseg).map do |i|
          a = pts[i]
          b = pts[(i + 1) % np_]
          { a: a, b: b, d: dir2(a, b), len: Math.sqrt((b.x - a.x)**2 + (b.y - a.y)**2) }
        end
        seg.each { |s| s[:n] = left(s[:d]) }
        # vertices interiores: factor de inglete y montante en esquina
        h = MONT_W / 2.0
        kst = Array.new(nseg)  # inglete al inicio de cada tramo
        ken = Array.new(nseg)  # inglete al final de cada tramo
        (0...np_).each do |vi|
          ip = vi - 1
          inn = vi
          next if !closed && (vi == 0 || vi == np_ - 1)
          sp = seg[ip % nseg]
          sn = seg[inn % nseg]
          den = 1.0 + dot(sp[:n], sn[:n])
          next if den < 0.05
          kst[inn % nseg] = dot(sp[:n], sn[:d]) / den
          ken[ip % nseg] = dot(sn[:n], sp[:d]) / den
          v = pts[vi]
          mpt = lambda do |y|
            [v.x + y * (sp[:n][0] + sn[:n][0]) / den, v.y + y * (sp[:n][1] + sn[:n][1]) / den]
          end
          mf = mpt.call(fd)
          mb = mpt.call(-fd)
          hexa = [[mf[0] - sp[:d][0] * h, mf[1] - sp[:d][1] * h], mf, [mf[0] + sn[:d][0] * h, mf[1] + sn[:d][1] * h],
                  [mb[0] + sn[:d][0] * h, mb[1] + sn[:d][1] * h], mb, [mb[0] - sp[:d][0] * h, mb[1] - sp[:d][1] * h]]
          poly_prism(ma, hexa, zf, zh)
        end
        seg.each_with_index do |s, i|
          o = [s[:a].x, s[:a].y]
          d = s[:d]
          n = s[:n]
          len = s[:len]
          ks = kst[i]
          ke = ken[i]
          # limites del marco (en inglete) y del hueco libre entre montantes
          r0 = ks ? lambda { |y| y * ks } : 0.0
          r1 = ke ? lambda { |y| len + y * ke } : len
          ta = ks ? lambda { |y| h + y * ks } : mw
          tb = ke ? lambda { |y| len - h + y * ke } : len - mw
          tv = lambda { |t, y| t.respond_to?(:call) ? t.call(y) : t }
          next if tv.call(tb, 0.0) - tv.call(ta, 0.0) < 0.05.m
          # jambas en los extremos libres
          box(ma, o, d, n, 0.0, mw, -fd, fd, zf, zh) unless ks
          box(ma, o, d, n, len - mw, len, -fd, fd, zf, zh) unless ke
          # travesanos inferior y superior del marco, en inglete
          box(ma, o, d, n, r0, r1, -fd, fd, zf, zf + mw)
          box(ma, o, d, n, r0, r1, -fd, fd, zh - mw, zh)
          za = zf + mw
          zb = zh - mw
          vt = VIDRIO_T / 2.0
          plus = lambda { |t, dt| t.respond_to?(:call) ? lambda { |y| t.call(y) + dt } : t + dt }
          # lado interior (hacia el centro del edificio)
          mx = (s[:a].x + s[:b].x) / 2.0
          my = (s[:a].y + s[:b].y) / 2.0
          si = interior.call(mx, my, n, s[:a].z)
          zm = [[suelo + MANILLA_Z, za + 0.10.m].max, zb - 0.10.m].min
          case tipo
          when :fija
            box(mv, o, d, n, ta, tb, -vt, vt, za, zb)
          when :corredera
            lw = (tv.call(tb, 0.0) - tv.call(ta, 0.0) + SOLAPE) / 2.0
            ta0 = tv.call(ta, 0.0)
            tb0 = tv.call(tb, 0.0)
            [[ta, ta0 + lw, -0.035.m, -0.010.m], [tb0 - lw, tb, 0.010.m, 0.035.m]].each do |h0, h1, y0, y1|
              box(ma, o, d, n, h0, plus.call(h0, HOJA_W), y0, y1, za, zb)
              box(ma, o, d, n, plus.call(h1, -HOJA_W), h1, y0, y1, za, zb)
              box(ma, o, d, n, plus.call(h0, HOJA_W), plus.call(h1, -HOJA_W), y0, y1, za, za + HOJA_W)
              box(ma, o, d, n, plus.call(h0, HOJA_W), plus.call(h1, -HOJA_W), y0, y1, zb - HOJA_W, zb)
              ym = (y0 + y1) / 2.0
              box(mv, o, d, n, plus.call(h0, HOJA_W), plus.call(h1, -HOJA_W), ym - 0.004.m, ym + 0.004.m, za + HOJA_W, zb - HOJA_W)
            end
          when :abatible, :batiente
            hd = 0.030.m
            xf = nil
            if tipo == :batiente && INCLINACION != 0
              th = INCLINACION * Math::PI / 180.0
              zr = za
              xf = lambda do |t, y, z|
                [t, y * Math.cos(th) + si * (z - zr) * Math.sin(th), zr + (z - zr) * Math.cos(th) - si * y * Math.sin(th)]
              end
            end
            box(ma, o, d, n, ta, plus.call(ta, HOJA_W), -hd, hd, za, zb, xf)
            box(ma, o, d, n, plus.call(tb, -HOJA_W), tb, -hd, hd, za, zb, xf)
            box(ma, o, d, n, plus.call(ta, HOJA_W), plus.call(tb, -HOJA_W), -hd, hd, za, za + HOJA_W, xf)
            box(ma, o, d, n, plus.call(ta, HOJA_W), plus.call(tb, -HOJA_W), -hd, hd, zb - HOJA_W, zb, xf)
            box(mv, o, d, n, plus.call(ta, HOJA_W), plus.call(tb, -HOJA_W), -vt, vt, za + HOJA_W, zb - HOJA_W, xf)
            # manilla en el perfil lateral de cierre (abatible: ambas caras; batiente: cara interior)
            tm = tv.call(tb, 0.0) - HOJA_W / 2.0
            caras = tipo == :batiente ? [si] : [1.0, -1.0]
            caras.each do |sg|
              y0, y1 = sg > 0 ? [hd, hd + 0.035.m] : [-hd - 0.035.m, -hd]
              box(ma, o, d, n, tm - 0.010.m, tm + 0.010.m, y0, y1, zm - 0.06.m, zm + 0.06.m, xf)
            end
          end
        end
        grp = parent.add_group
        grp.name = "Ventana #{tipo}"
        grp.layer = tag
        ga = grp.entities.add_group
        ga.name = 'Aluminio'
        ga.entities.add_faces_from_mesh(ma, 0, alu, alu)
        if mv.count_polygons > 0
          gv = grp.entities.add_group
          gv.name = 'Vidrio'
          gv.entities.add_faces_from_mesh(mv, 0, vid, vid)
        end
        total += 1
      end
    end
    AGLineas.borrar(tmps)
    model.commit_operation
    msg = "Listo: #{total} ventanas en la etiqueta AG - VENTANAS 3D (dintel a #{(VENT_H.to_m * 100).round} cm del suelo de su planta)."
    msg += "\nOjo: #{avisos} linea(s) estaban casi a la altura del dintel y se saltaron." if avisos > 0
    UI.messagebox(msg)
  rescue => err
    model.abort_operation if model
    UI.messagebox("Error: #{err.message}\n#{err.backtrace.first}")
  end
end

VentanasAG.run

rescue Exception => e
  $AG_LOG << "Ventanas: ERROR #{e.message}"
end

# ======================= Celosia (celosia.rb) =======================
AGTodo.paso('Celosia')
begin
# Celosia AG - celosia de lamas verticales de aluminio negro, de losa a losa
# Uso: dibuja la linea de la celosia a nivel del suelo terminado, en el plano donde van
# las lamas, en la etiqueta 'AG - CELOSIA'. Puede tener quiebres. El script de muros
# deja ese tramo abierto en toda su altura si la linea esta dibujada antes.
# Selecciona las lineas o el DWG importado entero (sin explotarlo), pega este script en
# la Consola Ruby y pulsa Enter. Todo se deshace con un solo Ctrl+Z.

# ---- AGLineas: lee lineas por etiqueta, tambien dentro de grupos y componentes
# (por ejemplo los bloques de un DWG importado), y las copia a un grupo temporal
# para que las de una etiqueta no se mezclen con las de otra.
module AGLineas
  def self.tmp?(e)
    e.respond_to?(:get_attribute) && e.get_attribute('AG', 'tmp')
  end

  # recorre entidades con su transformacion acumulada
  def self.visitar(ents, tr, filtro, &blk)
    ents.each do |e|
      next unless e.valid?
      if e.is_a?(Sketchup::Edge)
        blk.call(e, tr) if filtro.call(e.layer.name.upcase)
      elsif e.is_a?(Sketchup::Group) || e.is_a?(Sketchup::ComponentInstance)
        next if tmp?(e)
        next if e.layer.name.upcase.include?(' 3D')
        sub = e.is_a?(Sketchup::Group) ? e.entities : e.definition.entities
        visitar(sub, tr * e.transformation, filtro, &blk)
      end
    end
  end

  # segmentos [a, b] (en coordenadas del contexto activo) de las lineas que pasan el filtro
  def self.segmentos(fuentes, &filtro)
    out = []
    visitar(fuentes, Geom::Transformation.new, filtro) do |e, tr|
      out << [e.start.position.transform(tr), e.end.position.transform(tr), e.layer]
    end
    out
  end

  # parte cada segmento donde le llega el extremo de otro (encuentros en T),
  # para que las lineas compartan vertice aunque en el DWG no estuvieran divididas
  def self.partir(segs)
    pts = segs.flat_map { |a, b, _l| [a, b] }
    out = []
    segs.each do |a, b, l|
      d = Geom::Vector3d.new(b.x - a.x, b.y - a.y, b.z - a.z)
      len = d.length
      if len < 0.0005.m
        next
      end
      ts = pts.map do |p|
        t = ((p.x - a.x) * d.x + (p.y - a.y) * d.y + (p.z - a.z) * d.z) / (len * len)
        next nil if t <= 0.0005 || t >= 0.9995
        q = Geom::Point3d.new(a.x + d.x * t, a.y + d.y * t, a.z + d.z * t)
        q.distance(p) < 0.001.m ? t : nil
      end.compact.uniq.sort
      cortes = [0.0] + ts + [1.0]
      cortes.each_cons(2) do |t0, t1|
        next if (t1 - t0) * len < 0.0005.m
        out << [Geom::Point3d.new(a.x + d.x * t0, a.y + d.y * t0, a.z + d.z * t0),
                Geom::Point3d.new(a.x + d.x * t1, a.y + d.y * t1, a.z + d.z * t1), l]
      end
    end
    out
  end

  # copia las lineas a un grupo temporal en el contexto activo; devuelve [grupo, aristas]
  def self.recoger(model, fuentes, &filtro)
    segs = partir(segmentos(fuentes, &filtro))
    tmp = model.active_entities.add_group
    tmp.set_attribute('AG', 'tmp', true)
    segs.each do |a, b, layer|
      next if a.distance(b) < 0.0005.m
      r = tmp.entities.add_line(a, b)
      r.layer = layer if r
    end
    # al cruzarse, SketchUp parte las aristas: cada trozo recupera la etiqueta de su linea
    edges = tmp.entities.grep(Sketchup::Edge)
    edges.each do |e|
      m = Geom::Point3d.linear_combination(0.5, e.start.position, 0.5, e.end.position)
      s = segs.find do |a, b, _l|
        d = Geom::Vector3d.new(b.x - a.x, b.y - a.y, b.z - a.z)
        d.length > 0 && m.distance_to_line([a, d]) < 0.001.m &&
          (m.x - a.x) * d.x + (m.y - a.y) * d.y + (m.z - a.z) * d.z >= -0.001.m &&
          (m.x - b.x) * d.x + (m.y - b.y) * d.y + (m.z - b.z) * d.z <= 0.001.m
      end
      e.layer = s[2] if s
    end
    [tmp, edges]
  end

  def self.borrar(*grupos)
    grupos.flatten.each { |g| g.erase! if g && g.valid? }
  end
end



module CelosiaAG
  # ---- medidas (puedes cambiarlas) ----
  H          = 2.50.m   # de losa a losa (cara superior de la inferior a la cara inferior de la superior)
  POST_W     = 0.040.m  # montante principal 40x40 mm
  RAIL_W     = 0.040.m  # perfil superior: profundidad
  RAIL_H     = 0.040.m  # perfil superior: alto
  BOT_W      = 0.040.m  # perfil inferior 40x40 mm (apoyado en la losa)
  BOT_Z      = 0.0.m    # el perfil inferior va sobre la losa
  BAR_W      = 0.020.m  # lama: ancho visto
  BAR_D      = 0.040.m  # lama: profundidad
  BAR_STEP   = 0.080.m  # distancia entre ejes de lamas
  MAX_SPAN   = 3.00.m   # distancia maxima entre montantes principales
  TURN_DEG   = 20.0     # quiebre que obliga a poner montante
  COLOR      = [28, 28, 30] # aluminio negro

  def self.vscale(v, s)
    Geom::Vector3d.new(v.x * s, v.y * s, 0)
  end

  def self.material(model, name, rgb)
    m = model.materials[name] || model.materials.add(name)
    m.color = Sketchup::Color.new(*rgb)
    m
  end

  # caja horizontal de p0 a p1, ancho w, entre z0 y z1 (grupo)
  def self.box(ents, p0, p1, w, z0, z1, mat, name)
    v = Geom::Vector3d.new(p1.x - p0.x, p1.y - p0.y, 0)
    return nil if v.length < 0.001.m || (z1 - z0) < 0.001.m
    d = v.normalize
    n = d * Z_AXIS
    n.length = w / 2.0
    a = Geom::Point3d.new(p0.x, p0.y, z0)
    b = Geom::Point3d.new(p1.x, p1.y, z0)
    pts = [a.offset(n), b.offset(n), b.offset(n.reverse), a.offset(n.reverse)]
    g = ents.add_group
    g.name = name
    f = g.entities.add_face(pts)
    return nil unless f
    f.reverse! if f.normal.z < 0
    f.pushpull(z1 - z0)
    g.material = mat
    g
  end

  # componente vertical (montante o barrote) centrado en el origen
  def self.vertical_def(model, name, w, h, dp = nil)
    dp ||= w
    d = model.definitions[name]
    if d.nil? || d.entities.length == 0 || (d.bounds.depth - h).abs > 0.001.m || (d.bounds.width - w).abs > 0.001.m || (d.bounds.height - dp).abs > 0.001.m
      d ||= model.definitions.add(name)
      d.entities.clear!
      hw = w / 2.0
      hd = dp / 2.0
      f = d.entities.add_face([[-hw, -hd, 0], [hw, -hd, 0], [hw, hd, 0], [-hw, hd, 0]])
      f.reverse! if f.normal.z < 0
      f.pushpull(h)
    end
    d
  end

  def self.place(ents, defn, p, dir, z, mat)
    y = Z_AXIS * dir
    t = Geom::Transformation.axes(Geom::Point3d.new(p.x, p.y, z), dir, y, Z_AXIS)
    i = ents.add_instance(defn, t)
    i.material = mat
    i
  end

  # cadenas de aristas conectadas, en orden
  def self.chains(edges)
    set = {}
    edges.each { |e| set[e] = true }
    deg = lambda { |v| v.edges.count { |x| set[x] } }
    visited = {}
    out = []
    edges.each do |seed|
      next if visited[seed]
      v = seed.start
      e = seed
      guard = { seed => true }
      loop do
        break if deg.call(v) != 2
        nb = v.edges.select { |x| set[x] && !visited[x] && x != e }
        break if nb.size != 1 || guard[nb[0]]
        e = nb[0]
        guard[e] = true
        v = e.other_vertex(v)
      end
      pts = [v.position]
      cur_v = v
      cur_e = e
      loop do
        visited[cur_e] = true
        cur_v = cur_e.other_vertex(cur_v)
        pts << cur_v.position
        break if deg.call(cur_v) != 2
        nxt = cur_v.edges.find { |x| set[x] && !visited[x] }
        break unless nxt
        cur_e = nxt
      end
      out << pts
    end
    out
  end

  def self.seg_dir(a, b)
    v = Geom::Vector3d.new(b.x - a.x, b.y - a.y, 0)
    v.length > 0 ? v.normalize : X_AXIS.clone
  end

  def self.turn_angle(a, b, c)
    seg_dir(a, b).angle_between(seg_dir(b, c)).radians
  end

  # punto y direccion a una distancia s a lo largo de la polilinea
  def self.point_at(pts, s)
    acc = 0.0
    (0...pts.size - 1).each do |i|
      l = pts[i].distance(pts[i + 1])
      if acc + l >= s || i == pts.size - 2
        t = l > 0 ? (s - acc) / l : 0.0
        t = [[t, 0.0].max, 1.0].min
        p = Geom::Point3d.linear_combination(1 - t, pts[i], t, pts[i + 1])
        return [p, seg_dir(pts[i], pts[i + 1])]
      end
      acc += l
    end
    [pts.last, seg_dir(pts[-2], pts[-1])]
  end

  def self.run
    model = Sketchup.active_model
    model.start_operation('Celosia AG', true)
    tmp, edges = AGLineas.recoger(model, model.selection.to_a) { |n| n.include?('CELOSIA') && !n.include?('3D') }
    if edges.empty?
      model.abort_operation
      UI.messagebox('Selecciona las lineas de la celosia (o el DWG que las contiene).')
      return
    end
    ents = model.active_entities
    metal = material(model, 'Aluminio_Negro', COLOR)
    tag = model.layers['AG - CELOSIA 3D'] || model.layers.add('AG - CELOSIA 3D')
    post_def = vertical_def(model, 'Celosia_Montante', POST_W, H - RAIL_H)
    bar_top = H - RAIL_H
    bar_def = vertical_def(model, 'Celosia_Lama', BAR_W, bar_top - BOT_Z - BOT_W, BAR_D)
    count = 0
    nbars = 0
    chains(edges).each do |pts|
      next if pts.size < 2
      closed = pts.first.distance(pts.last) < 0.001.m
      grp = ents.add_group
      grp.name = 'Celosia'
      grp.layer = tag
      ge = grp.entities
      z = pts.map(&:z).sum / pts.size
      cum = [0.0]
      (1...pts.size).each { |i| cum << cum[-1] + pts[i - 1].distance(pts[i]) }
      keys = [0]
      (1...pts.size - 1).each do |i|
        keys << i if turn_angle(pts[i - 1], pts[i], pts[i + 1]) > TURN_DEG
      end
      keys << pts.size - 1
      keys.uniq!
      posts = []
      keys.each_with_index do |k, j|
        posts << cum[k]
        next if j == keys.size - 1
        l = cum[keys[j + 1]] - cum[k]
        n = (l / MAX_SPAN).ceil
        (1...n).each { |m| posts << cum[k] + l * m / n }
      end
      posts.pop if closed
      # montantes principales
      posts.each do |s|
        p, d = point_at(pts, s)
        place(ge, post_def, p, d, z, metal)
      end
      # barrotes repartidos entre montantes
      ps = posts.sort
      ps << cum[-1] if closed
      (0...ps.size - 1).each do |j|
        l = ps[j + 1] - ps[j]
        n = (l / BAR_STEP).ceil
        (1...n).each do |m|
          p, d = point_at(pts, ps[j] + l * m / n)
          place(ge, bar_def, p, d, z + BOT_Z + BOT_W, metal)
          nbars += 1
        end
      end
      # pasamanos y travesano inferior por tramo
      (0...pts.size - 1).each do |i|
        a = pts[i]
        b = pts[i + 1]
        next if a.distance(b) < 0.005.m
        d = seg_dir(a, b)
        e = vscale(d, RAIL_W / 2.0)
        box(ge, a.offset(e.reverse), b.offset(e), RAIL_W, z + H - RAIL_H, z + H, metal, 'Pasamanos')
        e2 = vscale(d, BOT_W / 2.0)
        box(ge, a.offset(e2.reverse), b.offset(e2), BOT_W, z + BOT_Z, z + BOT_Z + BOT_W, metal, 'Travesano')
      end
      count += 1
    end
    AGLineas.borrar(tmp)
    model.commit_operation
    UI.messagebox("Listo: #{count} celosia(s) con #{nbars} lamas en la etiqueta AG - CELOSIA 3D.")
  rescue => err
    model.abort_operation if model
    UI.messagebox("Error: #{err.message}")
  end
end

CelosiaAG.run

rescue Exception => e
  $AG_LOG << "Celosia: ERROR #{e.message}"
end

# ======================= Muros (muros.rb) =======================
AGTodo.paso('Muros')
begin
# Muros AG - muros constructivos por capas (tipos A, F y G)
# Uso: dibuja el EJE del muro a nivel de suelo, en la etiqueta de su tipo:
#   'AG - MURO 10CM'  -> A  (S-10), tabique de placas 98 mm
#   'AG - MURO 20CM'  -> F  (G180-20), placa + mortero + gero + lana + placa 200 mm
#   'AG - MURO PARKING' -> hormigon 300 mm, de su cota (Elevacion) hasta HASTA_Z.
#                        Una LINEA inclinada (Inicio Z distinto de Fin Z) en esa capa es un muro
#                        de desnivel: va de la Z baja a la Z alta (p. ej. de -2.7 a -1.7).
#   'AG - MURO 30CM'  -> G  exterior 300 mm (version de F). Por defecto la linea es la
#                        CARA EXTERIOR del muro y el muro crece hacia dentro.
# Seleccionalas (puedes mezclar tipos), pega este script en la Consola Ruby y
# pulsa Enter. Los huecos se abren solos donde haya puertas ya colocadas con los
# scripts (componentes Puerta_1/2/3) o lineas de PUERTA, VENT o CELOSIA sobre el muro. Todo se deshace con un solo Ctrl+Z.

# ---- AGLineas: lee lineas por etiqueta, tambien dentro de grupos y componentes
# (por ejemplo los bloques de un DWG importado), y las copia a un grupo temporal
# para que las de una etiqueta no se mezclen con las de otra.
module AGLineas
  def self.tmp?(e)
    e.respond_to?(:get_attribute) && e.get_attribute('AG', 'tmp')
  end

  # recorre entidades con su transformacion acumulada
  def self.visitar(ents, tr, filtro, &blk)
    ents.each do |e|
      next unless e.valid?
      if e.is_a?(Sketchup::Edge)
        blk.call(e, tr) if filtro.call(e.layer.name.upcase)
      elsif e.is_a?(Sketchup::Group) || e.is_a?(Sketchup::ComponentInstance)
        next if tmp?(e)
        next if e.layer.name.upcase.include?(' 3D')
        sub = e.is_a?(Sketchup::Group) ? e.entities : e.definition.entities
        visitar(sub, tr * e.transformation, filtro, &blk)
      end
    end
  end

  # segmentos [a, b] (en coordenadas del contexto activo) de las lineas que pasan el filtro
  def self.segmentos(fuentes, &filtro)
    out = []
    visitar(fuentes, Geom::Transformation.new, filtro) do |e, tr|
      out << [e.start.position.transform(tr), e.end.position.transform(tr), e.layer]
    end
    out
  end

  # parte cada segmento donde le llega el extremo de otro (encuentros en T),
  # para que las lineas compartan vertice aunque en el DWG no estuvieran divididas
  def self.partir(segs)
    pts = segs.flat_map { |a, b, _l| [a, b] }
    out = []
    segs.each do |a, b, l|
      d = Geom::Vector3d.new(b.x - a.x, b.y - a.y, b.z - a.z)
      len = d.length
      if len < 0.0005.m
        next
      end
      ts = pts.map do |p|
        t = ((p.x - a.x) * d.x + (p.y - a.y) * d.y + (p.z - a.z) * d.z) / (len * len)
        next nil if t <= 0.0005 || t >= 0.9995
        q = Geom::Point3d.new(a.x + d.x * t, a.y + d.y * t, a.z + d.z * t)
        q.distance(p) < 0.001.m ? t : nil
      end.compact.uniq.sort
      cortes = [0.0] + ts + [1.0]
      cortes.each_cons(2) do |t0, t1|
        next if (t1 - t0) * len < 0.0005.m
        out << [Geom::Point3d.new(a.x + d.x * t0, a.y + d.y * t0, a.z + d.z * t0),
                Geom::Point3d.new(a.x + d.x * t1, a.y + d.y * t1, a.z + d.z * t1), l]
      end
    end
    out
  end

  # copia las lineas a un grupo temporal en el contexto activo; devuelve [grupo, aristas]
  def self.recoger(model, fuentes, &filtro)
    segs = partir(segmentos(fuentes, &filtro))
    tmp = model.active_entities.add_group
    tmp.set_attribute('AG', 'tmp', true)
    segs.each do |a, b, layer|
      next if a.distance(b) < 0.0005.m
      r = tmp.entities.add_line(a, b)
      r.layer = layer if r
    end
    # al cruzarse, SketchUp parte las aristas: cada trozo recupera la etiqueta de su linea
    edges = tmp.entities.grep(Sketchup::Edge)
    edges.each do |e|
      m = Geom::Point3d.linear_combination(0.5, e.start.position, 0.5, e.end.position)
      s = segs.find do |a, b, _l|
        d = Geom::Vector3d.new(b.x - a.x, b.y - a.y, b.z - a.z)
        d.length > 0 && m.distance_to_line([a, d]) < 0.001.m &&
          (m.x - a.x) * d.x + (m.y - a.y) * d.y + (m.z - a.z) * d.z >= -0.001.m &&
          (m.x - b.x) * d.x + (m.y - b.y) * d.y + (m.z - b.z) * d.z <= 0.001.m
      end
      e.layer = s[2] if s
    end
    [tmp, edges]
  end

  def self.borrar(*grupos)
    grupos.flatten.each { |g| g.erase! if g && g.valid? }
  end
end



module MurosAG
  ALTO      = 2.50.m   # altura del muro desde la linea (suelo) hasta la losa superior
  PUERTA_H  = 2.10.m   # altura del hueco de puertas (lineas con PUERTA en la etiqueta)
  VENT_H    = 2.10.m   # altura del dintel de ventanas (lineas con VENT en la etiqueta)
  TURN_TOL  = 0.5      # grados: por debajo se considera tramo recto
  TAPA      = 12.5     # mm: placa que cierra los extremos libres del muro
  HASTA_Z   = 0.0.m    # muro de parking: cota fija de coronacion (0.0 = calle; +1.0 = planta baja)
  LINEA_EXTERIOR = :cara_exterior  # muro de 30: la linea es la :cara_exterior del muro o su :eje

  # materiales [nombre, color]
  MAT = {
    placa:    ['Muro_Placa_yeso',   [236, 235, 231]],
    lana:     ['Muro_Lana_mineral', [222, 196, 92]],
    gero:     ['Muro_Gero',         [176, 94, 62]],
    mortero:  ['Muro_Mortero',      [150, 148, 141]],
    monocapa: ['Muro_Monocapa_ext', [233, 228, 216]],
    hormigon: ['Muro_Hormigon',     [178, 175, 168]]
  }

  # capas de un lado al otro, en mm. Para el de 30 cm el primer lado es el EXTERIOR.
  # :aire = camara sin geometria
  TIPOS = {
    'MURO 10CM' => { nombre: 'Muro A 10 cm (S-10)', capas: [[:placa, 12.5], [:placa, 12.5], [:lana, 48], [:placa, 12.5], [:placa, 12.5]] },
    'MURO 20CM' => { nombre: 'Muro F 20 cm (G180-20)', capas: [[:placa, 12.5], [:mortero, 15], [:gero, 125], [:lana, 35], [:placa, 12.5]] },
    'MURO PARKING' => { nombre: 'Muro parking 30 cm (hormigon)', exterior: true, hasta: true,
                        capas: [[:hormigon, 300]] },
    'MURO 30CM' => { nombre: 'Muro G 30 cm (exterior)', exterior: true,
                     capas: [[:monocapa, 15], [:gero, 125], [:mortero, 15], [:aire, 20], [:lana, 100], [:placa, 12.5], [:placa, 12.5]] }
  }

  # puertas ya colocadas con los scripts: prefijo del componente => ancho del vano
  PUERTAS_COMP = { 'Puerta_1_' => 0.90.m, 'Puerta_2_' => 1.00.m, 'Puerta_3_' => 0.90.m }

  # segmento falso (como una linea) a partir de un componente de puerta
  Seg = Struct.new(:start, :end)
  Pos = Struct.new(:position)

  def self.material(model, key)
    name, rgb = MAT[key]
    m = model.materials[name] || model.materials.add(name)
    m.color = Sketchup::Color.new(*rgb) unless m.texture
    m
  end

  def self.tipo_de(edge)
    n = edge.layer.name.upcase
    return nil if n.include?(' 3D')
    TIPOS.keys.find { |k| n.include?(k) }
  end

  # cadenas de aristas del mismo tipo; en un cruce sigue por la arista mas recta
  def self.chains(edges, all_set)
    set = {}
    edges.each { |e| set[e] = true }
    degall = lambda { |v| v.edges.count { |x| all_set[x] } }
    nextp = lambda do |v, e, used|
      cands = v.edges.select { |x| set[x] && x != e && !used[x] }
      next nil if cands.empty?
      # un solo tramo del mismo tipo: seguir aunque haya otros muros llegando a ese punto
      next cands[0] if cands.size == 1
      din = dir2(e.other_vertex(v).position, v.position)
      best = cands.min_by do |x|
        dx = dir2(v.position, x.other_vertex(v).position)
        Math.acos([[din[0] * dx[0] + din[1] * dx[1], 1.0].min, -1.0].max)
      end
      dx = dir2(v.position, best.other_vertex(v).position)
      ang = Math.acos([[din[0] * dx[0] + din[1] * dx[1], 1.0].min, -1.0].max) * 180 / Math::PI
      ang < 30 ? best : nil
    end
    visited = {}
    out = []
    edges.each do |seed|
      next if visited[seed]
      v = seed.start
      e = seed
      guard = { seed => true }
      loop do
        x = nextp.call(v, e, visited.merge(guard))
        break unless x
        e = x
        guard[e] = true
        v = e.other_vertex(v)
      end
      # ahora v es un extremo y e sale de v
      verts = [v]
      ces = []
      cur_v = v
      cur_e = e
      loop do
        visited[cur_e] = true
        ces << cur_e
        cur_v = cur_e.other_vertex(cur_v)
        verts << cur_v
        nxt = nextp.call(cur_v, cur_e, visited)
        break unless nxt
        cur_e = nxt
      end
      out << [verts, ces]
    end
    out
  end

  # vectores 2D como arrays [x, y]
  def self.dir2(a, b)
    dx = b.x - a.x
    dy = b.y - a.y
    l = Math.sqrt(dx * dx + dy * dy)
    l > 0 ? [dx / l, dy / l] : [1.0, 0.0]
  end

  def self.left(d)
    [-d[1], d[0]]
  end

  # desplazamiento en un vertice (inglete) para un offset o
  def self.miter(p, n_prev, n_next, o)
    return [p.x + n_next[0] * o, p.y + n_next[1] * o] if n_prev.nil?
    return [p.x + n_prev[0] * o, p.y + n_prev[1] * o] if n_next.nil?
    sx = n_prev[0] + n_next[0]
    sy = n_prev[1] + n_next[1]
    dot = n_prev[0] * n_next[0] + n_prev[1] * n_next[1]
    k = 1.0 + dot
    return [p.x + n_next[0] * o, p.y + n_next[1] * o] if k < 0.05 # casi 180 grados
    [p.x + sx * o / k, p.y + sy * o / k]
  end

  # prisma vertical a partir de 4 puntos 2D entre z0 y z1, agregado a un PolygonMesh
  def self.prism(mesh, q, z0, z1)
    area = 0.0
    4.times { |i| a = q[i]; b = q[(i + 1) % 4]; area += a[0] * b[1] - b[0] * a[1] }
    q = q.reverse if area < 0
    bot = q.map { |p| Geom::Point3d.new(p[0], p[1], z0) }
    top = q.map { |p| Geom::Point3d.new(p[0], p[1], z1) }
    mesh.add_polygon(bot.reverse)
    mesh.add_polygon(top)
    4.times do |i|
      j = (i + 1) % 4
      mesh.add_polygon([bot[i], bot[j], top[j], top[i]])
    end
  end

  # huecos (puertas/ventanas) sobre un tramo: lista de [t0, t1, z0, z1] relativos
  def self.huecos(openings, a, b, half_t, base_z, alto = ALTO)
    d = dir2(a, b)
    n = left(d)
    len = Math.sqrt((b.x - a.x)**2 + (b.y - a.y)**2)
    out = []
    openings.each do |oe, kind|
      p = oe.start.position
      q = oe.end.position
      od = dir2(p, q)
      next if (d[0] * od[1] - d[1] * od[0]).abs > 0.05 # no paralelo
      dist = lambda { |pt| ((pt.x - a.x) * n[0] + (pt.y - a.y) * n[1]).abs }
      next if dist.call(p) > half_t + 0.02.m || dist.call(q) > half_t + 0.02.m
      t0 = (p.x - a.x) * d[0] + (p.y - a.y) * d[1]
      t1 = (q.x - a.x) * d[0] + (q.y - a.y) * d[1]
      t0, t1 = [t0, t1].minmax
      t0 = [t0, 0.0].max
      t1 = [t1, len].min
      next if t1 - t0 < 0.05.m
      if kind == :puerta
        out << [t0, t1, 0.0, PUERTA_H]
      elsif kind == :celosia
        out << [t0, t1, 0.0, alto]
      else
        zs = [[p.z, q.z].min - base_z, 0.0].max
        out << [t0, t1, zs, VENT_H]
      end
    end
    out
  end

  def self.run
    model = Sketchup.active_model
    model.start_operation('Muros AG', true)
    filtro_m = lambda { |n| !n.include?(' 3D') && TIPOS.keys.any? { |k| n.include?(k) } }
    # lineas de muro seleccionadas (sueltas o dentro del DWG): son las que se construyen
    sel_segs = AGLineas.segmentos(model.selection.to_a) { |n| filtro_m.call(n) }
    if sel_segs.empty?
      model.abort_operation
      UI.messagebox("Selecciona lineas en las etiquetas 'AG - MURO 10CM', 'AG - MURO 20CM' o 'AG - MURO 30CM' (o el DWG que las contiene).")
      return
    end
    mats = {}
    MAT.keys.each { |k| mats[k] = material(model, k) }
    parent = model.active_entities
    # huecos: lineas de PUERTA y VENT de todo el contexto, y puertas ya colocadas
    openings = AGLineas.segmentos(model.active_entities.to_a) { |n| !n.include?(' 3D') && (n.include?('PUERTA') || n.include?('VENT') || n.include?('CELOSIA')) }.map do |p, q, l|
      ln = l.name.upcase
      [Seg.new(Pos.new(p), Pos.new(q)), ln.include?('PUERTA') ? :puerta : (ln.include?('CELOSIA') ? :celosia : :ventana)]
    end
    parent.grep(Sketchup::ComponentInstance).each do |ci|
      pref = PUERTAS_COMP.keys.find { |k| ci.definition.name.start_with?(k) }
      next unless pref
      tr = ci.transformation
      o = tr.origin
      x = tr.xaxis
      w = PUERTAS_COMP[pref]
      e2 = Geom::Point3d.new(o.x + x.x * w, o.y + x.y * w, o.z)
      openings << [Seg.new(Pos.new(o), Pos.new(e2)), :puerta]
    end
    # todas las lineas de muro del contexto (seleccionadas o no), juntas en un grupo
    # temporal para resolver los encuentros; no se mezclan con puertas ni ventanas
    tmp_w, all_wall = AGLineas.recoger(model, model.active_entities.to_a) { |n| filtro_m.call(n) }
    all_set = {}
    all_wall.each { |e| all_set[e] = true }
    sel_set = {}
    all_wall.each do |e|
      m = Geom::Point3d.linear_combination(0.5, e.start.position, 0.5, e.end.position)
      sel_set[e] = true if sel_segs.any? do |p, q, _l|
        d = Geom::Vector3d.new(q.x - p.x, q.y - p.y, q.z - p.z)
        d.length > 0 && m.distance_to_line([p, d]) < 0.002.m &&
          (m.x - p.x) * d.x + (m.y - p.y) * d.y >= -0.002.m && (m.x - q.x) * d.x + (m.y - q.y) * d.y <= 0.002.m
      end
    end
    # muro de desnivel: una linea inclinada en un muro con :hasta se aplana a su Z baja
    # y su altura es el desnivel (Z alta - Z baja)
    alto_fijo = {}
    all_wall.dup.each do |e|
      next unless e.valid?
      t = TIPOS[tipo_de(e)]
      next unless t && t[:hasta]
      p = e.start.position
      q = e.end.position
      dz = (q.z - p.z).abs
      next if dz < 0.02.m
      z0 = [p.z, q.z].min
      ne = tmp_w.entities.add_line(Geom::Point3d.new(p.x, p.y, z0), Geom::Point3d.new(q.x, q.y, z0))
      next unless ne
      ne.layer = e.layer
      alto_fijo[ne] = dz
      sel_set[ne] = true if sel_set[e]
      all_wall.delete(e)
      all_set.delete(e)
      e.erase!
      all_wall << ne
      all_set[ne] = true
    end
    # lado exterior del muro de 30: se decide con el contorno de la losa (AG - LOSA ...),
    # que SketchUp convierte en caras dentro de un grupo temporal. Si no hay losa,
    # se usa el centro de los muros cercanos (de la misma planta).
    tmp_l, _le = AGLineas.recoger(model, model.active_entities.to_a) { |n| n.include?('LOSA') && !n.include?(' 3D') }
    tmp_l.entities.grep(Sketchup::Edge).each { |e| e.find_faces if e.valid? }
    caras_losa = tmp_l.entities.grep(Sketchup::Face)
    dentro_losa = lambda do |x, y, z|
      pt = Geom::Point3d.new(x, y, z)
      caras_losa.any? do |f|
        pp = pt.project_to_plane(f.plane)
        next false if (pp.z - z).abs > 0.30.m
        [Sketchup::Face::PointInside, Sketchup::Face::PointOnEdge, Sketchup::Face::PointOnVertex].include?(f.classify_point(pp))
      end
    end
    wall_mid = all_wall.map { |e| [(e.start.position.x + e.end.position.x) / 2, (e.start.position.y + e.end.position.y) / 2] }
    centro_local = lambda do |x, y|
      cerca = wall_mid.select { |mx, my| Math.hypot(mx - x, my - y) < 15.m }
      cerca = wall_mid if cerca.empty?
      [cerca.sum { |m| m[0] } / cerca.size, cerca.sum { |m| m[1] } / cerca.size]
    end
    tapa = TAPA.to_f.mm
    # ---- 1) cadenas e informacion de cada muro ----
    infos = []
    all_wall.group_by { |e| [tipo_de(e), alto_fijo[e]] }.each do |(key, afijo), es|
      tipo = TIPOS[key]
      esp = tipo[:capas].sum { |c| c[1] }.to_f.mm
      chains(es, all_set).each do |verts, ces|
        next if verts.size < 2
        closed = verts.first == verts.last
        raw = verts.map(&:position)
        # quitar vertices alineados
        keep = [0]
        (1...raw.size - 1).each do |i|
          d1 = dir2(raw[keep[-1]], raw[i])
          d2 = dir2(raw[i], raw[i + 1])
          ang = Math.acos([[d1[0] * d2[0] + d1[1] * d2[1], 1.0].min, -1.0].max) * 180 / Math::PI
          keep << i if ang > TURN_TOL
        end
        keep << raw.size - 1
        pts = keep.map { |i| raw[i] }
        nseg = pts.size - 1
        normals = (0...nseg).map { |i| left(dir2(pts[i], pts[i + 1])) }
        sign = 1.0
        if tipo[:exterior]
          # votacion por tramos: el lado que cae dentro de la losa es el interior
          voto = 0
          (0...nseg).each do |i|
            mx = (pts[i].x + pts[i + 1].x) / 2
            my = (pts[i].y + pts[i + 1].y) / 2
            n = normals[i]
            pin = dentro_losa.call(mx + n[0] * 0.4.m, my + n[1] * 0.4.m, pts[i].z)
            min = dentro_losa.call(mx - n[0] * 0.4.m, my - n[1] * 0.4.m, pts[i].z)
            voto -= 1 if pin && !min   # interior a la izquierda: exterior a la derecha
            voto += 1 if min && !pin
          end
          if voto != 0
            sign = voto > 0 ? 1.0 : -1.0
          elsif closed
            area = 0.0
            (0...nseg).each { |i| area += pts[i].x * pts[i + 1].y - pts[i + 1].x * pts[i].y }
            sign = area > 0 ? -1.0 : 1.0
          else
            i = nseg / 2
            m = [(pts[i].x + pts[i + 1].x) / 2, (pts[i].y + pts[i + 1].y) / 2]
            cg = centro_local.call(m[0], m[1])
            n = normals[i]
            dl = (m[0] + n[0] - cg[0])**2 + (m[1] + n[1] - cg[1])**2
            dr = (m[0] - n[0] - cg[0])**2 + (m[1] - n[1] - cg[1])**2
            sign = dl > dr ? 1.0 : -1.0
          end
        end
        shift = (tipo[:exterior] && LINEA_EXTERIOR == :cara_exterior) ? -sign * esp / 2.0 : 0.0
        offs = []
        acc = esp / 2.0
        tipo[:capas].each do |k, mm|
          w = mm.to_f.mm
          offs << [k, sign * acc + shift, sign * (acc - w) + shift]
          acc -= w
        end
        infos << { key: key, tipo: tipo, esp: esp, verts: verts, raw: raw, pts: pts, closed: closed,
                   offs: offs, shift: shift, omax: offs.map { |o| [o[1], o[2]].max }.max,
                   omin: offs.map { |o| [o[1], o[2]].min }.min, sel: ces.any? { |e| sel_set[e] },
                   cap_s: false, cap_e: false, alto_fijo: afijo }
      end
    end
    # vertice -> muros que pasan por el (interior) o terminan en el
    through = Hash.new { |h, k| h[k] = [] }
    ending = Hash.new { |h, k| h[k] = [] }
    infos.each do |inf|
      vs = inf[:verts]
      r = inf[:raw]
      (1...vs.size - 1).each { |i| through[vs[i]] << [inf, dir2(r[i - 1], r[i + 1])] }
      through[vs[0]] << [inf, dir2(r[-2], r[1])] if inf[:closed] && vs.size > 2
      unless inf[:closed]
        ending[vs[0]] << [inf, dir2(r[0], r[1])]
        ending[vs[-1]] << [inf, dir2(r[-2], r[-1])]
      end
    end
    # ---- 2) encuentros: recortar contra el muro que recibe, o tapar si es extremo libre ----
    infos.each do |inf|
      next if inf[:closed] || !inf[:sel]
      [[0, 1, :cap_s], [-1, -2, :cap_e]].each do |ie, inext, capk|
        v = inf[:verts][ie]
        if v.edges.count { |x| all_set[x] } == 1
          inf[capk] = true
          next
        end
        host = through[v].find { |h| h[0] != inf }
        unless host
          host = ending[v].select { |h| h[0] != inf && h[0][:esp] > inf[:esp] + 0.001.m }.max_by { |h| h[0][:esp] }
        end
        next unless host
        hi, dh = host
        nh = left(dh)
        p0 = inf[:pts][ie]
        p1 = inf[:pts][inext]
        db = dir2(p0, p1)
        sn = (db[0] * dh[1] - db[1] * dh[0]).abs
        next if sn < 0.3
        face = (db[0] * nh[0] + db[1] * nh[1]) > 0 ? hi[:omax] : -hi[:omin]
        trim = face / sn
        seg = Math.sqrt((p1.x - p0.x)**2 + (p1.y - p0.y)**2)
        next if trim <= 0 || trim > seg - 0.01.m
        inf[:pts][ie] = Geom::Point3d.new(p0.x + db[0] * trim, p0.y + db[1] * trim, p0.z)
      end
    end
    # ---- 3) geometria de los muros seleccionados ----
    total = 0
    nh = 0
    infos.each do |inf|
      next unless inf[:sel]
      tipo = inf[:tipo]
      esp = inf[:esp]
      key = inf[:key]
      pts = inf[:pts]
      closed = inf[:closed]
      offs = inf[:offs]
      shift = inf[:shift]
      omax = inf[:omax]
      omin = inf[:omin]
      tag = model.layers["AG - #{key} 3D"] || model.layers.add("AG - #{key} 3D")
      base_z = pts.map(&:z).sum / pts.size
      alto = tipo[:hasta] ? (HASTA_Z - base_z) : ALTO
      alto = inf[:alto_fijo] if inf[:alto_fijo]
      next if alto < 0.05.m
      nseg = pts.size - 1
      normals = (0...nseg).map { |i| left(dir2(pts[i], pts[i + 1])) }
      grp = parent.add_group
      grp.name = tipo[:nombre]
      grp.layer = tag
      meshes = {}
      # huecos de cada tramo: [t0, t1, z0, z1, tapa_inicio, tapa_fin]
      lens = (0...nseg).map { |i| pts[i].distance(Geom::Point3d.new(pts[i + 1].x, pts[i + 1].y, pts[i].z)) }
      hs_all = (0...nseg).map do |i|
        huecos(openings, pts[i], pts[i + 1], shift != 0.0 ? esp : esp / 2.0, base_z, alto).map { |h| h + [true, true] }
      end
      # ventanas que doblan una esquina: el hueco sigue hasta el vertice, sin muro entremedio
      tol = esp + 0.10.m
      vtx = (1...nseg).to_a
      vtx << 0 if closed
      vtx.each do |j|
        ip = (j - 1) % nseg
        (hs_all[ip] || []).each do |hp|
          next unless hp[1] >= lens[ip] - tol
          hn = hs_all[j].find { |h| h[0] <= tol && (h[2] - hp[2]).abs < 0.05.m }
          next unless hn
          hp[1] = lens[ip]
          hp[5] = false
          hn[0] = 0.0
          hn[4] = false
        end
      end
      (0...nseg).each do |i|
        a = pts[i]
        b = pts[i + 1]
        d = dir2(a, b)
        len = Math.sqrt((b.x - a.x)**2 + (b.y - a.y)**2)
        np = i > 0 ? normals[i - 1] : (closed ? normals[nseg - 1] : nil)
        nn = i < nseg - 1 ? normals[i + 1] : (closed ? normals[0] : nil)
        n = normals[i]
        hs = hs_all[i]
        nh += hs.count { |h| h[4] }
        cuts = ([0.0, len] + hs.flat_map { |h| [h[0], h[1]] }).uniq.sort
        pt = lambda do |t, o|
          if t <= 0.0001 then miter(a, np, n, o)
          elsif t >= len - 0.0001 then miter(b, n, nn, o)
          else [a.x + d[0] * t + n[0] * o, a.y + d[1] * t + n[1] * o]
          end
        end
        (0...cuts.size - 1).each do |c|
          t0 = cuts[c]
          t1 = cuts[c + 1]
          next if t1 - t0 < 0.001.m
          tm = (t0 + t1) / 2
          hole = hs.find { |h| tm > h[0] && tm < h[1] }
          zr = hole ? [[0.0, hole[2]], [hole[3], alto]] : [[0.0, alto]]
          zr = zr.select { |z0, z1| z1 - z0 > 0.001.m }
          cap_s = (inf[:cap_s] && i == 0 && c == 0) ? tapa : 0.0
          cap_e = (inf[:cap_e] && i == nseg - 1 && c == cuts.size - 2) ? tapa : 0.0
          lt0 = t0 + cap_s
          lt1 = t1 - cap_e
          offs.each do |k, o0, o1|
            next if k == :aire
            q = [pt.call(lt0, o0), pt.call(lt1, o0), pt.call(lt1, o1), pt.call(lt0, o1)]
            meshes[k] ||= Geom::PolygonMesh.new
            zr.each { |z0, z1| prism(meshes[k], q, base_z + z0, base_z + z1) }
          end
          [[cap_s, t0, t0 + cap_s], [cap_e, t1 - cap_e, t1]].each do |cap, ta, tb|
            next if cap <= 0
            q = [pt.call(ta, omax), pt.call(tb, omax), pt.call(tb, omin), pt.call(ta, omin)]
            meshes[:placa] ||= Geom::PolygonMesh.new
            zr.each { |z0, z1| prism(meshes[:placa], q, base_z + z0, base_z + z1) }
          end
        end
        # mochetas de placa en los huecos (costados, dintel y alfeizar)
        pth = lambda { |t, o| [a.x + d[0] * t + n[0] * o, a.y + d[1] * t + n[1] * o] }
        hs.each do |h0, h1, zb, zt, c0, c1|
          zt = [zt, alto].min
          next if h1 - h0 < 2 * tapa || zt - zb < 2 * tapa
          meshes[:placa] ||= Geom::PolygonMesh.new
          pm = meshes[:placa]
          [[c0, h0, h0 + tapa], [c1, h1 - tapa, h1]].each do |cf, ta, tb|
            next unless cf
            q = [pth.call(ta, omax), pth.call(tb, omax), pth.call(tb, omin), pth.call(ta, omin)]
            prism(pm, q, base_z + zb, base_z + zt)
          end
          s0 = c0 ? h0 + tapa : h0
          s1 = c1 ? h1 - tapa : h1
          q = [pt.call(s0, omax), pt.call(s1, omax), pt.call(s1, omin), pt.call(s0, omin)]
          prism(pm, q, base_z + zt - tapa, base_z + zt) if zt < alto - 0.001.m
          prism(pm, q, base_z + zb, base_z + zb + tapa) if zb > 0.001.m
        end
      end
      meshes.each do |k, mesh|
        lg = grp.entities.add_group
        lg.name = MAT[k][0].sub('Muro_', '')
        lg.entities.add_faces_from_mesh(mesh, 0, mats[k], mats[k])
      end
      total += 1
    end
    AGLineas.borrar(tmp_w, tmp_l)
    model.commit_operation
    UI.messagebox("Listo: #{total} muros creados, #{nh} huecos abiertos (etiquetas AG - MURO 10CM/20CM/30CM 3D).")
  rescue => err
    model.abort_operation if model
    UI.messagebox("Error: #{err.message}\n#{err.backtrace.first}")
  end
end

MurosAG.run

rescue Exception => e
  $AG_LOG << "Muros: ERROR #{e.message}"
end

# ======================= Rampa (rampa.rb) =======================
AGTodo.paso('Rampa')
begin
# Rampa AG - rampa de hormigon entre dos cotas
# Uso: en la etiqueta 'AG - RAMPA' dibuja el CONTORNO cerrado de la rampa y una linea
# por su eje desde el lado alto hasta el lado bajo. A esa linea ponle en Propiedades la
# Z inicial (cota de arriba) y la Z final (cota de abajo). La pendiente sale sola.
# Puedes dibujar varias rampas; cada eje se empareja con el contorno que lo contiene.
# Selecciona las lineas o el DWG importado entero (sin explotarlo), pega este script
# en la Consola Ruby y pulsa Enter. Todo se deshace con un solo Ctrl+Z.

# ---- AGLineas: lee lineas por etiqueta, tambien dentro de grupos y componentes
# (por ejemplo los bloques de un DWG importado), y las copia a un grupo temporal
# para que las de una etiqueta no se mezclen con las de otra.
module AGLineas
  def self.tmp?(e)
    e.respond_to?(:get_attribute) && e.get_attribute('AG', 'tmp')
  end

  # recorre entidades con su transformacion acumulada
  def self.visitar(ents, tr, filtro, &blk)
    ents.each do |e|
      next unless e.valid?
      if e.is_a?(Sketchup::Edge)
        blk.call(e, tr) if filtro.call(e.layer.name.upcase)
      elsif e.is_a?(Sketchup::Group) || e.is_a?(Sketchup::ComponentInstance)
        next if tmp?(e)
        next if e.layer.name.upcase.include?(' 3D')
        sub = e.is_a?(Sketchup::Group) ? e.entities : e.definition.entities
        visitar(sub, tr * e.transformation, filtro, &blk)
      end
    end
  end

  # segmentos [a, b] (en coordenadas del contexto activo) de las lineas que pasan el filtro
  def self.segmentos(fuentes, &filtro)
    out = []
    visitar(fuentes, Geom::Transformation.new, filtro) do |e, tr|
      out << [e.start.position.transform(tr), e.end.position.transform(tr), e.layer]
    end
    out
  end

  # parte cada segmento donde le llega el extremo de otro (encuentros en T),
  # para que las lineas compartan vertice aunque en el DWG no estuvieran divididas
  def self.partir(segs)
    pts = segs.flat_map { |a, b, _l| [a, b] }
    out = []
    segs.each do |a, b, l|
      d = Geom::Vector3d.new(b.x - a.x, b.y - a.y, b.z - a.z)
      len = d.length
      if len < 0.0005.m
        next
      end
      ts = pts.map do |p|
        t = ((p.x - a.x) * d.x + (p.y - a.y) * d.y + (p.z - a.z) * d.z) / (len * len)
        next nil if t <= 0.0005 || t >= 0.9995
        q = Geom::Point3d.new(a.x + d.x * t, a.y + d.y * t, a.z + d.z * t)
        q.distance(p) < 0.001.m ? t : nil
      end.compact.uniq.sort
      cortes = [0.0] + ts + [1.0]
      cortes.each_cons(2) do |t0, t1|
        next if (t1 - t0) * len < 0.0005.m
        out << [Geom::Point3d.new(a.x + d.x * t0, a.y + d.y * t0, a.z + d.z * t0),
                Geom::Point3d.new(a.x + d.x * t1, a.y + d.y * t1, a.z + d.z * t1), l]
      end
    end
    out
  end

  # copia las lineas a un grupo temporal en el contexto activo; devuelve [grupo, aristas]
  def self.recoger(model, fuentes, &filtro)
    segs = partir(segmentos(fuentes, &filtro))
    tmp = model.active_entities.add_group
    tmp.set_attribute('AG', 'tmp', true)
    segs.each do |a, b, layer|
      next if a.distance(b) < 0.0005.m
      r = tmp.entities.add_line(a, b)
      r.layer = layer if r
    end
    # al cruzarse, SketchUp parte las aristas: cada trozo recupera la etiqueta de su linea
    edges = tmp.entities.grep(Sketchup::Edge)
    edges.each do |e|
      m = Geom::Point3d.linear_combination(0.5, e.start.position, 0.5, e.end.position)
      s = segs.find do |a, b, _l|
        d = Geom::Vector3d.new(b.x - a.x, b.y - a.y, b.z - a.z)
        d.length > 0 && m.distance_to_line([a, d]) < 0.001.m &&
          (m.x - a.x) * d.x + (m.y - a.y) * d.y + (m.z - a.z) * d.z >= -0.001.m &&
          (m.x - b.x) * d.x + (m.y - b.y) * d.y + (m.z - b.z) * d.z <= 0.001.m
      end
      e.layer = s[2] if s
    end
    [tmp, edges]
  end

  def self.borrar(*grupos)
    grupos.flatten.each { |g| g.erase! if g && g.valid? }
  end
end


module RampaAG
  ESPESOR = 0.20.m          # espesor de la losa de la rampa (medido en vertical)
  COLOR   = [168, 166, 160] # hormigon

  def self.dentro?(x, y, poly)
    c = false
    j = poly.size - 1
    poly.each_with_index do |pi, i|
      pj = poly[j]
      c = !c if ((pi.y > y) != (pj.y > y)) && (x < (pj.x - pi.x) * (y - pi.y) / (pj.y - pi.y) + pi.x)
      j = i
    end
    c
  end

  def self.run
    model = Sketchup.active_model
    model.start_operation('Rampa AG', true)
    segs = AGLineas.segmentos(model.selection.to_a) { |n| n.include?('RAMPA') && !n.include?(' 3D') }
    ejes = segs.select { |a, b, _l| (a.z - b.z).abs > 0.01.m }
    planos = segs - ejes
    tmp = model.active_entities.add_group
    tmp.set_attribute('AG', 'tmp', true)
    AGLineas.partir(planos).each { |a, b, _l| tmp.entities.add_line(a, b) }
    # contornos: caras que SketchUp encuentra con las lineas planas
    tmp.entities.grep(Sketchup::Edge).each { |e| e.find_faces if e.valid? }
    contornos = tmp.entities.grep(Sketchup::Face).map { |f| f.outer_loop.vertices.map(&:position) }
    if ejes.empty? || contornos.empty?
      model.abort_operation
      UI.messagebox("Hace falta el contorno cerrado de la rampa y una linea de eje con Z inicial y Z final distintas (etiqueta 'AG - RAMPA').")
      return
    end
    mat = model.materials['Rampa_Hormigon'] || model.materials.add('Rampa_Hormigon')
    mat.color = Sketchup::Color.new(*COLOR) unless mat.texture
    tag = model.layers['AG - RAMPA 3D'] || model.layers.add('AG - RAMPA 3D')
    hechas = []
    ejes.each do |a, b, _l|
      a, b = b, a if b.z > a.z            # a = lado alto
      mx = (a.x + b.x) / 2
      my = (a.y + b.y) / 2
      cont = contornos.select { |c| dentro?(mx, my, c) }.min_by { |c| c.size }
      next unless cont
      ux = b.x - a.x
      uy = b.y - a.y
      l2 = ux * ux + uy * uy
      next if l2 < 1e-6
      zf = lambda { |p| a.z + ((p.x - a.x) * ux + (p.y - a.y) * uy) / l2 * (b.z - a.z) }
      g = model.active_entities.add_group
      g.name = 'Rampa'
      g.layer = tag
      top = cont.map { |p| Geom::Point3d.new(p.x, p.y, zf.call(p)) }
      bot = top.map { |p| Geom::Point3d.new(p.x, p.y, p.z - ESPESOR) }
      ge = g.entities
      ft = ge.add_face(top)
      ft.reverse! if ft.normal.z < 0
      fb = ge.add_face(bot)
      fb.reverse! if fb.normal.z > 0
      n = top.size
      n.times do |i|
        j = (i + 1) % n
        ge.add_face(top[i], top[j], bot[j], bot[i])
      end
      g.material = mat
      pend = (a.z - b.z) / Math.sqrt(l2) * 100
      hechas << format('Rampa de %.2f a %.2f m (%.1f %%)', a.z.to_m, b.z.to_m, pend)
    end
    AGLineas.borrar(tmp)
    if hechas.empty?
      model.abort_operation
      UI.messagebox('Ninguna linea de eje cae dentro de un contorno de rampa.')
      return
    end
    model.commit_operation
    UI.messagebox((["Listo: #{hechas.size} rampa(s) en la etiqueta AG - RAMPA 3D."] + hechas).join("\n"))
  rescue => err
    model.abort_operation if model
    UI.messagebox("Error: #{err.message}\n#{err.backtrace.first}")
  end
end

RampaAG.run

rescue Exception => e
  $AG_LOG << "Rampa: ERROR #{e.message}"
end

# ======================= Plazas (plazas.rb) =======================
AGTodo.paso('Plazas')
begin
# Plazas AG - pintura y numeracion de plazas de parking
# Uso: dibuja cada plaza como un RECTANGULO cerrado a la cota de su suelo (Elevacion),
# en la etiqueta 'AG - PLAZA'. Las plazas pueden compartir lados.
# El script pinta en blanco los dos lados largos y el fondo (el lado corto mas cercano a
# un muro del parking) y escribe el numero en el suelo, cerca de la entrada.
# Numeracion automatica: por columnas de izquierda a derecha y, en cada columna, de
# arriba abajo. Selecciona las lineas o el DWG importado entero, pega este script en la
# Consola Ruby y pulsa Enter. Todo se deshace con un solo Ctrl+Z.

# ---- AGLineas: lee lineas por etiqueta, tambien dentro de grupos y componentes
# (por ejemplo los bloques de un DWG importado), y las copia a un grupo temporal
# para que las de una etiqueta no se mezclen con las de otra.
module AGLineas
  def self.tmp?(e)
    e.respond_to?(:get_attribute) && e.get_attribute('AG', 'tmp')
  end

  # recorre entidades con su transformacion acumulada
  def self.visitar(ents, tr, filtro, &blk)
    ents.each do |e|
      next unless e.valid?
      if e.is_a?(Sketchup::Edge)
        blk.call(e, tr) if filtro.call(e.layer.name.upcase)
      elsif e.is_a?(Sketchup::Group) || e.is_a?(Sketchup::ComponentInstance)
        next if tmp?(e)
        next if e.layer.name.upcase.include?(' 3D')
        sub = e.is_a?(Sketchup::Group) ? e.entities : e.definition.entities
        visitar(sub, tr * e.transformation, filtro, &blk)
      end
    end
  end

  # segmentos [a, b] (en coordenadas del contexto activo) de las lineas que pasan el filtro
  def self.segmentos(fuentes, &filtro)
    out = []
    visitar(fuentes, Geom::Transformation.new, filtro) do |e, tr|
      out << [e.start.position.transform(tr), e.end.position.transform(tr), e.layer]
    end
    out
  end

  # parte cada segmento donde le llega el extremo de otro (encuentros en T),
  # para que las lineas compartan vertice aunque en el DWG no estuvieran divididas
  def self.partir(segs)
    pts = segs.flat_map { |a, b, _l| [a, b] }
    out = []
    segs.each do |a, b, l|
      d = Geom::Vector3d.new(b.x - a.x, b.y - a.y, b.z - a.z)
      len = d.length
      if len < 0.0005.m
        next
      end
      ts = pts.map do |p|
        t = ((p.x - a.x) * d.x + (p.y - a.y) * d.y + (p.z - a.z) * d.z) / (len * len)
        next nil if t <= 0.0005 || t >= 0.9995
        q = Geom::Point3d.new(a.x + d.x * t, a.y + d.y * t, a.z + d.z * t)
        q.distance(p) < 0.001.m ? t : nil
      end.compact.uniq.sort
      cortes = [0.0] + ts + [1.0]
      cortes.each_cons(2) do |t0, t1|
        next if (t1 - t0) * len < 0.0005.m
        out << [Geom::Point3d.new(a.x + d.x * t0, a.y + d.y * t0, a.z + d.z * t0),
                Geom::Point3d.new(a.x + d.x * t1, a.y + d.y * t1, a.z + d.z * t1), l]
      end
    end
    out
  end

  # copia las lineas a un grupo temporal en el contexto activo; devuelve [grupo, aristas]
  def self.recoger(model, fuentes, &filtro)
    segs = partir(segmentos(fuentes, &filtro))
    tmp = model.active_entities.add_group
    tmp.set_attribute('AG', 'tmp', true)
    segs.each do |a, b, layer|
      next if a.distance(b) < 0.0005.m
      r = tmp.entities.add_line(a, b)
      r.layer = layer if r
    end
    # al cruzarse, SketchUp parte las aristas: cada trozo recupera la etiqueta de su linea
    edges = tmp.entities.grep(Sketchup::Edge)
    edges.each do |e|
      m = Geom::Point3d.linear_combination(0.5, e.start.position, 0.5, e.end.position)
      s = segs.find do |a, b, _l|
        d = Geom::Vector3d.new(b.x - a.x, b.y - a.y, b.z - a.z)
        d.length > 0 && m.distance_to_line([a, d]) < 0.001.m &&
          (m.x - a.x) * d.x + (m.y - a.y) * d.y + (m.z - a.z) * d.z >= -0.001.m &&
          (m.x - b.x) * d.x + (m.y - b.y) * d.y + (m.z - b.z) * d.z <= 0.001.m
      end
      e.layer = s[2] if s
    end
    [tmp, edges]
  end

  def self.borrar(*grupos)
    grupos.flatten.each { |g| g.erase! if g && g.valid? }
  end
end


module PlazasAG
  LINEA_W   = 0.10.m   # ancho de la linea pintada
  FUERA     = true     # true: el rectangulo es el espacio libre y la linea se pinta por fuera (plazas separadas por el grosor de la linea)
                       # false: la linea se pinta centrada en el borde (plazas que comparten lado)
  ALTO_TXT  = 0.45.m   # altura de los numeros
  DIST_TXT  = 0.90.m   # distancia del numero a la entrada de la plaza
  SOBRE     = 0.003.m  # la pintura queda 3 mm sobre el suelo
  PRIMERO   = 1        # numero de la primera plaza
  COL_TOL   = 1.50.m   # plazas cuyo centro esta a menos de esto en X son la misma columna
  COLOR     = [245, 245, 242]

  def self.limpio(pts)
    out = []
    n = pts.size
    pts.each_with_index do |p, i|
      a = pts[(i - 1) % n]
      b = pts[(i + 1) % n]
      cz = (p.x - a.x) * (b.y - p.y) - (p.y - a.y) * (b.x - p.x)
      out << p if cz.abs > 1e-6 * (a.distance(p) + p.distance(b))**2
    end
    out
  end

  def self.dist_seg(p, a, b)
    dx = b.x - a.x
    dy = b.y - a.y
    l2 = dx * dx + dy * dy
    t = l2 > 0 ? [[((p[0] - a.x) * dx + (p[1] - a.y) * dy) / l2, 0.0].max, 1.0].min : 0.0
    Math.hypot(p[0] - (a.x + dx * t), p[1] - (a.y + dy * t))
  end

  def self.run
    model = Sketchup.active_model
    model.start_operation('Plazas AG', true)
    tmp, edges = AGLineas.recoger(model, model.selection.to_a) { |n| n.include?('PLAZA') && !n.include?(' 3D') }
    edges.each { |e| e.find_faces if e.valid? }
    caras = tmp.entities.grep(Sketchup::Face)
    if caras.empty?
      model.abort_operation
      UI.messagebox("Selecciona los rectangulos de las plazas (etiqueta 'AG - PLAZA') o el DWG que los contiene.")
      return
    end
    muros = AGLineas.segmentos(model.active_entities.to_a) { |n| n.include?('MURO') && !n.include?(' 3D') }
    plazas = []
    caras.each do |f|
      c = limpio(f.outer_loop.vertices.map(&:position))
      next unless c.size == 4
      plazas << c
    end
    # numeracion: columnas de izquierda a derecha, cada una de arriba abajo
    cen = lambda { |c| [c.sum(&:x) / 4, c.sum(&:y) / 4] }
    plazas.sort_by! { |c| cen.call(c)[0] }
    cols = []
    plazas.each do |c|
      x = cen.call(c)[0]
      if cols.empty? || (x - cols.last[:x]).abs > COL_TOL
        cols << { x: x, items: [c] }
      else
        cols.last[:items] << c
      end
    end
    orden = cols.flat_map { |col| col[:items].sort_by { |c| -cen.call(c)[1] } }
    mat = model.materials['Pintura_Parking'] || model.materials.add('Pintura_Parking')
    mat.color = Sketchup::Color.new(*COLOR) unless mat.texture
    tag = model.layers['AG - PLAZA 3D'] || model.layers.add('AG - PLAZA 3D')
    grp = model.active_entities.add_group
    grp.name = 'Plazas parking'
    grp.layer = tag
    ge = grp.entities
    pintados = {}
    num = PRIMERO
    orden.each do |c|
      z = c.map(&:z).min + SOBRE
      lados = (0...4).map { |i| [c[i], c[(i + 1) % 4]] }
      largos = lados.sort_by { |a, b| -a.distance(b) }
      lar = largos[0..1]
      cor = largos[2..3]
      cx, cy = cen.call(c)
      # fondo: el lado corto mas cerca de un muro; la entrada es el otro
      dmuro = lambda do |a, b|
        mx = (a.x + b.x) / 2
        my = (a.y + b.y) / 2
        vx = mx - cx
        vy = my - cy
        l = Math.hypot(vx, vy)
        p = [mx + vx / l * 0.6.m, my + vy / l * 0.6.m]
        muros.empty? ? 0.0 : muros.map { |ma, mb, _l| dist_seg(p, ma, mb) }.min
      end
      fondo, entrada = cor.sort_by { |a, b| dmuro.call(a, b) }
      [lar[0], lar[1], fondo].each do |a, b|
        dx = b.x - a.x
        dy = b.y - a.y
        l = Math.hypot(dx, dy)
        nx = -dy / l * LINEA_W / 2
        ny = dx / l * LINEA_W / 2
        if FUERA
          # normal hacia fuera de la plaza: desplaza la linea medio ancho hacia fuera
          s = ((a.x + b.x) / 2 - cx) * nx + ((a.y + b.y) / 2 - cy) * ny > 0 ? 1 : -1
          a = Geom::Point3d.new(a.x + nx * s, a.y + ny * s, a.z)
          b = Geom::Point3d.new(b.x + nx * s, b.y + ny * s, b.z)
        end
        key = [((a.x + b.x) / 2 / 0.02.m).round, ((a.y + b.y) / 2 / 0.02.m).round]
        next if pintados[key]
        pintados[key] = true
        f = ge.add_face([[a.x + nx, a.y + ny, z], [b.x + nx, b.y + ny, z], [b.x - nx, b.y - ny, z], [a.x - nx, a.y - ny, z]])
        next unless f
        f.reverse! if f.normal.z < 0
        f.material = mat
        f.back_material = mat
      end
      # numero cerca de la entrada, leyendose desde la entrada
      ea, eb = entrada
      emx = (ea.x + eb.x) / 2
      emy = (ea.y + eb.y) / 2
      ix = cx - emx
      iy = cy - emy
      il = Math.hypot(ix, iy)
      ix /= il
      iy /= il
      pos = Geom::Point3d.new(emx + ix * DIST_TXT, emy + iy * DIST_TXT, z)
      tg = ge.add_group
      tg.name = "Plaza #{num}"
      tg.entities.add_3d_text(num.to_s, TextAlignCenter, 'Arial', true, false, ALTO_TXT, 0.0, 0.0, true, 0.0)
      bb = tg.bounds
      ctr = Geom::Point3d.new((bb.min.x + bb.max.x) / 2, (bb.min.y + bb.max.y) / 2, 0)
      tg.entities.transform_entities(Geom::Transformation.new(Geom::Vector3d.new(-ctr.x, -ctr.y, 0)), tg.entities.to_a)
      yv = Geom::Vector3d.new(ix, iy, 0)
      xv = Geom::Vector3d.new(iy, -ix, 0)    # derecha mirando hacia dentro de la plaza
      tg.transformation = Geom::Transformation.axes(pos, xv, yv, Z_AXIS)
      tg.material = mat
      num += 1
    end
    AGLineas.borrar(tmp)
    model.commit_operation
    UI.messagebox("Listo: #{orden.size} plazas pintadas y numeradas del #{PRIMERO} al #{num - 1} (etiqueta AG - PLAZA 3D).")
  rescue => err
    model.abort_operation if model
    UI.messagebox("Error: #{err.message}\n#{err.backtrace.first}")
  end
end

PlazasAG.run

rescue Exception => e
  $AG_LOG << "Plazas: ERROR #{e.message}"
end

# ======================= Barandas (barandas.rb) =======================
AGTodo.paso('Barandas')
begin
# Barandas AG - baranda de barrotes verticales en aluminio negro
# Uso: dibuja las lineas a nivel de suelo terminado (etiqueta 'AG - BARANDA'),
# seleccionalas, pega este script en la Consola Ruby y pulsa Enter.
# Todo se deshace con un solo Ctrl+Z.

# ---- AGLineas: lee lineas por etiqueta, tambien dentro de grupos y componentes
# (por ejemplo los bloques de un DWG importado), y las copia a un grupo temporal
# para que las de una etiqueta no se mezclen con las de otra.
module AGLineas
  def self.tmp?(e)
    e.respond_to?(:get_attribute) && e.get_attribute('AG', 'tmp')
  end

  # recorre entidades con su transformacion acumulada
  def self.visitar(ents, tr, filtro, &blk)
    ents.each do |e|
      next unless e.valid?
      if e.is_a?(Sketchup::Edge)
        blk.call(e, tr) if filtro.call(e.layer.name.upcase)
      elsif e.is_a?(Sketchup::Group) || e.is_a?(Sketchup::ComponentInstance)
        next if tmp?(e)
        next if e.layer.name.upcase.include?(' 3D')
        sub = e.is_a?(Sketchup::Group) ? e.entities : e.definition.entities
        visitar(sub, tr * e.transformation, filtro, &blk)
      end
    end
  end

  # segmentos [a, b] (en coordenadas del contexto activo) de las lineas que pasan el filtro
  def self.segmentos(fuentes, &filtro)
    out = []
    visitar(fuentes, Geom::Transformation.new, filtro) do |e, tr|
      out << [e.start.position.transform(tr), e.end.position.transform(tr), e.layer]
    end
    out
  end

  # parte cada segmento donde le llega el extremo de otro (encuentros en T),
  # para que las lineas compartan vertice aunque en el DWG no estuvieran divididas
  def self.partir(segs)
    pts = segs.flat_map { |a, b, _l| [a, b] }
    out = []
    segs.each do |a, b, l|
      d = Geom::Vector3d.new(b.x - a.x, b.y - a.y, b.z - a.z)
      len = d.length
      if len < 0.0005.m
        next
      end
      ts = pts.map do |p|
        t = ((p.x - a.x) * d.x + (p.y - a.y) * d.y + (p.z - a.z) * d.z) / (len * len)
        next nil if t <= 0.0005 || t >= 0.9995
        q = Geom::Point3d.new(a.x + d.x * t, a.y + d.y * t, a.z + d.z * t)
        q.distance(p) < 0.001.m ? t : nil
      end.compact.uniq.sort
      cortes = [0.0] + ts + [1.0]
      cortes.each_cons(2) do |t0, t1|
        next if (t1 - t0) * len < 0.0005.m
        out << [Geom::Point3d.new(a.x + d.x * t0, a.y + d.y * t0, a.z + d.z * t0),
                Geom::Point3d.new(a.x + d.x * t1, a.y + d.y * t1, a.z + d.z * t1), l]
      end
    end
    out
  end

  # copia las lineas a un grupo temporal en el contexto activo; devuelve [grupo, aristas]
  def self.recoger(model, fuentes, &filtro)
    segs = partir(segmentos(fuentes, &filtro))
    tmp = model.active_entities.add_group
    tmp.set_attribute('AG', 'tmp', true)
    segs.each do |a, b, layer|
      next if a.distance(b) < 0.0005.m
      r = tmp.entities.add_line(a, b)
      r.layer = layer if r
    end
    # al cruzarse, SketchUp parte las aristas: cada trozo recupera la etiqueta de su linea
    edges = tmp.entities.grep(Sketchup::Edge)
    edges.each do |e|
      m = Geom::Point3d.linear_combination(0.5, e.start.position, 0.5, e.end.position)
      s = segs.find do |a, b, _l|
        d = Geom::Vector3d.new(b.x - a.x, b.y - a.y, b.z - a.z)
        d.length > 0 && m.distance_to_line([a, d]) < 0.001.m &&
          (m.x - a.x) * d.x + (m.y - a.y) * d.y + (m.z - a.z) * d.z >= -0.001.m &&
          (m.x - b.x) * d.x + (m.y - b.y) * d.y + (m.z - b.z) * d.z <= 0.001.m
      end
      e.layer = s[2] if s
    end
    [tmp, edges]
  end

  def self.borrar(*grupos)
    grupos.flatten.each { |g| g.erase! if g && g.valid? }
  end
end



module BarandasAG
  # ---- medidas (puedes cambiarlas) ----
  H          = 1.10.m   # altura total
  POST_W     = 0.030.m  # montante principal 30x30 mm
  RAIL_W     = 0.030.m  # pasamanos 30 mm de ancho
  RAIL_H     = 0.030.m  # pasamanos 30 mm de alto
  BOT_W      = 0.025.m  # travesano inferior 25x25 mm
  BOT_Z      = 0.04.m   # altura del travesano inferior sobre el suelo
  BAR_W      = 0.015.m  # barrote 15x15 mm
  BAR_STEP   = 0.110.m  # distancia entre ejes de barrotes (hueco < 10 cm)
  MAX_SPAN   = 1.80.m   # distancia maxima entre montantes principales
  TURN_DEG   = 20.0     # quiebre que obliga a poner montante
  COLOR      = [28, 28, 30] # aluminio negro

  def self.vscale(v, s)
    Geom::Vector3d.new(v.x * s, v.y * s, 0)
  end

  def self.material(model, name, rgb)
    m = model.materials[name] || model.materials.add(name)
    m.color = Sketchup::Color.new(*rgb)
    m
  end

  # caja horizontal de p0 a p1, ancho w, entre z0 y z1 (grupo)
  def self.box(ents, p0, p1, w, z0, z1, mat, name)
    v = Geom::Vector3d.new(p1.x - p0.x, p1.y - p0.y, 0)
    return nil if v.length < 0.001.m || (z1 - z0) < 0.001.m
    d = v.normalize
    n = d * Z_AXIS
    n.length = w / 2.0
    a = Geom::Point3d.new(p0.x, p0.y, z0)
    b = Geom::Point3d.new(p1.x, p1.y, z0)
    pts = [a.offset(n), b.offset(n), b.offset(n.reverse), a.offset(n.reverse)]
    g = ents.add_group
    g.name = name
    f = g.entities.add_face(pts)
    return nil unless f
    f.reverse! if f.normal.z < 0
    f.pushpull(z1 - z0)
    g.material = mat
    g
  end

  # componente vertical (montante o barrote) centrado en el origen
  def self.vertical_def(model, name, w, h)
    d = model.definitions[name]
    if d.nil? || d.entities.length == 0 || (d.bounds.depth - h).abs > 0.001.m || (d.bounds.width - w).abs > 0.001.m
      d ||= model.definitions.add(name)
      d.entities.clear!
      hw = w / 2.0
      f = d.entities.add_face([[-hw, -hw, 0], [hw, -hw, 0], [hw, hw, 0], [-hw, hw, 0]])
      f.reverse! if f.normal.z < 0
      f.pushpull(h)
    end
    d
  end

  def self.place(ents, defn, p, dir, z, mat)
    y = Z_AXIS * dir
    t = Geom::Transformation.axes(Geom::Point3d.new(p.x, p.y, z), dir, y, Z_AXIS)
    i = ents.add_instance(defn, t)
    i.material = mat
    i
  end

  # cadenas de aristas conectadas, en orden
  def self.chains(edges)
    set = {}
    edges.each { |e| set[e] = true }
    deg = lambda { |v| v.edges.count { |x| set[x] } }
    visited = {}
    out = []
    edges.each do |seed|
      next if visited[seed]
      v = seed.start
      e = seed
      guard = { seed => true }
      loop do
        break if deg.call(v) != 2
        nb = v.edges.select { |x| set[x] && !visited[x] && x != e }
        break if nb.size != 1 || guard[nb[0]]
        e = nb[0]
        guard[e] = true
        v = e.other_vertex(v)
      end
      pts = [v.position]
      cur_v = v
      cur_e = e
      loop do
        visited[cur_e] = true
        cur_v = cur_e.other_vertex(cur_v)
        pts << cur_v.position
        break if deg.call(cur_v) != 2
        nxt = cur_v.edges.find { |x| set[x] && !visited[x] }
        break unless nxt
        cur_e = nxt
      end
      out << pts
    end
    out
  end

  def self.seg_dir(a, b)
    v = Geom::Vector3d.new(b.x - a.x, b.y - a.y, 0)
    v.length > 0 ? v.normalize : X_AXIS.clone
  end

  def self.turn_angle(a, b, c)
    seg_dir(a, b).angle_between(seg_dir(b, c)).radians
  end

  # punto y direccion a una distancia s a lo largo de la polilinea
  def self.point_at(pts, s)
    acc = 0.0
    (0...pts.size - 1).each do |i|
      l = pts[i].distance(pts[i + 1])
      if acc + l >= s || i == pts.size - 2
        t = l > 0 ? (s - acc) / l : 0.0
        t = [[t, 0.0].max, 1.0].min
        p = Geom::Point3d.linear_combination(1 - t, pts[i], t, pts[i + 1])
        return [p, seg_dir(pts[i], pts[i + 1])]
      end
      acc += l
    end
    [pts.last, seg_dir(pts[-2], pts[-1])]
  end

  def self.run
    model = Sketchup.active_model
    model.start_operation('Barandas AG', true)
    tmp, edges = AGLineas.recoger(model, model.selection.to_a) { |n| n.include?('BARANDA') && !n.include?('3D') }
    if edges.empty?
      model.abort_operation
      UI.messagebox('Selecciona las lineas de las barandas (o el DWG que las contiene).')
      return
    end
    ents = model.active_entities
    metal = material(model, 'Aluminio_Negro', COLOR)
    tag = model.layers['AG - BARANDA 3D'] || model.layers.add('AG - BARANDA 3D')
    post_def = vertical_def(model, 'Baranda_Montante', POST_W, H - RAIL_H)
    bar_top = H - RAIL_H
    bar_def = vertical_def(model, 'Baranda_Barrote', BAR_W, bar_top - BOT_Z)
    count = 0
    nbars = 0
    chains(edges).each do |pts|
      next if pts.size < 2
      closed = pts.first.distance(pts.last) < 0.001.m
      grp = ents.add_group
      grp.name = 'Baranda'
      grp.layer = tag
      ge = grp.entities
      z = pts.map(&:z).sum / pts.size
      cum = [0.0]
      (1...pts.size).each { |i| cum << cum[-1] + pts[i - 1].distance(pts[i]) }
      keys = [0]
      (1...pts.size - 1).each do |i|
        keys << i if turn_angle(pts[i - 1], pts[i], pts[i + 1]) > TURN_DEG
      end
      keys << pts.size - 1
      keys.uniq!
      posts = []
      keys.each_with_index do |k, j|
        posts << cum[k]
        next if j == keys.size - 1
        l = cum[keys[j + 1]] - cum[k]
        n = (l / MAX_SPAN).ceil
        (1...n).each { |m| posts << cum[k] + l * m / n }
      end
      posts.pop if closed
      # montantes principales
      posts.each do |s|
        p, d = point_at(pts, s)
        place(ge, post_def, p, d, z, metal)
      end
      # barrotes repartidos entre montantes
      ps = posts.sort
      ps << cum[-1] if closed
      (0...ps.size - 1).each do |j|
        l = ps[j + 1] - ps[j]
        n = (l / BAR_STEP).ceil
        (1...n).each do |m|
          p, d = point_at(pts, ps[j] + l * m / n)
          place(ge, bar_def, p, d, z + BOT_Z, metal)
          nbars += 1
        end
      end
      # pasamanos y travesano inferior por tramo
      (0...pts.size - 1).each do |i|
        a = pts[i]
        b = pts[i + 1]
        next if a.distance(b) < 0.005.m
        d = seg_dir(a, b)
        e = vscale(d, RAIL_W / 2.0)
        box(ge, a.offset(e.reverse), b.offset(e), RAIL_W, z + H - RAIL_H, z + H, metal, 'Pasamanos')
        e2 = vscale(d, BOT_W / 2.0)
        box(ge, a.offset(e2.reverse), b.offset(e2), BOT_W, z + BOT_Z, z + BOT_Z + BOT_W, metal, 'Travesano')
      end
      count += 1
    end
    AGLineas.borrar(tmp)
    model.commit_operation
    UI.messagebox("Listo: #{count} barandas y #{nbars} barrotes en la etiqueta AG - BARANDA 3D.")
  rescue => err
    model.abort_operation if model
    UI.messagebox("Error: #{err.message}")
  end
end

BarandasAG.run

rescue Exception => e
  $AG_LOG << "Barandas: ERROR #{e.message}"
end

# ======================= Losa (losa.rb) =======================
AGTodo.paso('Losa')
begin
# Losa AG - losa de hormigon a partir de contornos cerrados, con huecos y ranuras
# Uso: dibuja el CONTORNO de la losa (cara superior, a nivel del suelo) en la etiqueta
# 'AG - LOSA 20CM'. Los huecos (escalera, ascensor, patinillos) se dibujan como
# contornos cerrados por dentro, en la misma etiqueta. Las ventanas correderas que
# llegan al suelo dejan su ranura de 5 cm para el marco empotrado.
# Selecciona las lineas o el DWG importado entero (sin explotarlo), pega este script
# en la Consola Ruby y pulsa Enter. Todo se deshace con un solo Ctrl+Z.

# ---- AGLineas: lee lineas por etiqueta, tambien dentro de grupos y componentes
# (por ejemplo los bloques de un DWG importado), y las copia a un grupo temporal
# para que las de una etiqueta no se mezclen con las de otra.
module AGLineas
  def self.tmp?(e)
    e.respond_to?(:get_attribute) && e.get_attribute('AG', 'tmp')
  end

  # recorre entidades con su transformacion acumulada
  def self.visitar(ents, tr, filtro, &blk)
    ents.each do |e|
      next unless e.valid?
      if e.is_a?(Sketchup::Edge)
        blk.call(e, tr) if filtro.call(e.layer.name.upcase)
      elsif e.is_a?(Sketchup::Group) || e.is_a?(Sketchup::ComponentInstance)
        next if tmp?(e)
        next if e.layer.name.upcase.include?(' 3D')
        sub = e.is_a?(Sketchup::Group) ? e.entities : e.definition.entities
        visitar(sub, tr * e.transformation, filtro, &blk)
      end
    end
  end

  # segmentos [a, b] (en coordenadas del contexto activo) de las lineas que pasan el filtro
  def self.segmentos(fuentes, &filtro)
    out = []
    visitar(fuentes, Geom::Transformation.new, filtro) do |e, tr|
      out << [e.start.position.transform(tr), e.end.position.transform(tr), e.layer]
    end
    out
  end

  # parte cada segmento donde le llega el extremo de otro (encuentros en T),
  # para que las lineas compartan vertice aunque en el DWG no estuvieran divididas
  def self.partir(segs)
    pts = segs.flat_map { |a, b, _l| [a, b] }
    out = []
    segs.each do |a, b, l|
      d = Geom::Vector3d.new(b.x - a.x, b.y - a.y, b.z - a.z)
      len = d.length
      if len < 0.0005.m
        next
      end
      ts = pts.map do |p|
        t = ((p.x - a.x) * d.x + (p.y - a.y) * d.y + (p.z - a.z) * d.z) / (len * len)
        next nil if t <= 0.0005 || t >= 0.9995
        q = Geom::Point3d.new(a.x + d.x * t, a.y + d.y * t, a.z + d.z * t)
        q.distance(p) < 0.001.m ? t : nil
      end.compact.uniq.sort
      cortes = [0.0] + ts + [1.0]
      cortes.each_cons(2) do |t0, t1|
        next if (t1 - t0) * len < 0.0005.m
        out << [Geom::Point3d.new(a.x + d.x * t0, a.y + d.y * t0, a.z + d.z * t0),
                Geom::Point3d.new(a.x + d.x * t1, a.y + d.y * t1, a.z + d.z * t1), l]
      end
    end
    out
  end

  # copia las lineas a un grupo temporal en el contexto activo; devuelve [grupo, aristas]
  def self.recoger(model, fuentes, &filtro)
    segs = partir(segmentos(fuentes, &filtro))
    tmp = model.active_entities.add_group
    tmp.set_attribute('AG', 'tmp', true)
    segs.each do |a, b, layer|
      next if a.distance(b) < 0.0005.m
      r = tmp.entities.add_line(a, b)
      r.layer = layer if r
    end
    # al cruzarse, SketchUp parte las aristas: cada trozo recupera la etiqueta de su linea
    edges = tmp.entities.grep(Sketchup::Edge)
    edges.each do |e|
      m = Geom::Point3d.linear_combination(0.5, e.start.position, 0.5, e.end.position)
      s = segs.find do |a, b, _l|
        d = Geom::Vector3d.new(b.x - a.x, b.y - a.y, b.z - a.z)
        d.length > 0 && m.distance_to_line([a, d]) < 0.001.m &&
          (m.x - a.x) * d.x + (m.y - a.y) * d.y + (m.z - a.z) * d.z >= -0.001.m &&
          (m.x - b.x) * d.x + (m.y - b.y) * d.y + (m.z - b.z) * d.z <= 0.001.m
      end
      e.layer = s[2] if s
    end
    [tmp, edges]
  end

  def self.borrar(*grupos)
    grupos.flatten.each { |g| g.erase! if g && g.valid? }
  end
end

module LosaAG
  ESPESOR = 0.20.m          # espesor de la losa
  BAJA    = true            # true: la linea es la cara superior y la losa crece hacia abajo
  COLOR   = [168, 166, 160] # hormigon
  RANURA_P = 0.05.m         # profundidad de la ranura de las correderas (= marco embutido)
  RANURA_A = 0.10.m         # ancho de la ranura (= profundidad del marco corredera)

  def self.chains(edges)
    set = {}
    edges.each { |e| set[e] = true }
    deg = lambda { |v| v.edges.count { |x| set[x] } }
    visited = {}
    out = []
    edges.each do |seed|
      next if visited[seed]
      v = seed.start
      e = seed
      guard = { seed => true }
      loop do
        break if deg.call(v) != 2
        nb = v.edges.select { |x| set[x] && !visited[x] && x != e }
        break if nb.size != 1 || guard[nb[0]]
        e = nb[0]
        guard[e] = true
        v = e.other_vertex(v)
      end
      verts = [v]
      cur_v = v
      cur_e = e
      loop do
        visited[cur_e] = true
        cur_v = cur_e.other_vertex(cur_v)
        verts << cur_v
        break if deg.call(cur_v) != 2
        nxt = cur_v.edges.find { |x| set[x] && !visited[x] }
        break unless nxt
        cur_e = nxt
      end
      out << verts
    end
    out
  end

  def self.dir2(a, b)
    dx = b.x - a.x
    dy = b.y - a.y
    l = Math.sqrt(dx * dx + dy * dy)
    l > 0 ? [dx / l, dy / l] : [1.0, 0.0]
  end

  # contorno de la franja de ancho w alrededor de una polilinea, con ingletes
  def self.franja(pts, w)
    n = pts.size
    segn = (0...n - 1).map { |i| d = dir2(pts[i], pts[i + 1]); [-d[1], d[0]] }
    off = lambda do |i, o|
      p = pts[i]
      if i == 0 then nv = segn[0]; [p.x + nv[0] * o, p.y + nv[1] * o]
      elsif i == n - 1 then nv = segn[-1]; [p.x + nv[0] * o, p.y + nv[1] * o]
      else
        a = segn[i - 1]
        b = segn[i]
        k = 1.0 + a[0] * b[0] + a[1] * b[1]
        k = 1.0 if k < 0.05
        [p.x + (a[0] + b[0]) * o / k, p.y + (a[1] + b[1]) * o / k]
      end
    end
    izq = (0...n).map { |i| off.call(i, w / 2.0) }
    der = (0...n).map { |i| off.call(i, -w / 2.0) }.reverse
    izq + der
  end

  def self.area(pts)
    a = 0.0
    pts.each_with_index { |p, i| q = pts[(i + 1) % pts.size]; a += p.x * q.y - q.x * p.y }
    a / 2.0
  end

  def self.inside?(pt, poly)
    c = false
    j = poly.size - 1
    poly.each_with_index do |pi, i|
      pj = poly[j]
      if ((pi.y > pt.y) != (pj.y > pt.y)) &&
         (pt.x < (pj.x - pi.x) * (pt.y - pi.y) / (pj.y - pi.y) + pi.x)
        c = !c
      end
      j = i
    end
    c
  end

  def self.run
    model = Sketchup.active_model
    model.start_operation('Losa AG', true)
    tmp, edges = AGLineas.recoger(model, model.selection.to_a) { |n| n.include?('LOSA') && !n.include?(' 3D') }
    if edges.empty?
      model.abort_operation
      UI.messagebox("Selecciona los contornos de losa (etiqueta 'AG - LOSA 20CM') o el DWG que los contiene.")
      return
    end
    mat = model.materials['Losa_Hormigon'] || model.materials.add('Losa_Hormigon')
    mat.color = Sketchup::Color.new(*COLOR) unless mat.texture
    tag = model.layers['AG - LOSA 3D'] || model.layers.add('AG - LOSA 3D')
    # el grupo temporal pasa a ser la losa: solo contiene lineas de losa, no se mezclan con nada
    g = tmp
    g.delete_attribute('AG', 'tmp')
    g.name = 'Losa'
    g.layer = tag
    ents = g.entities
    ents.grep(Sketchup::Edge).each { |e| e.layer = model.layers[0] }
    # 1) SketchUp encuentra las caras cerradas
    ents.grep(Sketchup::Edge).each { |e| e.find_faces if e.valid? }
    faces = ents.grep(Sketchup::Face)
    if faces.empty?
      model.abort_operation
      UI.messagebox('No encontre ningun contorno cerrado. Revisa que las lineas de la losa cierren.')
      return
    end
    # 2) huecos: caras cuyo borde exterior es el borde interior de otra cara
    huecos = faces.select do |f|
      f.outer_loop.edges.all? do |e|
        otra = e.faces.find { |x| x != f }
        otra && !otra.outer_loop.edges.include?(e)
      end
    end
    nh = huecos.size
    huecos.each { |f| f.erase! if f.valid? }
    # 3) unir caras de losa separadas por lineas interiores y quitar lineas sueltas
    ents.grep(Sketchup::Edge).each do |e|
      next unless e.valid?
      e.erase! if e.faces.size == 2 && e.faces.all? { |f| f.normal.parallel?(Z_AXIS) }
    end
    ents.grep(Sketchup::Edge).each { |e| e.erase! if e.valid? && e.faces.empty? }
    # 4) espesor (la linea es la cara superior)
    ents.grep(Sketchup::Face).each do |f|
      next unless f.valid?
      f.reverse! if f.normal.z < 0
      f.pushpull(BAJA ? -ESPESOR : ESPESOR)
    end
    g.material = mat
    # 5) ranuras de las correderas con marco empotrado (lineas sueltas o dentro del DWG)
    tc, ce = AGLineas.recoger(model, model.active_entities.to_a) { |x| x.include?('VENT') && x.include?('CORREDERA') && !x.include?(' 3D') }
    corr = chains(ce).map { |vs| vs.map(&:position) }.select { |c| c.size >= 2 }
    ok_pt = [Sketchup::Face::PointInside, Sketchup::Face::PointOnEdge, Sketchup::Face::PointOnVertex]
    nr = 0
    corr.each do |cp|
      zc = cp.map(&:z).min
      sup = ents.grep(Sketchup::Face).select { |f| f.normal.z > 0.99 && (f.vertices[0].position.z - zc).abs < 0.02.m }
      next if sup.empty?
      zt = sup[0].vertices[0].position.z
      poly = franja(cp, RANURA_A).map { |q| Geom::Point3d.new(q[0], q[1], zt) }
      host = sup.find { |f| poly.all? { |q| ok_pt.include?(f.classify_point(q)) } }
      next unless host
      fr = ents.add_face(poly)
      next unless fr
      fr.reverse! if fr.normal.z < 0
      fr.pushpull(-RANURA_P)
      nr += 1
    end
    AGLineas.borrar(tc)
    model.commit_operation
    UI.messagebox("Listo: losa de #{(ESPESOR.to_m * 100).round} cm en la etiqueta AG - LOSA 3D, con #{nh} hueco(s) y #{nr} ranura(s) de corredera.")
  rescue => err
    model.abort_operation if model
    UI.messagebox("Error: #{err.message}\n#{err.backtrace.first}")
  end
end

LosaAG.run

rescue Exception => e
  $AG_LOG << "Losa: ERROR #{e.message}"
end

# ======================= Escalera (escalera_u.rb) =======================
AGTodo.paso('Escalera')
begin
# Escalera en U AG - dos tramos con rellano al fondo y baranda de barrotes
# Uso: en la etiqueta 'AG - ESCALERA' dibuja, a nivel del suelo terminado:
#   1) el rectangulo cerrado que ocupa la escalera en planta
#   2) una linea desde el centro del rectangulo hasta el lado de entrada/salida
# Los dos tramos arrancan y terminan en ese lado; el rellano queda en el lado opuesto.
# Selecciona todo (rectangulo + linea), pega este script en la Consola Ruby y pulsa
# Enter. Todo se deshace con un solo Ctrl+Z.

# ---- AGLineas: lee lineas por etiqueta, tambien dentro de grupos y componentes
# (por ejemplo los bloques de un DWG importado), y las copia a un grupo temporal
# para que las de una etiqueta no se mezclen con las de otra.
module AGLineas
  def self.tmp?(e)
    e.respond_to?(:get_attribute) && e.get_attribute('AG', 'tmp')
  end

  # recorre entidades con su transformacion acumulada
  def self.visitar(ents, tr, filtro, &blk)
    ents.each do |e|
      next unless e.valid?
      if e.is_a?(Sketchup::Edge)
        blk.call(e, tr) if filtro.call(e.layer.name.upcase)
      elsif e.is_a?(Sketchup::Group) || e.is_a?(Sketchup::ComponentInstance)
        next if tmp?(e)
        next if e.layer.name.upcase.include?(' 3D')
        sub = e.is_a?(Sketchup::Group) ? e.entities : e.definition.entities
        visitar(sub, tr * e.transformation, filtro, &blk)
      end
    end
  end

  # segmentos [a, b] (en coordenadas del contexto activo) de las lineas que pasan el filtro
  def self.segmentos(fuentes, &filtro)
    out = []
    visitar(fuentes, Geom::Transformation.new, filtro) do |e, tr|
      out << [e.start.position.transform(tr), e.end.position.transform(tr), e.layer]
    end
    out
  end

  # parte cada segmento donde le llega el extremo de otro (encuentros en T),
  # para que las lineas compartan vertice aunque en el DWG no estuvieran divididas
  def self.partir(segs)
    pts = segs.flat_map { |a, b, _l| [a, b] }
    out = []
    segs.each do |a, b, l|
      d = Geom::Vector3d.new(b.x - a.x, b.y - a.y, b.z - a.z)
      len = d.length
      if len < 0.0005.m
        next
      end
      ts = pts.map do |p|
        t = ((p.x - a.x) * d.x + (p.y - a.y) * d.y + (p.z - a.z) * d.z) / (len * len)
        next nil if t <= 0.0005 || t >= 0.9995
        q = Geom::Point3d.new(a.x + d.x * t, a.y + d.y * t, a.z + d.z * t)
        q.distance(p) < 0.001.m ? t : nil
      end.compact.uniq.sort
      cortes = [0.0] + ts + [1.0]
      cortes.each_cons(2) do |t0, t1|
        next if (t1 - t0) * len < 0.0005.m
        out << [Geom::Point3d.new(a.x + d.x * t0, a.y + d.y * t0, a.z + d.z * t0),
                Geom::Point3d.new(a.x + d.x * t1, a.y + d.y * t1, a.z + d.z * t1), l]
      end
    end
    out
  end

  # copia las lineas a un grupo temporal en el contexto activo; devuelve [grupo, aristas]
  def self.recoger(model, fuentes, &filtro)
    segs = partir(segmentos(fuentes, &filtro))
    tmp = model.active_entities.add_group
    tmp.set_attribute('AG', 'tmp', true)
    segs.each do |a, b, layer|
      next if a.distance(b) < 0.0005.m
      r = tmp.entities.add_line(a, b)
      r.layer = layer if r
    end
    # al cruzarse, SketchUp parte las aristas: cada trozo recupera la etiqueta de su linea
    edges = tmp.entities.grep(Sketchup::Edge)
    edges.each do |e|
      m = Geom::Point3d.linear_combination(0.5, e.start.position, 0.5, e.end.position)
      s = segs.find do |a, b, _l|
        d = Geom::Vector3d.new(b.x - a.x, b.y - a.y, b.z - a.z)
        d.length > 0 && m.distance_to_line([a, d]) < 0.001.m &&
          (m.x - a.x) * d.x + (m.y - a.y) * d.y + (m.z - a.z) * d.z >= -0.001.m &&
          (m.x - b.x) * d.x + (m.y - b.y) * d.y + (m.z - b.z) * d.z <= 0.001.m
      end
      e.layer = s[2] if s
    end
    [tmp, edges]
  end

  def self.borrar(*grupos)
    grupos.flatten.each { |g| g.erase! if g && g.valid? }
  end
end



module EscaleraAG
  # ---- medidas (puedes cambiarlas) ----
  ALTURA     = 2.70.m   # de suelo terminado a suelo terminado (muro 2,50 + losa 0,20)
  ANCHO      = 1.00.m   # ancho de cada tramo
  CONTRA_MAX = 0.175.m  # contrahuella maxima buscada
  HUELLA_MAX = 0.30.m   # huella maxima
  HUELLA_MIN = 0.28.m   # huella minima (CTE vivienda)
  ESP_LOSA   = 0.15.m   # espesor de la losa de la escalera (perpendicular a la pendiente)
  SUBE_POR   = :derecha # primer tramo a la :derecha o :izquierda, mirando desde la entrada
  # baranda (igual que la de terrazas)
  BAR_H      = 0.90.m   # altura sobre la linea de peldanos
  BAR_RET    = 0.05.m   # separacion desde el borde hacia dentro de la escalera
  POST_W     = 0.030.m
  RAIL_W     = 0.030.m
  RAIL_H     = 0.030.m
  BOT_W      = 0.025.m
  BOT_Z      = 0.10.m   # travesano inferior sobre la linea de peldanos
  BAR_W      = 0.015.m
  BAR_STEP   = 0.110.m
  MAX_SPAN   = 1.50.m
  COLOR_ESC  = [196, 192, 184]  # hormigon claro
  COLOR_ALU  = [28, 28, 30]

  def self.mat(model, name, rgb)
    m = model.materials[name] || model.materials.add(name)
    m.color = Sketchup::Color.new(*rgb) unless m.texture
    m
  end

  def self.run
    model = Sketchup.active_model
    model.start_operation('Escalera AG', true)
    tmp, todas = AGLineas.recoger(model, model.selection.to_a) { |n| n.include?('ESCALERA') && !n.include?('3D') }
    # cada escalera es un grupo de lineas conectadas (rectangulo + linea)
    grupos = []
    vistos = {}
    todas.each do |e0|
      next if vistos[e0]
      comp = []
      pila = [e0]
      until pila.empty?
        e = pila.pop
        next if vistos[e]
        vistos[e] = true
        comp << e
        e.vertices.each { |v| v.edges.each { |x| pila << x unless vistos[x] } }
      end
      grupos << comp
    end
    hechas = []
    avisos = []
    grupos.each do |edges|
    set = {}
    edges.each { |e| set[e] = true }
    deg = lambda { |v| v.edges.count { |x| set[x] } }
    linea = edges.find { |e| deg.call(e.start) == 1 || deg.call(e.end) == 1 }
    unless linea && edges.size >= 5
      avisos << 'Un grupo de lineas no tiene rectangulo + linea al centro; se salto.'
      next
    end
    rect = edges - [linea]
    cen, pe = deg.call(linea.start) == 1 ? [linea.start.position, linea.end.position] : [linea.end.position, linea.start.position]
    # lado de entrada: la arista del rectangulo que toca la linea
    lado = rect.min_by do |e|
      a = e.start.position
      b = e.end.position
      d = Geom::Vector3d.new(b.x - a.x, b.y - a.y, 0)
      l = d.length
      t = l > 0 ? ((pe.x - a.x) * d.x + (pe.y - a.y) * d.y) / (l * l) : 0
      t = [[t, 0.0].max, 1.0].min
      Math.hypot(pe.x - (a.x + d.x * t), pe.y - (a.y + d.y * t))
    end
    a = lado.start.position
    b = lado.end.position
    eu = [b.x - a.x, b.y - a.y]
    l = Math.hypot(*eu)
    eu = [eu[0] / l, eu[1] / l]
    ev = [-eu[1], eu[0]]
    ev = [-ev[0], -ev[1]] if (cen.x - pe.x) * ev[0] + (cen.y - pe.y) * ev[1] < 0  # hacia dentro
    er = [ev[1], -ev[0]]                                                           # derecha mirando hacia dentro
    pts = rect.flat_map { |e| [e.start.position, e.end.position] }
    vs = pts.map { |p| (p.x - pe.x) * ev[0] + (p.y - pe.y) * ev[1] }
    rs = pts.map { |p| (p.x - pe.x) * er[0] + (p.y - pe.y) * er[1] }
    v0 = vs.min
    fondo = vs.max - v0
    r_min = rs.min
    r_max = rs.max
    ancho_t = r_max - r_min
    z0 = pts.map(&:z).min
    o = [pe.x + ev[0] * v0, pe.y + ev[1] * v0]   # punto del lado de entrada (r medido desde pe)
    if ancho_t < 2 * ANCHO - 0.001.m
      avisos << format('Un rectangulo mide %.2f m de ancho y hacen falta %.2f m para dos tramos; se salto.', ancho_t.to_m, (2 * ANCHO).to_m)
      next
    end
    # ---- peldanos ----
    nt = (ALTURA / CONTRA_MAX).ceil
    nt += 1 if nt.odd?
    n = nt / 2                  # contrahuellas por tramo
    c = ALTURA / nt
    h = [HUELLA_MAX, (fondo - ANCHO) / (n - 1)].min
    run = h * (n - 1)
    rell = fondo - run
    aviso = h < HUELLA_MIN ? format("\nOjo: la huella queda en %.1f cm (menos de %.0f). El rectangulo es corto para esta altura.", h.to_m * 100, HUELLA_MIN.to_m * 100) : ''
    cosa = h / Math.hypot(h, c)
    tc = ESP_LOSA / cosa
    me = mat(model, 'Escalera_Hormigon', COLOR_ESC)
    ma = mat(model, 'Aluminio_Negro', COLOR_ALU)
    tag = model.layers['AG - ESCALERA 3D'] || model.layers.add('AG - ESCALERA 3D')
    ents = model.active_entities
    grp = ents.add_group
    grp.name = 'Escalera U'
    grp.layer = tag
    ge = grp.entities
    w = lambda { |r, v, z| Geom::Point3d.new(o[0] + er[0] * r + ev[0] * v, o[1] + er[1] * r + ev[1] * v, z) }
    r1 = SUBE_POR == :derecha ? [r_max - ANCHO, r_max] : [r_min, r_min + ANCHO]
    r2 = SUBE_POR == :derecha ? [r_min, r_min + ANCHO] : [r_max - ANCHO, r_max]
    # perfil de un tramo en (s, z): s avanza en el sentido de subida
    perfil = lambda do |zb, zfondo, s_min|
      p = [[0.0, zb]]
      n.times do |k|
        p << [k * h, zb + (k + 1) * c]
        p << [(k + 1) * h, zb + (k + 1) * c] if k < n - 1
      end
      p << [(n - 1) * h, zb + n * c - tc]
      sb = (zfondo - zb - c + tc) * h / c
      sb = [sb, s_min].max
      p << [sb, zfondo]
      p << [sb, zb] if sb < 0
      p
    end
    tramo = lambda do |rr, prof, mapv, nombre|
      g = ge.add_group
      g.name = nombre
      pts3 = prof.map { |s, z| w.call(rr[0], mapv.call(s), z) }
      f = g.entities.add_face(pts3)
      f.pushpull(f.normal.dot(Geom::Vector3d.new(er[0], er[1], 0)) > 0 ? ANCHO : -ANCHO)
      g.material = me
    end
    # tramo 1: de la entrada hacia el fondo, desde z0
    tramo.call(r1, perfil.call(z0, z0, 0.0), lambda { |s| s }, 'Tramo 1')
    # rellano
    zr = z0 + n * c
    gr = ge.add_group
    gr.name = 'Rellano'
    fr = gr.entities.add_face([w.call(r_min, run, zr), w.call(r_max, run, zr), w.call(r_max, fondo, zr), w.call(r_min, fondo, zr)])
    fr.reverse! if fr.normal.z < 0
    fr.pushpull(-tc)
    gr.material = me
    # tramo 2: del rellano hacia la entrada, desde zr
    tramo.call(r2, perfil.call(zr, zr - tc, -rell), lambda { |s| run - s }, 'Tramo 2')
    # ---- baranda por el lado del ojo, retirada hacia dentro ----
    ri1 = SUBE_POR == :derecha ? r1[0] + BAR_RET : r1[1] - BAR_RET
    ri2 = SUBE_POR == :derecha ? r2[1] - BAR_RET : r2[0] + BAR_RET
    vr = run + BAR_RET
    camino = [[ri1, 0.0, z0 + c], [ri1, run, zr], [ri1, vr, zr], [ri2, vr, zr], [ri2, run, zr], [ri2, run - h, zr + 2 * c], [ri2, 0.0, z0 + nt * c]]
    # suelo real bajo un punto (para apoyar los montantes)
    suelo = lambda do |r, v|
      t1 = (r - r1.min) * (r - r1.max) <= 0
      if v >= run - 0.001.m then zr
      elsif t1 then z0 + c * ([(v / h).floor, n - 2].min + 1)
      else zr + c * ([((run - v) / h).floor, n - 2].min + 1)
      end
    end
    camino = camino.each_cons(2).select { |p, q| Math.hypot(q[0] - p[0], q[1] - p[1]) > 0.005.m }.map(&:first) + [camino.last]
    gb = ge.add_group
    gb.name = 'Baranda'
    be = gb.entities
    mesh = Geom::PolygonMesh.new
    caja = lambda do |p, q, ancho, dz0, dz1|
      dx = q[0] - p[0]
      dy = q[1] - p[1]
      l2 = Math.hypot(dx, dy)
      return if l2 < 0.001.m
      ux = dx / l2
      uy = dy / l2
      nx = -uy * ancho / 2
      ny = ux * ancho / 2
      cs = [[p[0] + nx, p[1] + ny, p[2]], [q[0] + nx, q[1] + ny, q[2]], [q[0] - nx, q[1] - ny, q[2]], [p[0] - nx, p[1] - ny, p[2]]]
      bot = cs.map { |x, y, z| w.call(x, y, z + dz0) }
      top = cs.map { |x, y, z| w.call(x, y, z + dz1) }
      mesh.add_polygon(bot.reverse)
      mesh.add_polygon(top)
      4.times { |i| j = (i + 1) % 4; mesh.add_polygon([bot[i], bot[j], top[j], top[i]]) }
    end
    # pasamanos y travesano inferior
    camino.each_cons(2) do |p, q|
      caja.call(p, q, RAIL_W, BAR_H - RAIL_H, BAR_H)
      caja.call(p, q, BOT_W, BOT_Z, BOT_Z + BOT_W)
    end
    be.add_faces_from_mesh(mesh, 0, ma, ma)
    # montantes y barrotes (componentes)
    mk = lambda do |name, wd|
      d = model.definitions[name] || model.definitions.add(name)
      if d.entities.length == 0
        hw = wd / 2.0
        f = d.entities.add_face([[-hw, -hw, 0], [hw, -hw, 0], [hw, hw, 0], [-hw, hw, 0]])
        f.reverse! if f.normal.z < 0
        f.pushpull(1.m)
      end
      d
    end
    dpost = mk.call('Escalera_Montante_1m', POST_W)
    dbar = mk.call('Escalera_Barrote_1m', BAR_W)
    poner = lambda do |defn, r, v, za, zb|
      return if zb - za < 0.01.m
      pt = w.call(r, v, za)
      t = Geom::Transformation.axes(pt, Geom::Vector3d.new(er[0], er[1], 0), Geom::Vector3d.new(ev[0], ev[1], 0), Z_AXIS) *
          Geom::Transformation.scaling(1, 1, (zb - za) / 1.m)
      i = be.add_instance(defn, t)
      i.material = ma
    end
    lens = camino.each_cons(2).map { |p, q| Math.hypot(q[0] - p[0], q[1] - p[1]) }
    total = lens.sum
    at = lambda do |s|
      acc = 0.0
      lens.each_with_index do |ln, i|
        if acc + ln >= s || i == lens.size - 1
          t = ln > 0 ? [[(s - acc) / ln, 0.0].max, 1.0].min : 0.0
          p = camino[i]
          q = camino[i + 1]
          return [p[0] + (q[0] - p[0]) * t, p[1] + (q[1] - p[1]) * t, p[2] + (q[2] - p[2]) * t]
        end
        acc += ln
      end
      camino.last
    end
    # montantes: en cada quiebre y cada MAX_SPAN como maximo
    keys = [0.0]
    lens.each { |ln| keys << keys.last + ln }
    posts = []
    keys.each_cons(2) do |s0, s1|
      k = ((s1 - s0) / MAX_SPAN).ceil
      k = 1 if k < 1
      k.times { |j| posts << s0 + (s1 - s0) * j / k }
    end
    posts << total
    posts.each do |s|
      x, y, z = at.call(s)
      poner.call(dpost, x, y, suelo.call(x, y), z + BAR_H - RAIL_H)
    end
    nb = (total / BAR_STEP).floor
    (1...nb).each do |j|
      s = total * j / nb
      x, y, z = at.call(s)
      poner.call(dbar, x, y, z + BOT_Z, z + BAR_H - RAIL_H)
    end
    hechas << format("Escalera en U de %d peldanos (%d por tramo): contrahuella %.1f cm, huella %.1f cm, rellano de %.2f m.%s",
                     nt, n, c.to_m * 100, h.to_m * 100, rell.to_m, aviso)
    end
    AGLineas.borrar(tmp)
    if hechas.empty?
      model.abort_operation
      UI.messagebox((['No se creo ninguna escalera. Selecciona el rectangulo y la linea al centro (o el DWG que los contiene).'] + avisos).join("\n"))
      return
    end
    model.commit_operation
    UI.messagebox((["Listo: #{hechas.size} escalera(s)."] + hechas + avisos).join("\n"))
  rescue => err
    model.abort_operation if model
    UI.messagebox("Error: #{err.message}\n#{err.backtrace.first}")
  end
end

EscaleraAG.run

rescue Exception => e
  $AG_LOG << "Escalera: ERROR #{e.message}"
end

# ======================= resumen =======================
Sketchup.active_model.selection.clear
Sketchup.active_model.selection.add($AG_SEL.select(&:valid?))
log = $AG_LOG
$AG_LOG = nil
UI.messagebox("TODO AG terminado:\n\n" + log.join("\n"))
